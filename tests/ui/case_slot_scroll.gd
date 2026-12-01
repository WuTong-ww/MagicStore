extends "res://tests/ui/short_case_clicks.gd"
## Authored deduction boards with the preceding two slots already answered.
const Deduction = preload("res://scripts/divination/deduction_board.gd")
const Story = preload("res://scripts/story/story_content.gd")
const VIEWPORTS: Array[Vector2i] = [Vector2i(1280,529), Vector2i(1024,528), Vector2i(800,600)]

var state: Dictionary
var visit: Dictionary
var record: Dictionary
var definitions: Dictionary
var action_number := 0

func apply_case(action: String, fields: Dictionary) -> Dictionary:
	action_number += 1
	var request := {"type":action, "action_id":"slot_scroll_%d" % action_number}
	request.merge(fields)
	return Deduction.handle(state, visit, record, request, game._divination.data, definitions)

func projected_view() -> Dictionary:
	return Deduction.public_view(state, visit, record, definitions)

func exercise_case(definition: Dictionary, dimensions: Vector2i, use_drag: bool) -> void:
	var label := "%s / %dx%d" % [definition.id, dimensions.x, dimensions.y]
	root.size = dimensions
	state = game.snapshot()
	visit = game.active_visit().duplicate(true)
	record = state.divination.cases[visit.visit_id]
	visit.visit_id = label
	record.board = Deduction.create(state, visit, definition)
	for round_index: int in range(definition.questions.size()):
		var question: Dictionary = definition.questions[round_index][0]
		var answered := apply_case("case_question", {"question_id":question.id})
		check(answered.get("success",false), label+" / disclose round "+str(round_index))
		if not answered.get("success",false): return
	for index: int in range(3):
		check(apply_case("case_flip_card", {"card_index":index}).get("success",false), label+" / flip "+str(index))
	for index: int in range(2):
		var authored: Dictionary = definition.deduction_slots[index]
		var evidence: Array = projected_view().evidence.filter(func(row: Dictionary) -> bool: return row.id in authored.unlock_evidence)
		if evidence.is_empty():
			check(false, label+" / preceding slot has unlocking evidence")
			return
		check(apply_case("case_attach_evidence", {"slot_id":authored.id, "evidence_id":evidence[0].id}).get("success",false), label+" / fill preceding slot")
		check(apply_case("case_choose_answer", {"slot_id":authored.id, "answer_id":authored.correct_answer}).get("success",false), label+" / answer preceding slot")
	board.refresh()
	await settle()
	var compact := bool(Metrics.measure(main).get("compact",false))
	if dimensions == Vector2i(844,390): check(compact, label+" / compact notebook tabs are active")
	if compact and not await click(board.compact_tabs.get_node("CaseTab_slots")): return
	var row: Dictionary = board.public_view.slots.back()
	var slot: Control = board.slot_nodes[row.id]
	var scroll: ScrollContainer = board.book_slot_scroll
	var bar := scroll.get_v_scroll_bar()
	if compact:
		scroll.scroll_vertical = roundi(bar.max_value-bar.page)
		await settle()
	else:
		scroll.scroll_vertical = 0
		await process_frame
		for step: int in range(32):
			if bar.max_value-bar.page-bar.value < 2.0: break
			pointer(clipped(scroll).get_center(), MOUSE_BUTTON_WHEEL_DOWN)
		await settle()
		check(bar.max_value-bar.page-bar.value < 2.0, label+" / mouse wheel reaches end of page")
	var tail := bar.max_value - (rect(slot).end.y - rect(scroll).position.y + scroll.scroll_vertical)
	check(tail+1.0 >= slot.size.y, label+" / bottom padding %.1f, slot height %.1f" % [tail,slot.size.y])
	# On a view shorter than two slots, the extra trailing space can occupy
	# more than half the scroll window when the bar is at its end.
	if bar.page < slot.size.y*2.0:
		scroll.ensure_control_visible(slot)
		await settle()
	var locked_rect := rect(slot)
	var locked_window := clipped(scroll)
	var locked_fits := locked_rect.size.y <= locked_window.size.y
	check(locked_window.grow(2).encloses(locked_rect) if locked_fits else locked_window.intersects(locked_rect), label+" / last slot exposed before placement, slot=%s clip=%s value=%s/%s" % [
		locked_rect,locked_window,bar.value,bar.max_value])
	var point := rect(slot).position+rect(slot).size*Vector2(0.5,0.15)
	if not await hit(slot, point): return
	var authored: Dictionary = definition.deduction_slots.back()
	var evidence: Array = board.public_view.evidence.filter(func(item: Dictionary) -> bool: return item.id in authored.unlock_evidence)
	check(not evidence.is_empty(), label+" / last slot has unlocking evidence")
	if evidence.is_empty(): return
	var start_scroll := scroll.scroll_vertical
	var placement_scroll := start_scroll
	var scroll_scale := scroll.get_global_transform_with_canvas().get_scale().y
	if use_drag:
		# Place the locked slot near the lower edge so growing answers need to
		# become visible even when the user starts the drag before the end.
		var slack := clipped(scroll).end.y-rect(slot).end.y
		scroll.scroll_vertical -= maxi(0,floori((slack-2.0)/scroll_scale))
		await settle()
		placement_scroll = scroll.scroll_vertical
		point = rect(slot).position+rect(slot).size*Vector2(0.5,0.15)
		await drag_material(material_token(evidence[0].id), point)
	else:
		var earlier_materials: Array = board.public_view.evidence.filter(func(item: Dictionary) -> bool: return row.id not in item.slot_ids and not item.slot_ids.is_empty())
		check(not earlier_materials.is_empty(), label+" / earlier slots have materials")
		if earlier_materials.is_empty(): return
		if compact and not await click(board.compact_tabs.get_node("CaseTab_materials")): return
		if not await click(material_token(earlier_materials[0].id)): return
		if compact:
			check(_scrolled_to_slot(scroll, board.slot_nodes[earlier_materials[0].slot_ids[0]]), label+" / selecting material scrolls to its matching earlier slot")
		else:
			check(scroll.is_visible_in_tree() and scroll.scroll_vertical == start_scroll, label+" / selecting material for an earlier slot preserves the current page (%d -> %d)" % [start_scroll,scroll.scroll_vertical])
		if compact and not await click(board.compact_tabs.get_node("CaseTab_materials")): return
		if not await click(material_token(evidence[0].id)): return
		if compact:
			check(_scrolled_to_slot(scroll,slot), label+" / selecting material scrolls to the matching empty slot")
		else:
			check(scroll.is_visible_in_tree() and scroll.scroll_vertical == start_scroll, label+" / selecting material for the last slot preserves the current page (%d -> %d)" % [start_scroll,scroll.scroll_vertical])
		placement_scroll = scroll.scroll_vertical
		point = rect(slot).position+rect(slot).size*Vector2(0.5,0.15)
		if not await hit(slot, point): return
		pointer(point)
		await settle()
	var attachments: Array = record.board.attachments.get(row.id,[])
	check(attachments.has(evidence[0].id), label+" / material placed by "+("drag" if use_drag else "click"))
	check(board.public_view.slots.back().unlocked, label+" / last slot expands to offer answers")
	if not attachments.has(evidence[0].id): return
	if compact:
		var slots_tab := board.compact_tabs.get_node("CaseTab_slots") as Button
		check(slots_tab.button_pressed and scroll.is_visible_in_tree() and scroll.scroll_vertical == 0, label+" / filling the final slot returns to the first slot")
		return
	var slot_rect := rect(slot)
	var window := clipped(scroll)
	var fits := slot_rect.size.y <= window.size.y
	check(window.grow(2).encloses(slot_rect) if fits else window.intersects(slot_rect), label+" / unlocked last slot remains visible after placement, slot=%s clip=%s" % [slot_rect,window])
	var expected_scroll := float(placement_scroll)
	if fits:
		var moved := (scroll.scroll_vertical-placement_scroll)*scroll_scale
		var previous_top := slot_rect.position.y+moved
		var previous_bottom := slot_rect.end.y+moved
		expected_scroll += (minf(0,previous_top-window.position.y)+maxf(0,previous_bottom-window.end.y))/scroll_scale
	expected_scroll = clampf(expected_scroll,bar.min_value,bar.max_value-bar.page)
	check(absf(scroll.scroll_vertical-expected_scroll) <= 2.0, label+" / placement moves only enough to expose the unlocked slot (%.1f expected, %d actual)" % [expected_scroll,scroll.scroll_vertical])
	var last_answer: Control = slot.find_children("CaseAnswer_*","Button",true,false).back()
	if not fits: await expose(last_answer)
	var answer_point := rect(last_answer).get_center()
	await hit(last_answer, answer_point)

