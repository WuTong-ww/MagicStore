extends SceneTree
const ModalMetrics = preload("res://scripts/ui/viewport_metrics.gd")
## Three actual saved routes from a fresh game. No resources, clocks, characters,
## story completions or deductions are injected into the candidate.
const Echo = preload("res://scripts/divination/case_echo.gd")
const Progress = preload("res://scripts/story/story_progress.gd")
var game: Node
var saves: Node
var checks := 0
var failures := 0
var sequence := 0
var route := ""
var rules: Dictionary
var definitions: Dictionary = {}
var dynamic_cases: Array = []
var receipt: Dictionary = {"routes":{},"fixtures":{}}
var save_root := ""

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("STORY PLAYTHROUGH FAIL: "+label)

func act(kind: String, fields: Dictionary = {}, command_id: String = "") -> Dictionary:
	sequence += 1
	var action := {"type":kind,"action_id":command_id if not command_id.is_empty() else "story_route_%s_%d" % [route,sequence]}
	action.merge(fields,true)
	var result: Dictionary = await game.execute_action_async(action)
	check(result.get("success",false),route+" "+kind+" / "+str(result.get("message","")))
	return result

func reveal_ending_if_ready() -> bool:
	var public_ending: Dictionary = game.story_view().get("ending",{})
	if not public_ending.get("review_pending",false):
		return true
	var visit_id := str(public_ending.get("review_visit_id",""))
	var echo: Dictionary = game.case_echo_view(visit_id)
	if not echo.get("review_available",false):
		return true
	var before: Dictionary = game.snapshot()
	var report := Echo.matching_report(before,visit_id)
	var route_id := str(before.story.ending.route_id)
	var direct := int(rules.ending.delay_by_advice[route_id])==0
	check(not report.is_empty() or direct,"the final review waits for its actual outcome letter or a direct ending")
	if report.is_empty() and not direct:
		return false
	if not report.is_empty():
		check(game.daily_loop_view().letters.any(func(row: Dictionary) -> bool: return row.get("visit_id")==visit_id and row.get("event_id")==report.event_id and row.get("text")==report.text),"the final review opens from the matching public letter")
	if not direct:
		var milestone: Dictionary = before.story.milestones[before.story.ending.milestone_id]
		check(int(before.clock_minutes)>=int(milestone.due_at),"the letter route retains its actual three-day reunion deadline")
	var result := await act("set_free_question",{"enabled":game.free_question_enabled(),"review_visit_id":visit_id},str(echo.receipt_id))
	if not result.get("success",false):
		return false
	var after: Dictionary = game.snapshot()
	check(game.case_echo_view(visit_id).get("revealed",false) and after.divination.cases[visit_id].board==before.divination.cases[visit_id].board and after.player==before.player and after.shop.reputation==before.shop.reputation,"the persisted review reveals the original result without changing the solved board or rewards")
	return true

func run() -> void:
	game = root.get_node("GameState")
	saves = root.get_node("SaveService")
	check(game.has_method("story_view"),"story public projection is installed")
	if failures:
		finish()
		return
	rules = JSON.parse_string(FileAccess.get_file_as_string("res://data/story/rules.json"))
	for id: String in rules.case_order:
		definitions[id] = JSON.parse_string(FileAccess.get_file_as_string("res://data/cases/"+id+".json"))
	game.set_people_generation_options(false)
	game.configure_api("","","")
	if OS.get_cmdline_user_args().has("--ending-ui"):
		await verify_ending_ui()
		return
	save_root = "res://.tools/r3-story/playthrough/"+game.make_id("run")
	saves.base_dir = save_root+"/active"
	if OS.get_cmdline_user_args().has("--ending-travel"):
		await play_route("travel")
		finish("res://.tools/r4-ending/travel-receipt.json")
		return
	await play_route("best")
	if not failures:
		await play_route("worst")
	if not failures:
		await play_route("missing_key")
	var dynamic_closed: int = 0
	for route_result: Dictionary in receipt.routes.values():
		dynamic_closed += route_result.dynamic_cases.filter(func(entry: Dictionary) -> bool: return entry.closed).size()
	check(dynamic_closed>0,"the three routes actually close ordinary dynamic CASEs with the feature enabled")
	finish()

