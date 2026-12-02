extends "res://tests/integration/case_echo.gd"



const Commission = preload("res://scripts/shop/commission_flow.gd")
const POLISHED := "我想把这次的消息慢慢说给你听。"

class FakeStudio:
	extends RefCounted
	signal released
	var enabled := true
	var followup_mode := "reveal_clue"
	var item_allowed := true
	var polish_allowed := true
	var shopping_visit := ""
	var hold_chat := false
	var requests: Array = []

	func is_available() -> bool:
		return enabled

	func cancel_dialogue() -> void:
		released.emit()

	func request_reply(body: Dictionary) -> Dictionary:
		requests.append(body.duplicate(true))
		if hold_chat and body.dialogue_mode == "commission_chat":
			await released
		var intent := "clarify"
		var text := "我想了一会儿，还是慢慢说罢。"
		var clues: Array = []
		var item_id := ""
		match body.dialogue_mode:
			"followup":
				if followup_mode in ["FOLLOWUP_RETRY","UPSTREAM_TIMEOUT","UPSTREAM_INVALID_OR_UNAVAILABLE"]:
					var result := {"ok":false,"reason":followup_mode}
					if followup_mode == "FOLLOWUP_RETRY":
						result["fallback_text"] = "  " + "问".repeat(620) + "  "
					return result
				intent = followup_mode
				if intent == "reveal_clue":
					clues = body.allowed_clue_ids.duplicate()
				elif intent == "unauthorized":
					intent = "reveal_clue"
					clues = ["another_case_followup"]
			"commission_chat":
				if not body.allowed_item_ids.is_empty():
					intent = "recommend_item"
					item_id = body.allowed_item_ids[0] if item_allowed else "missing_item"
			"letter_polish":
				if not polish_allowed:
					return {"ok":false,"reason":"UPSTREAM_INVALID_OR_UNAVAILABLE"}
				intent = "polish_letter"
				text = "您好！" + body.letter_text if body.visit_id == shopping_visit else POLISHED
		var reply := {"intent":intent,"reply_text":text,"clue_ids":clues,"error_code":"",
			"needs_clarification":intent=="clarify","branch_id":"","mood":"neutral"}
		if not item_id.is_empty():
			reply["item_id"] = item_id
		return {"ok":true,"reply":reply}

var fake := FakeStudio.new()

func resume_stage() -> int:
	var board: Control = load("res://scripts/ui/case_board.gd").new()
	board.public_view = game.case_board_view()
	var flow: Control = load("res://scripts/ui/case_flow.gd").new()
	flow.board = board
	var stage: int = flow._progress()
	flow.free()
	board.free()
	return stage


func begin_board() -> bool:
	if not (await act("new_game",{"name":"魔搭接线事务"})).get("success",false): return false
	if not (await act("read_morning_letters")).get("success",false): return false
	if not (await act("next_customer")).get("success",false): return false
	definitions = game._divination.definitions_for(game.snapshot())
	for round_index: int in range(3):
		var view: Dictionary = game.case_board_view()
		check(not view.followup.available,"optional fourth input is hidden during authored rounds")
		if not (await act("case_question",{"question_id":view.questions[0].id})).get("success",false): return false
	return true

func followup_command() -> Dictionary:
	return {"type":"set_free_question","modelscope_followup":true,"text":"你以前也来过这里吗？",
		"action_id":game.case_board_view().followup.action_id}

