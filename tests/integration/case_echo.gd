extends SceneTree
## Deferred disclosure uses real closure/read receipts. Boundary fixtures only
## exercise pure projections; they are never accepted as saves or settlements.
const Echo = preload("res://scripts/divination/case_echo.gd")
const Board = preload("res://scripts/divination/deduction_board.gd")
const Daily = preload("res://scripts/core/daily_loop.gd")
const Story = preload("res://scripts/story/story_progress.gd")
const StoryContent = preload("res://scripts/story/story_content.gd")
const Schema = preload("res://scripts/divination/case_schema.gd")
const EchoPage = preload("res://scripts/ui/case_echo_page.gd")
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Teardown = preload("res://tests/ui_teardown.gd")
const CAPTURE_DIR := "res://.tools/r4-paper-layout"
var checks := 0
var failures := 0
var sequence := 0
var game: Node
var saves: Node
var definitions: Dictionary

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("CASE ECHO FAIL: "+label)

func act(kind: String, values: Dictionary = {}) -> Dictionary:
	sequence += 1
	var command := {"type":kind,"action_id":"echo_test_"+str(sequence)}
	command.merge(values,true)
	var result: Dictionary = await game.execute_action_async(command)
	check(result.get("success",false),kind+" / "+str(result.get("message","")))
	return result