func play_route(name: String) -> void:
	route = name
	dynamic_cases = []
	var start_checks := checks
	if not (await act("new_game",{"name":"固定剧情验收·"+name})).get("success",false):
		return
	check(game.story_view().notes.filter(func(row: Dictionary) -> bool: return row.unlocked).size() == 1,"only notebook page1 is initially available")
	var seen: Dictionary = {}
	var ending_day := 0
	for day_index: int in range(18):
		if not (await act("read_morning_letters")).get("success",false):
			return
		if not await reveal_ending_if_ready():
			return
		var loop: Dictionary = game.daily_loop_view()
		while int(loop.completed) < int(loop.total):
			if not (await act("next_customer")).get("success",false):
				return
			var view: Dictionary = game.case_board_view()
			if view.get("enabled",false):
				if day_index == 0 and seen.is_empty():
					check(game.active_visit().npc_id == "npc_lin" and view.id == "fixed_invitation","new save first customer is Lin and invitation")
				if view.id == "fixed_bread" and route == "best":
					capture_save("case2-start")
				if view.id == "fixed_last_pages":
					check(int(game.state.clock_minutes)%1440 >= int(rules.cases.fixed_last_pages.minute),"last case really begins at the saved night minute")
					check(game.people_view().get("day",{}).get("weather") == "rainy","last case public weather is saved rain")
					if route == "best":
						capture_save("best-case5-start")
					elif route == "missing_key":
						check(not seen.has("fixed_key"),"retained legacy-mode gap leaves case3 genuinely unfinished at case5 admission")
						check(game.case_board_view().prelude.id == rules.final_prelude.retrieve.id,"missing key case offers the real trip to Shen")
						capture_save("missing-key-case5-start")
				if not await solve_board(view.id):
					return
				if not await reveal_ending_if_ready():
					return
				if rules.cases.has(view.id):
					seen[view.id] = int(game.snapshot().divination.cases[game.active_visit().visit_id].stars)
				if view.id == "fixed_last_pages" and route == "worst":
					check(game.story_view().get("ending",{}).get("status") == "waiting","letter route is genuinely waiting before its reunion")
					capture_save("letter-waiting")
			if not (await act("end_visit")).get("success",false):
				return
			loop = game.daily_loop_view()
		if not (await act("close_shop")).get("success",false):
			return
		if not await reveal_ending_if_ready():
			return
		var public_story: Dictionary = game.story_view()
		if public_story.get("ending",{}).get("status") == "complete":
			ending_day = int(loop.day)
			if route == "missing_key":
				check(seen.has("fixed_invitation") and seen.has("fixed_bread") and seen.has("fixed_music_box") and seen.has("fixed_last_pages"),"fallback route closes its four actual source cases without a fabricated key completion")
				var note_source: String = game.state.story.notes.note_2.source_id
				check(game.state.story.disclosures.get(note_source,{}).get("kind") == "retrieve","page2 really comes from the supplemental retrieval source")
			else:
				check(seen.size() == 5,"all five fixed cases were actually closed")
			check(public_story.notes.size() == 4 and public_story.notes.all(func(row: Dictionary) -> bool: return row.unlocked),"all four notebook pages unlocked after reunion")
			check(saves.validate_snapshot(game.snapshot()).get("success",false),"real ending snapshot validates")
			var ending: Dictionary = public_story.ending
			var light_sum := 0
			for stars: int in seen.values(): light_sum += stars
			check(ending.get("lights",{}).get("total")==light_sum,"ending lights equal the actual saved fixed-case stars / "+name)
			check(ending.get("epilogues",[]).size()==5 and not str(ending.get("closing_text","")).is_empty(),"complete ending shows five epilogues and a closing / "+name)
			if route=="best":
				check(ending.lights.total==15 and ending.title=="真正的店主" and ending.tier_id=="high","best route earns 15 lights and the special phone title")
				check(ending.epilogues.all(func(row: Dictionary) -> bool: return rules.epilogues.any(func(authored: Dictionary) -> bool: return authored.id==row.id and authored.text==row.text)),"best route receives all five original fulfilled epilogues")
			elif route=="worst":
				check(ending.tier_id==("low" if light_sum<=8 else "mid") and light_sum<=12,"worst route closing matches its actual lights")
				check(ending.epilogues.any(func(row: Dictionary) -> bool: return rules.epilogues.any(func(authored: Dictionary) -> bool: return authored.id==row.id and authored.get("regret_text")==row.text)),"worst route includes a regret epilogue")
			elif route=="travel":
				check(ending.route_id=="travel" and light_sum==15 and ending.title=="灯一直亮着","travel graphic fixture earns the general title from actual perfect deductions")
			else:
				check(ending.has_ending and ending.status=="complete" and ending.lights.total==light_sum,"missing-key route renders normally using whichever cases are actually closed by its ending")
			# These saves predate the feature in structure: no persisted lamp/tier fields.
			var filename: String = saves.base_dir+"/"+str(game.state.save_id)+".json"
			var before_hash := FileAccess.get_sha256(filename)
			var disk: Dictionary = saves.read_save(str(game.state.save_id))
			check(disk.get("success",false) and not disk.state.story.ending.has("lights") and not disk.state.story.has("lights"),"old ending save structure loads without a migration / "+name)
			check(Progress.public_view(disk.state,game.story_config).ending==ending and FileAccess.get_sha256(filename)==before_hash,"rereading an existing ending derives the same result without writing disk / "+name)
			if route == "best":
				check(game.state.people.referrals.values().any(func(row: Dictionary) -> bool: return row.target_npc_id == "npc_lin_friend"),"original invitation names the unchanged friend referral")
				capture_save("best-ending")
			elif route=="travel":
				capture_save("travel-ending")
			else:
				check(int(game.state.people.profiles.npc_lin.trust) < int(rules.final_prelude.repair.min_trust),"worst invitation naturally retains the low-trust repair path")
				if route == "missing_key":
					capture_save("missing-key-ending")
				else:
					capture_save("worst-ending")
			break
		if route == "missing_key" and int(loop.day) == 2:
			# Exercise an actual supported mode-switch gap, preserving the saved
			# old plans/visits. No completion, clock or source bytes are fabricated.
			game.daily_loop_config.enabled = false
			for skipped_day: int in range(3):
				if not (await act("next_day")).get("success",false):
					return
			game.daily_loop_config.enabled = true
		elif not (await act("next_day")).get("success",false):
			return
	check(ending_day > 0,"route reaches a non-tragic actual reunion within bounded game days")
	receipt.routes[name] = {"save_id":game.state.save_id,"ending_day":ending_day,"case_stars":seen,"lights":game.story_view().get("lights",{}).get("total",0),"dynamic_cases":dynamic_cases.duplicate(true),"checks":checks-start_checks,"story":game.story_view()}

