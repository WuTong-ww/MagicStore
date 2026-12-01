extends SceneTree
## Real production stretch: visible text and every text ancestor stay unscaled.
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Teardown = preload("res://tests/ui_teardown.gd")
const Units = preload("res://scripts/ui/ui_units.gd")
const Palette = preload("res://scripts/ui/palette.gd")
var checks := 0
var failures := 0
var main: Control
var game: Node
func _initialize() -> void: call_deferred("run")
func check(ok: bool, message: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	if failures <= 12: printerr("CRISP UI FAIL: "+message)
func settle() -> void:
	for frame: int in range(18): await process_frame
func audit(context: String) -> void:
	var visited := {}
	for node: Node in main.find_children("*","Control",true,false):
		if not node.is_visible_in_tree() or not (node is Label or node is RichTextLabel or node is Button): continue
		var current: Node = node
		while current is Control:
			if not visited.has(current.get_instance_id()):
				visited[current.get_instance_id()] = true
				check(current.get_global_transform_with_canvas().get_scale().is_equal_approx(Vector2.ONE),context+" / text branch global scale / "+str(current.get_path()))
			current = current.get_parent()
func run() -> void:
	root.gui_embed_subwindows = true
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	root.content_scale_size = Vector2i(1920,1080)
	root.size = Vector2i(1024,528)
	game = root.get_node("GameState")
	game.configure_api("","","")
	game.set_people_generation_options(false)
	root.get_node("SaveService").base_dir = "res://.tools/crisp-ui-saves/"+game.make_id("run")
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	if not main.has_method("run_action"):
		check(false,"Main compiled before auditing production layout")
		main.queue_free()
		quit(1)
		return
	await settle()
	audit("title")
	check((await main.run_action("new_game",{"name":"清晰度专项"})).get("success",false),"create isolated real save")
	main.show_screen("front",true)
	await settle()
	var drawer: Control = main.screen.get_node("FrontDrawer")
	drawer.set_expanded(true,false)
	await settle()
	for dimensions: Vector2i in [Vector2i(1024,528),Vector2i(1280,720),Vector2i(1366,768),Vector2i(1920,1080)]:
		root.size = dimensions
		await settle()
		audit("front / "+str(dimensions))
		if dimensions == Vector2i(1920,1080):
			var metrics := Metrics.measure(main)
			var ratio: float = Metrics.css_rect(drawer.panel,metrics).size.x/metrics.visible_css.x
			check(ratio >= 0.70 and ratio <= 0.78,"front book fills 70–78% / actual="+str(ratio))
	# A native checkbox is first fitted before the larger surface exists.
	# Reading Metrics before Main.process must not consume Main's resize notice.
	var native := CheckButton.new()
	native.text = "清晰度检查"
	main.add_child(native)
	await settle()
	for dimensions: Vector2i in [Vector2i(1280,720),Vector2i(1920,1080),Vector2i(1024,528)]:
		root.size = dimensions
		var consumed := Metrics.measure(main)
		await settle()
		var m := Metrics.measure(native)
		var wanted := maxi(roundi(18.0*float(m.ui_scale)/float(m.css_per_local_unit.y)),ceili(18.0/float(m.css_per_local_unit.y)))
		check(native.has_meta(Units.FONT_SOURCES),"native checkbox registers its original font source")
		check(native.get_theme_font_size("font_size") == wanted,"native checkbox follows CSS floor and UI scale after an earlier Metrics read / "+str(dimensions))
		check(main._units_revision == int(consumed.revision),"Main tracks its own handled metrics revision")
	native.queue_free()
	await process_frame
	main.energy_bar.value = 0
	main._refresh_energy_presentation()
	var low_energy_colour: Color = main.energy_bar.get_theme_stylebox("fill").bg_color
	check(low_energy_colour == Palette.ROSE,"low public energy selects the warning colour")
	Units.ensure_tree(main)
	check(main.energy_bar.get_theme_stylebox("fill").bg_color == low_energy_colour,"resize/replay preserves the current energy fill colour")
	await Teardown.release_audio(main)
	main.queue_free()
	await process_frame
	await Teardown.drain(self)
	print("CRISP UI: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