func run() -> void:
	game = root.get_node("GameState")
	saves = root.get_node("SaveService")
	saves.base_dir = "res://.tools/case-echo-tests/"+game.make_id("run")
	game.configure_api("","","")
	game.set_people_generation_options(false)
	var config := Echo.load_config()
	check(not config.is_empty() and Echo.config_valid(config),"production echo UI JSON validates")
	for key: String in ["copy","layout","colors","pronouns"]:
		var invalid: Dictionary = config.duplicate(true)
		invalid[key] = {}
		check(not Echo.config_valid(invalid),"incomplete echo "+key+" rejects")
	var mistyped: Dictionary = config.duplicate(true)
	mistyped.layout.row_seconds = "0.6"
	check(not Echo.config_valid(mistyped),"animation configuration rejects numeric strings")
	if not (await act("new_game",{"name":"来信手记事务"})).success:
		finish()
		return
	await act("read_morning_letters")
	await act("next_customer")
	definitions = game._divination.definitions_for(game.snapshot())
	if not await solve_first():
		finish()
		return
	var visit_id := str(game.state.active_visit_id)
	var closed: Dictionary = game.snapshot()
	check(closed.schema_version==18 and Echo.is_deferred(closed,visit_id),"new closure opts into deferred disclosure in its existing receipt")
	var pending := Echo.public_view(closed,visit_id,definitions)
	check(pending.enabled and pending.pending and pending.rows.size()==3 and not pending.has("lamps") and not pending.has("stars"),"closure page keeps three chosen judgments and no rating")
	check(pending.rows.all(func(row: Dictionary) -> bool: return row.has("selected_text") and not row.has("correct") and not row.has("answer")),"closure rows cannot export correctness or the answer key")
	var public_board: Dictionary = game.case_board_view()
	check(not public_board.has("stars") and public_board.get("review",[]).is_empty(),"all active board projections withhold saved result")
	check(not game.divination_view().get("board",{}).has("stars"),"nested history board also withholds saved rating")
	var early: Dictionary = await game.execute_action_async({"type":"set_free_question","action_id":Echo.receipt_id(closed,visit_id),"enabled":game.free_question_enabled(),"review_visit_id":visit_id})
	check(not early.success and game.snapshot()==closed,"a reveal receipt cannot be forged before the matching letter")
	boundary_projections(closed,visit_id)
	if not (await act("end_visit")).success:
		finish()
		return
	var day: Dictionary = game.daily_loop_view()
	for remaining: int in range(int(day.total)-int(day.completed)):
		if not (await act("next_customer")).success or not (await act("end_visit")).success:
			finish()
			return
	if not (await act("close_shop")).success:
		finish()
		return
	check(not Echo.review_available(game.snapshot(),visit_id),"the night ledger still waits for the next morning")
	if not (await act("next_day")).success:
		finish()
		return
	var delivered: Dictionary = game.snapshot()
	var morning: Dictionary = game.daily_loop_view()
	check(morning.phase=="morning" and morning.day==2,"normal day one close opens the second morning")
	var report: Dictionary = delivered.divination.cases[visit_id].event.feedback.report
	var letters: Array = morning.letters.filter(func(row: Dictionary) -> bool: return row.get("visit_id")==visit_id)
	check(not report.is_empty() and letters.size()==1 and letters[0].text==report.text,"the unopened day two inbox already contains Lin's saved report")
	check(Echo.review_available(delivered,visit_id) and not Echo.is_revealed(delivered,visit_id),"the matching morning letter allows the player to reveal the original result")
	check(morning.today.pending_letters==0,"the delivered report is no longer counted as pending")
	if report.is_empty():
		var event: Dictionary = delivered.divination.cases[visit_id].event
		printerr("Lin report timing: current=%s due=%s feedback=%s available=%s" % [delivered.clock_minutes,event.due_at,event.feedback.mode,event.feedback.available_at])
		finish()
		return
	var command := {"type":"set_free_question","action_id":Echo.receipt_id(delivered,visit_id),"enabled":game.free_question_enabled(),"review_visit_id":visit_id}
	var file_hash := FileAccess.get_sha256(saves._path(delivered.save_id))
	saves.fail_next_write = true
	var failed: Dictionary = await game.execute_action_async(command)
	check(not failed.success and game.snapshot()==delivered and FileAccess.get_sha256(saves._path(delivered.save_id))==file_hash,"failed reveal save leaves letters, result visibility, memory and bytes unchanged")
	var result: Dictionary = await game.execute_action_async(command)
	check(result.success and Echo.is_revealed(game.snapshot(),visit_id),"successful no-op preference action persists the reveal receipt")
	check(game.daily_loop_view().phase=="morning","the player can reveal the result before opening for customers")
	var revealed := Echo.public_view(game.snapshot(),visit_id,definitions)
	check(revealed.revealed and revealed.lamps==closed.divination.cases[visit_id].stars and revealed.rows.size()==3,"revealed lamps match the original saved stars")
	var definition: Dictionary = Schema.definition_for_board(closed.divination.cases[visit_id].board,definitions)
	for index: int in range(definition.deduction_slots.size()):
		var slot: Dictionary = definition.deduction_slots[index]
		var right: Array = slot.answers.filter(func(row: Dictionary) -> bool: return row.id==slot.correct_answer)
		check(revealed.rows[index].correct==(closed.divination.cases[visit_id].board.answers[slot.id]==slot.correct_answer) and revealed.rows[index].answer==right[0].text,"review reuses the exact pinned answer text and judgment / "+slot.id)
	var committed: Dictionary = game.snapshot()
	var replay: Dictionary = await game.execute_action_async(command)
	check(replay.success and replay.get("replayed",false) and game.snapshot()==committed,"repeat review cannot settle income, reputation or actions again")
	await act("read_morning_letters")
	check(game.snapshot().divination.cases[visit_id].event.feedback.report==report,"acknowledging morning mail keeps the delivered report and timestamp")
	var memories: Array = game.snapshot().people.profiles.npc_lin.memories.filter(func(row: Dictionary) -> bool: return row.get("source_id")==report.feedback_id)
	check(memories.size()==1,"opening for customers never duplicates the morning feedback memory")
	await act("load_game",{"save_id":committed.save_id})
	check(Echo.is_revealed(game.snapshot(),visit_id) and Echo.public_view(game.snapshot(),visit_id,definitions).rows==revealed.rows,"reload preserves reveal state and the exact notebook result")
	var archived: Dictionary = committed.duplicate(true)
	archived.daily_loop.letters = []
	check(Daily.public_view(archived,game.daily_loop_config).letters.any(func(row: Dictionary) -> bool: return row.get("visit_id")==visit_id),"retained report keeps an earlier letter available after its morning")
	var page := EchoPage.new()
	root.add_child(page)
	page.setup(null,pending)
	check(page.get_meta("echo_pending",false) and page.find_children("CaseEchoCorrection_*","Label",true,false).all(func(label: Node) -> bool: return not label.visible and label.text.is_empty()),"pending control renders no correction text")
	page.refresh(revealed,false)
	check(page.get_meta("echo_revealed",false) and page.find_child("CaseEchoLamps",true,false)!=null,"revisit renders dynamic lamps without replay")
	for index: int in range(revealed.rows.size()):
		var stamp := page.find_child("CaseEchoStamp_"+str(index),true,false) as Label
		check(stamp!=null and stamp.visible==revealed.rows[index].correct,"only a correct judgment receives the red correct stamp / "+str(index))
	page.queue_free()
	await check_review_and_saves(visit_id)
	finish()

