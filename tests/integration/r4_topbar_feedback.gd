extends SceneTree
## Exercise the actual viewport, controls and timed paper notifications.
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Teardown = preload("res://tests/ui_teardown.gd")
const OUTPUT := "res://.tools/r4-topbar-audit"

var main: Control
var game: Node
var checks := 0
var failures := 0
var captures := 0

func _initialize() -> void: call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("R4 TOPBAR FEEDBACK FAIL: "+label)

func settle() -> void:
	for frame: int in range(12): await process_frame

func resize_viewport(dimensions: Vector2i) -> void:
	for attempt: int in range(2):
		root.size = dimensions
		await settle()
		var expires := Time.get_ticks_msec()+2000
		while Metrics.measure(main).visible_css != Vector2(dimensions) and Time.get_ticks_msec() < expires:
			await process_frame
		if Metrics.measure(main).visible_css == Vector2(dimensions): break
	check(Metrics.measure(main).visible_css == Vector2(dimensions),"requested viewport / "+str(dimensions)+" actual="+str(Metrics.measure(main).visible_css))

func capture(label: String) -> void:
	if DisplayServer.get_name() == "headless": return
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(OUTPUT)
	var path := "%s/%s-%dx%d.png" % [OUTPUT,label,root.size.x,root.size.y]
	var screenshot := root.get_texture().get_image()
	check(screenshot.get_size() == root.size and screenshot.save_png(path) == OK,"rendered screenshot / "+path)
	captures += 1

func case_feedback() -> void:
	var flow: Control = main.screen.case_board.flow
	for dimensions: Vector2i in [Vector2i(1280,529),Vector2i(1276,441),Vector2i(1920,1080)]:
		await resize_viewport(dimensions)
		var metrics := Metrics.measure(main)
		var steps := Metrics.css_rect(flow.step_band,metrics)
		var content := Metrics.css_rect(flow.content,metrics)
		main.show_notice("已记下这段谈话。")
		var lifetime: Tween = main._notice_tween
		if lifetime != null: lifetime.pause()
		await settle()
		check(main.notice_paper.is_visible_in_tree(),"action feedback is visible")
		check(Metrics.css_rect(main.notice_paper,metrics).position.y >= steps.end.y,"feedback stays below every step and compact tab / "+str(dimensions))
		check(steps.is_equal_approx(Metrics.css_rect(flow.step_band,metrics)) and content.is_equal_approx(Metrics.css_rect(flow.content,metrics)),"feedback does not move the case layout")
		await capture("case-feedback")
		if lifetime != null: lifetime.custom_step(2.4)
		check(main.notice_paper.visible and main.notice_paper.modulate.a > 0.0 and main.notice_paper.modulate.a < 1.0,"paper and its text fade together")
		if lifetime != null: lifetime.custom_step(0.11)
		check(not main.notice_paper.is_visible_in_tree() and not main.notice.is_visible_in_tree(),"2.5 seconds includes the whole fade")

func complete_test_day() -> bool:
	# CASE and transaction tests cover the full investigation. Finish the rest
	# of this fixture's day through the real reception and commission actions.
	game._divination.board_config.enabled = false
	for kind: String in ["new_game","read_morning_letters","next_customer","end_visit"]:
		var preparation: Dictionary = await main.run_action(kind,{"name":"前台收尾验收"} if kind == "new_game" else {})
		if not preparation.success:
			printerr("Day fixture / "+kind+": "+str(preparation.get("error_code","")))
			return false
		if kind == "next_customer":
			var opening: String = game.active_visit().dialogue[0].text
			check(opening.ends_with("一厢情愿。也许只是群发邀请，我不敢肯定。"),"Lin's saved opening has no punctuation spacing")
			var historical := opening.replace("。也许","。 也许")
			check(game._divination.opening_text_for_display("npc_lin",historical) == opening,"the historical Lin opening displays the same copy")
	var day: Dictionary = game.daily_loop_view()
	var front: Control = main.screen
	check(day.completed < day.total and front.begin_button.visible and not front.begin_button.disabled and front.begin_button.get_meta("material_role") == "wax","unfinished reception keeps the main next-customer button")
	check(front.next_button.visible and not front.next_button.disabled and front.next_button.get_meta("material_role") == "paper_tag","unfinished reception keeps closing secondary and available for guidance")
	front.drawer.set_expanded(true,false)
	await settle()
	await capture("front-journal-reception")
	front.drawer.set_expanded(false,false)
	for index: int in range(int(day.total)-int(day.completed)):
		var admission: Dictionary = await main.run_action("next_customer")
		if not admission.success:
			printerr("Day fixture / next_customer: "+str(admission.get("error_code","")))
			return false
		var view: Dictionary = game.commission_view()
		if view.enabled:
			var panel: Control = main.screen.commission_panel
			await panel.advance()
			if not view.items.is_empty():
				panel._select_item(str(view.items[0].item_id))
				await panel.advance()
			if not game.commission_view().completed: return false
			await panel.advance()
		else:
			var departure: Dictionary = await main.run_action("end_visit")
			if not departure.success: return false
	day = game.daily_loop_view()
	return main.current_screen == "front" and day.completed == day.total

