extends "res://tests/ui/short_case_clicks.gd"
## The first two days use real pointer dispatch and the same saved UI actions.
const JournalConfig = preload("res://scripts/ui/front_journal_config.gd")
var first_visit := ""
var dimensions := Vector2i.ZERO

func capture(stage: String) -> void:
	print("HOTFIX2 STAGE %s / %s"%[str(dimensions),stage])
	if stage == "advice":
		var options: Array[Node] = board.flow.body.find_children("CaseAdvicePaper_*","Button",true,false)
		check(options.size() == 3,"the original first case offers all three advice cards")
		for option: Control in options:
			check(clipped(option).get_area()+1 >= rect(option).get_area(),"all three compact advice cards fit without scrolling")
			check(not option.text.contains(str(board.config.flow.reaction_hint)) and not board.config.flow.reaction_hints.values().any(func(text: Variant) -> bool: return option.text.contains(str(text))),"advice card does not expose an outcome hint")
	if dimensions != Vector2i(1024,528) or DisplayServer.get_name() == "headless": return
	var names := {"front":"front-closed","commission":"commission-choose","sendoff":"commission-sendoff","journal":"front-journal","deduction":"deduction","advice":"advice","result":"pending","letter":"day2-letter","revealed":"day2-revealed"}
	if not names.has(stage): return
	await process_frame
	RenderingServer.force_draw()
	DirAccess.make_dir_recursive_absolute("res://docs/screenshots/round4/hotfix2")
	var path := "res://docs/screenshots/round4/hotfix2/"+str(names[stage])+"-1024x528.jpg"
	var image := root.get_texture().get_image()
	check(image.save_jpg(path,0.72) == OK,"hotfix2 JPG / "+stage)
	check(FileAccess.get_file_as_bytes(path).size() <= 300*1024,"hotfix2 JPG <=300KB / "+stage)

func layout_checks() -> void:
	super.layout_checks()
	var metrics := Metrics.measure(main)
	for panel: Control in [board.flow.page,board.speech_panel,board.question_buttons,board.paper]:
		if panel.is_visible_in_tree() and main.notice_paper.is_visible_in_tree():
			check(not rect(panel).intersects(rect(main.notice_paper)),"operation paper avoids current reading / "+str(panel.name))
	if board.paper.is_visible_in_tree():
		var pages: Array = board.paper.get_meta("material_content_rects",[])
		if pages.size() == 2:
			var spine: float = pages[0].end.x
			for candidate: Node in board.slot_area.find_children("CaseAnswer_*","Button",true,false):
				var bounds: Rect2 = rect(candidate)
				var paper_inverse: Transform2D = board.paper.get_global_transform_with_canvas().affine_inverse()
				var corner: Vector2 = paper_inverse*bounds.end
				check(corner.x <= spine+1,"candidate remains on the left page")
	if board.flow.guide.is_visible_in_tree():
		check(root.get_visible_rect().encloses(rect(board.flow.guide)),"first-case guide stays entirely inside viewport")
	check(metrics.visible_css == Vector2(dimensions),"target CSS viewport remains exact / requested="+str(dimensions)+" CSS="+str(metrics.visible_css)+" root="+str(root.size)+" native="+str(DisplayServer.window_get_size()))

func window_click(control: Control) -> bool:
	var window := control.get_window()
	check(window == main.echo_window and window.visible,"review target belongs to the active visible window")
	check(control.is_visible_in_tree(),"review target is visible / "+str(control.name))
	var window_point := control.get_global_transform_with_canvas()*(control.size*0.5)
	# Embedded windows receive input through their parent window manager. Their
	# viewport basis differs from the root's production basis after CSS fitting.
	var point: Vector2 = root.get_screen_transform().affine_inverse()*window.get_screen_transform()*window_point
	check(window.get_visible_rect().has_point(window_point) and root.get_visible_rect().has_point(point),"review pointer lies inside both visible viewports / window=%s / root=%s"%[window_point,point])
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion,true)
	await process_frame
	var hovered := window.gui_get_hovered_control()
	var root_hover := root.gui_get_hovered_control()
	check(hovered == control or (hovered != null and control.is_ancestor_of(hovered)),"review pointer hits actual visible target / target=%s / actual=%s / root_hover=%s / local=%s / root_point=%s / window_pos=%s / window_size=%s / window_visible=%s / window_final=%s / window_screen=%s / root_screen=%s / control_canvas=%s"%[control.name,hovered.name if hovered != null else "none",root_hover.name if root_hover != null else "none",window_point,point,window.position,window.size,window.get_visible_rect(),window.get_final_transform(),window.get_screen_transform(),root.get_screen_transform(),control.get_global_transform_with_canvas()])
	if hovered != control and (hovered == null or not control.is_ancestor_of(hovered)): return false
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = point
	event.global_position = point
	event.pressed = true
	root.push_input(event,true)
	event = event.duplicate()
	event.pressed = false
	root.push_input(event,true)
	await settle()
	return true

