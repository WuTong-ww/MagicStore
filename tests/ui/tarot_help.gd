extends SceneTree
## Drives the production case controls and study modal through a real save.
const Modal = preload("res://scripts/ui/modal_panel.gd")
const Decks = preload("res://scripts/divination/oracle_cards.gd")
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const INTRO := "不懂塔罗也没关系：每张牌会给出一句牌示，它会成为你的线索。"
const SIZES: Array[Vector2i] = [Vector2i(1280,529),Vector2i(1276,441),Vector2i(844,390)]
const CAPTURES := "res://.tools/c-ui-captures/r4-tarot-help"
var checks := 0
var failures := 0
var main: Control
var game: Node
var saves: Node

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, detail: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("TAROT HELP FAIL: " + detail)

func settle() -> void:
	for frame: int in range(14): await process_frame
	while main.busy or (is_instance_valid(main.screen) and main.screen.get("case_board") != null and main.screen.case_board._pending):
		await process_frame

func act(kind: String, values: Dictionary = {}) -> bool:
	var result: Dictionary = await main.run_action(kind,values)
	check(result.get("success",false), kind + " succeeds")
	await settle()
	return result.get("success",false)

func resize(dimensions: Vector2i) -> void:
	root.min_size = Vector2i.ZERO
	for attempt: int in range(3):
		root.size = dimensions
		await settle()
		if root.size == dimensions: break

func capture(label: String, dimensions: Vector2i) -> void:
	if DisplayServer.get_name() == "headless" or not "--tarot-captures" in OS.get_cmdline_user_args(): return
	await RenderingServer.frame_post_draw
	var shot := root.get_texture().get_image()
	check(shot.get_size() == dimensions,label + " has the requested viewport dimensions")
	DirAccess.make_dir_recursive_absolute(CAPTURES)
	check(shot.save_png("%s/%s-%dx%d.png" % [CAPTURES,label,dimensions.x,dimensions.y]) == OK,label + " is saved")

func click(point: Vector2) -> void:
	for down: bool in [true,false]:
		var event := InputEventMouseButton.new()
		event.position = point
		event.global_position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		root.push_input(event,true)

func escape() -> void:
	var event := InputEventKey.new()
	event.keycode = KEY_ESCAPE
	event.pressed = true
	root.push_input(event,true)

func visible_tarot_intro(board: Control) -> bool:
	return board.flow.guide.is_visible_in_tree() and board.flow.guide_text.text == INTRO

func audit_guide(board: Control, dimensions: Vector2i, label: String) -> void:
	var guide: PanelContainer = board.flow.guide
	var text: Label = board.flow.guide_text
	var dismiss := guide.find_child("DismissCaseGuide",true,false) as Button
	var metrics := Metrics.measure(board)
	var paper := Metrics.css_rect(guide,metrics)
	var caption := Metrics.css_rect(text,metrics)
	var close := Metrics.css_rect(dismiss,metrics)
	var available := Rect2(Vector2.ZERO,metrics.visible_css)
	var ancestor := guide.get_parent()
	while ancestor is Control:
		if ancestor.clip_contents: available = available.intersection(Metrics.css_rect(ancestor,metrics))
		ancestor = ancestor.get_parent()
	var context := label+" at "+str(dimensions)
	check(metrics.visible_css == Vector2(dimensions) and guide.is_visible_in_tree() and available.grow(1).encloses(paper),"whole guide is visible / "+context)
	check(caption.position.x-paper.position.x >= float(board.config.flow.gap)-1.0,"guide text has a left inset / "+context)
	check(paper.grow(1).encloses(caption) and paper.grow(1).encloses(close) and not caption.intersects(close),"guide text and fold button share the paper without overlapping / "+context)
	check(text.get_visible_line_count() == text.get_line_count() and text.get_line_count() <= 2,"all guide text fits in at most two lines / "+context)

