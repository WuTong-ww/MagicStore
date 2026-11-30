extends SceneTree
const Teardown = preload("res://tests/ui_teardown.gd")
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Arrival = preload("res://scripts/ui/arrival_ui.gd")
var checks := 0
var failures := 0

func _initialize() -> void: call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("R4 FRONT FAIL: "+label)

func settle() -> void:
	for i: int in range(12): await process_frame

func run() -> void:
	var game := root.get_node("GameState")
	game.configure_api("","","")
	game.set_people_generation_options(false)
	game.daily_loop_config.enabled = false
	root.get_node("SaveService").base_dir = "res://.tools/r4-front-saves/"+str(game.make_id("run"))
	root.size = Vector2i(1280,720)
	var main: Control = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await settle()
	check((await main.run_action("new_game",{"name":"前台摘要验收"})).success,"open the ordinary legacy front")
	var config := Arrival.load_config()
	for dimensions: Vector2i in [Vector2i(1280,529),Vector2i(1280,720),Vector2i(1920,1080)]:
		root.size = dimensions
		await settle()
		var front: Control = main.screen
		# Guest-summary geometry belongs to the explicitly opened notebook page.
		front.drawer.set_expanded(true,false)
		await settle()
		var summary := front.patience_list.get_child(0) as BoxContainer
		var metrics := Metrics.measure(front)
		check(is_instance_valid(summary) and Metrics.css_rect(summary,metrics).size.x+1 >= float(config.summary_minimum_width),"minimum physical summary width / "+str(dimensions))
		if not is_instance_valid(summary): continue
		check(not metrics.short or summary.vertical,"icons and text stack in the short view")
		var phrases := summary.get_child(1)
		check(phrases is HFlowContainer and phrases.get_child_count() >= 3,"name, patience and remaining time have their own phrase")
		for label: Label in phrases.get_children():
			check(label.get_line_count() == 1 and not label.text.is_empty(),"one unbroken phrase / "+label.text)
			var bounds := Metrics.css_rect(label,metrics)
			var allowed := Metrics.css_rect(front.patience_list.get_parent().get_parent(),metrics)
			check(bounds.position.x >= allowed.position.x-1 and bounds.end.x <= allowed.end.x+1,"visible within the notebook page / "+label.text)
		if DisplayServer.get_name() != "headless":
			await RenderingServer.frame_post_draw
			var frame := root.get_texture().get_image()
			var dir := "res://.tools/c-ui-captures"
			DirAccess.make_dir_recursive_absolute(dir)
			check(frame.get_size() == dimensions and frame.save_png(dir+"/r4-front-%dx%d.png"%[dimensions.x,dimensions.y]) == OK,"capture / "+str(dimensions))
	await Teardown.release_audio(main)
	main.queue_free()
	await process_frame
	await Teardown.drain(self)
	print("R4 FRONT: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