func complete_day() -> void:
	var drawer: Control = main.screen.get_node("FrontDrawer")
	if drawer.expanded and not await click(drawer.bookmark): return
	check(not drawer.expanded and main.screen.primary_paper.is_visible_in_tree(),"counter primary is available while notebook is closed")
	await capture("front")
	await play()
	if failures > 0: return
	first_visit = str(game.active_visit().visit_id)
	var stored: Dictionary = game.snapshot().divination.cases[first_visit]
	check(not game.case_board_view().has("stars") and not game.case_echo_view().revealed,"departure does not disclose stored stars")
	if not await click(board.flow.primary): return
	check(main.current_screen == "front" and int(game.daily_loop_view().completed) == 1,"case departure returns to front and advances reception once")
	if not await click(main.screen.primary_paper): return
	var commission: Control = main.screen.commission_panel
	check(commission.is_visible_in_tree() and not main.screen.input_row.is_visible_in_tree() and not main.screen.drawer_toggle.is_visible_in_tree(),"commission defaults to buttons with neither editor nor unrelated tools")
	check(rect(main.screen.guest_portrait).position.y >= rect(main.shell_header).end.y,"commission guest starts below the resource header")
	check(not rect(commission.paper).intersects(rect(main.notice_paper)),"commission opening is not covered by action feedback")
	var before: Dictionary = game.snapshot()
	if not await click(commission.primary): return
	check(game.snapshot() == before,"choosing a product page does not change saved state")
	check(commission.items.get_child_count() > 0 and commission.items.get_child_count() <= 4,"suitable inventory offers one to four real products")
	await capture("commission")
	if commission.items.get_child_count() == 0: return
	check(commission.guest_name.get_line_count() == 1,"commission guest name remains horizontal")
	check(clipped(commission.items.get_child(0)).get_area()+1 >= rect(commission.items.get_child(0)).get_area(),"first product's name, purpose and price fit in the visible paper")
	if not await click(commission.items.get_child(0)): return
	if not await click(commission.primary): return
	check(game.commission_view().completed and not commission.reaction.text.is_empty(),"saved delivery displays the customer's reaction and proceeds to sendoff")
	check(not main.screen.input_row.is_visible_in_tree(),"normal delivery needs no typing")
	await capture("sendoff")
	if not await click(commission.primary): return
	check(main.current_screen == "front" and int(game.daily_loop_view().completed) == 2,"commission sendoff counts the second guest exactly once")
	# The established daily plan can reserve two or three guests. Exercise every
	# real reservation before closing rather than replacing that plan in a fixture.
	var total := int(game.daily_loop_view().total)
	while int(game.daily_loop_view().completed) < total:
		if not await click(main.screen.primary_paper): return
		commission = main.screen.commission_panel
		check(game.commission_view().enabled,"remaining daily reservation uses the same commission buttons")
		if not await click(commission.primary): return
		if commission.items.get_child_count() > 0:
			if not await click(commission.items.get_child(0)): return
			if not await click(commission.primary): return
		check(game.commission_view().completed,"remaining reservation commits delivery or refusal before sendoff")
		if not await click(commission.primary): return
	drawer = main.screen.get_node("FrontDrawer")
	check(not drawer.expanded and main.screen.primary_paper.text == game.daily_loop_view().copy.close_shop,"closed notebook immediately offers closing settlement")
	if not await click(drawer.bookmark): return
	check(main.screen.today_queue.get_child_count() == total+1 and main.screen.today_notes.get_child_count() >= 2,"open journal contains every real daily guest and shop notes")
	await capture("journal")
	if not await click(drawer.bookmark): return
	if not await click(main.screen.primary_paper): return
	check(game.daily_loop_view().phase == "closing","counter primary closes the first day")
	check(not main.screen.daily_summary.text.contains("{reputation_delta}") and main.screen.daily_summary.text.contains(str(game.daily_loop_view().summary.coins)),"closing summary uses the actual saved income and reputation fields")
	if not await click(main.screen.primary_paper): return
	check(game.daily_loop_view().phase == "morning" and int(game.daily_loop_view().day) == 2,"counter primary enters day two")
	if not await click(main.screen.daily_read_button): return
	var letters: Array = game.daily_loop_view().letters
	check(letters.any(func(row: Dictionary) -> bool: return row.get("visit_id") == first_visit and not str(row.text).is_empty()),"morning contains Lin's exact saved outcome letter linked to her case")
	check(not game.case_echo_view(first_visit).revealed,"reading the letter retains optional review")
	await capture("letter")
	var reviews: Array[Node] = main.screen.daily_letters.find_children("LetterReview_*","Button",true,false)
	reviews = reviews.filter(func(node: Node) -> bool: return node.get_meta("visit_id","") == first_visit)
	if reviews.is_empty():
		check(false,"matching letter has a review button")
		return
	if not await click(reviews[0]): return
	var reveal_deadline := Time.get_ticks_msec()+10000
	var result_footer: Control = main.echo_page.find_child("CaseEchoResultFooter",true,false)
	while not result_footer.visible and Time.get_ticks_msec() < reveal_deadline: await process_frame
	await settle()
	var echo: Dictionary = game.case_echo_view(first_visit)
	check(echo.revealed and int(echo.get("lamps",0)) == int(stored.stars),"review lamps match original score; notice="+str(main.notice.text))
	if not is_instance_valid(main.echo_page):
		check(false,"matching letter opened the actual review page")
		return
	check(main.echo_page.find_children("CaseEchoRow_*","VBoxContainer",true,false).size() == 3,"review reveals all three original judgments")
	var lamps: Control = main.echo_page.find_child("CaseEchoLamps",true,false)
	check(lamps != null and lamps.is_visible_in_tree() and main.echo_window.get_visible_rect().encloses(rect(lamps)),"review lamps stay visible in the paper footer")
	check(lamps != null and rect(lamps).position.x > main.echo_window.get_visible_rect().get_center().x,"oil lamps sit at the lower right of the notebook")
	await capture("revealed")
	var close: Control = main.echo_page.find_child("CloseCaseEcho",true,false)
	if close == null or not await window_click(close): return
	check(not main.echo_window.visible,"review closes using its visible paper button")
	if not await click(main.screen.begin_button): return
	check(main.current_screen == "consultation" and not game.active_visit().is_empty() and int(game.daily_loop_view().day) == 2,"day-two first guest enters by visible button")