func front_feedback() -> void:
	if main.current_screen != "front": main.show_screen("front")
	await settle()
	var drawer: Control = main.screen.drawer
	var stage: Control = main.screen.scene_visual
	var workshop := stage.get_node("HotspotLabel_workshop") as Label
	var letter := stage.get_node("HotspotLabel_letter") as Label
	await resize_viewport(Vector2i(1280,529))
	drawer.set_expanded(false,false)
	drawer.set_notification(str(drawer.config.drawer_notification.day_complete))
	var lifetime: Tween = drawer.notification_fade
	lifetime.pause()
	await settle()
	var metrics := Metrics.measure(main)
	var note := Metrics.css_rect(drawer.notification_panel,metrics)
	check(drawer.notification_panel.is_visible_in_tree() and Rect2(Vector2.ZERO,metrics.visible_css).encloses(note),"day completion note is visible inside the viewport")
	check(workshop.is_visible_in_tree() and not Metrics.css_rect(workshop,metrics).intersects(note),"workshop caption and completion notice are both visible and separate")
	await capture("front-day-complete")
	# Force the collision found on some aspect ratios, through the real Control geometry.
	drawer.notification_panel.global_position = workshop.global_position
	await settle()
	check(Metrics.css_rect(workshop,metrics).intersects(Metrics.css_rect(drawer.notification_panel,metrics)),"fixture puts the two rendered rects in conflict")
	check(not workshop.is_visible_in_tree(),"an intersecting workshop caption is concealed in full")
	check(stage.get_node("Hotspot_workshop").is_visible_in_tree(),"the workshop interaction stays present")
	lifetime.custom_step(2.51)
	await settle()
	check(not drawer.notification_panel.visible and workshop.is_visible_in_tree(),"dismissal restores the caption while the book stays closed")
	for dimensions: Vector2i in [Vector2i(1280,529),Vector2i(1276,441),Vector2i(1920,1080)]:
		await resize_viewport(dimensions)
		check(letter.is_visible_in_tree(),"closed journal shows the letter caption")
		drawer.set_expanded(true,false)
		await settle()
		check(not letter.is_visible_in_tree(),"expanded journal suppresses the entire letter caption")
		var front: Control = main.screen
		check(not front.begin_button.is_visible_in_tree(),"completed journal hides the next-customer button")
		check(front.next_button.get_parent() == drawer.right_content and front.next_button.is_visible_in_tree() and not front.next_button.disabled and front.next_button.text == game.daily_loop_view().copy.close_shop and front.next_button.get_meta("material_role") == "wax","closing is the only main action on the completed journal's right page")
		await capture("front-journal-all-served")
		drawer.set_expanded(false,false)
		await settle()
		check(letter.is_visible_in_tree(),"closing the journal restores the whole letter caption")

func run() -> void:
	game = root.get_node("GameState")
	game.configure_api("","","")
	game.set_people_generation_options(false)
	root.get_node("SaveService").base_dir = "res://.tools/r4-topbar-audit-saves/"+game.make_id("run")
	if DisplayServer.get_name() != "headless":
		root.borderless = true
		root.unresizable = true
		root.unfocusable = true
		root.mouse_passthrough = true
		root.position = Vector2i.ZERO
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await settle()
	DisplayServer.window_set_min_size(Vector2i.ONE)
	for action: String in ["new_game","read_morning_letters","next_customer"]:
		var result: Dictionary = await main.run_action(action,{"name":"顶栏画面验收"} if action == "new_game" else {})
		check(result.success,"open the real case / "+action)
		if not result.success:
			await finish()
			return
	await settle()
	await case_feedback()
	var day_complete := await complete_test_day()
	check(day_complete,"reach an actual saved end of reception")
	if day_complete: await front_feedback()
	await finish()

func finish() -> void:
	await main.prepare_close_async()
	main.queue_free()
	await Teardown.drain(self)
	print("R4 TOPBAR FEEDBACK: %d checks, %d failures, %d captures" % [checks,failures,captures])
	quit(1 if failures else 0)
