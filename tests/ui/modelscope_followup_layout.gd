extends "res://tests/integration/modelscope_gameplay_flow.gd"
## Exercise the actual optional composer, including pointer and keyboard submission.
const View = preload("res://scripts/ui/viewport_metrics.gd")
const Cleanup = preload("res://tests/ui_teardown.gd")
const SIZES := [Vector2i(1280,529),Vector2i(1276,441),Vector2i(844,390),Vector2i(915,412),Vector2i(800,360)]
var app: Control
var case_flow: Control

func run() -> void:
	game = root.get_node("GameState")
	saves = root.get_node("SaveService")
	saves.base_dir = "res://.tools/batch3-followup-saves/"+game.make_id("test")
	game.configure_api("","","")
	game.set_people_generation_options(false)
	game._modelscope_dialogue = fake
	if not await begin_board():
		finish()
		return
	app = load("res://scenes/main.tscn").instantiate()
	root.add_child(app)
	if DisplayServer.get_name() != "headless":
		root.mode = Window.MODE_WINDOWED
		root.borderless = true
		root.position = Vector2i.ZERO
		DisplayServer.window_set_min_size(Vector2i.ONE)
	await settle_controls()
	var first: Dictionary = game.snapshot()
	var loaded: Dictionary = await app.run_action("load_game",{"save_id":first.save_id})
	check(loaded.success,"load the actual three-round save through the game")
	case_flow = app.screen.case_board.flow
	for dimensions: Vector2i in SIZES:
		for attempt: int in range(3):
			root.size = dimensions
			await settle_controls()
			if root.size == dimensions: break
		assert_composer(dimensions)
		case_flow.page_scroll.scroll_vertical = int(case_flow.page_scroll.get_v_scroll_bar().max_value)
		await settle_controls()
		assert_composer(dimensions)
		await capture(dimensions)
	var editor := case_flow.find_child("CaseFollowupInput",true,false) as LineEdit
	var send := case_flow.find_child("CaseFollowupSubmit",true,false) as Button
	if is_instance_valid(editor) and is_instance_valid(send):
		var before: Dictionary = game.snapshot()
		editor.text = str(followup_command().text)
		editor.text_changed.emit(editor.text)
		var exposed := visible_rect(send)
		if exposed.size.y >= View.css_rect(send,View.measure(app)).size.y-1.0:
			saves.fail_next_write = true
			click_css(exposed.get_center())
			await settle_controls()
			check(fake.requests.size() == 1 and game.snapshot() == before and editor.editable and not editor.text.is_empty(),"pointer submission retries without a lost draft or changed save")
		editor.grab_focus()
		for pressed: bool in [true,false]:
			var key := InputEventKey.new()
			key.keycode = KEY_ENTER
			key.pressed = pressed
			root.push_input(key,true)
		await settle_controls()
		check(game.case_board_view().followup.get("found",false) and is_instance_valid(case_flow.find_child("CaseFollowupAnswer",true,false)),"Enter saves and shows the approved reply")
		check(case_flow.find_child("CaseFollowupInput",true,false) == null,"a saved followup removes the one-use composer")
	await Cleanup.release_audio(app)
	app.queue_free()
	await Cleanup.drain(self)
	print("MODELSCOPE FOLLOWUP LAYOUT: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)

func settle_controls() -> void:
	for frame: int in range(14): await process_frame
	while app.busy or (is_instance_valid(case_flow) and case_flow.board._pending): await process_frame

func visible_rect(node: Control) -> Rect2:
	var metrics := View.measure(app)
	var visible := Rect2(Vector2.ZERO,metrics.visible_css).intersection(View.css_rect(node,metrics))
	var ancestor := node.get_parent()
	while ancestor is Control:
		if ancestor.clip_contents: visible = visible.intersection(View.css_rect(ancestor,metrics))
		ancestor = ancestor.get_parent()
	return visible

func assert_composer(dimensions: Vector2i) -> void:
	var editor := case_flow.find_child("CaseFollowupInput",true,false) as LineEdit
	var send := case_flow.find_child("CaseFollowupSubmit",true,false) as Button
	var metrics := View.measure(app)
	check(metrics.visible_css == Vector2(dimensions),"exact viewport / "+str(dimensions))
	check(is_instance_valid(editor) and is_instance_valid(send) and editor.is_visible_in_tree() and send.is_visible_in_tree(),"the optional composer exists / "+str(dimensions))
	if not is_instance_valid(editor) or not is_instance_valid(send): return
	var input := View.css_rect(editor,metrics)
	var button := View.css_rect(send,metrics)
	check(input.end.x < button.position.x and absf(input.get_center().y-button.get_center().y) <= 1.0,"send is to the right on the same row / "+str(dimensions))
	check(visible_rect(editor).grow(1).encloses(input) and visible_rect(send).grow(1).encloses(button),"both controls fit without scrolling the answer / "+str(dimensions))

func click_css(point: Vector2) -> void:
	for pressed: bool in [true,false]:
		var event := InputEventMouseButton.new()
		event.position = point/View.measure(app).css_per_local_unit
		event.global_position = event.position
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		root.push_input(event,true)

func capture(dimensions: Vector2i) -> void:
	if DisplayServer.get_name() == "headless": return
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	var path := "res://.tools/batch3-captures/followup"
	DirAccess.make_dir_recursive_absolute(path)
	check(frame.get_size() == dimensions and frame.save_png("%s/followup-%dx%d.png" % [path,dimensions.x,dimensions.y]) == OK,"followup screenshot / "+str(dimensions))