func run() -> void:
	check(not JournalConfig.load_config().is_empty(),"front journal JSON validates")
	root.gui_embed_subwindows = true
	game = root.get_node("GameState")
	game.configure_api("","","")
	game.set_people_generation_options(false)
	for viewport: Vector2i in [Vector2i(1024,528),Vector2i(1280,720)]:
		dimensions = viewport
		if DisplayServer.get_name() != "headless":
			root.mode = Window.MODE_WINDOWED
			root.borderless = false
			root.unresizable = false
			root.position = Vector2i.ZERO
		root.min_size = Vector2i.ZERO
		root.max_size = Vector2i.ZERO
		root.size = viewport
		for frame: int in range(12): await process_frame
		root.get_node("SaveService").base_dir = "res://.tools/hotfix2-click-saves/"+game.make_id("run")
		main = load("res://scenes/main.tscn").instantiate()
		root.add_child(main)
		await settle()
		for action: String in ["new_game","read_morning_letters"]:
			check((await main.run_action(action,{"name":"第二轮按钮流程验收"} if action == "new_game" else {})).get("success",false),action)
			await settle()
			if action == "new_game": punctuation_checks()
		await settle()
		await navigation_checks()
		await complete_day()
		await Teardown.release_audio(main)
		main.queue_free()
		await process_frame
		await Teardown.drain(self)
		if failures > 0: break
	print("HOTFIX2 CLICKS: %d checks, %d failures"%[checks,failures])
	quit(1 if failures else 0)

func key(code: Key) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	root.push_input(event,true)
	event = event.duplicate()
	event.pressed = false
	root.push_input(event,true)
	await settle()

func navigation_checks() -> void:
	var saved: Dictionary = game.snapshot()
	for page: String in ["exterior","front","consultation","inventory","workshop","market","gathering"]:
		main.show_screen(page,true)
		await settle()
		var scene: Control = main.screen.get("scene_visual") if page != "consultation" else main.screen.room_art
		check(scene.is_visible_in_tree(),"scene artwork is visible after navigation / "+page)
		if page != "consultation": check(not main.screen.drawer.expanded,"navigation starts with closed notebook / "+page)
	main.show_screen("front",true)
	await settle()
	var drawer: Control = main.screen.drawer
	await key(KEY_N)
	check(drawer.expanded,"N opens the current notebook")
	await key(KEY_TAB)
	check(not drawer.expanded,"Tab closes the current notebook")
	await key(KEY_N)
	await key(KEY_ESCAPE)
	check(not drawer.expanded,"Escape closes the current notebook")
	var ledger: Control = main.screen.scene_visual.get_node("Hotspot_ledger")
	if not await click(ledger): return
	check(drawer.expanded,"front counter ledger opens the notebook by pointer")
	var destination: Control = main.shell_dock.find_child("Navigate_inventory",true,false)
	if not await click(destination): return
	check(main.current_screen == "inventory" and not main.screen.drawer.expanded,"dock remains usable through an open notebook")
	destination = main.shell_dock.find_child("Navigate_front",true,false)
	if not await click(destination): return
	check(main.current_screen == "front" and not main.screen.drawer.expanded,"returning to a scene keeps its notebook closed")
	check(game.snapshot() == saved,"scene navigation, objects and hotkeys never change gameplay state")

func punctuation_checks() -> void:
	for label: Node in main.screen.find_children("*","Label",true,false):
		if not label.is_visible_in_tree(): continue
		check(label.has_method("get_character_bounds"),"font engine exposes rendered character bounds")
		for index: int in range(1,label.text.length()):
			if label.text[index] not in ["。","，","、","；","：","！","？","）","】","」","』"] or label.text[index-1] in ["\n"," "]: continue
			var current_bounds: Rect2 = label.get_character_bounds(index)
			var previous_bounds: Rect2 = label.get_character_bounds(index-1)
			if current_bounds.has_area() and previous_bounds.has_area():
				check(current_bounds.position.x > previous_bounds.position.x,"closing punctuation stays with preceding text / "+str(label.name))