func check_review_and_saves(visit_id: String) -> void:
	root.gui_embed_subwindows = true
	if DisplayServer.get_name() != "headless":
		root.borderless = true
		root.unresizable = true
		root.unfocusable = true
		root.mouse_passthrough = true
		root.position = Vector2i.ZERO
	var main: Control = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await settle_layout()
	DisplayServer.window_set_min_size(Vector2i.ONE)
	var snapshot: Dictionary = game.snapshot()
	var path: String = saves._path(snapshot.save_id)
	var hash := FileAccess.get_sha256(path)
	var modified := int(FileAccess.get_modified_time(path))
	var local := Time.get_datetime_dict_from_unix_time(modified+int(Time.get_time_zone_from_system().bias)*60)
	var summary := "第 2 天 · 口碑 %d · 存于 %02d:%02d" % [int(snapshot.shop.reputation),int(local.hour),int(local.minute)]
	for dimensions: Vector2i in [Vector2i(1280,529),Vector2i(844,390)]:
		for attempt: int in range(3):
			root.size = dimensions
			await settle_layout()
			if root.size == dimensions: break
		var metrics := Metrics.measure(main)
		check(metrics.visible_css == Vector2(dimensions),"requested reveal and save viewport / "+str(dimensions))
		check(await main.open_case_echo(visit_id),"open the committed review inside the game")
		await settle_layout()
		var sheet := main.echo_window.get_node("PaperWindowBackground") as Control
		var heading := main.echo_window.find_child("ModalTitle",true,false) as Label
		var paper := Metrics.css_rect(sheet,metrics)
		var title := Metrics.css_rect(heading,metrics)
		var font_css: float = float(heading.get_theme_font_size("font_size"))*Metrics.measure(heading).css_per_local_unit.y
		check(title.position.x-paper.position.x >= font_css-1.0 and paper.end.x-title.end.x >= font_css-1.0,"review has title-sized paper insets")
		var viewport := Rect2(Vector2.ZERO,metrics.visible_css)
		check(viewport.grow(-12.0).encloses(paper),"review stays inside the screen with the backdrop visible around it")
		var dimmer := main.find_child("PanelMaterialBackdrop",true,false) as ColorRect
		check(dimmer.is_visible_in_tree() and dimmer.color.a >= 0.35 and dimmer.color.a < 1.0 and Metrics.css_rect(dimmer,metrics).encloses(viewport),"a dark translucent overlay covers the scene behind the reveal")
		var close := main.echo_page.find_child("CloseCaseEcho",true,false) as Button
		check(paper.encloses(Metrics.css_rect(close,metrics)),"review close button stays on paper even with scrolling content")
		await capture_paper("reveal",dimensions)
		close.pressed.emit()
		await settle_layout()
		check(not dimmer.is_visible_in_tree(),"closing review removes the dimmer")
		main.open_saves()
		await settle_layout()
		var item: String = main.save_list.get_item_text(0)
		check(item.contains(snapshot.name) and item.contains(summary) and not item.contains("版本"),"save list describes the saved name, day, reputation and local modification time")
		var save_sheet := main.save_window.get_node("PaperWindowBackground") as Control
		var progress := Metrics.css_rect(main.save_progress,metrics)
		check(main.save_progress.text == summary and Metrics.css_rect(save_sheet,metrics).encloses(progress),"selected save summary fits on the right page")
		await capture_paper("save-book",dimensions)
		main.save_window.hide()
		await settle_layout()
	check(FileAccess.get_sha256(path) == hash and FileAccess.get_modified_time(path) == modified,"opening the reveal and save book preserves the original save bytes and modification time")
	await Teardown.release_audio(main)
	main.queue_free()
	await Teardown.drain(self)

func settle_layout() -> void:
	for frame: int in range(12): await process_frame

func capture_paper(label: String, dimensions: Vector2i) -> void:
	if DisplayServer.get_name() == "headless": return
	await RenderingServer.frame_post_draw
	var picture := root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(CAPTURE_DIR)
	var path := "%s/%s-%dx%d.png" % [CAPTURE_DIR,label,dimensions.x,dimensions.y]
	check(picture.get_size() == dimensions and picture.save_png(path) == OK,"rendered screenshot / "+path)

