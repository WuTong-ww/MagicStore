extends SceneTree
const Teardown = preload("res://tests/ui_teardown.gd")
var checks := 0
var failures := 0
var main: Control
var game: Node
var board: Control

func _initialize() -> void: call_deferred("run")
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("R4 FLOW FAIL: "+message)
func settle() -> void:
	for frame: int in range(16): await process_frame
	while main.busy or (is_instance_valid(board) and board._pending): await process_frame
func run() -> void:
	game = root.get_node("GameState")
	root.get_node("SaveService").base_dir = "res://.tools/r4-flow-saves/"+game.make_id("run")
	game.configure_api("","","")
	game.set_people_generation_options(false)
	root.gui_embed_subwindows = true
	root.size = Vector2i(1280,720)
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await settle()
	for action: String in ["new_game","read_morning_letters","next_customer"]:
		check((await main.run_action(action,{"name":"流程验收"} if action == "new_game" else {})).get("success",false),action)
	await settle()
	var driver := preload("res://tests/fixtures/case_flow_driver.gd").new(self,main,check)
	await driver.exercise(true,true)
	board = driver.board
	for supplied: Array in preload("res://scripts/ui/readability.gd").load_config().capture_sizes:
		var dimensions := Vector2i(supplied[0],supplied[1])
		root.size = dimensions
		await settle()
		driver.clarity()
		if DisplayServer.get_name() != "headless":
			await process_frame
			RenderingServer.force_draw()
			DirAccess.make_dir_recursive_absolute("res://.tools/c-ui-captures")
			root.get_texture().get_image().save_png("res://.tools/c-ui-captures/r4-flow-%dx%d.png"%[dimensions.x,dimensions.y])
	print("R4 FLOW: %d checks, %d failures"%[checks,failures])
	await Teardown.release_audio(main)
	main.queue_free()
	await process_frame
	await Teardown.drain(self)
	quit(1 if failures else 0)