func _scrolled_to_slot(scroll: ScrollContainer, slot: Control) -> bool:
	var bar := scroll.get_v_scroll_bar()
	var target := clampf(board.slot_area.position.y+slot.position.y,bar.min_value,bar.max_value-bar.page)
	return scroll.is_visible_in_tree() and absf(scroll.scroll_vertical-target) <= 1.0

func material_token(evidence_id: String) -> Control:
	for token: Control in board.evidence_box.get_children():
		if token.get("evidence_id") == evidence_id: return token
	return null

func drag_material(source: Control, destination: Vector2) -> void:
	await expose(source)
	var start := clipped(source).get_center()
	if not await hit(source,start): return
	var button := InputEventMouseButton.new()
	button.position = start
	button.global_position = start
	button.button_index = MOUSE_BUTTON_LEFT
	button.pressed = true
	root.push_input(button,true)
	var motion := InputEventMouseMotion.new()
	motion.position = start+Vector2(0,-18)
	motion.global_position = motion.position
	motion.relative = motion.position-start
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(motion,true)
	await process_frame
	var payload: Variant = root.gui_get_drag_data()
	check(payload is Dictionary and payload.get("evidence_id") == source.evidence_id, "real pointer drag starts with the evidence token")
	move(destination)
	button = button.duplicate()
	button.position = destination
	button.global_position = destination
	button.pressed = false
	root.push_input(button,true)
	await settle()

func run() -> void:
	root.gui_embed_subwindows = true
	game = root.get_node("GameState")
	root.get_node("SaveService").base_dir = "res://.tools/case-slot-scroll/"+game.make_id("run")
	game.configure_api("","","")
	game.set_people_generation_options(false)
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	root.min_size = Vector2i.ZERO
	await settle()
	for action: String in ["new_game","read_morning_letters","next_customer"]:
		var fields := {"name":"推理格滚动验收"} if action == "new_game" else {}
		check((await main.run_action(action,fields)).get("success",false),action)
	board = main.screen.case_board
	board.public_view_getter = projected_view
	board.command_submitter = apply_case
	definitions = game._divination.definitions_for(game.snapshot())
	var ids: Array = Story.load_config().rules.case_order
	check(ids.size() == 5,"all five authored stories are exercised")
	for id: String in ids:
		for dimensions: Vector2i in VIEWPORTS:
			await exercise_case(definitions[id], dimensions, dimensions == Vector2i(1024,528))
	await exercise_case(definitions[ids[0]], Vector2i(1280,585), true)
	await exercise_case(definitions[ids[0]], Vector2i(844,390), false)
	await Teardown.release_audio(main)
	main.queue_free()
	await process_frame
	await Teardown.drain(self)
	print("CASE SLOT SCROLL: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
