extends SceneTree
## Real UI commands and save failures exercise the committed daily-loop view.
const UITeardown = preload("res://tests/ui_teardown.gd")
const SIZES := [Vector2i(1280,720),Vector2i(1280,529),Vector2i(1276,441),Vector2i(1920,1080),Vector2i(844,390)]
const CAPTURE_DIR := "res://.tools/c-ui-captures"
var game: Node
var saves: Node
var main: Control
var checks := 0
var failures := 0
var captures := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("DAILY LOOP UI FAIL: "+label)

func settle() -> void:
	for frame: int in range(15):
		await process_frame

func run() -> void:
	game = root.get_node("GameState")
	# Isolate the daily-flow contract while CASE separately tests the new board.
	game._divination.board_config.enabled = false
	saves = root.get_node("SaveService")
	saves.base_dir = "res://.tools/daily-loop-ui-saves/"+game.make_id("run")
	game.configure_api("","","")
	game.set_people_generation_options(false)
	resize_viewport(SIZES[0])
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await settle()
	check((await main.run_action("new_game",{"name":"每日接待界面验收"})).get("success",false),"new game is created through the real UI command")
	await settle()
	check(not main.screen.wait_button.visible and not main.screen.rest_button.visible,"default front removes waiting and rest entrances")
	check(not main.screen.guest_picker.visible and not main.screen.patience_list.visible,"default front removes arbitrary guest choice and patience")
	check(game.has_method("daily_loop_view"),"core exposes a public committed daily-loop view")
	if not game.has_method("daily_loop_view"):
		await finish()
		return
	var view: Dictionary = game.daily_loop_view()
	check(view.enabled and view.phase == "morning","new game opens at morning letters")
	var letters: Button = main.screen.find_child("ReadMorningLetters",true,false)
	check(letters != null and letters.visible and not letters.disabled,"morning letter action is available")
	check(main.screen.begin_button.disabled,"morning cannot start reception before reading letters")
	var morning_drawer: Control = main.screen.drawer
	var morning_expanded: bool = morning_drawer.expanded
	morning_drawer.set_expanded(false,false)
	var consultation_entry: Button = main.screen.scene_visual.get_node("Hotspot_consultation")
	consultation_entry.pressed.emit()
	await settle()
	check_front_notification("晨信","consultation hotspot explains what to do before opening")
	check(game.daily_loop_view().phase == "morning","consultation hotspot does not start a visit before morning letters")
	morning_drawer.set_expanded(morning_expanded,false)
	await capture_sizes("morning")
	if letters == null:
		await finish()
		return
	var before: Dictionary = game.snapshot()
	saves.fail_next_write = true
	letters.pressed.emit()
	await settle()
	check(game.snapshot() == before and game.daily_loop_view().phase == "morning","failed morning save preserves state and phase")
	check(letters.visible and not letters.disabled and main.screen.begin_button.disabled,"failed morning save retains the morning controls")
	letters.pressed.emit()
	await settle()
	check(game.daily_loop_view().phase == "reception" and not main.screen.begin_button.disabled,"reading saved letters unlocks the next customer")
	check(not letters.visible,"committed reading removes the morning action")
	var total := int(game.daily_loop_view().total)
	resize_viewport(SIZES[0])
	await check_closing_blocked(str(total)+" 位","before the first visit")
	for index: int in range(total):
		before = game.snapshot()
		if index == 0:
			saves.fail_next_write = true
			main.screen.begin_button.pressed.emit()
			await settle()
			check(game.snapshot() == before and main.current_screen == "front","failed next-customer save does not enter consultation")
		main.screen.begin_button.pressed.emit()
		await settle()
		check(main.current_screen == "consultation" and not game.active_visit().is_empty(),"next customer immediately opens a real consultation / "+str(index))
		if index == 0:
			await main.show_screen("front")
			await check_closing_blocked("结束当前接待","during the first visit")
			var study: Button = main.screen.study_button
			check(study.is_visible_in_tree() and not study.disabled,"front study accepts a click while a visit is active")
			if not study.disabled: study.pressed.emit()
			await settle()
			var study_hint := main.screen.find_child("FrontActionHint",true,false) as Label
			check(is_instance_valid(study_hint) and study_hint.is_visible_in_tree() and study_hint.text.contains("当前接待"),"front study explains why it must wait")
			check(game.active_visit().get("npc_id","") == "npc_lin","trying to study keeps the current visit active")
			await main.show_screen("consultation")
			await settle()
		check((await main.run_action("end_visit")).get("success",false),"real consultation ends / "+str(index))
		await settle()
		check(main.current_screen == "front" and int(game.daily_loop_view().completed) == index+1,"front reflects only committed reception progress / "+str(index))
		if index == 0:
			check(not main.screen.begin_button.disabled,"first completion immediately offers the next customer")
			await check_closing_blocked(str(total-1)+" 位","with some visits still waiting")
			await capture_sizes("served")
	check(main.screen.begin_button.disabled and not main.screen.next_button.disabled,"all customers served enables closing instead of more admissions")
	before = game.snapshot()
	saves.fail_next_write = true
	main.screen.next_button.pressed.emit()
	await settle()
	check(game.snapshot() == before and game.daily_loop_view().phase == "reception","failed closing save leaves reception and resources unchanged")
	main.screen.next_button.pressed.emit()
	await settle()
	check(game.daily_loop_view().phase == "closing","closing button commits the night summary")
	var summary: Label = main.screen.find_child("DailyLoopSummary",true,false)
	var monologue: Label = main.screen.find_child("DailyLoopMonologue",true,false)
	check(summary != null and summary.visible and not summary.text.is_empty(),"night summary shows saved stars and resource changes")
	check(monologue != null and monologue.visible and not monologue.text.is_empty(),"night summary includes the shopkeeper's saved monologue")
	check(main.screen.scene_visual.current_period == "night","closing shows the actual saved night storefront")
	await capture_sizes("closing")
	var night: Dictionary = game.snapshot()
	check((await main.run_action("load_game",{"save_id":night.save_id})).get("success",false),"reload the committed night checkpoint")
	await settle()
	check(game.snapshot() == night and game.daily_loop_view().phase == "closing","reload keeps the completed roster and night summary")
	main.screen.next_button.pressed.emit()
	await settle()
	check(game.daily_loop_view().phase == "morning" and int(game.daily_loop_view().day) == 2,"next day returns to morning letters")
	check(int(game.player_snapshot().player.energy) == 100,"next-day controls show the restored daily energy")
	main.screen.daily_read_button.pressed.emit()
	await settle()
	var next_view: Dictionary = game.daily_loop_view()
	check(next_view.phase == "reception" and not next_view.letters.is_empty() and not next_view.next_guest.is_empty(),"next day still reveals letters and offers its first guest")
	await finish()

