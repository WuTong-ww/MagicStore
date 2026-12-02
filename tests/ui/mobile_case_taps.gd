extends "res://tests/ui/short_case_clicks.gd"
## Tests Godot's emulated GUI touch path without calling gameplay buttons by signal.
var dimensions := Vector2i(844,390)
var min_tap := 44.0
var stages := 0

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() >= 2: dimensions = Vector2i(int(args[0]),int(args[1]))
	game = root.get_node("GameState")
	root.get_node("SaveService").base_dir = "res://.tools/r4-mobile-test-saves/"+game.make_id("run")
	game.configure_api("","","")
	game.set_people_generation_options(false)
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	if DisplayServer.get_name() != "headless":
		root.mode = Window.MODE_WINDOWED
		root.borderless = true
		root.position = Vector2i.ZERO
		DisplayServer.window_set_min_size(Vector2i.ONE)
	root.min_size = Vector2i.ZERO
	for attempt: int in range(3):
		root.size = dimensions
		await settle()
		if root.size == dimensions: break
	var metrics := Metrics.measure(main)
	check(metrics.visible_css == Vector2(dimensions) and metrics.compact,"compact CSS viewport is exact / "+str(dimensions))
	await play()
	await Teardown.release_audio(main)
	main.queue_free()
	await process_frame
	await Teardown.drain(self)
	check(stages == 7,"completed all seven capture stages")
	print("MOBILE TAPS %s: %d checks, %d failures" % [dimensions,checks,failures])
	quit(1 if failures else 0)

func rect(control: Control) -> Rect2:
	var m := Metrics.measure(main)
	var css := Metrics.css_rect(control,m)
	return Rect2(css.position/m.css_per_local_unit,css.size/m.css_per_local_unit)

func hit(control: Control, point: Vector2) -> bool:
	move(point)
	await process_frame
	var hovered := control.get_viewport().gui_get_hovered_control()
	var ok := hovered == control or (hovered != null and control.is_ancestor_of(hovered))
	check(ok,"touch hits "+str(control.name)+", actual="+str(hovered.name if hovered != null else "none"))
	return ok