func solve_board(id: String) -> bool:
	definitions = game._divination.definitions_for(game.snapshot())
	var definition: Dictionary = definitions.get(id,{})
	check(not definition.is_empty() and definition.get("id")==id,"the active Session exposes the actual verified board definition")
	if definition.is_empty() or definition.get("id")!=id:
		return false
	var best: bool = route in ["best","travel"] or (route == "missing_key" and id != "fixed_invitation")
	var wrong_assembly_tested := false
	for step: int in range(8):
		var prelude: Dictionary = game.case_board_view().get("prelude",{})
		if not prelude.get("blocks_progress",false):
			break
		var options: Array = prelude.options.filter(func(row: Dictionary) -> bool: return row.enabled)
		check(not options.is_empty(),"every prelude has a usable free choice")
		if options.is_empty():
			return false
		var choice_id: String = options[0].id
		if prelude.id == rules.final_prelude.repair.id:
			var wanted: String = rules.final_prelude.repair.lin_choice_id if route == "best" else rules.final_prelude.repair.self_choice_id
			if options.any(func(row: Dictionary) -> bool: return row.id == wanted):
				choice_id = wanted
		if prelude.id == rules.final_prelude.assembly.id:
			choice_id = rules.final_prelude.assembly.correct_choice_id
			if route != "best" and not wrong_assembly_tested:
				choice_id = options.filter(func(row: Dictionary) -> bool: return row.id != rules.final_prelude.assembly.correct_choice_id)[0].id
				wrong_assembly_tested = true
		if not (await act("story_choice",{"choice_id":choice_id})).get("success",false):
			return false
	check(not game.case_board_view().get("prelude",{}).get("blocks_progress",false),"prelude completes without a waiting or energy lock")
	if route == "best" and rules.cases.has(id):
		capture_save("ui-start-"+id)
	for round_index: int in range(3):
		var options: Array = game.case_board_view().questions.filter(func(row: Dictionary) -> bool: return row.enabled)
		if not best and id == "fixed_invitation":
			options = options.filter(func(row: Dictionary) -> bool: return row.id != "venue_route")
		check(not options.is_empty(),"a base question remains available")
		if options.is_empty() or not (await act("case_question",{"question_id":options[0].id})).get("success",false):
			return false
	for card_index: int in range(3):
		if not (await act("case_flip_card",{"card_index":card_index})).get("success",false):
			return false
	for slot_index: int in range(3):
		var slot: Dictionary = game.case_board_view().slots[slot_index]
		var authored: Array = definition.deduction_slots.filter(func(row: Dictionary) -> bool: return row.id==slot.id)
		check(authored.size()==1,"the verified definition resolves this public slot ID exactly once")
		if authored.size()!=1:
			return false
		var correct: String = authored[0].correct_answer
		var materials: Array = game.case_board_view().evidence.filter(func(row: Dictionary) -> bool: return slot.id in row.slot_ids and row.id in authored[0].unlock_evidence)
		check(not materials.is_empty(),"base choices provide material for every deduction")
		if materials.is_empty() or not (await act("case_attach_evidence",{"slot_id":slot.id,"evidence_id":materials[0].id})).get("success",false):
			return false
		var answers: Array = game.case_board_view().slots[slot_index].candidates.filter(func(row: Dictionary) -> bool: return row.enabled and (row.id == correct if best else row.id != correct))
		if answers.is_empty() or not (await act("case_choose_answer",{"slot_id":slot.id,"answer_id":answers[0].id})).get("success",false):
			return false
	var advice_id: String = (rules.cases[id].best_advice_id if best else rules.cases[id].worst_advice_id) if rules.cases.has(id) else str(definition.advice[0].id)
	if route=="travel" and id==rules.ending.case_id: advice_id = "travel"
	var enabled_advice: Array = game.case_board_view().advice.filter(func(row: Dictionary) -> bool: return row.id==advice_id and row.enabled)
	check(not enabled_advice.is_empty(),"the actual configured or dynamic advice is publicly enabled")
	if enabled_advice.is_empty():
		return false
	if not (await act("case_close",{"advice_id":advice_id})).get("success",false):
		return false
	check(int(game.snapshot().divination.cases[game.active_visit().visit_id].stars) == (3 if best else 1),"stored stars reflect all correct or all wrong deductions: "+id)
	if not rules.cases.has(id):
		remember_dynamic(id)
	return true