func run() -> void:
	game = root.get_node("GameState")
	saves = root.get_node("SaveService")
	saves.base_dir = "res://.tools/modelscope-gameplay-tests/"+game.make_id("test")
	game.configure_api("","","")
	game.set_people_generation_options(false)
	game._modelscope_dialogue = fake
	if not await begin_board():
		finish()
		return
	check(fake.requests.is_empty(),"a first visit and empty mail do not use AI")
	check(game.case_board_view().followup.available,"known enabled Studio opens the optional line after three rounds")
	check(resume_stage()==1,"resuming an online save before the first card starts on the optional question stage")
	fake.enabled = false
	check(not game.case_board_view().followup.available,"disabled Studio leaves the normal case board available")
	check(resume_stage()==2,"resuming with Studio disabled goes directly to the normal card stage")
	fake.enabled = true
	var command := followup_command()
	var snapshot: Dictionary = game.snapshot()
	var bytes := FileAccess.get_sha256(saves._path(snapshot.save_id))
	for failure: String in ["FOLLOWUP_RETRY","UPSTREAM_TIMEOUT","UPSTREAM_INVALID_OR_UNAVAILABLE"]:
		fake.followup_mode = failure
		var refused: Dictionary = await game.execute_action_async(command)
		check(not refused.success and refused.error_code == "FOLLOWUP_RETRY"
			and refused.message == "客人好像没听清，换个说法再问问？","ineffective attempt offers the same localized retry / "+failure)
		var followup: Dictionary = game.case_board_view().followup
		check(followup.available and not followup.used and followup.action_id == command.action_id
			and game.snapshot() == snapshot and FileAccess.get_sha256(saves._path(snapshot.save_id)) == bytes,
			"ineffective attempt leaves the opportunity, state, and save untouched / "+failure)
		var displayed: String = refused.get("followup_fallback","")
		check(displayed == ("问".repeat(600) if failure == "FOLLOWUP_RETRY" else ""),
			"validated fallback is capped and ephemeral / "+failure)
	command.text = "店里那本旧笔记是谁装订的？"
	fake.followup_mode = "unauthorized"
	var rejected: Dictionary = await game.execute_action_async(command)
	check(not rejected.success and game.snapshot()==snapshot and FileAccess.get_sha256(saves._path(snapshot.save_id))==bytes,"foreign clue and reply are refused before persistence")
	fake.followup_mode = "reveal_clue"
	saves.fail_next_write = true
	var failed: Dictionary = await game.execute_action_async(command)
	check(not failed.success and game.snapshot()==snapshot and game.case_board_view().followup.available,"save failure publishes neither reply nor clue")
	var accepted: Dictionary = await game.execute_action_async(command)
	check(accepted.success and game.case_board_view().followup.found,"approved reveal publishes the bonus testimony after saving")
	var evidence: Array = game.case_board_view().evidence.filter(func(row: Dictionary) -> bool: return row.get("bonus",false))
	var authored: Dictionary = definitions.fixed_invitation.followup_clue
	check(evidence.size()==1 and evidence[0].text==authored.statement and evidence[0].slot_ids.is_empty(),"bonus evidence displays only the approved local script and stays outside judging slots")
	check(not JSON.stringify(fake.requests).contains(authored.statement),"the unrevealed statement never travels through the provider")
	var version: int = game.state.state_version
	var calls := fake.requests.size()
	var retry: Dictionary = await game.execute_action_async(command)
	check(retry.get("replayed",false) and game.state.state_version==version and fake.requests.size()==calls,"the same action ID does not query again or settle again")
	await act("load_game",{"save_id":snapshot.save_id})
	check(game.case_board_view().followup.used and game.case_board_view().followup.found,"one-use marker and testimony survive reload")
	if not await finish_board():
		finish()
		return
	var first_visit_id: String = game.state.active_visit_id
	await act("end_visit")
	await act("next_customer")
	var view: Dictionary = game.commission_view()
	check(view.enabled and not view.items.is_empty(),"normal second visit has a real stocked commission")
	if view.enabled and not view.items.is_empty():
		var stock: Dictionary = game.state.player.items.duplicate()
		var mark := {"type":"set_free_question","enabled":game.free_question_enabled(),"commission_visit_id":view.visit_id,
			"commission_kind":"chat","commission_choice_id":"chat","action_id":Commission.action_id(str(game.state.save_id),view.visit_id,"chat")}
		var chat: Dictionary = await game.execute_action_async(mark)
		check(chat.success and chat.result.get("item_id")==view.items[0].item_id and game.state.player.items==stock,"saved chat offers a real stocked item without making a sale")
		var before_cancel: Dictionary = game.snapshot()
		var cancelled: Dictionary = {}
		fake.hold_chat = true
		delayed_chat(cancelled)
		game.cancel_dialogue()
		fake.hold_chat = false
		check(cancelled.get("reply",{}).get("error_code")=="CANCELLED" and game.snapshot()==before_cancel,
			"cancelling an in-flight Studio chat cannot commit a late reply or run fallback")
		fake.item_allowed = false
		var talk: Dictionary = await act("talk",{"text":"还有别的选择吗？"})
		check(not talk.result.has("item_id") and game.state.player.items==stock,"invalid AI recommendation falls back to a local reply without changing stock")
		fake.item_allowed = true
		var sale := await act("sell_product",{"item_id":view.items[0].item_id})
		if sale.success:
			fake.shopping_visit = str(view.visit_id)
		await act("end_visit")
	if not await finish_normal_day():
		finish()
		return
	var canonical: Dictionary = Echo.matching_report(game.snapshot(),first_visit_id)
	var letters := letters_for(first_visit_id)
	check(game.daily_loop_view().phase=="morning" and not canonical.is_empty() and canonical.text!=POLISHED
		and letters.size()==1 and letters[0].text==POLISHED,"entering morning saves polish before the letter is first shown and preserves the authored report")
	check(polish_requests(first_visit_id)==1,"entering morning asks for polish once for the newly delivered case feedback")
	var shopping := letters_for(fake.shopping_visit)
	var authored_purchase: Array = Commission.letters_view(game.snapshot(),game.daily_loop_config.copy.shopping_letter)
	check(not fake.shopping_visit.is_empty() and shopping.size()==1 and authored_purchase.size()==1
		and shopping[0].get("kind")=="shopping" and not shopping[0].has("event_id")
		and shopping[0].text=="您好！"+authored_purchase[0].text and polish_requests(fake.shopping_visit)==1,
		"the successful purchase receives exactly one polished thanks based on its committed sale")
	var after_delivery := fake.requests.size()
	await act("read_morning_letters")
	letters = letters_for(first_visit_id)
	check(fake.requests.size()==after_delivery and letters.size()==1 and letters[0].text==POLISHED,
		"acknowledging mail does not ask again or alter the visible letter")
	await act("load_game",{"save_id":game.state.save_id})
	letters = letters_for(first_visit_id)
	check(fake.requests.size()==after_delivery and letters.size()==1 and letters[0].text==POLISHED,
		"reloading keeps the morning's saved presentation")
	check(letters_for(fake.shopping_visit)==shopping,"reloading keeps the same purchase thanks without another request")
	var prior: Dictionary = game.state.visits.filter(func(row: Dictionary) -> bool: return row.visit_id==first_visit_id)[0].duplicate()
	var candidate: Dictionary = game.snapshot()
	var old_case: Dictionary = candidate.divination.cases[first_visit_id].duplicate(true)
	prior.visit_id = "return_projection"
	candidate.divination.cases[prior.visit_id] = old_case
	var greeting: Dictionary = game._modelscope_returning_request(candidate,prior)
	check(greeting.dialogue_mode=="returning_guest" and greeting.known_memories.any(func(row: Dictionary) -> bool: return row.kind=="feedback" and row.text==canonical.text),"returning context carries the previous disclosed canonical result")
	check(greeting.known_memories.any(func(row: Dictionary) -> bool: return row.kind=="statement" and str(row.get("memory_id","")).ends_with(":advice")),"returning context carries the actual previously chosen suggestion")
	fake.followup_mode = "clarify"
	if await begin_board():
		var miss: Dictionary = await game.execute_action_async(followup_command())
		check(miss.success and game.case_board_view().followup.used and not game.case_board_view().followup.found,"miss consumes the one successful turn and shows only its reply")
		check(game.case_board_view().evidence.all(func(row: Dictionary) -> bool: return not row.get("bonus",false)),"miss adds no evidence")
		if await finish_board():
			var fallback_visit: String = game.state.active_visit_id
			await act("end_visit")
			fake.polish_allowed = false
			if not await finish_normal_day():
				finish()
				return
			var original: Dictionary = Echo.matching_report(game.snapshot(),fallback_visit)
			var shown := letters_for(fallback_visit)
			check(not original.is_empty() and shown.size()==1 and shown[0].text==original.text
				and polish_requests(fallback_visit)==1,"rejected polish leaves the authored letter available at first delivery")
			var after_rejection := fake.requests.size()
			fake.polish_allowed = true
			await act("read_morning_letters")
			shown = letters_for(fallback_visit)
			check(shown.size()==1 and shown[0].text==original.text and fake.requests.size()==after_rejection,
				"an available provider does not replace a fallback letter after it has been shown")
	fake.enabled = false
	if await begin_board():
		check(not game.case_board_view().followup.available and (await act("case_flip_card",{"card_index":0})).success,"offline path proceeds directly to cards")
	finish()