func _event_at(point: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.device = InputEvent.DEVICE_ID_EMULATION
	event.position = point
	event.global_position = point
	event.button_index = MOUSE_BUTTON_LEFT
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	event.pressed = pressed
	root.push_input(event,true)

func _scroll_drag(start: Vector2, finish: Vector2) -> void:
	move(start)
	_event_at(start,true)
	var event := InputEventMouseMotion.new()
	event.device = InputEvent.DEVICE_ID_EMULATION
	event.position = finish
	event.global_position = finish
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	event.relative = finish-start
	root.push_input(event,true)
	_event_at(finish,false)
	await settle()

func _usable(area: Rect2) -> bool:
	var shown: Vector2 = area.size*Vector2(Metrics.measure(main).css_per_local_unit)
	return shown.x >= min_tap-0.5 and shown.y >= min_tap-0.5

func _expose_for_touch(control: Control, fraction: Vector2) -> void:
	var unit: Vector2 = Metrics.measure(main).css_per_local_unit
	for attempt: int in range(24):
		var area := clipped(control)
		var target := rect(control).position+rect(control).size*fraction
		if _usable(area) and area.has_point(target): return
		var scrolled := false
		var parent := control.get_parent()
		while parent is Control:
			if parent is ScrollContainer:
				var view := clipped(parent)
				if view.size.x*unit.x > min_tap and view.size.y*unit.y > min_tap:
					var delta := target-view.get_center()
					var axis := 1 if absf(delta.y*unit.y) >= absf(delta.x*unit.x) else 0
					for index: int in [axis,1-axis]:
						var bar: ScrollBar = parent.get_v_scroll_bar() if index == 1 else parent.get_h_scroll_bar()
						var needed := clampf(bar.value+delta[index],bar.min_value,bar.max_value-bar.page)-bar.value
						if absf(needed*unit[index]) <= 0.5: continue
						var travel := signf(needed)*maxf(absf(needed),12.0/unit[index])
						var motion := Vector2.ZERO
						motion[index] = clampf(-travel,-view.size[index]*0.8,view.size[index]*0.8)
						var origin := view.get_center()-motion*0.5
						await _scroll_drag(origin,origin+motion)
						scrolled = true
						break
			if scrolled: break
			parent = parent.get_parent()
		if not scrolled: return

func click(control: Control, fraction := Vector2(0.5,0.5)) -> bool:
	if not is_instance_valid(control) or not control.is_visible_in_tree():
		var missing := "missing control"
		if is_instance_valid(control):
			missing = str(control.get_path())
			var ancestor: Node = control
			while ancestor is Control:
				if not ancestor.visible:
					missing += " / hidden by " + str(ancestor.name)
					break
				ancestor = ancestor.get_parent()
		check(false,"tap target visible / "+missing)
		return false
	await _expose_for_touch(control,fraction)
	var area := clipped(control)
	if not _usable(area):
		var ancestor: Node = control
		while ancestor is Control:
			var metrics := Metrics.measure(main)
			print("TAP CLIP ",ancestor.name," bounds=",Metrics.css_rect(ancestor,metrics)," clipped=",clipped(ancestor).size*Vector2(metrics.css_per_local_unit))
			if ancestor is ScrollContainer:
				var bar: ScrollBar = ancestor.get_v_scroll_bar()
				print("  vertical ",bar.value,"/",bar.max_value," page ",bar.page)
			ancestor = ancestor.get_parent()
	check(_usable(area),"visible tap region at least 44×44 CSS / "+str(control.name)+" / "+str(area.size*Vector2(Metrics.measure(main).css_per_local_unit)))
	var target := rect(control).position+rect(control).size*fraction
	var point := target if area.has_point(target) else area.get_center()
	if not _usable(area) or not await hit(control,point): return false
	check(not control is BaseButton or not control.disabled,"tap enabled / "+str(control.name))
	_event_at(point,true)
	_event_at(point,false)
	await settle()
	return true

func tap_disabled(control: Button, phrase: String, fraction := Vector2(0.5,0.5)) -> void:
	check(control.disabled and control.is_visible_in_tree(),"unavailable button stays visibly disabled / "+str(control.name))
	await _expose_for_touch(control,fraction)
	var area := clipped(control)
	var point := rect(control).position+rect(control).size*fraction
	if not area.has_point(point): point = area.get_center()
	if not area.has_area() or not await hit(control,point): return
	var version := int(game.player_snapshot().state_version)
	var current: int = board.flow.current
	main.notice_paper.hide()
	var lift := Vector2(0,18.0/float(Metrics.measure(main).css_per_local_unit.y))
	await _scroll_drag(point,point-lift)
	check(not main.notice_paper.visible,"dragging on a disabled button leaves feedback hidden / "+str(control.name))
	await move_back_and_tap(control,fraction)
	check(main.notice_paper.visible and main.notice.text.contains(phrase),"tapping a disabled button explains why / "+str(control.name))
	check(int(game.player_snapshot().state_version) == version and board.flow.current == current,"disabled tap keeps the current step and save / "+str(control.name))

func move_back_and_tap(control: Button, fraction: Vector2) -> void:
	await _expose_for_touch(control,fraction)
	var area := clipped(control)
	var point := rect(control).position+rect(control).size*fraction
	if not area.has_point(point): point = area.get_center()
	if not area.has_area() or not await hit(control,point): return
	_event_at(point,true)
	_event_at(point,false)
	await settle()

func capture(stage: String) -> void:
	stages += 1
	print("MOBILE STAGE ",dimensions," / ",stage)
	if DisplayServer.get_name() == "headless": return
	var batch := "--batch3-captures" in OS.get_cmdline_user_args()
	if not batch and dimensions != Vector2i(844,390): return
	await process_frame
	await RenderingServer.frame_post_draw
	var picture := root.get_texture().get_image()
	check(picture.get_size() == dimensions,"capture uses exact mobile viewport / "+stage)
	if batch:
		var folder := "res://.tools/batch3-captures/mobile"
		DirAccess.make_dir_recursive_absolute(folder)
		check(picture.save_png("%s/%s-%dx%d.png" % [folder,stage,dimensions.x,dimensions.y]) == OK,"capture "+stage)
		return
	DirAccess.make_dir_recursive_absolute("res://docs/screenshots/round4/mobile")
	var path := "res://docs/screenshots/round4/mobile/"+stage+"-844x390.jpg"
	check(picture.save_jpg(path,0.80) == OK,"capture "+stage)
	check(FileAccess.get_file_as_bytes(path).size() <= 300*1024,"capture below 300 KB / "+stage)

func _await_opening() -> void:
	var deadline := Time.get_ticks_msec()+8000
	while not main.title_control.awaiting_note and Time.get_ticks_msec() < deadline: await process_frame

func _check_bands() -> void:
	var metrics := Metrics.measure(main)
	var steps := Metrics.css_rect(board.flow.steps,metrics)
	var left_view: Control = board.flow.card_scroll if board.flow.card_scroll.visible else board.flow.compact_layout.left_view
	var left := Metrics.css_rect(left_view,metrics)
	var right := Metrics.css_rect(board.flow.compact_layout.right_view,metrics)
	var primary := Metrics.css_rect(board.flow.primary,metrics)
	check((not left_view.visible or not steps.intersects(left)) and not steps.intersects(right),"five steps stay outside scrollable content")
	check(not left_view.visible or (not left.intersects(right) and left.position.y >= steps.end.y-0.5),"when present, the left area stays beside the right area and below steps")
	check(primary.position.y >= right.end.y-0.5 and primary.end.x >= right.end.x-1.0,"primary stays fixed at bottom right")
	check(not main.shell_dock.visible,"the in-progress case reserves the navigation space for the board")

func _check_card_height() -> void:
	var cards: ScrollContainer = board.flow.card_scroll
	var bounds := rect(cards)
	check(cards.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED and cards.horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED,"the compact card row only scrolls horizontally")
	check(not main.screen.guest_portrait.is_visible_in_tree(),"the portrait does not take space from the compact cards")
	for card: Button in board.card_nodes:
		for node_name: String in ["CardArt","CardName","CardClueStrip"]:
			var part := card.get_node(node_name) as Control
			if not part.visible: continue
			var box := rect(part)
			check(box.position.y >= bounds.position.y-1 and box.end.y <= bounds.end.y+1,"the card part fits vertically / %s / %s inside %s" % [node_name,box,bounds])

func play() -> void:
	var title: Control = main.title_control
	await capture("title")
	if not await click(title.buttons["new"]): return
	var new_name: LineEdit = title.new_name
	var initial := new_name.text
	if not await click(title.new_next_name): return
	check(new_name.text != initial and not new_name.text.is_empty(),"preset changes name without a keyboard")
	if not await click(title.new_submit): return
	await _await_opening()
	if not await click(title.opening_notes.close_button): return
	var drawer: Control = main.screen.get_node("FrontDrawer")
	check(drawer.expanded and drawer.is_visible_in_tree(),"morning ledger is open and visible after the title note closes")
	await capture("front")
	if not await click(main.screen.daily_read_button): return
	if drawer.expanded and not await click(drawer.compact_close): return
	if not await click(main.screen.primary_paper): return
	board = main.screen.case_board
	_check_bands()
	if not await click(main._header_menu): return
	var navigation: Array[Node] = main._compact_menu.find_children("CompactNavigate_*","Button",true,false)
	check(navigation.size() == main.shell_config.navigation.size(),"the case menu exposes all navigation entries")
	var outside := root.get_visible_rect().get_center()
	move(outside)
	_event_at(outside,true)
	_event_at(outside,false)
	await settle()
	check(main._compact_menu == null,"tapping outside closes the case menu")
	await tap_disabled(board.flow.steps.get_child(4),"按顺序")
	var prelude: Node = board.flow.body.find_child("CasePreludeChoice_*",true,false)
	if is_instance_valid(prelude) and not await click(prelude): return
	if not await click(board.flow.primary): return
	await capture("questions")
	var question: Button = board.question_buttons.get_child(0)
	var start := clipped(question).get_center()
	var lift := Vector2(0,18.0/float(Metrics.measure(main).css_per_local_unit.y))
	await _scroll_drag(start,start-lift)
	check(board.public_view.round == 0,"scroll started on a question does not send it")
	var portrait: Control = board.flow.compact_layout.portrait_frame
	for index: int in [2,1,0]:
		var option: Button = board.question_buttons.get_child(index)
		await _expose_for_touch(option,Vector2(0.5,0.5))
		check(not rect(portrait).intersects(rect(option)),"the portrait stays out of the question hit area")
		if not await click(option): return
	check(board.public_view.round == 3,"three questions were committed")
	if not await click(board.flow.primary): return
	_check_bands()
	_check_card_height()
	for index: int in [2,4,3]:
		if not await click(board.card_nodes[index],Vector2(0.5,0.20)): return
		check(board.public_view.cards[index].revealed,"flipped card / "+str(index))
		_check_card_height()
	await capture("cards")
	await tap_disabled(board.card_nodes[0],"技法",Vector2(0.5,0.20))
	if not await click(board.flow.primary): return
	_check_bands()
	check(not main.screen.guest_portrait.is_visible_in_tree(),"the compact deduction page has no portrait")
	check(absf(rect(board.paper).size.x-rect(board.flow.content).size.x) <= 2.0,"the deduction notebook uses the full content width")
	if not await _place_materials(): return
	await capture("deduction")
	for row: Dictionary in board.public_view.slots:
		var slot: Control = board.slot_nodes[row.id]
		var answer := slot.find_child("CaseAnswer_*",true,false)
		if not await click(answer): return
		check(slot.find_child("CaseWaxSeal",true,false) != null,"answer stays sealed after save")
	if not await click(board.flow.primary): return
	await capture("closing")
	if not await click(board.flow.body.find_child("CaseAdvicePaper_*",true,false)): return
	if not await click(board.flow.primary): return
	check(game.case_board_view().closed,"first case closed by taps")
	check(main.shell_dock.visible,"committing the closure restores bottom navigation")
	if not await click(board.flow.primary): return
	check(board.flow.reaction_seen and game.case_echo_view().pending,"existing result waits for the saved reply letter")
	await capture("result")
	var saved: Dictionary = game.snapshot()
	for repeat: int in range(3):
		print("MOBILE RESIZE ", dimensions, " / cycle ",repeat+1)
		root.size = Vector2i(dimensions.y,dimensions.x)
		await settle()
		root.size = dimensions
		await settle()
	check(game.snapshot() == saved and board.flow.reaction_seen,"rotation leaves the in-progress view and save intact")

	if dimensions == Vector2i(844,390):
		await _verify_menu_and_rating()

func _place_materials() -> bool:
	var slots: Array = board.public_view.slots
	var materials_tab := board.compact_tabs.get_node("CaseTab_materials") as Button
	var slots_tab := board.compact_tabs.get_node("CaseTab_slots") as Button
	var total: int = slots.size()
	var material_caption := "材料 %d" % board.public_view.evidence.size()
	check(materials_tab.text == material_caption,"materials tab shows all public entries")
	check(slots_tab.text == "推理格 0/%d" % total,"empty slots are counted before selecting")
	for index: int in range(total):
		var row: Dictionary = slots[index]
		check(board.evidence_scroll.visible and materials_tab.button_pressed,"materials page is ready for the next placement")
		if not board.evidence_scroll.visible: return false
		var materials: Array = board.public_view.evidence.filter(func(item: Dictionary) -> bool: return row.id in item.slot_ids)
		check(not materials.is_empty(),"compatible public material")
		if materials.is_empty(): return false
		var target: String = str(materials[0].id)
		var tokens: Array[Node] = board.evidence_box.get_children().filter(func(item: Node) -> bool: return item.get("evidence_id") == target)
		if not await click(tokens[0]): return false
		var slot: Control = board.slot_nodes[row.id]
		var highlight := slot.get_node_or_null("CaseEligibleTarget")
		check(board.book_slot_scroll.visible and highlight != null and highlight.visible,"selection switches to highlighted slot")
		var status := slot.find_child("CaseSlotStatus",true,false) as Label
		var css_per_unit: Vector2 = Metrics.measure(main).css_per_local_unit
		check(status != null and (clipped(status).size.y+1.0/css_per_unit.y) >= rect(status).size.y,"target slot heading is visible without manual scrolling")
		var hint := board.find_child("CaseCompactSelection",true,false) as Label
		check(hint != null and hint.is_visible_in_tree() and hint.text.begins_with("已选：") and hint.text.contains(str(materials[0].text).left(8)) and hint.text.ends_with("，点一格放入"),"selected material and placement instruction are visible")
		if hint != null:
			check(clipped(hint).size.is_equal_approx(rect(hint).size) and rect(hint).end.y <= rect(board.book_slot_scroll).position.y,"selection guide stays above the scrollable slots")
		if index == 0:
			var saved: Dictionary = game.snapshot()
			root.get_node("SaveService").fail_next_write = true
			if not await click(slot,Vector2(0.5,0.15)): return false
			check(game.snapshot() == saved and slots_tab.button_pressed and slots_tab.text == "推理格 0/%d" % total and hint != null and hint.visible,"failed save keeps the prompt and count on the selected slot page")
		if not await click(slot,Vector2(0.5,0.15)): return false
		var updated: Dictionary = game.case_board_view().slots[index]
		check(target in updated.attached_ids and slots_tab.text == "推理格 %d/%d" % [index+1,total],"saved attachment increments the slot count")
		check(materials_tab.text == material_caption and (hint == null or not hint.visible),"committed placement clears the prompt and keeps the materials collection")
		var more := index+1 < total
		check(board.evidence_scroll.visible == more and materials_tab.button_pressed == more,"placement returns to materials until the final slot is filled")
	return true

func _verify_menu_and_rating() -> void:
	var menu: Button = main._header_menu
	var center := rect(menu).get_center()
	if not await hit(menu,center): return
	_event_at(center,true)
	await create_timer(0.55).timeout
	_event_at(center,false)
	await settle()
	var hint := main.find_child("TouchHint",true,false) as Control
	check(hint != null and hint.is_visible_in_tree() and main._compact_menu == null,"long press shows help without opening the menu")
	var surface := root.get_visible_rect()
	var blank := surface.end-Vector2(1,1)
	move(blank)
	_event_at(blank,true)
	_event_at(blank,false)
	await settle()
	check(hint != null and not hint.visible,"tap elsewhere closes touch help")
	if not await click(menu): return
	var options: Array[Node] = main._compact_menu.find_children("*","Button",true,false)
	check(options.size() == 3,"compact header contains saves, settings and notes")
	if options.size() != 3 or not await click(options[1]): return
	var note := main.find_child("IPhoneMuteHint",true,false) as Label
	var settings: Control = main._top_modal()
	var metrics := Metrics.measure(main)
	var viewport := Rect2(Vector2.ZERO,metrics.visible_css)
	check(settings != null and settings.name == "NetworkSettings" and is_instance_valid(note) and settings.is_ancestor_of(note) and viewport.grow(-1.0).encloses(Metrics.css_rect(settings,metrics)),"settings leave safe margins and contain the mute-key hint")
	if settings == null or not await click(settings.paper_close): return
	check(not is_instance_valid(settings) or not settings.visible,"settings closes by its onscreen button")
	var visit_id: String = str(board.public_view.visit_id)
	if not await click(board.flow.primary): return
	# The first case is complete. Advance the fixture to its real letter so
	# production closure never has to expose the rating early.
	game.daily_loop_config.enabled = false
	var next: Dictionary = await main.run_action("next_day")
	game.daily_loop_config.enabled = true
	check(next.get("success",false),"next-morning fixture committed")
	if not next.get("success",false): return
	main._refresh()
	await settle()
	var drawer: Control = main.screen.get_node("FrontDrawer")
	if not drawer.expanded and not await click(drawer.bookmark): return
	if main.screen.daily_read_button.visible and not await click(main.screen.daily_read_button): return
	var letter := main.screen.find_child("LetterReview_*",true,false) as Button
	if not await click(letter): return
	var deadline := Time.get_ticks_msec()+10000
	var lamps: Control
	while Time.get_ticks_msec() < deadline:
		if is_instance_valid(main.echo_page):
			lamps = main.echo_page.find_child("CaseEchoLamps",true,false)
			if is_instance_valid(lamps) and lamps.is_visible_in_tree(): break
		await process_frame
	var echo: Dictionary = game.case_echo_view(visit_id)
	check(echo.get("revealed",false) and is_instance_valid(lamps) and lamps.is_visible_in_tree() and int(lamps.get_meta("lit_lamps",-1)) == int(echo.get("lamps",-2)),"next-day reply reveals the original rating on the mobile sheet")
	if is_instance_valid(main.echo_window) and main.echo_window.visible:
		await click(main.echo_window.paper_close)