func solve_first() -> bool:
	var definition: Dictionary = definitions.fixed_invitation
	for round_index: int in range(3):
		var questions: Array = game.case_board_view().questions.filter(func(row: Dictionary) -> bool: return row.enabled)
		if questions.is_empty() or not (await act("case_question",{"question_id":questions[0].id})).success: return false
	for index: int in range(3):
		if not (await act("case_flip_card",{"card_index":index})).success: return false
	for slot: Dictionary in definition.deduction_slots:
		var materials: Array = game.case_board_view().evidence.filter(func(row: Dictionary) -> bool: return slot.id in row.slot_ids)
		if materials.is_empty() or not (await act("case_attach_evidence",{"slot_id":slot.id,"evidence_id":materials[0].id})).success: return false
		var chosen := str(slot.correct_answer)
		if slot==definition.deduction_slots.back():
			chosen = str(slot.answers.filter(func(row: Dictionary) -> bool: return row.id!=slot.correct_answer)[0].id)
		if not (await act("case_choose_answer",{"slot_id":slot.id,"answer_id":chosen})).success: return false
	return (await act("case_close",{"advice_id":"message"})).success

func boundary_projections(source: Dictionary, visit_id: String) -> void:
	var queued: Dictionary = source.duplicate(true)
	for arrival_id: String in queued.daily_loop.arrival_ids:
		var arrival: Dictionary = queued.people.arrivals[arrival_id]
		arrival.daily_opening = "PRIVATE_FUTURE_STORY_SENTINEL"
		queued.people.profiles[arrival.npc_id].background = "PRIVATE_BACKGROUND_SENTINEL"
	var queue: Array = Daily.public_view(queued,game.daily_loop_config).queue
	check(not JSON.stringify(queue).contains("PRIVATE_"),"planned guests cannot expose private biographies or future story openings")
	var waiting: Array = queued.daily_loop.arrival_ids.filter(func(id: String) -> bool: return str(queued.people.arrivals[id].get("visit_id","")).is_empty())
	check(not waiting.is_empty(),"the real first-day plan retains an unserved commission for queue privacy checks")
	if not waiting.is_empty():
		var arrival: Dictionary = queued.people.arrivals[waiting[0]]
		var public_waiting: Array = queue.filter(func(row: Dictionary) -> bool: return row.npc_id==arrival.npc_id)
		check(public_waiting.size()==1 and public_waiting[0].opening==game.daily_loop_config.shopping_opening,"an unserved shopping guest exposes only the configured public intention")
		arrival.daily_kind = "epilogue"
		var epilogue_queue: Array = Daily.public_view(queued,game.daily_loop_config).queue.filter(func(row: Dictionary) -> bool: return row.npc_id==arrival.npc_id)
		check(epilogue_queue.size()==1 and epilogue_queue[0].opening==game.daily_loop_config.ordinary_case_opening,"an unserved epilogue keeps its future speech private behind the generic public intention")
	var disclosed: Array = queue.filter(func(row: Dictionary) -> bool: return row.npc_id==source.divination.cases[visit_id].npc_id)
	var original_visit: Dictionary = source.visits.filter(func(row: Dictionary) -> bool: return row.visit_id==visit_id)[0]
	check(disclosed.size()==1 and disclosed[0].opening==original_visit.dialogue[0].text,"a real saved visit retains exactly its already disclosed opening")
	var legacy: Dictionary = source.duplicate(true)
	for receipt: Dictionary in legacy.processed_actions.values():
		if receipt.get("action_type")=="case_close": receipt.result.erase("echo_deferred")
	check(Echo.is_revealed(legacy,visit_id) and Echo.public_view(legacy,visit_id,definitions).revealed,"previously shown legacy closures remain revealed without new receipts")
	var fiction: Dictionary = source.duplicate(true)
	fiction.save_id = "fiction_echo_isolation"
	fiction.divination.cases = {}
	var fictional_visit: Dictionary = source.visits.filter(func(row: Dictionary) -> bool: return row.visit_id==visit_id)[0]
	var practice_view := Board.public_view(fiction,fictional_visit,source.divination.cases[visit_id],definitions)
	check(practice_view.has("stars") and practice_view.review.size()==3 and not practice_view.get("echo",{}).get("enabled",false),"isolated learning boards keep their existing immediate feedback and never require a real letter")
	var no_text: Dictionary = legacy.duplicate(true)
	var no_text_definitions: Dictionary = definitions.duplicate(true)
	no_text.divination.cases[visit_id].board.hash = "projection_without_archived_text"
	var first_slot: Dictionary = no_text_definitions.fixed_invitation.deduction_slots[0]
	for answer: Dictionary in first_slot.answers:
		if answer.id==first_slot.correct_answer: answer.text = ""
	check(Echo.public_view(no_text,visit_id,no_text_definitions).rows[0].answer==Echo.load_config().copy.fallback_answer,"missing answer wording uses the configured fallback without inventing story")
	var two: Dictionary = source.duplicate(true)
	var first_case: Dictionary = two.divination.cases[visit_id]
	first_case.event.feedback.report = {"event_id":first_case.event.event_id,"feedback_id":"feedback_echo_a","text":"第一封已保存来信","at":int(two.clock_minutes)}
	var second: Dictionary = first_case.duplicate(true)
	second.visit_id = "visit_echo_second"
	second.event.event_id = "event_echo_second"
	second.event.feedback.report = {"event_id":second.event.event_id,"feedback_id":"feedback_echo_b","text":"第二封已保存来信","at":int(two.clock_minutes)}
	two.divination.cases[second.visit_id] = second
	two.processed_actions.echo_second = {"success":true,"action_type":"case_close","result":{"visit_id":second.visit_id,"echo_deferred":true}}
	var letters: Array = Echo.letters_view(two)
	check(letters.size()==2 and letters[0].visit_id!=letters[1].visit_id and letters.all(func(row: Dictionary) -> bool: return row.review_available),"two same-day outcomes keep separate ordered letters and review identities")
	var final: Dictionary = source.duplicate(true)
	var final_case: Dictionary = final.divination.cases[visit_id]
	final_case.board.definition_id = "fixed_last_pages"
	final_case.board.closure.advice_id = "letter"
	final.story.ending = {"route_id":"letter","status":"waiting","source_visit_id":visit_id,"source_event_id":final_case.event.event_id,"milestone_id":"echo_reunion"}
	final.story.milestones.echo_reunion = {"due_at":int(final.clock_minutes)+4320,"status":"waiting"}
	final_case.event.feedback.report = first_case.event.feedback.report.duplicate(true)
	check(not Echo.review_available(final,visit_id) and not Echo.letter_ready(final,visit_id) and Echo.letters_view(final).is_empty(),"three-day letter route cannot reveal from the ordinary next-day feedback delay")
	final.clock_minutes += 4320
	final.story.ending.status = "complete"
	final.story.milestones.echo_reunion.status = "complete"
	check(Echo.review_available(final,visit_id) and Echo.letter_ready(final,visit_id),"three-day review opens with the existing completed reunion milestone")
	final.story.ending.route_id = "phone"
	final_case.board.closure.advice_id = "phone"
	final_case.event.feedback.report = {}
	check(Echo.review_available(final,visit_id) and Echo.ending_review_pending(final)==visit_id,"direct ending inserts review even without a morning report")
	var story_config := StoryContent.load_config()
	var reunion_text := str(story_config.rules.ending.routes.phone.text)
	final.story.disclosures.echo_reunion = {"id":"echo_reunion","kind":"reunion","source_visit_id":visit_id,"source_event_id":final_case.event.event_id,"choice_id":"phone","at":int(final.clock_minutes)}
	var story_view := Story.public_view(final,StoryContent.load_config())
	check(story_view.ending.get("review_pending",false) and story_view.ending.get("text","").is_empty() and not story_view.disclosures.any(func(row: Dictionary) -> bool: return row.text==reunion_text),"public ending and reunion disclosure are gated behind the direct review")
	var dialogue := [{"speaker":"npc","text":"原先已经说过的话"},{"speaker":"npc","text":reunion_text}]
	check(Echo.filter_dialogue(final,visit_id,dialogue).size()==1 and dialogue.size()==2,"public history filters unrevealed reunion dialogue without changing its private source")
	consumer_privacy_projections(source,visit_id,reunion_text)
	var private_event := {"status":"reported","evaluation":"aligned","report":{"evaluation":"aligned","outcome":"met","actual_action":"未揭晓行动","text":"已收到的来信"}}
	var filtered := Echo.filter_event(source,visit_id,private_event)
	check(filtered.evaluation=="pending" and not filtered.report.has("evaluation") and not filtered.report.has("outcome") and private_event.report.has("outcome"),"event projection withholds verdict metadata and preserves private reports")
	var history_reader: Script = load("res://scripts/divination/workbench.gd")
	check(history_reader.event_status(filtered).contains(str(private_event.report.text)),"the history reader retains the full readable letter while its evaluation stays undisclosed")
	var before: Dictionary = source.duplicate(true)
	var summary: Dictionary = source.duplicate(true)
	summary.daily_loop.summary = {"stars":2,"coins":0,"reputation":0,"notes":[],"monologue":"已保存小记"}
	check(not Daily.public_view(summary,game.daily_loop_config).summary.has("stars") and source==before,"closing summary cannot leak a hidden rating or mutate the private save")

