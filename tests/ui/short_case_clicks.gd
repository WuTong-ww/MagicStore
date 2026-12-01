extends SceneTree
## A first case played by real pointer dispatch; signal emission cannot pass it.
const Teardown = preload("res://tests/ui_teardown.gd")
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
var checks := 0
var failures := 0
var main: Control
var board: Control
var game: Node

func _initialize() -> void: call_deferred("run")
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("HOTFIX CLICK FAIL: "+message)
func settle() -> void:
	for frame: int in range(16): await process_frame
	while main.busy or (is_instance_valid(board) and board._pending): await process_frame
func rect(control: Control) -> Rect2:
	return Rect2(control.get_global_transform_with_canvas()*Vector2.ZERO,control.size*control.get_global_transform_with_canvas().get_scale())
func move(point: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = point
	event.global_position = point
	root.push_input(event,true)
func pointer(point: Vector2, button: int = MOUSE_BUTTON_LEFT) -> void:
	move(point)
	var event := InputEventMouseButton.new()
	event.position = point
	event.global_position = point
	event.button_index = button
	event.pressed = true
	root.push_input(event,true)
	event = event.duplicate()
	event.pressed = false
	root.push_input(event,true)
func clipped(control: Control) -> Rect2:
	var area := rect(control).intersection(root.get_visible_rect())
	var parent := control.get_parent()
	while parent is Control:
		if parent.clip_contents: area = area.intersection(rect(parent))
		parent = parent.get_parent()
	return area
func expose(control: Control, fraction := Vector2(0.5,0.5)) -> void:
	var parent := control.get_parent()
	while parent != null and not parent is ScrollContainer: parent = parent.get_parent()
	if not parent is ScrollContainer: return
	for attempt: int in range(35):
		var target := rect(control).position+rect(control).size*fraction
		var window := clipped(parent).grow(-4)
		if not window.has_area() or window.size.x <= 0 or window.size.y <= 0:
			check(false,"scroll viewport is visible for "+str(control.name))
			return
		if window.has_point(target): return
		pointer(window.get_center(),MOUSE_BUTTON_WHEEL_DOWN if target.y > window.end.y else MOUSE_BUTTON_WHEEL_UP)
		await settle()
func hit(control: Control, point: Vector2) -> bool:
	move(point)
	await process_frame
	var hovered := root.gui_get_hovered_control()
	var ok := hovered == control or (hovered != null and control.is_ancestor_of(hovered))
	check(ok,"pointer hits "+str(control.name)+", actual="+str(hovered.get_path() if hovered != null else "none"))
	return ok
func click(control: Control, fraction := Vector2(0.5,0.5)) -> bool:
	check(control.is_visible_in_tree(),"visible before scrolling / "+str(control.name))
	if not control.is_visible_in_tree(): return false
	await expose(control)
	check(control.is_visible_in_tree(),"visible / "+str(control.name))
	var area := clipped(control)
	check(area.has_area(),"unclipped / "+str(control.name))
	var point := area.position+area.size*fraction
	if not area.has_area() or not await hit(control,point): return false
	check(not control is BaseButton or not control.disabled,"enabled / "+str(control.name))
	pointer(point)
	await settle()
	return true
func layout_checks() -> void:
	var steps := rect(board.flow.steps)
	for panel: Control in [board.paper,board.speech_panel,board.question_buttons,board.cards_row,board.flow.page]:
		if panel.is_visible_in_tree(): check(not steps.intersects(rect(panel)),"steps do not cover "+str(panel.name))
	var portrait: Control = main.screen.guest_portrait
	var face := rect(portrait)
	face.size.y *= 0.45
	check(face.position.y >= steps.end.y,"guest face starts below steps")
	for panel: Control in [board.paper,board.speech_panel,board.question_buttons,board.cards_row,board.flow.page,board.flow.guide]:
		if panel.is_visible_in_tree(): check(not face.intersects(rect(panel)),"guest face clear of "+str(panel.name))
func deduction_positions() -> Array[Rect2]:
	var positions: Array[Rect2] = []
	for panel: Control in [main.shell_header, board.flow.steps, board.flow.content, board.paper,
			board.book_slot_scroll, board.evidence_scroll, board.flow.primary, main.shell_dock]:
		positions.append(rect(panel))
	return positions
func capture(stage: String) -> void:
	if DisplayServer.get_name() == "headless": return
	await process_frame
	RenderingServer.force_draw()
	DirAccess.make_dir_recursive_absolute("res://docs/screenshots/round4/hotfix")
	var path := "res://docs/screenshots/round4/hotfix/%s-%dx%d.jpg" % [stage,root.size.x,root.size.y]
	check(root.get_texture().get_image().save_jpg(path,0.72) == OK,"JPG / "+stage)
	check(FileAccess.get_file_as_bytes(path).size() <= 300*1024,"JPG <=300KB / "+stage)
func play() -> void:
	var drawer: Control = main.screen.get_node("FrontDrawer")
	if drawer.expanded and not await click(drawer.bookmark): return
	check(not rect(drawer.panel).intersects(rect(main.shell_header)),"front notebook reserves the resource header")
	check(rect(drawer.panel).end.y <= rect(main.shell_dock).position.y,"front notebook fits above navigation")
	if not await click(main.screen.primary_paper): return
	board = main.screen.case_board
	layout_checks()
	if not await click(board.flow.primary): return
	layout_checks()
	check(board.flow.reason.is_visible_in_tree() and board.flow.reason.get_visible_line_count() == board.flow.reason.get_line_count(),"question count paper exposes every line")
	await capture("questions")
	var unchanged: Dictionary = game.snapshot()
	root.get_node("SaveService").fail_next_write = true
	if not await click(board.question_buttons.get_child(0)): return
	check(game.snapshot() == unchanged and board.public_view.round == 0,"failed save keeps the displayed question and complete world unchanged")
	for round_index: int in range(3):
		if not await click(board.question_buttons.get_child(0)): return
	check(board.flow.page.visible and not board.speech_panel.visible,"question history has its own page after three answers")
	if not await click(board.flow.primary): return
	layout_checks()
	for card: Button in board.card_nodes:
		for y: float in [0.15,0.5,0.85]:
			var fraction := Vector2(0.5,y)
			await expose(card,fraction)
			var card_point := rect(card).position+rect(card).size*fraction
			check(clipped(card).has_point(card_point),"the full-card target point is exposed through its actual page scroll / "+str(card.name)+" / "+str(y))
			await hit(card,card_point)
	# Delay only the boundary, then execute the real saved action once.
	board.command_submitter = func(action: String, values: Dictionary) -> Dictionary:
		await create_timer(0.4).timeout
		return await main.run_action(action,values)
	unchanged = game.snapshot()
	var first: Button = board.card_nodes[2]
	var second: Button = board.card_nodes[4]
	await expose(first,Vector2(0.5,0.15))
	var point := rect(first).position+rect(first).size*Vector2(0.5,0.15)
	if not await hit(first,point): return
	pointer(point)
	check(board._pending and game.snapshot() == unchanged and not board.public_view.cards[2].revealed,"pending click never reveals an unsaved result")
	await expose(second,Vector2(0.5,0.15))
	point = rect(second).position+rect(second).size*Vector2(0.5,0.15)
	if not await hit(second,point): return
	pointer(point)
	check(main.notice_paper.visible and main.notice.text == main.shell_config.feedback.saving and second.modulate != Color.WHITE,"busy click shows a pressed state and nearby saving paper")
	check(game.snapshot() == unchanged,"busy click cannot settle a second action")
	await settle()
	board.command_submitter = Callable()
	check(board.public_view.cards[2].revealed and not board.public_view.cards[4].revealed,"only the first card settles once")
	for index: int in [2,4,3]:
		if not board.public_view.cards[index].revealed and not await click(board.card_nodes[index],Vector2(0.5,0.15)): return
		check(board.public_view.cards[index].revealed,"card committed / "+str(index))
		var name_label: Label = board.card_nodes[index].get_node("CardName")
		check(name_label.is_visible_in_tree() and not name_label.text.is_empty() and name_label.autowrap_mode == TextServer.AUTOWRAP_OFF,"revealed name stays on one readable horizontal paper / "+str(index))
		var clue: Label = board.card_nodes[index].get_node("CardClueStrip")
		check(clue.is_visible_in_tree() and is_equal_approx(clue.size.x,board.card_nodes[index].get_node("CardArt").size.x) and clue.mouse_filter == Control.MOUSE_FILTER_IGNORE,"horizontal reading paper matches the card width and never intercepts clicks")
	await capture("cards")
	if not await click(board.flow.primary): return
	layout_checks()
	check(board.flow.primary.disabled and not board.flow.reason.text.is_empty(),"unsealed case explains disabled closure")
	var first_slot: Dictionary = board.public_view.slots[0]
	var unrelated: Array = board.public_view.evidence.filter(func(item: Dictionary) -> bool: return first_slot.id not in item.slot_ids)
	if not unrelated.is_empty():
		var wrong: Array = board.evidence_box.get_children().filter(func(item: Node) -> bool: return item.get("evidence_id") == unrelated[0].id)
		unchanged = game.snapshot()
		if not await click(wrong[0]): return
		while main.notice_paper.visible: await process_frame
		await settle()
		var positions := deduction_positions()
		if not await click(board.slot_nodes[first_slot.id],Vector2(0.5,0.12)): return
		check(game.snapshot() == unchanged and main.notice.text == board.config.copy.not_related,"unrelated material leaves saves unchanged and explains why")
		check(main.notice.get_theme_font_size("font_size") >= 18 and main.notice_paper.visible,"feedback paper keeps body-sized text")
		check(deduction_positions() == positions,"feedback leaves each deduction panel in its original position")
		await create_timer(2.8).timeout
		check(not main.notice_paper.visible,"feedback paper fades after 2.5 seconds")
		await settle()
		check(deduction_positions() == positions,"fading feedback leaves each deduction panel in its original position")
	for row: Dictionary in board.public_view.slots:
		var evidence: Array = board.public_view.evidence.filter(func(item: Dictionary) -> bool: return row.id in item.slot_ids)
		check(not evidence.is_empty(),"public evidence for "+str(row.id))
		if evidence.is_empty(): return
		var tokens: Array = board.evidence_box.get_children().filter(func(item: Node) -> bool: return item.get("evidence_id") == evidence[0].id)
		if not await click(tokens[0]): return
		var slot: Control = board.slot_nodes[row.id]
		if not await click(slot,Vector2(0.5,0.12)): return
		var choices: Array[Node] = slot.find_children("CaseAnswer_*","Button",true,false)
		if not await click(choices[0]): return
		check(not str(game.case_board_view().slots.filter(func(item: Dictionary) -> bool: return item.id == row.id)[0].selected).is_empty(),"answer saved / "+str(row.id))
		var seal: Control = slot.find_child("CaseWaxSeal",true,false)
		check(seal != null and seal.size.x >= 40,"clear saved seal / "+str(row.id))
	await capture("deduction")
	check(not board.flow.primary.disabled,"three seals enable closure")
	if not await click(board.flow.primary): return
	var advice: Array[Node] = board.flow.body.find_children("CaseAdvicePaper_*","Button",true,false)
	await capture("advice")
	if not await click(advice[0]): return
	if not await click(board.flow.primary): return
	check(game.case_board_view().closed,"case closed through clicks")
	if not await click(board.flow.primary): return
	check(board.flow.reaction_seen and not game.case_board_view().has("stars") and game.case_echo_view().pending,"closure retains pending choices and defers the stored result")
	layout_checks()
	await capture("result")
func run() -> void:
	var dimensions := Vector2i(1280,585)
	var args := OS.get_cmdline_user_args()
	if args.size() >= 2: dimensions = Vector2i(int(args[0]),int(args[1]))
	root.size = dimensions
	root.gui_embed_subwindows = true
	game = root.get_node("GameState")
	root.get_node("SaveService").base_dir = "res://.tools/hotfix-click-saves/"+game.make_id("run")
	game.configure_api("","","")
	game.set_people_generation_options(false)
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await settle()
	var metrics := Metrics.measure(main)
	check(metrics.visible_css == Vector2(dimensions) and not metrics.compact,"desktop click fixture uses exact CSS viewport / "+str(dimensions))
	for action: String in ["new_game","read_morning_letters"]:
		check((await main.run_action(action,{"name":"矮视窗点击验收"} if action == "new_game" else {})).get("success",false),action)
	await settle()
	await play()
	await Teardown.release_audio(main)
	main.queue_free()
	await process_frame
	await Teardown.drain(self)
	print("HOTFIX CLICKS %s: %d checks, %d failures"%[dimensions,checks,failures])
	quit(1 if failures else 0)