func run() -> void:
	game = root.get_node("GameState")
	saves = root.get_node("SaveService")
	saves.base_dir = "res://.tools/r4-tarot-help/test-saves/" + game.make_id("run")
	game.configure_api("","","")
	game.set_people_generation_options(false)
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	if DisplayServer.get_name() != "headless":
		root.mode = Window.MODE_WINDOWED
		root.borderless = true
		root.position = Vector2i.ZERO
		DisplayServer.window_set_min_size(Vector2i.ONE)
	await resize(SIZES[0])

	var meanings_path := "res://data/tarot/meanings.json"
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(meanings_path)) if FileAccess.file_exists(meanings_path) else {}
	var meanings: Dictionary = parsed.get("meanings",{}) if parsed is Dictionary else {}
	var deck: Array = Decks.load_decks().tarot
	check(meanings.size() == 78 and deck.all(func(row: Dictionary) -> bool: return meanings.has(row.id)),
		"the meaning data covers precisely the complete playable tarot deck")
	check(meanings.values().all(func(value: Variant) -> bool:
		return value is String and value.length() >= 6 and value.length() <= 12 and not value.contains("\n")),
		"each general meaning is a single short line")

	if not await act("new_game",{"name":"塔罗说明验收"}) or not await act("read_morning_letters") or not await act("next_customer"):
		await finish()
		return
	var board: Control = main.screen.get("case_board")
	check(is_instance_valid(board), "open the production case board")
	if not is_instance_valid(board):
		await finish()
		return
	check(not visible_tarot_intro(board),"no tarot introduction before the card step")
	board.flow.primary.pressed.emit()
	await settle()
	for round_index: int in range(3):
		var choices: Array = game.case_board_view().questions.filter(func(row: Dictionary) -> bool: return row.enabled)
		check(not choices.is_empty(),"a public question is available")
		if choices.is_empty() or not await act("case_question",{"question_id":choices[0].id}):
			await finish()
			return
	check(not visible_tarot_intro(board),"the last question alone does not enter the card step")
	var before_guide: Dictionary = game.snapshot()
	board.flow.primary.pressed.emit()
	await settle()
	check(visible_tarot_intro(board),"the first visit to step three displays the exact one-time paper guide")
	check(game.snapshot().processed_actions.size() == before_guide.processed_actions.size() + 1 and
		game.snapshot().player == before_guide.player and game.snapshot().clock_minutes == before_guide.clock_minutes,
		"displaying the guide is saved without consuming energy, time or coins")
	for dimensions: Vector2i in SIZES:
		await resize(dimensions)
		audit_guide(board,dimensions,"first tarot guide")
		await capture("first-guide",dimensions)
		for index: int in range(board.config.flow.guides.size()):
			board.flow.guide_text.text = str(board.config.flow.guides[index])
			await settle()
			audit_guide(board,dimensions,"guide "+str(index+1))
		board.flow.guide_text.text = INTRO
		await settle()
	await resize(SIZES[0])
	if visible_tarot_intro(board):
		var dismiss: Array[Node] = board.flow.guide.find_children("*","Button",true,false)
		check(not dismiss.is_empty() and dismiss[0].text == "收起引导","the paper has the existing fold control")
		if not dismiss.is_empty(): dismiss[0].pressed.emit()
		await settle()
		check(not visible_tarot_intro(board),"fold closes the tarot paper")

	var card: Button = board.card_nodes[0]
	card.pressed.emit()
	await settle()
	var row: Dictionary = game.case_board_view().cards[0]
	check(row.revealed,"a normal card click still commits the reveal")

	for index: int in range(SIZES.size()):
		var dimensions := SIZES[index]
		await resize(dimensions)
		card = board.card_nodes[0]
		var before: Dictionary = game.snapshot()
		card.pressed.emit()
		await settle()
		var detail: Modal = main._top_modal()
		check(is_instance_valid(detail) and detail.name == "TarotCardDetail","a revealed card opens the same canvas detail at " + str(dimensions))
		if not is_instance_valid(detail) or detail.name != "TarotCardDetail":
			if is_instance_valid(board.card_zoom): board.card_zoom.queue_free()
			continue
		var meaning := detail.find_child("TarotGeneralMeaning",true,false) as Label
		var clue := detail.find_child("TarotStoryClue",true,false) as Label
		var caption := detail.find_child("TarotStoryHeading",true,false) as Label
		check(row.name in detail.title and ("逆位" if row.face == "reversed" else "正位") in detail.title,"detail opens with the committed name and orientation")
		check(is_instance_valid(meaning) and meaning.text == meanings.get(row.deck_id),"detail displays the card's general meaning")
		check(is_instance_valid(clue) and clue.text == row.text and is_instance_valid(caption) and caption.text == "在这个故事里",
			"the authored clue appears verbatim under its story heading")
		var metrics := Metrics.measure(detail)
		var screen := Rect2(Vector2.ZERO,metrics.visible_css)
		var paper := Metrics.css_rect(detail,metrics)
		check(screen.grow(1).encloses(paper),"the entire modal lies within the viewport")
		for label: Label in [meaning,caption,clue]:
			if not is_instance_valid(label): continue
			check(paper.grow(1).encloses(Metrics.css_rect(label,metrics)) and label.size.y + 1 >= label.get_minimum_size().y,
				"detail text fits the paper without clipping / " + str(dimensions) + " / " + str(label.name))
		await capture("card-detail",dimensions)
		match index:
			0: click(Vector2(2,2))
			1: detail.paper_close.pressed.emit()
			2: escape()
		await settle()
		check(not is_instance_valid(detail) or not detail.visible,"the requested dismissal closes the top modal / " + str(index))
		check(game.snapshot() == before,"looking at a revealed card changes no save state")

	var saved: Dictionary = saves.read_save(game.snapshot().save_id)
	check(saved.get("success",false),"the revealed card and guide receipt are save-compatible")
	if saved.get("success",false):
		await act("load_game",{"save_id":saved.state.save_id})
		board = main.screen.get("case_board")
		if is_instance_valid(board) and board.flow.current != 2 and board.flow.reached >= 2:
			board.flow.steps.get_child(2).pressed.emit()
			await settle()
		check(is_instance_valid(board) and not visible_tarot_intro(board),"reloading the same save does not repeat the first paper")

	await resize(SIZES[0])
	check(main.open_learning(),"open the normal study window")
	await settle()
	var tab: Button = main.learning_window.find_child("TarotCollectionTab",true,false)
	check(is_instance_valid(tab),"study has a card collection page")
	if is_instance_valid(tab):
		var before: Dictionary = game.snapshot()
		tab.pressed.emit()
		await settle()
		var collection: Modal = main._top_modal()
		check(is_instance_valid(collection) and collection.title == "牌的图鉴","the study entry opens the collection")
		if is_instance_valid(collection):
			var faces := collection.find_children("TarotCollectionFace_*","Button",true,false)
			var backs := collection.find_children("TarotCollectionBack_*","Button",true,false)
			check(faces.size() == 1 and backs.size() == 77,"only the one saved reveal has a face, with all other entries as anonymous backs")
			check(backs.all(func(back: Button) -> bool: return back.disabled and back.text.is_empty()),"unrevealed cards disclose no name and cannot be opened")
			if not backs.is_empty():
				var back: Button = backs[0]
				var point := back.get_global_transform_with_canvas()*(back.size*0.5)
				var motion := InputEventMouseMotion.new()
				motion.position = point
				root.push_input(motion,true)
				click(point)
				await settle()
				var unavailable := collection.find_child("TarotCollectionAvailability",true,false) as Label
				check(is_instance_valid(unavailable) and unavailable.is_visible_in_tree() and unavailable.text.contains("翻"),"tapping an anonymous card explains how to collect it")
				check(main._top_modal() == collection,"the unavailable card leaves the collection open")
			await capture("collection",SIZES[0])
			if faces.size() == 1:
				faces[0].pressed.emit()
				await settle()
				var detail: Modal = main._top_modal()
				check(is_instance_valid(detail) and detail.name == "TarotCardDetail","the collection reuses the case detail card")
				if is_instance_valid(detail):
					var clue: Label = detail.find_child("TarotStoryClue",true,false)
					check(is_instance_valid(clue) and clue.text == row.text,"the collection keeps the already revealed original clue")
			check(game.snapshot() == before,"collection navigation is read-only")
	await exercise_legacy_save()
	if await act("new_game",{"name":"图鉴隔离存档"}):
		var fresh: Array = game.tarot_collection_view()
		check(fresh.size() == 78 and fresh.all(func(entry: Dictionary) -> bool: return entry.is_empty()),
			"a different save starts with 78 anonymous backs")
		var top: Modal = main._top_modal()
		check(not is_instance_valid(top) or not top.has_meta("tarot_reference_modal"),"save switching closes any open tarot paper")
	await finish()