func consumer_privacy_projections(source: Dictionary, visit_id: String, reunion_text: String) -> void:
	# Projection-only fixture: retain the real current visit and board, add a
	# historical transcript to exercise that independent model-input consumer.
	# No action, provider request, save validation or file write accepts this data.
	var actual_state: Dictionary = game.state
	var original: Dictionary = game.snapshot()
	var original_text := JSON.stringify(original)
	var save_path := str(saves._path(original.save_id))
	var original_bytes := FileAccess.get_file_as_bytes(save_path)
	var projection: Dictionary = source.duplicate(true)
	projection.active_visit_id = visit_id
	projection.divination.settings.free_question = true
	var current: Dictionary = projection.visits.filter(func(row: Dictionary) -> bool: return row.visit_id==visit_id)[0]
	var history: Dictionary = current.duplicate(true)
	var history_id := "visit_echo_private_history"
	history.visit_id = history_id
	history.phase = "ended"
	history.ended_at = int(projection.clock_minutes)
	history.dialogue.append({"speaker":"npc","text":reunion_text,"mood":"surprised"})
	projection.visits.push_front(history)
	var historical_case: Dictionary = projection.divination.cases[visit_id].duplicate(true)
	historical_case.visit_id = history_id
	projection.divination.cases[history_id] = historical_case
	projection.processed_actions.echo_private_history = {"success":true,"error_code":"","message":"","state_version":int(projection.state_version),"action_type":"case_close","result":{"visit_id":history_id,"echo_deferred":true}}
	current.dialogue.append({"speaker":"npc","text":reunion_text,"mood":"surprised"})
	for id: String in [visit_id,history_id]:
		projection.story.disclosures["echo_private_"+id] = {"id":"echo_private_"+id,"kind":"reunion","source_visit_id":id,"source_event_id":"","choice_id":"phone","at":int(projection.clock_minutes)}
	game.state = projection
	for revealed: bool in [false,true]:
		if revealed:
			for id: String in [visit_id,history_id]:
				projection.processed_actions[Echo.receipt_id(projection,id)] = {"success":true,"error_code":"","message":"","state_version":int(projection.state_version),"action_type":"set_free_question","result":{"enabled":true,"visit_id":id,"echo_revealed":true}}
		var active: Dictionary = game.active_visit()
		var player: Dictionary = game.player_snapshot()
		check(JSON.stringify(active.get("dialogue",[])).contains(reunion_text)==revealed,"active_visit only exposes reunion dialogue after its reveal receipt / "+str(revealed))
		check(JSON.stringify(player).contains(reunion_text)==revealed,"player_snapshot only exposes reunion dialogue after its reveal receipt / "+str(revealed))
		check((game.divination_view(visit_id).get("guest",{}).get("mood")=="surprised")==revealed,"guest mood cannot reveal the hidden reunion's expression before its receipt / "+str(revealed))
		var questions: Dictionary = game._question_context(projection,active)
		check(JSON.stringify(questions.get("sources",[])).contains(reunion_text)==revealed,"question suggestion sources obey the same reunion disclosure boundary / "+str(revealed))
		var prepared: Dictionary = game._prepare_talk({"type":"talk","action_id":"echo_readonly_projection","text":"最近修书怎么样？"})
		check(prepared.get("success",false),"normal free-question preparation accepts the projection fixture without bypassing its guards / "+str(revealed))
		if prepared.get("success",false):
			var request: Dictionary = prepared.request
			check(JSON.stringify(request).contains(reunion_text)==revealed,"the full prepared model request obeys the reunion disclosure boundary / "+str(revealed))
			for field: String in ["current_dialogue","visible_history","dialogue_sources"]:
				check(JSON.stringify(request.get(field,[])).contains(reunion_text)==revealed,"model "+field+" only includes reunion text after its reveal receipt / "+str(revealed))
	game.state = actual_state
	check(game.snapshot()==original and JSON.stringify(game.snapshot())==original_text and FileAccess.get_file_as_bytes(save_path)==original_bytes,"projection probes restore the exact real state and leave every saved byte unchanged")

func finish() -> void:
	print("CASE ECHO: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