func check_closing_blocked(text: String, scenario: String) -> void:
	main.screen.drawer.set_expanded(true,false)
	await settle()
	var button: Button = main.screen.next_button
	var before: Dictionary = game.snapshot()
	check(button.is_visible_in_tree() and not button.disabled,"closing accepts a click / "+scenario)
	var point := button.get_global_rect().get_center()
	for pressed: bool in [true,false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		event.position = point
		event.pressed = pressed
		root.push_input(event,true)
	await settle()
	var hint := main.screen.find_child("CloseShopHint",true,false) as Label
	check(is_instance_valid(hint) and hint.is_visible_in_tree() and hint.text.contains(text),"closing explains what to do / "+scenario)
	check(game.snapshot() == before and game.daily_loop_view().phase == "reception","blocked closing leaves the roster and save untouched / "+scenario)

func check_front_notification(text: String, label: String) -> void:
	var drawer: Control = main.screen.drawer
	check(drawer.notification_panel.is_visible_in_tree() and drawer.notification_label.text.contains(text),label)

func capture_sizes(phase: String) -> void:
	var before: Dictionary = game.snapshot()
	for dimensions: Vector2i in SIZES:
		resize_viewport(dimensions)
		await settle()
		var panel: Control = main.screen.find_child("DailyLoopPanel",true,false)
		check(panel != null and panel.visible,"daily journal is displayed / "+phase+" / "+str(dimensions))
		check(not main.screen.wait_button.visible and not main.screen.rest_button.visible,"no waiting controls reappear after refresh / "+phase+" / "+str(dimensions))
		check_buttons(main.screen,phase+" / "+str(dimensions))
		var viewport := Rect2(Vector2.ZERO,main.size).grow(1.0)
		check(viewport.encloses(main.shell_header.get_global_rect()),"daily header fits window / "+str(dimensions))
		if main.resources.is_visible_in_tree():
			check(viewport.encloses(main.resources.get_global_rect()),"daily progress fits window / "+str(dimensions))
		await capture(phase,dimensions)
		if phase == "morning":
			await check_morning_scene(dimensions)
	check(game.snapshot() == before,"resizing daily journal does not change saved state / "+phase)

func resize_viewport(dimensions: Vector2i) -> void:
	if DisplayServer.get_name() != "headless":
		root.borderless = true
		root.unresizable = true
		root.unfocusable = true
		root.mouse_passthrough = true
		root.position = Vector2i.ZERO
		root.min_size = Vector2i.ZERO
		root.max_size = Vector2i.ZERO
	root.size = dimensions
	root.content_scale_size = dimensions

func capture(phase: String, dimensions: Vector2i) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await create_timer(0.25).timeout
	RenderingServer.force_draw()
	DirAccess.make_dir_recursive_absolute(CAPTURE_DIR)
	var path := CAPTURE_DIR+"/r3-loop-"+phase+"-"+str(dimensions.x)+"x"+str(dimensions.y)+".png"
	var image := root.get_texture().get_image()
	check(image.get_size() == dimensions and image.save_png(path) == OK,"save graphical capture / "+path)
	captures += 1

func check_morning_scene(dimensions: Vector2i) -> void:
	var drawer: Control = main.screen.drawer
	var was_expanded: bool = drawer.expanded
	drawer.set_expanded(false,false)
	await settle()
	var primary_bounds: Rect2 = main.screen.primary_paper.get_global_rect()
	var dock_bounds: Rect2 = main.shell_dock.get_global_rect()
	check(not primary_bounds.intersects(dock_bounds),"morning action clears dock / "+str(dimensions))
	var stage: Control = main.screen.scene_visual
	var viewport := Rect2(Vector2.ZERO,main.size)
	var shown: Array[Rect2] = []
	for row: Dictionary in stage.hotspot_labels:
		var label: Label = row.node
		var bounds := label.get_global_rect()
		var description := str(dimensions)+" / "+str(label.name)
		check(label.is_visible_in_tree() and viewport.grow(1.0).encloses(bounds),"hotspot paper fits visible scene / "+description)
		check(not bounds.intersects(main.shell_header.get_global_rect()) and not bounds.intersects(dock_bounds),"hotspot paper clears chrome / "+description)
		check(not shown.any(func(other: Rect2) -> bool: return bounds.intersects(other)),"hotspot papers stay separate / "+description)
		check(row.button.get_global_rect().intersection(viewport).has_point(bounds.get_center()),"hotspot paper remains clickable / "+description)
		shown.append(bounds)
	await capture("morning-closed",dimensions)
	if dimensions == Vector2i(844,390):
		var letter := stage.get_node("HotspotLabel_letter") as Label
		for pressed: bool in [true,false]:
			var event := InputEventMouseButton.new()
			event.button_index = MOUSE_BUTTON_LEFT
			event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
			event.position = letter.get_global_rect().get_center()
			event.pressed = pressed
			root.push_input(event,true)
		await settle()
		check(main.people_window.visible,"relocated letter paper opens the archive by pointer")
		main.people_window.hide()
	drawer.set_expanded(was_expanded,false)
	await settle()

func check_buttons(node: Node, label: String, scroll: ScrollContainer = null) -> void:
	if node is ScrollContainer:
		scroll = node
	if node is Button and node.is_visible_in_tree() and not node.get_meta("decorative_hotspot",false):
		var bounds: Rect2 = node.get_global_rect()
		if scroll == null:
			check(Rect2(Vector2.ZERO,main.size).grow(1).encloses(bounds),"button fits window / "+label+" / "+node.name)
		else:
			var viewport: Rect2 = scroll.get_global_rect()
			check(bounds.position.x >= viewport.position.x-1 and bounds.end.x <= viewport.end.x+1,"journal button fits scroll width / "+label+" / "+node.name)
	for child: Node in node.get_children():
		check_buttons(child,label,scroll)

func finish() -> void:
	print("DAILY LOOP UI: %d checks, %d failures, %d graphical captures; renderer=%s"%[checks,failures,captures,DisplayServer.get_name()])
	await UITeardown.release_audio(main)
	main.queue_free()
	await settle()
	await UITeardown.drain(self)
	quit(1 if failures else 0)