func remember_dynamic(id: String) -> void:
	var visit_id: String = game.state.active_visit_id
	var board: Dictionary = game.state.divination.cases[visit_id].board
	dynamic_cases.append({"case_id":id,"visit_id":visit_id,"definition_hash":board.hash,"advice_id":board.closure.advice_id,"stars":int(board.closure.stars),"questions":board.questions_asked.size(),"cards":board.flipped_indices.size(),"answers":board.answers.size(),"closed":board.phase=="closed"})

func capture_save(label: String) -> void:
	var directory := save_root+"/"+label
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(directory))
	var filename: String = game.state.save_id+".json"
	var source: String = saves.base_dir+"/"+filename
	var destination := directory+"/"+filename
	var copied := DirAccess.copy_absolute(ProjectSettings.globalize_path(source),ProjectSettings.globalize_path(destination))
	check(copied == OK and FileAccess.get_sha256(source) == FileAccess.get_sha256(destination),"review fixture copies the exact already saved bytes")
	receipt.fixtures[label] = {"base_dir":directory,"save_id":game.state.save_id,"sha256":FileAccess.get_sha256(destination),"clock_minutes":int(game.state.clock_minutes)}

func settle_ui() -> void:
	for frame: int in range(18): await process_frame

func verify_ending_ui() -> void:
	# Optional graphic acceptance consumes exact saves produced by the ordinary run.
	# It never fabricates boards, completions, stars or the reunion clock.
	var source: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://.tools/r3-story/playthrough-receipt.json"))
	check(source is Dictionary and source.get("fixtures") is Dictionary,"ending UI has real playthrough fixtures")
	if failures:
		quit(1)
		return
	var travel: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://.tools/r4-ending/travel-receipt.json"))
	check(travel is Dictionary and travel.get("fixtures") is Dictionary,"ending UI has a real saved travel route")
	if not travel is Dictionary or not travel.get("fixtures") is Dictionary:
		quit(1)
		return
	source.fixtures.merge(travel.fixtures)
	root.gui_embed_subwindows = true
	root.get_node("WindField").reduced_motion = true
	var main: Control = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await settle_ui()
	var names := {"best-ending":"true-owner","travel-ending":"lamp-stays-lit","worst-ending":"unfinished-words"}
	var expected_titles := {"best-ending":"真正的店主","travel-ending":"灯一直亮着","worst-ending":"还没说完的话"}
	var capture_root := "res://docs/screenshots/round4/ending"
	DirAccess.make_dir_recursive_absolute(capture_root)
	for label: String in names:
		var sample: Dictionary = source.fixtures.get(label,{})
		check(not sample.is_empty(),"saved ending fixture / "+label)
		if sample.is_empty(): continue
		var work: String = "res://.tools/r4-ending/ui-saves/"+label+"/"+game.make_id("run")
		DirAccess.make_dir_recursive_absolute(work)
		var filename: String = str(sample.save_id)+".json"
		check(DirAccess.copy_absolute(ProjectSettings.globalize_path(str(sample.base_dir)+"/"+filename),ProjectSettings.globalize_path(work+"/"+filename))==OK,"copy the saved ending without changing its bytes")
		saves.base_dir = work
		check((await main.run_action("load_game",{"save_id":sample.save_id})).get("success",false),"load the existing ending through the shared action")
		var ending: Dictionary = game.story_view().ending
		check(ending.get("title")==expected_titles[label],"real ending title / "+label)
		for dimensions: Vector2i in [Vector2i(1024,528),Vector2i(1280,720),Vector2i(1920,1080)]:
			root.min_size = Vector2i.ZERO
			root.size = dimensions
			root.content_scale_size = dimensions
			await settle_ui()
			main._present_revealed_ending(str(ending.source_visit_id))
			await settle_ui()
			var window: Control = main.ending_window
			var page: Control = window.find_child("EndingPage",true,false)
			var closing := page.find_child("EndingClosing",true,false) as Label
			var actions := page.find_child("EndingActions",true,false) as HBoxContainer
			check(window.visible and page!=null and closing!=null and actions!=null,"real ending window is visible / "+str(dimensions))
			var metrics := ModalMetrics.measure(window)
			check(Rect2(Vector2.ZERO,metrics.visible_css).grow(1).encloses(ModalMetrics.css_rect(window,metrics)),"ending modal stays within the canvas / "+str(dimensions))
			var page_rect := ModalMetrics.css_rect(page,metrics).grow(1)
			check(page_rect.encloses(ModalMetrics.css_rect(closing,metrics)) and page_rect.encloses(ModalMetrics.css_rect(actions,metrics)),"route, closing and actions fit the real page / "+str(dimensions))
			check(page.scale==Vector2.ONE and closing.size.x>page.size.x*0.7,"ending narrative keeps full-width unscaled text / "+str(dimensions))
			if DisplayServer.get_name()!="headless":
				await RenderingServer.frame_post_draw
				var frame: Image = root.get_texture().get_image()
				check(frame.get_size()==dimensions,"capture matches requested physical dimensions")
				var dest: String = capture_root+"/"+str(names[label])+".jpg" if dimensions==Vector2i(1280,720) else "res://.tools/r4-ending/"+str(names[label])+"-"+str(dimensions.x)+".jpg"
				var bytes := frame.save_jpg_to_buffer(0.82)
				if bytes.size()>300000: bytes = frame.save_jpg_to_buffer(0.65)
				check(not bytes.is_empty() and bytes.size()<=300000,"JPG stays within 300 KB")
				var file := FileAccess.open(dest,FileAccess.WRITE)
				file.store_buffer(bytes)
				file.close()
				print("ENDING CAPTURE ",dest," ",bytes.size()," bytes")
				if dimensions==Vector2i(1280,720):
					var scroll := page.find_child("EndingEpilogues",true,false) as ScrollContainer
					scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
					await settle_ui()
					await RenderingServer.frame_post_draw
					root.get_texture().get_image().save_jpg("res://.tools/r4-ending/"+str(names[label])+"-epilogues.jpg",0.82)
			window.hide()
		# Both ending buttons are real signals; returning to title writes nothing.
		main._present_revealed_ending(str(ending.source_visit_id))
		await settle_ui()
		var before: Dictionary = game.snapshot()
		(main.ending_window.find_child("EndingReturnTitle",true,false) as Button).pressed.emit()
		await settle_ui()
		check(main.title_visible and main.title_control.art_root.visible and main.title_control.safe_ui_root.visible and game.snapshot()==before,"return to title restores cover and preserves the ending save")
		# Last route also exercises failed creation, retry and replay under one ID.
		if label=="worst-ending":
			main._dismiss_title_direct()
			main.set_title_blocking(false)
			main._present_revealed_ending(str(ending.source_visit_id))
			await settle_ui()
			(main.ending_window.find_child("EndingNewGame",true,false) as Button).pressed.emit()
			await settle_ui()
			check(main.title_control.new_panel.visible and game.snapshot()==before,"new shop opens the existing name form before any save mutation")
			saves.fail_next_write = true
			main.title_control.new_submit.pressed.emit()
			await settle_ui()
			var intent: Dictionary = main.ui_new_game_intent()
			check(not intent.is_empty() and game.snapshot()==before,"failed new shop write retains the ending and the retry ID")
			main.title_control.new_submit.pressed.emit()
			for attempt: int in range(60):
				await create_timer(0.05).timeout
				if not main.busy and main.title_control.awaiting_note: break
			var created: Dictionary = game.snapshot()
			check(created.save_id!=before.save_id and game.story_view().lights.total==0,"retry creates a separate shop with zero lights")
			var replay: Dictionary = await main.run_action("new_game",{"name":intent.name},str(intent.id))
			check(replay.get("success",false) and replay.get("replayed",false) and game.snapshot()==created,"same new-shop action ID cannot create or settle a second shop")
			check(FileAccess.get_sha256(work+"/"+filename)==str(sample.sha256),"new shop leaves the original ending save byte-for-byte intact")
	# The second-morning review and the journal show the same accumulated lights.
	var morning: Dictionary = source.fixtures["case2-start"]
	var morning_work: String = "res://.tools/r4-ending/ui-saves/morning/"+game.make_id("run")
	DirAccess.make_dir_recursive_absolute(morning_work)
	check(DirAccess.copy_absolute(ProjectSettings.globalize_path(str(morning.base_dir)+"/"+str(morning.save_id)+".json"),ProjectSettings.globalize_path(morning_work+"/"+str(morning.save_id)+".json"))==OK,"copy second-morning fixture before revealing it")
	saves.base_dir = morning_work
	check((await main.run_action("load_game",{"save_id":morning.save_id})).get("success",false),"load real second-morning review fixture")
	var visit_id: String = game.state.story.completions.fixed_invitation.visit_id
	check(await main.open_case_echo(visit_id),"open first case review from real saved second day")
	await settle_ui()
	var tally := main.echo_page.find_child("CaseEchoStoryLights",true,false) as Label
	check(tally!=null and tally.text==game.story_view().lights.text,"morning oil lamps show the saved cumulative total")
	main._close_case_echo()
	main.show_history()
	await settle_ui()
	var journal_tally := main.history_window.find_child("HistoryStoryLights",true,false) as Label
	check(journal_tally!=null and journal_tally.text==game.story_view().lights.text,"visitor journal shows the same cumulative total")
	print("ENDING UI: %d checks, %d failures" % [checks,failures])
	await preload("res://tests/ui_teardown.gd").drain(self)
	quit(1 if failures else 0)

func finish(receipt_path: String = "res://.tools/r3-story/playthrough-receipt.json") -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(receipt_path.get_base_dir()))
	var file := FileAccess.open(receipt_path,FileAccess.WRITE)
	file.store_string(JSON.stringify(receipt,"  "))
	file.close()
	print("STORY PLAYTHROUGH: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