func finish_normal_day() -> bool:
	var day: Dictionary = game.daily_loop_view()
	for remaining: int in range(int(day.total)-int(day.completed)):
		if not (await act("next_customer")).success or not (await act("end_visit")).success:
			return false
	return (await act("close_shop")).success and (await act("next_day")).success

func letters_for(visit_id: String) -> Array:
	return game.daily_loop_view().letters.filter(func(row: Dictionary) -> bool: return row.get("visit_id")==visit_id)

func polish_requests(visit_id: String) -> int:
	return fake.requests.filter(func(request: Dictionary) -> bool:
		return request.dialogue_mode=="letter_polish" and request.visit_id==visit_id).size()

func delayed_chat(output: Dictionary) -> void:
	output["reply"] = await game.execute_action_async({"type":"talk","action_id":game.make_id("cancelled"),
		"text":"你还有其他建议吗？"})

func finish_board() -> bool:
	var definition: Dictionary = definitions.fixed_invitation
	for index: int in range(3):
		if not (await act("case_flip_card",{"card_index":index})).success: return false
	for slot: Dictionary in definition.deduction_slots:
		var materials: Array = game.case_board_view().evidence.filter(func(row: Dictionary) -> bool: return slot.id in row.slot_ids)
		if materials.is_empty() or not (await act("case_attach_evidence",{"slot_id":slot.id,"evidence_id":materials[0].id})).success: return false
		if not (await act("case_choose_answer",{"slot_id":slot.id,"answer_id":slot.correct_answer})).success: return false
	return (await act("case_close",{"advice_id":"message"})).success