func exercise_legacy_save() -> void:
	var fixture := "res://tests/fixtures/schema12_pre_names.json"
	var id := "save_fb0308fddcb024c1caf597d4e30af755"
	var path: String = saves._path(id)
	var copied := DirAccess.copy_absolute(ProjectSettings.globalize_path(fixture),path) == OK
	var source: Dictionary = saves.read_save(id) if copied else {}
	check(source.get("success",false),"the genuine schema 12 save envelope is readable")
	if not source.get("success",false): return
	var legacy: Dictionary = source.state
	var expected: Array[String] = []
	for visit_case: Dictionary in legacy.divination.cases.values():
		for clue: Dictionary in visit_case.get("board",{}).get("tool_clues",[]):
			expected.append(clue.text)
	expected.sort()
	if not await act("load_game",{"save_id":id}): return
	var known: Array = game.tarot_collection_view().filter(func(entry: Dictionary) -> bool: return not entry.is_empty())
	var actual: Array = known.map(func(entry: Dictionary) -> String: return entry.text)
	actual.sort()
	check(known.size() == 3 and actual == expected,"the old board exposes its three exact historical clues")
	check(game.pending_tarot_intro_receipt().is_empty(),"an experienced old save has no pending first-flip guide")
	check(FileAccess.get_sha256(path) == FileAccess.get_sha256(fixture),"opening the old save preserves its exact disk bytes")

func finish() -> void:
	print("TAROT HELP: %d checks, %d failures" % [checks,failures])
	main.queue_free()
	await process_frame
	quit(1 if failures else 0)
