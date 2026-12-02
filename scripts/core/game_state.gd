extends Node
## Sole authority for game rules. UI reads snapshots and submits commands.

signal startup_completed
signal state_changed
signal modelscope_availability_changed
signal modelscope_status_changed(text: String)
signal action_failed(message: String)
signal presentation_events_committed(events: Array)

const PublicWeb = preload("res://scripts/core/public_web.gd")
const ModelScopeGameplay = preload("res://scripts/core/modelscope_gameplay.gd")
const MODELSCOPE_PROVIDER_PATH := "res://scripts/providers/modelscope_dialogue_provider.gd"
const ContentLoader = preload("res://scripts/core/content_loader.gd")
const MockProvider = preload("res://scripts/providers/mock_dialogue_provider.gd")
const DivinationCatalog = preload("res://scripts/divination/catalog.gd")
const DivinationSession = preload("res://scripts/divination/session.gd")
const DivinationView = preload("res://scripts/divination/case_view.gd")
const CaseEcho = preload("res://scripts/divination/case_echo.gd")
const CommissionFlow = preload("res://scripts/shop/commission_flow.gd")
const DivinationEvents = preload("res://scripts/divination/event_rules.gd")
const Shop = preload("res://scripts/shop/shop.gd")
const PeopleBridge = preload("res://scripts/shop/people_bridge.gd")
const People = preload("res://scripts/people/people.gd")
const Nationality = preload("res://scripts/people/nationality.gd")
const FaceDetails = preload("res://scripts/people/face_details.gd")
const BirthIdentity = preload("res://scripts/people/birth_identity.gd")
const BirthIdentityCopy = preload("res://scripts/people/birth_identity_copy.gd")
const Memory = preload("res://scripts/people/memory.gd")
const HTTP_PROVIDER_PATH := "res://scripts/providers/http_dialogue_provider.gd"
const ApiEndpoint = preload("res://scripts/providers/api_endpoint.gd")
const DialoguePolicy = preload("res://scripts/providers/dialogue_policy.gd")
const PERSON_PROVIDER_PATH := "res://scripts/providers/http_person_provider.gd"
const GeneratedPerson = preload("res://scripts/people/generated_person.gd")
const GeneratedCases = preload("res://scripts/divination/generated_cases.gd")
const Appearance = preload("res://scripts/people/appearance.gd")
const DailyLoop = preload("res://scripts/core/daily_loop.gd")
const CaseSchema = preload("res://scripts/divination/case_schema.gd")
const StoryContent = preload("res://scripts/story/story_content.gd")
const StoryProgress = preload("res://scripts/story/story_progress.gd")
const EmergentStore = preload("res://scripts/divination/emergent_case_store.gd")
const EmergentRegistry = preload("res://scripts/divination/emergent_case_registry.gd")
const EmergentCopy = preload("res://scripts/divination/emergent_case_copy.gd")
const CaseCoordinator = preload("res://scripts/providers/case_generation_coordinator.gd")
const CaseTransport = preload("res://scripts/providers/case_transport_config.gd")
const LearningStore = preload("res://scripts/learning/learning_store.gd")
const TarotReference = preload("res://scripts/divination/tarot_reference.gd")
const SHOP_ACTIONS := ["procure_item", "receive_material_gift", "gather_material", "sell_material", "register_demand", "research_recipe", "craft_item", "craft_finalize", "sell_product", "use_product", "review_case"]
const PEOPLE_ACTIONS := ["book_arrival", "save_appearance", "wait", "invite_contact"]
var shop_config: Dictionary = {}
var people_config: Dictionary = {}
var daily_loop_config: Dictionary = {}
var story_config: Dictionary = {}
var _case_runtime: Dictionary = {}
var _case_copy: Dictionary = {}
var _case_coordinator: RefCounted
var _case_attempted: Dictionary = {}
var _case_admission_scheduled := false
var _api_url := ""
var _api_model := ""
var _api_key := ""

var _startup_complete := false
var _web_command_locked := false
var _web_pending_publish: Callable
var _web_pending_reply: Dictionary = {}
var _web_pending_id := ""
var state: Dictionary = {}
var content: Dictionary = {}
var content_error: String = ""
var dialogue_provider: RefCounted
var _divination: DivinationSession
var _provider_pending: bool = false
var _modelscope_dialogue: RefCounted
var _modelscope_config: Dictionary = {}
var _modelscope_talk_active := false
var _modelscope_talk_cancelled := false
var people_generator: RefCounted
var _generation_enabled := true
var _generation_concurrency := 2
var _generation_epoch := 0
var _generation_jobs: Dictionary = {}
var _generation_ready: Array = []
var _generation_notice := ""
var _generation_retry_at := 0
var _generation_network_retry_at := 0
var _generation_attempts: Dictionary = {}
var _generation_sequence := 0
var _generation_last_pump := 0
var _gateway_url := ""
var _gateway_token := ""
var generation_config: Dictionary = {"enabled":true,"concurrency":2,"ready_target":6,"new_people_per_day":8,"max_attempts_per_day":16,"min_lead_minutes":30,"arrival_spacing_minutes":30}
var _generation_role_hints: Array = ["小剧场道具师","自行车修理师","社区厨房主理人","夜校教师","园艺师","木工学徒","公交司机","自由插画师"]

func _ready() -> void:
	# Keep authored configuration validation out of the synchronous Web engine entry.
	var web := OS.has_feature("web")
	if web:
		await get_tree().process_frame
		JavaScriptBridge.eval("performance.mark('magicstore:content-start')",true)
	await _initialize_content(web)
	if web: JavaScriptBridge.eval("performance.mark('magicstore:content-end')",true)
	_startup_complete = true
	startup_completed.emit()


func wait_for_startup() -> void:
	if not _startup_complete: await startup_completed


func _initialize_content(staged: bool) -> void:
	var loaded: Dictionary = ContentLoader.load_content()
	if not loaded.success:
		content_error = loaded.message
		push_error(content_error)
		return
	content = loaded.content
	if BirthIdentity.load_config().is_empty():
		content_error = "BIRTH_IDENTITY_CONFIG_INVALID"
		return
	daily_loop_config = DailyLoop.load_config()
	story_config = StoryContent.load_config()
	if story_config.is_empty():
		content_error = "STORY_CONFIG_INVALID"
		return
	if daily_loop_config.is_empty():
		content_error = "DAILY_LOOP_CONFIG_INVALID"
		return
	if int(daily_loop_config.daily_energy) > int(content.rules.max_energy):
		content_error = daily_loop_config.copy.invalid_config
		return
	if staged: await get_tree().process_frame
	var catalog := DivinationCatalog.load_data(content)
	if catalog.is_empty() or CaseSchema.load_rules().is_empty() or CaseSchema.load_all(catalog).is_empty():
		content_error = str(_case_copy.get("invalid",_content_failure_message()))
		push_error(content_error)
		return
	if not DailyLoop.references_valid(daily_loop_config,catalog):
		content_error = daily_loop_config.copy.invalid_config
		return
	_case_runtime = EmergentRegistry.open(catalog)
	_case_copy = EmergentCopy.load_config()
	if not _case_runtime.get("success",false) or _case_copy.is_empty() or CaseTransport.load_config().is_empty():
		content_error = "问卜案例配置无效。"
		return
	if staged: await get_tree().process_frame
	_divination = DivinationSession.new(catalog, content)
	dialogue_provider = MockProvider.new()
	dialogue_provider.configure(catalog.topics + content.topics)
	shop_config = Shop.load_config()
	people_config = People.load_config()
	var generation_json := JSON.new()
	if generation_json.parse(FileAccess.get_file_as_string("res://data/people/generation.json")) == OK and generation_json.data is Dictionary:
		var configured: Dictionary = generation_json.data
		if configured.get("role_hints") is Array and not configured.role_hints.is_empty() and configured.role_hints.size() <= 30 and configured.role_hints.all(func(value: Variant) -> bool: return value is String and not value.is_empty() and value.length() <= 24):
			_generation_role_hints = configured.role_hints.duplicate()
		if configured.get("enabled") is bool and (configured.get("concurrency") is float or configured.get("concurrency") is int):
			generation_config.enabled = configured.get("enabled",true)
			for field: String in ["concurrency","ready_target","new_people_per_day","max_attempts_per_day","min_lead_minutes","arrival_spacing_minutes"]:
				if configured.get(field) is float or configured.get(field) is int:
					generation_config[field] = int(configured[field])
	generation_config.concurrency = clampi(int(generation_config.concurrency),1,3)
	generation_config.ready_target = clampi(int(generation_config.ready_target),1,12)
	generation_config.new_people_per_day = clampi(int(generation_config.new_people_per_day),1,20)
	generation_config.max_attempts_per_day = clampi(int(generation_config.max_attempts_per_day),1,40)
	generation_config.min_lead_minutes = clampi(int(generation_config.min_lead_minutes),15,180)
	generation_config.arrival_spacing_minutes = clampi(int(generation_config.arrival_spacing_minutes),15,120)
	_generation_enabled = generation_config.enabled
	_generation_concurrency = generation_config.concurrency
	if not OS.get_environment("MAGIC_GATEWAY_URL").is_empty():
		_gateway_url = OS.get_environment("MAGIC_GATEWAY_URL")
		_gateway_token = OS.get_environment("MAGIC_GATEWAY_TOKEN")
		dialogue_provider = load(HTTP_PROVIDER_PATH).new()
		dialogue_provider.configure(self, catalog.topics + content.topics)
	_reset_people_generator()
	_reset_case_generator()
	_modelscope_config = ModelScopeGameplay.load_config()
	if PublicWeb.modelscope_ai_enabled() and not _modelscope_config.is_empty():
		_modelscope_dialogue = load(MODELSCOPE_PROVIDER_PATH).new()
		_modelscope_dialogue.configure(self)
		_modelscope_dialogue.availability_changed.connect(func(_available: bool) -> void: modelscope_availability_changed.emit())
		_modelscope_dialogue.status_changed.connect(func() -> void: modelscope_status_changed.emit(modelscope_settings_status()))
		refresh_modelscope_availability()

## Engine and verification snapshot. UI must use player_snapshot and divination_view.
func snapshot() -> Dictionary:
	return state.duplicate(true)

func player_snapshot() -> Dictionary:
	var visible := state.duplicate(false)
	visible.erase("divination")
	visible.erase("processed_actions")
	visible.erase("people")
	visible.erase("daily_loop")
	visible.erase("story")
	visible = visible.duplicate(true)
	for visit: Dictionary in visible.get("visits",[]):
		visit["dialogue"] = CaseEcho.filter_dialogue(state,str(visit.visit_id),visit.get("dialogue",[]))
	return visible

func commission_view() -> Dictionary:
	var view := CommissionFlow.public_view(state,shop_config,CommissionFlow.load_config())
	if view.get("enabled",false):
		var greeting := _modelscope_opening(str(view.visit_id))
		if not greeting.is_empty():
			view.opening = greeting+"\n"+str(view.opening)
	return view

func case_echo_view(visit_id: String = "") -> Dictionary:
	var id := str(state.get("active_visit_id","")) if visit_id.is_empty() else visit_id
	return CaseEcho.public_view(state,id,_divination.definitions_for(state) if _divination != null else {})

func daily_loop_view() -> Dictionary:
	var view := DailyLoop.public_view(state,daily_loop_config)
	if _modelscope_dialogue != null and not view.get("letters",[]).is_empty():
		var copy: Dictionary = {}
		for receipt: Dictionary in state.processed_actions.values():
			if receipt.get("success",false) and receipt.get("action_type") in ["next_day","read_morning_letters"]:
				var replacements: Variant = receipt.result.get("modelscope_letters",{})
				if replacements is Dictionary:
					copy.merge(replacements,true)
		for row: Dictionary in view.letters:
			var text: Variant = copy.get(_modelscope_letter_key(row))
			if text is String and not text.strip_edges().is_empty() and text.length() <= int(_modelscope_config.reply_max_chars):
				row.text = text
	if _divination != null:
		for guest: Dictionary in view.get("queue",[]):
			guest.opening = _divination.opening_text_for_display(guest.npc_id,guest.opening)
	return view

func next_guest_portrait_view() -> Dictionary:
	# Read-only UI preparation from committed reservations. No case definition,
	# facts, testimony or future outcome is part of this visual projection.
	if state.is_empty(): return {}
	if not _sequential():
		var queue: Array = people_view().get("queue",[])
		if queue.is_empty(): return {}
		return {"npc_id":str(queue[0].npc_id),"appearance":queue[0].appearance.duplicate(true)}
	var id := DailyLoop.next_arrival(state)
	if id.is_empty(): return {}
	var npc_id := str(state.people.arrivals[id].npc_id)
	var profile: Dictionary = state.people.profiles[npc_id]
	return {"npc_id":npc_id,"appearance":Appearance.for_display(profile.get("appearance",{}),npc_id)}

func story_view() -> Dictionary:
	var view: Dictionary = StoryProgress.public_view(state,story_config)
	for row: Dictionary in view.get("notes",[]):
		row["read"] = state.get("processed_actions",{}).has("r4_note_"+str(state.get("save_id",""))+"_"+str(row.id))
	return view

func case_board_view() -> Dictionary:
	if state.is_empty() or _divination == null:
		return {"enabled":false}
	var visit := active_visit()
	var view: Dictionary = _divination.case_board_view(state,visit)
	var followup := _modelscope_followup_view(visit,view)
	if not followup.is_empty():
		view["followup"] = followup
	var receipt := "r4_guide_"+str(state.save_id)
	view["guide_receipt"] = receipt
	view["guide_dismissed"] = state.processed_actions.has(receipt)
	var order: Array = story_config.get("rules",{}).get("case_order",[])
	view["show_guide"] = not order.is_empty() and view.get("id") == str(order.front()) and state.processed_actions.values().any(func(row: Variant) -> bool: return row is Dictionary and row.get("action_type") == "new_game")
	return view

func pending_tarot_intro_receipt() -> String:
	var save_id := str(state.get("save_id",""))
	if save_id.is_empty(): return ""
	var receipt := "r4_tarot_intro_" + save_id.sha256_text()
	if state.processed_actions.has(receipt) or TarotReference.has_reveals(state): return ""
	return receipt

func tarot_collection_view() -> Array[Dictionary]:
	if state.is_empty() or _divination == null: return []
	var lessons := {}
	if not state.get("learning",{}).get("progress",{}).get("fiction",{}).get("runs",{}).is_empty():
		lessons = LearningStore.bundle(_divination.data).get("definitions",{})
	return TarotReference.collection(state,_divination.definitions_for(state),lessons,_divination.data.decks.tarot)

func modelscope_available() -> bool:
	return _modelscope_dialogue != null and not _modelscope_config.is_empty() and _modelscope_dialogue.is_available()

func refresh_modelscope_availability() -> void:
	if _modelscope_dialogue != null and _modelscope_dialogue.has_method("check_availability"):
		_modelscope_dialogue.call_deferred("check_availability")

func modelscope_commission_max_chars() -> int:
	return int(_modelscope_config.get("commission_max_chars",0))

func modelscope_copy() -> Dictionary:
	return _modelscope_config.get("copy",{})

func modelscope_followup_animation_seconds(characters: int) -> float:
	var animation: Dictionary = _modelscope_config.get("followup_animation",{})
	return minf(characters * float(animation.get("seconds_per_character",0.0)),float(animation.get("max_seconds",0.0)))

func modelscope_settings_status(fallback: String = "") -> String:
	var words := modelscope_copy()
	if words.is_empty():
		return fallback
	if modelscope_available():
		return str(words.settings_available)
	var reason: String = words.settings_reason_connection
	if _modelscope_dialogue != null and _modelscope_dialogue.has_method("availability_reason"):
		match _modelscope_dialogue.availability_reason():
			"AI_DISABLED":
				reason = words.settings_reason_missing
			"CHECKING":
				reason = words.settings_reason_checking
	return str(words.settings_unavailable).format({"reason": reason})

func _modelscope_followup_definition(visit: Dictionary) -> Dictionary:
	if visit.is_empty():
		return {}
	var case: Dictionary = state.divination.cases.get(visit.visit_id,{})
	var definition_id: String = str(case.get("board",{}).get("definition_id",""))
	var definition: Dictionary = _divination.case_definitions.get(definition_id,{})
	return definition.get("followup_clue",{})

func _modelscope_followup_view(visit: Dictionary, board_view: Dictionary) -> Dictionary:
	if _modelscope_dialogue == null or not board_view.get("enabled",false):
		return {}
	var clue := _modelscope_followup_definition(visit)
	if clue.is_empty():
		return {}
	var id := ModelScopeGameplay.followup_action_id(str(visit.visit_id))
	var receipt: Dictionary = state.processed_actions.get(id,{})
	var result: Dictionary = receipt.get("result",{})
	var used: bool = receipt.get("success",false) and receipt.get("action_type") == "set_free_question" and result.get("modelscope_followup") == true and result.get("visit_id") == visit.visit_id
	var found: bool = used and result.get("bonus_clue_id") == clue.clue_id
	var board: Dictionary = state.divination.cases[visit.visit_id].get("board",{})
	var available: bool = modelscope_available() and not used and board_view.get("phase") == "cards" and board.get("flipped_indices",[]).is_empty()
	if found:
		board_view.evidence.append({"id":clue.clue_id,"text":clue.statement,"kind":"testimony",
			"source":modelscope_copy().clue_source,"slot_ids":[],"bonus":true})
	return {"available":available,"used":used,"found":found,"action_id":id,
		"reply_text":str(result.get("reply_text","")) if used else "","limit":int(_modelscope_config.followup_max_chars)}

func _modelscope_person(snapshot_state: Dictionary, npc_id: String) -> Dictionary:
	var profile: Dictionary = snapshot_state.get("people",{}).get("profiles",{}).get(npc_id,{})
	if profile.is_empty():
		return {}
	var persona := People.model_persona(snapshot_state.people,npc_id)
	persona["name"] = str(profile.get("name",""))
	persona["role"] = str(profile.get("role",""))
	return persona

func _modelscope_request(body: Dictionary) -> Dictionary:
	if body.is_empty() or not modelscope_available():
		return {}
	return await _modelscope_dialogue.request_reply(body)

func _modelscope_ask(body: Dictionary) -> Dictionary:
	return ModelScopeGameplay.approve(await _modelscope_request(body),body,int(_modelscope_config.reply_max_chars))

func _modelscope_collect(key: String, body: Dictionary, output: Dictionary) -> void:
	output[key] = await _modelscope_ask(body)

func _modelscope_state_matches(save_id: String, version: int) -> bool:
	return not state.is_empty() and state.save_id == save_id and state.state_version == version

func _modelscope_followup_action(action: Dictionary) -> Dictionary:
	var preliminary := _preflight(action)
	if not preliminary.is_empty():
		return preliminary
	var view := case_board_view()
	var followup: Dictionary = view.get("followup",{})
	var words := modelscope_copy()
	if not followup.get("available",false) or action.action_id != followup.action_id:
		return _fail("FOLLOWUP_UNAVAILABLE",str(words.get("followup_unavailable","")))
	var text: Variant = action.get("text")
	if not text is String or text.strip_edges().is_empty() or text.length() > followup.limit:
		return _fail("INVALID_INPUT",str(words.invalid_input))
	var visit := active_visit()
	var clue := _modelscope_followup_definition(visit)
	var body := ModelScopeGameplay.request("followup",_modelscope_person(state,str(visit.npc_id)),text.strip_edges(),
		str(view.id),str(visit.visit_id),{"clue_id":clue.clue_id,"dialogue":visit.dialogue,"evidence":view.get("evidence",[])})
	var save_id: String = state.save_id
	var version: int = state.state_version
	_provider_pending = true
	var envelope := await _modelscope_request(body)
	_provider_pending = false
	if not _modelscope_state_matches(save_id,version):
		return _fail("STALE_VERSION",str(words.followup_unavailable))
	var reply_limit := int(_modelscope_config.reply_max_chars)
	var reply := ModelScopeGameplay.approve(envelope,body,reply_limit)
	if reply.is_empty():
		var retry_code: String = load(MODELSCOPE_PROVIDER_PATH).FOLLOWUP_RETRY
		var failure := _fail(retry_code,str(words.followup_retry))
		var fallback: Variant = envelope.get("fallback_text")
		if envelope.get("ok") == false and envelope.get("reason") == retry_code and fallback is String:
			failure["followup_fallback"] = fallback.strip_edges().left(reply_limit).strip_edges()
		return failure
	var clue_ids: Array = reply.clue_ids
	var result := {"visit_id":visit.visit_id,"modelscope_followup":true,"reply_text":reply.reply_text,"bonus_clue_id":str(clue_ids.front()) if not clue_ids.is_empty() else ""}
	return _commit(state.duplicate(true),action,str(words.followup_saved if clue_ids.is_empty() else words.clue_found),result)

func _modelscope_returning_request(candidate: Dictionary, visit: Dictionary) -> Dictionary:
	var previous: Dictionary = {}
	for row: Dictionary in state.visits:
		if row.npc_id != visit.npc_id or row.phase != "ended":
			continue
		var prior_case: Dictionary = state.divination.cases.get(row.visit_id,{})
		if not prior_case.get("board",{}).get("closure",{}).is_empty():
			previous = row
	if previous.is_empty():
		return {}
	var case: Dictionary = state.divination.cases.get(previous.visit_id,{})
	var history := Memory.dialogue_context(state.people,str(visit.npc_id),30).filter(
		func(row: Dictionary) -> bool: return row.visit_id == previous.visit_id and row.kind in ["feedback","statement"])
	var board: Dictionary = case.get("board",{})
	var definition := CaseSchema.definition_for_board(board,_divination.definitions_for(state))
	var advice_id: String = str(board.get("closure",{}).get("advice_id",""))
	for advice: Dictionary in definition.get("advice",[]):
		if advice.id == advice_id:
			history.append({"kind":"statement","audience":"both","memory_id":str(previous.visit_id)+":advice",
				"text":str(modelscope_copy().advice_memory).format({"text":advice.text})})
			break
	var original := CaseEcho.matching_report(state,str(previous.visit_id))
	if not original.is_empty() and not history.any(func(row: Dictionary) -> bool: return row.get("kind") == "feedback"):
		history.append({"kind":"feedback","audience":"both","text":str(original.text),"memory_id":str(original.feedback_id)})
	return ModelScopeGameplay.request("returning_guest",_modelscope_person(candidate,str(visit.npc_id)),
		str(modelscope_copy().greeting_prompt),str(candidate.divination.cases[visit.visit_id].case_id),str(visit.visit_id),{"memories":history})

func _modelscope_letter_key(letter: Dictionary) -> String:
	if letter.get("kind") == "shopping":
		return "shopping:" + str(letter.visit_id)
	return str(letter.get("feedback_id",""))

func _modelscope_letter_requests(candidate: Dictionary, delivered: Array, include_shopping: bool) -> Dictionary:
	var letters: Dictionary = {}
	for letter: Dictionary in delivered:
		if not letter.has("feedback_id"):
			continue
		for case: Dictionary in candidate.divination.cases.values():
			var visit_id := str(case.visit_id)
			var report := CaseEcho.matching_report(candidate,visit_id)
			if report.get("feedback_id") != letter.feedback_id or report.get("text") != letter.text:
				continue
			# Acknowledging a letter already visible in the inbox keeps its saved presentation.
			if CaseEcho.matching_report(state,visit_id).get("feedback_id") != letter.feedback_id:
				letters[_modelscope_letter_key(letter)] = {"visit_id":visit_id,"text":report.text}
			break
	if include_shopping:
		var template: String = daily_loop_config.copy.shopping_letter
		var already_visible: Dictionary = {}
		for letter: Dictionary in CommissionFlow.letters_view(state,template):
			already_visible[letter.visit_id] = true
		for letter: Dictionary in CommissionFlow.letters_view(candidate,template):
			if not already_visible.has(letter.visit_id):
				letters[_modelscope_letter_key(letter)] = letter
	var requests: Dictionary = {}
	for id: String in letters:
		var letter: Dictionary = letters[id]
		var case: Dictionary = candidate.divination.cases.get(letter.visit_id,{})
		var text := str(letter.text)
		if case.is_empty() or text.length() > int(_modelscope_config.reply_max_chars):
			continue
		requests[id] = ModelScopeGameplay.request("letter_polish",
			_modelscope_person(candidate,str(case.npc_id)),str(modelscope_copy().letter_prompt),
			str(case.case_id),str(letter.visit_id),{"letter_text":text})
	return requests

func _modelscope_daily_action(action: Dictionary) -> Dictionary:
	var preliminary := _preflight(action)
	if not preliminary.is_empty():
		return preliminary
	var prepared := _prepare_next_day() if action.type == "next_day" else _prepare_daily_action(action)
	if not prepared.success:
		return prepared
	var candidate: Dictionary = prepared.candidate
	var save_id: String = state.save_id
	var version: int = state.state_version
	_provider_pending = true
	if action.type == "next_customer":
		var visit := _candidate_visit(candidate)
		var reply := await _modelscope_ask(_modelscope_returning_request(candidate,visit))
		if not reply.is_empty():
			prepared.result["modelscope_opening"] = reply.reply_text
	else:
		var requests := _modelscope_letter_requests(candidate,prepared.letters,action.type=="next_day" and _sequential())
		var replies: Dictionary = {}
		for id: String in requests:
			_modelscope_collect(id,requests[id],replies)
		while replies.size() < requests.size():
			await get_tree().process_frame
		var polished: Dictionary = {}
		for id: String in replies:
			if replies[id].get("intent") == "polish_letter":
				polished[id] = replies[id].reply_text
		if not polished.is_empty():
			prepared.result["modelscope_letters"] = polished
	_provider_pending = false
	if not _modelscope_state_matches(save_id,version):
		return _fail("STALE_VERSION",str(modelscope_copy().offline))
	return _finish_daily_action(action,prepared)

func _modelscope_commission_request(visit: Dictionary, text: String) -> Dictionary:
	if not modelscope_available() or text.length() > int(_modelscope_config.commission_max_chars) or visit.is_empty():
		return {}
	var view := commission_view()
	if not view.get("enabled",false) or view.get("kind") != "shopping" or view.get("completed",false):
		return {}
	var id := str(visit.visit_id)
	return ModelScopeGameplay.request("commission_chat",_modelscope_person(state,str(visit.npc_id)),
		text,str(state.divination.cases[id].case_id),id,
		{"item_ids":view.get("items",[]).map(func(item: Dictionary) -> String: return str(item.item_id)),
		 "dialogue":visit.dialogue})

func _modelscope_commission_open(action: Dictionary) -> Dictionary:
	var preliminary := _preflight(action)
	if not preliminary.is_empty():
		return preliminary
	var visit := active_visit()
	var view := commission_view()
	var id: String = str(visit.get("visit_id",""))
	if not view.get("enabled",false) or id.is_empty() or action.get("commission_visit_id") != id \
			or action.get("commission_choice_id") != "chat" or action.get("enabled") != free_question_enabled() \
			or action.action_id != CommissionFlow.action_id(str(state.save_id),id,"chat"):
		return _set_free_question(action)
	var body := _modelscope_commission_request(visit,str(modelscope_copy().commission_prompt))
	var save_id: String = state.save_id
	var version: int = state.state_version
	_provider_pending = true
	var reply := await _modelscope_ask(body)
	_provider_pending = false
	if not _modelscope_state_matches(save_id,version):
		return _fail("STALE_VERSION",str(modelscope_copy().offline))
	return _set_free_question(action,reply)

func _modelscope_opening(visit_id: String) -> String:
	if _modelscope_dialogue != null:
		for receipt: Dictionary in state.processed_actions.values():
			if receipt.get("action_type") == "next_customer" and receipt.get("success",false) and receipt.result.get("visit_id") == visit_id:
				return str(receipt.result.get("modelscope_opening",""))
	return ""

func free_question_enabled() -> bool:
	return bool(state.get("divination",{}).get("settings",{}).get("free_question",false))

func _case_configuration_valid() -> bool:
	return _divination != null and not CaseEcho.load_config().is_empty() and not BirthIdentityCopy.load_config().is_empty() and not StoryContent.load_config().is_empty() and not CaseSchema.load_rules().is_empty() and not CaseSchema.load_all(_divination.data).is_empty()

func _story_enabled() -> bool:
	return _sequential() and bool(_divination.board_config.get("enabled",false)) and bool(story_config.get("rules",{}).get("enabled",false))

func _sequential() -> bool:
	return DailyLoop.enabled(daily_loop_config)

func people_view() -> Dictionary:
	var view := PeopleBridge.public_view(state) if not state.is_empty() else {}
	if not view.is_empty():
		var day := floori(float(state.get("clock_minutes",0))/1440.0)
		var weather := People.weather_for_day(state,day,people_config)
		if not weather.is_empty():
			view["day"] = view.get("day",{}).duplicate(true)
			view.day["weather"] = weather
	return view

func departure_risk(minutes: int) -> int:
	if _sequential():
		return 0
	if minutes <= 0 or state.is_empty():
		return 0
	var until := int(state.clock_minutes) + minutes
	var count := 0
	for row: Dictionary in state.get("people",{}).get("arrivals",{}).values():
		if row.get("state") in ["queued","outside"] and int(row.get("deadline",-1)) <= until:
			count += 1
	return count

func contact_invitation() -> Dictionary:
	return PeopleBridge.contact_invitation(state,people_config) if not state.is_empty() else {}

func shop_view() -> Dictionary:
	return Shop.view(state, shop_config, people_config) if not state.is_empty() else {}

func provider_status() -> Dictionary:
	return dialogue_provider.status() if dialogue_provider.has_method("status") else {"mode": "offline", "reason": "本地对话"}

func learning_debug_enabled() -> bool:
	return _divination != null and bool(_divination.learning_config.get("debug_instant_learning",false))

func configure_network(url: String, token: String) -> void:
	if preload("res://scripts/core/public_web.gd").active(): url = ""; token = ""
	cancel_dialogue()
	_api_url = ""
	_api_model = ""
	_api_key = ""
	_gateway_url = url.strip_edges()
	_gateway_token = token
	if url.strip_edges().is_empty():
		dialogue_provider = MockProvider.new()
		dialogue_provider.configure(_divination.data.topics + content.topics)
	else:
		dialogue_provider = load(HTTP_PROVIDER_PATH).new()
		dialogue_provider.configure(self, _divination.data.topics + content.topics, url, token)
	_reset_people_generator()
	_reset_case_generator()
	state_changed.emit()

func connection_settings() -> Dictionary:
	return {"url":_api_url,"model":_api_model,"key_set":not _api_key.is_empty()}

func preview_api_url(url: String) -> Dictionary:
	return ApiEndpoint.normalize_chat_url(url)

func configure_api(url: String, model: String, api_key: String) -> Dictionary:
	if preload("res://scripts/core/public_web.gd").active(): url = ""; model = ""; api_key = ""
	var normalized := preview_api_url(url)
	if not normalized.success:
		return normalized
	url = normalized.url
	model = model.strip_edges().trim_suffix("\\").strip_edges()
	for suffix: String in ["（推荐）","(推荐)","（recommended）","(recommended)"]:
		model = model.trim_suffix(suffix).strip_edges()
	api_key = api_key.strip_edges()
	if model.contains("\n") or model.contains("\r") or api_key.contains("\n") or api_key.contains("\r") or url.contains("\n") or url.contains("\r") or url.contains(" ") or url.contains("@") or url.contains("?") or url.contains("#"):
		return {"success":false,"message":"接口地址、模型名称和密钥中不能夹带换行或额外内容。"}
	if not url.is_empty() and (model.is_empty() or (api_key.is_empty() and (_api_key.is_empty() or url != _api_url))):
		return {"success":false,"message":"请填写模型名称和 API Key。"}
	cancel_dialogue()
	_api_key = api_key if not api_key.is_empty() else (_api_key if url == _api_url else "")
	_api_url = url
	_api_model = model
	if url.is_empty():
		_api_key = ""
		configure_network("", "")
	else:
		_gateway_url = ""
		_gateway_token = ""
		dialogue_provider = load(HTTP_PROVIDER_PATH).new()
		dialogue_provider.configure_api(self,_divination.data.topics + content.topics,url,model,_api_key)
		_reset_people_generator()
		_reset_case_generator()
		state_changed.emit()
	return {"success":true,"message":"设置好了。"}

func people_generation_settings() -> Dictionary:
	return {"enabled":_generation_enabled,"concurrency":_generation_concurrency}

func set_people_generation_options(enabled: bool, concurrency: int = 2) -> void:
	_generation_enabled = enabled
	_generation_concurrency = clampi(concurrency, 1, 3)
	_reset_people_generator()
	_reset_case_generator()
	state_changed.emit()

func _reset_people_generator() -> void:
	_generation_epoch += 1
	if people_generator != null:
		if people_generator.has_method("shutdown"):
			people_generator.shutdown()
		else:
			people_generator.cancel_all()
	people_generator = null
	_generation_jobs.clear()
	_generation_ready.clear()
	_generation_retry_at = 0
	_generation_network_retry_at = 0
	_generation_notice = ""
	if not _generation_enabled or _sequential():
		return
	if _api_url.is_empty() and _gateway_url.is_empty():
		return
	people_generator = load(PERSON_PROVIDER_PATH).new()
	if not _api_url.is_empty():
		people_generator.configure(self,_api_url,_api_model,_api_key,_generation_concurrency)
	else:
		people_generator.configure_gateway(self,_gateway_url,_gateway_token,_generation_concurrency)
	people_generator.job_ready.connect(_person_ready)
	people_generator.job_failed.connect(_person_failed)

func people_generation_status() -> Dictionary:
	var ready_count := 0
	var upcoming := {}
	for arrival: Dictionary in state.get("people",{}).get("arrivals",{}).values():
		if arrival.get("state") in ["planned","queued","in_service"]:
			upcoming[arrival.npc_id] = true
	for profile: Dictionary in state.get("people",{}).get("profiles",{}).values():
		if profile.get("generation_member") == "person" and not profile.get("met",false) and upcoming.has(profile.npc_id):
			ready_count += 1
	return {"enabled":_generation_enabled,"configured":people_generator != null,"pending":_generation_jobs.size(),"ready":ready_count,
		"awaiting_commit":_generation_ready.size(),"concurrency":_generation_concurrency,"notice":_generation_notice}

func _generation_job_current(job_id: String, token: String) -> bool:
	var job: Dictionary = _generation_jobs.get(job_id,{})
	return not state.is_empty() and not job.is_empty() and job.get("token")==token and job.get("save_id")==state.save_id and token=="%s:%d" % [state.save_id,_generation_epoch]

func _person_ready(job_id: String, token: String, bundle: Dictionary, provenance: Dictionary) -> void:
	if not _generation_job_current(job_id,token):
		return
	if _generation_ready.any(func(row: Dictionary)->bool:return row.job_id==job_id):
		return
	var job: Dictionary = _generation_jobs[job_id]
	if job.get("birth_policy_version")==1:
		var pair := GeneratedPerson.validate_birth_identities(job.get("birth_identities",{}))
		if pair.is_empty() or GeneratedPerson.validate_draft(bundle,{"birth_identities":pair,"identity_hash":GeneratedPerson.identity_hash(pair)}).is_empty():
			_person_failed(job_id,token,"INVALID_BUNDLE")
			return
		if job.get("fallback_used",false) and provenance.get("source")!="offline":
			return
	_generation_ready.append({"job_id":job_id,"token":token,"bundle":bundle.duplicate(true),"provenance":provenance.duplicate(true)})

func _person_failed(job_id: String, token: String, code: String) -> void:
	if not _generation_job_current(job_id,token):
		return
	if code=="CANCELLED":
		_generation_jobs.erase(job_id)
		_generation_ready = _generation_ready.filter(func(row:Dictionary)->bool:return row.job_id!=job_id)
		return
	if _generation_ready.any(func(row: Dictionary)->bool:return row.job_id==job_id):
		return
	var job: Dictionary = _generation_jobs[job_id]
	if job.get("birth_policy_version")==1 and not job.get("fallback_used",false) and code not in ["CANCELLED","INVALID_CONTEXT","INVALID_OR_DUPLICATE_JOB"]:
		var pair := GeneratedPerson.validate_birth_identities(job.get("birth_identities",{}))
		if not pair.is_empty():
			var bundle := GeneratedPerson.offline_bundle_for_identities(job_id,pair)
			var provenance := GeneratedPerson.offline_provenance_for_identities(job_id,pair)
			if not bundle.is_empty() and not provenance.is_empty():
				job["fallback_used"] = true
				_person_ready(job_id,token,bundle,provenance)
				return
	_generation_jobs.erase(job_id)
	# A rejected setting is not a rate-limit or an outage. Discard that draft
	# and refill its slot promptly with a new job, within the daily attempt
	# budget. Existing network backoff must not be shortened by a later veto.
	var delay := 1000 if code in ["INVALID_BUNDLE","REVIEW_REJECTED","ADMISSION_REJECTED","INVALID_RESPONSE"] else 30000
	_generation_network_retry_at = maxi(_generation_network_retry_at,Time.get_ticks_msec()+delay)
	_generation_notice = "新来客还没准备好，稍后再试。现有来客照常接待。"

func pump_background_people(ui_busy: bool = false, force: bool = false) -> void:
	if _sequential():
		return
	# The main UI calls this heartbeat; headless rule tests never start network
	# work implicitly. Job results wait until no foreground action is committing.
	if people_generator == null or state.is_empty():
		return
	var now := Time.get_ticks_msec()
	var foreground := ui_busy or _provider_pending
	people_generator.set_dialogue_busy(foreground)
	if not force and now - _generation_last_pump < 250:
		return
	_generation_last_pump = now
	if foreground:
		return
	if not _generation_ready.is_empty() and now >= _generation_retry_at:
		_admit_next_person()
	if now < _generation_retry_at:
		return
	if now < _generation_network_retry_at:
		return
	var status := people_generation_status()
	var desired := int(generation_config.ready_target) - int(status.ready) - _generation_jobs.size()
	desired = mini(desired, _generation_slots().size() - _generation_jobs.size())
	var planned_today := 0
	var day := floori(float(state.clock_minutes) / 1440.0)
	for row: Dictionary in state.people.get("generated_people",{}).values():
		if floori(float(row.get("created_at",row.get("at",0))) / 1440.0) == day:
			planned_today += 1
	desired = mini(desired, int(generation_config.new_people_per_day) - planned_today - _generation_jobs.size())
	var attempt_key := "%s:%d" % [state.save_id,day]
	desired = mini(desired,int(generation_config.max_attempts_per_day)-int(_generation_attempts.get(attempt_key,0)))
	for index in range(maxi(0,desired)):
		var job_id := make_id("person")
		var token := "%s:%d" % [state.save_id,_generation_epoch]
		var avoid_names: Array = []
		for profile: Dictionary in state.people.profiles.values():
			avoid_names.append(str(profile.name))
		for pending: Dictionary in _generation_jobs.values():
			for record: Variant in pending.get("birth_identities",{}).values():
				if record is Dictionary and record.get("name") is String:
					avoid_names.append(record.name)
		var themes := ["日常工作里的一个取舍", "邻里之间的一次小约定", "搬家整理时放不下的一件事", "想和熟人商量却迟迟没开口的事"]
		var theme: String = themes[_generation_sequence % themes.size()]
		var role_hint: String = _generation_role_hints[_generation_sequence % _generation_role_hints.size()]
		var context := {"generation_id":job_id,"avoid_names":avoid_names,"theme_hint":"%s。职业可以参考%s或相近工作，写出这一行自己的日常细节，不要统一成快递驿站或旧友写信。" % [theme,role_hint]}
		var job := {"token":token,"save_id":state.save_id}
		if state.people.get("birth_identity_version")==1:
			var ids := GeneratedPerson._ids(job_id)
			var configured_birth: Variant = people_config.get("birth_identity",{})
			if not configured_birth is Dictionary or configured_birth.is_empty() or not BirthIdentity.config_valid(configured_birth):
				continue
			var birth_config: Dictionary = configured_birth
			var person := BirthIdentity.propose({"save_id":state.save_id,"seed":state.people.seed,"npc_id":ids.npc_id},birth_config,avoid_names)
			if person.is_empty():
				continue
			var contact := BirthIdentity.propose({"save_id":state.save_id,"seed":state.people.seed,"npc_id":ids.contact_id},birth_config,avoid_names+[person.name])
			var pair := GeneratedPerson.validate_birth_identities({"person":person,"contact":contact})
			if pair.is_empty():
				continue
			job["birth_policy_version"] = 1
			job["birth_identities"] = pair.duplicate(true)
			context["birth_identities"] = pair.duplicate(true)
			context["identity_hash"] = GeneratedPerson.identity_hash(pair)
		_generation_jobs[job_id] = job
		if not people_generator.enqueue(job_id,context,token):
			if job.get("birth_policy_version")==1:
				_person_failed(job_id,token,"NOT_CONFIGURED")
			else:
				_generation_jobs.erase(job_id)
		else:
			_generation_attempts[attempt_key] = int(_generation_attempts.get(attempt_key,0))+1
			_generation_sequence += 1

func _admit_next_person() -> void:
	if _web_command_locked or _web_pending_publish.is_valid(): return
	var row: Dictionary = _generation_ready[0]
	if not _generation_jobs.has(row.job_id) or _generation_jobs[row.job_id].token != row.token or _generation_jobs[row.job_id].save_id != state.save_id:
		_generation_ready.pop_front()
		return
	var slots := _generation_slots()
	if slots.is_empty():
		# A reviewed draft may wait for a later day, but cannot create traffic.
		return
	var action := {"type":"admit_generated_person","action_id":"admit_" + str(row.job_id),"job_id":row.job_id,"slot_id":slots[0]}
	# This internal action has no network await; admission stays atomic with
	# foreground actions while using the same authorized async command boundary.
	var committed: Dictionary = await execute_action_async(action)
	if not committed.success:
		if committed.get("error_code") == "ADMISSION_REJECTED":
			_generation_ready.pop_front()
			_person_failed(row.job_id,row.token,"ADMISSION_REJECTED")
			return
		_generation_retry_at = Time.get_ticks_msec() + 3000
		_generation_notice = "新来客尚未保存，稍后重试；店铺进度没有改变。"
		return
	_generation_ready.pop_front()
	_generation_jobs.erase(row.job_id)
	_generation_notice = "新来客已经约好到店时间，可以在候客簿中留意。"

func _generation_slots() -> Array[String]:
	var slots: Array[String] = []
	var people: Dictionary = state.get("people", {})
	for id: String in people.get("arrivals", {}):
		var arrival: Dictionary = people.arrivals[id]
		if GeneratedPerson._slot_available(people, id, int(arrival.get("at", -1))):
			slots.append(id)
	slots.sort_custom(func(a: String, b: String) -> bool:
		var first: int = people.arrivals[a].at
		var second: int = people.arrivals[b].at
		return first < second if first != second else a < b)
	return slots

func _admit_generated_person(action: Dictionary) -> Dictionary:
	var job_id: String = str(action.get("job_id", ""))
	var slot_id: String = str(action.get("slot_id", ""))
	var job: Dictionary = _generation_jobs.get(job_id, {})
	if not _generation_job_current(job_id,str(job.get("token",""))):
		return _fail("ADMISSION_REJECTED","BIRTH_IDENTITY_SOURCE_INVALID")
	var ready: Dictionary = {}
	for row: Dictionary in _generation_ready:
		if row.job_id == job_id and row.token == job.get("token") and job.get("save_id") == state.save_id:
			ready = row
			break
	if ready.is_empty() or slot_id.is_empty() or not state.people.arrivals.has(slot_id):
		return _fail("ADMISSION_REJECTED", "人物草稿或审核来源无效。")
	var candidate := state.duplicate(true)
	var expected := {}
	if candidate.people.get("birth_identity_version")==1 or job.has("birth_policy_version"):
		if job.get("birth_policy_version")!=1:
			return _fail("ADMISSION_REJECTED","BIRTH_IDENTITY_SOURCE_INVALID")
		expected = GeneratedPerson.validate_birth_identities(job.get("birth_identities",{}))
		if expected.is_empty():
			return _fail("ADMISSION_REJECTED","BIRTH_IDENTITY_SOURCE_INVALID")
	var applied := GeneratedPerson.apply(candidate.people, people_config, job_id, ready.bundle, ready.provenance, int(candidate.people.arrivals[slot_id].at), slot_id, expected)
	if not applied.get("success", false):
		return _fail("ADMISSION_REJECTED", applied.get("message", ""))
	var committed := _commit(candidate, action, "一位新来客已经约好到店时间。", applied)
	if committed.success:
		_sync_generated_catalog()
	return committed

func _sync_generated_catalog() -> void:
	if _divination == null:
		return
	if state.is_empty():
		var empty := DivinationSession.new(_divination._base_catalog.duplicate(true),content)
		empty.board_config = _divination.board_config.duplicate(true)
		_publish_case_session(empty)
		return
	var prepared := _divination.candidate_for(state)
	if prepared.get("success",false):
		_publish_case_session(prepared.session)

func ledger_view() -> Array:
	return (state.get("shop", {}).get("ledger", []) + state.get("divination", {}).get("ledger", [])).duplicate(true)

func cancel_dialogue() -> void:
	if _modelscope_talk_active:
		_modelscope_talk_cancelled = true
		if _modelscope_dialogue.has_method("cancel_dialogue"):
			_modelscope_dialogue.cancel_dialogue()
		return
	if dialogue_provider.has_method("cancel"):
		dialogue_provider.cancel()

func divination_view(visit_id: String = "") -> Dictionary:
	for visit: Dictionary in state.get("visits", []):
		if visit.visit_id == (state.active_visit_id if visit_id.is_empty() else visit_id):
			var projected := DivinationView.project(_divination, state, visit)
			if projected.get("guest") is Dictionary:
				var profile: Dictionary = state.get("people",{}).get("profiles",{}).get(visit.npc_id,{})
				if not profile.is_empty(): projected.guest.merge(Nationality.public_metadata(profile))
				projected.guest["appearance"] = Appearance.for_display(state.get("people",{}).get("profiles",{}).get(visit.npc_id,{}).get("appearance",{}),str(visit.npc_id))
				projected.guest["mood"] = DialoguePolicy.mood_from_turns(CaseEcho.filter_dialogue(state,str(visit.visit_id),visit.get("dialogue",[])))
			return projected
	return {}

## Player-facing next questions. Model text stays with its successful dialogue
## action and visit; newly unlocked directions can fill any remaining buttons.
func conversation_questions() -> Array:
	var visit := active_visit()
	if visit.is_empty():
		return []
	var case: Dictionary = state.divination.cases[visit.visit_id]
	var context := _question_context(state,visit)
	var generated: Array = DialoguePolicy.parse_questions(visit.get("followup_questions",[]),context)
	var result: Array = []
	var seen := {}
	for row: Dictionary in generated:
		result.append({"topic_id":row.topic_id,"label":row.text,"enabled":true,"generated":true})
		seen[row.topic_id] = true
	var latest: Dictionary = state.processed_actions.get(visit.get("followup_action_id",""),{}).get("result",{})
	for row: Dictionary in context.question_topics:
		var topic: Dictionary = _divination.data.topic_index[row.topic_id]
		if topic.get("requires_clue","") in latest.get("clue_ids",[]) and not seen.has(row.topic_id):
			if result.size() >= 3:
				seen.erase(result.pop_back().topic_id)
			result.push_front({"topic_id":row.topic_id,"label":_question_label(row.label),"enabled":true,"generated":false})
			seen[row.topic_id] = true
			break
	var talked := {}
	for turn: Dictionary in case.conversation:
		talked[turn.intent] = true
	var local: Array = context.question_topics.duplicate(true)
	local.sort_custom(func(left: Dictionary,right: Dictionary) -> bool:
		var left_score := (10 if talked.has(left.topic_id) else 0) + (1 if left.topic_id.contains("birth") else 0)
		var right_score := (10 if talked.has(right.topic_id) else 0) + (1 if right.topic_id.contains("birth") else 0)
		return left_score < right_score)
	for row: Dictionary in local:
		if result.size() >= 3:
			break
		if not seen.has(row.topic_id):
			result.append({"topic_id":row.topic_id,"label":_question_label(row.label),"enabled":true,"generated":false})
			seen[row.topic_id] = true
	return result

func _question_label(label: String) -> String:
	if label == "核对侧门告示":
		return "能核对下入口告示吗？"
	if label == "征求出生资料":
		return "方便说说出生时间地点吗？"
	if label == "你提到的这位熟人，能聊聊吗？":
		return "能聊聊这位熟人吗？"
	if label == "你最放不下的是哪一处？":
		return "你最放不下什么？"
	if label == "能说说具体的经过吗？":
		return "能说说经过吗？"
	if label == "有没有能核对的依据？":
		return "有依据能核对吗？"
	return label

func _question_context(snapshot_state: Dictionary, visit: Dictionary) -> Dictionary:
	var case: Dictionary = snapshot_state.divination.cases[visit.visit_id]
	var allowed: Dictionary = _divination.talks(visit,case,int(snapshot_state.clock_minutes),snapshot_state)
	var choices: Array = []
	for id: String in _divination.data.cases[case.case_id].topic_ids:
		if allowed.has(id):
			choices.append({"topic_id":id,"label":str(_divination.data.topic_index[id].label)})
	var sources: Array = []
	var same_person: Array = snapshot_state.visits.filter(func(row: Dictionary) -> bool: return row.npc_id == visit.npc_id).slice(-5)
	for previous: Dictionary in same_person:
		for turn: Dictionary in CaseEcho.filter_dialogue(snapshot_state,str(previous.visit_id),previous.dialogue).slice(-20):
			if turn.speaker == "npc":
				sources.append({"source_id":"known_statement_"+str(sources.size()),"text":str(turn.text),"kind":"statement"})
		for clue: String in previous.clue_ids:
			if _divination.data.clues.has(clue):
				var disclosed: Dictionary = _divination.data.clues[clue].duplicate(true)
				disclosed.merge(_divination.case_clue_overrides(state,previous).get(clue,{}),true)
				sources.append({"source_id":"known_clue_"+clue,"text":str(disclosed.text),"kind":"clue"})
	var guardrails: Array = ["替你留了靠窗的位置","侧门","临时入口告示","另一处档案柜编号"]
	guardrails.append_array(GeneratedCases.private_anchors(case))
	return {"question_topics":choices,"sources":sources,"_guardrails":guardrails}

func divination_study() -> Array:
	return DivinationView.study(_divination, state)

func divination_guests() -> Array:
	if _divination == null:
		return []
	var rows := _divination.guest_options(state)
	var day := floori(float(state.get("clock_minutes", 0)) / 1440.0)
	for row: Dictionary in rows:
		row.merge(_divination.guest_view(row.npc_id, row.case_id))
		row["visited_today"] = state.get("visits", []).any(func(visit: Dictionary) -> bool: return visit.npc_id == row.npc_id and int(visit.day) == day)
	return rows

## Trusted A/C handoffs. Consumers deduplicate proposals by their stable effect IDs.
func divination_feedback_queue() -> Array:
	return _divination.feedback_queue(state) if _divination != null else []

func divination_effects(recipient: String) -> Array:
	var results: Array = []
	for effect: Dictionary in state.get("divination", {}).get("effects", []):
		if effect.recipient == recipient:
			results.append(effect.duplicate(true))
	return results

func divination_demands() -> Array:
	var results: Array = []
	for case: Dictionary in state.get("divination", {}).get("cases", {}).values():
		if case.has("demand"):
			results.append(case.demand.duplicate(true))
	return results

func make_id(prefix: String = "action") -> String:
	return prefix + "_" + Crypto.new().generate_random_bytes(16).hex_encode()

func active_visit() -> Dictionary:
	if state.is_empty():
		return {}
	for visit: Dictionary in state.visits:
		if visit.visit_id == state.active_visit_id:
			var visible := visit.duplicate(true)
			visible.dialogue = CaseEcho.filter_dialogue(state,str(visit.visit_id),visit.get("dialogue",[]))
			var greeting := _modelscope_opening(str(visit.visit_id))
			if not greeting.is_empty() and not visible.dialogue.is_empty() and visible.dialogue.front().get("speaker") == "npc":
				var opening: Dictionary = visible.dialogue.front()
				opening.text = greeting+"\n"+str(opening.text)
			return visible
	return {}

func clock_text() -> String:
	if state.is_empty():
		return "尚未营业"
	var minute: int = int(state.clock_minutes) % 1440
	return "第 %d 天  %02d:%02d" % [int(state.clock_minutes / 1440) + 1, int(minute / 60), minute % 60]

## UI uses this coroutine-compatible entry. Mock returns immediately; HTTP may await.
func execute_action_async(action: Dictionary) -> Dictionary:
	if not SaveService.web_saves_enabled():
		return await _execute_action_async(action)
	if _web_command_locked:
		return _fail("BUSY",SaveService.web_save_message("sync_failed"))
	if not _web_pending_publish.is_valid() and not _web_save_barrier(action.get("type")):
		return await _execute_action_async(action)
	_web_command_locked = true
	var reply := await _execute_web_save_action(action)
	_web_command_locked = false
	return reply


func _web_save_barrier(kind: Variant) -> bool:
	return SaveService.web_checkpoint(kind) or kind in ["new_game","load_game","delete_game"]


func _execute_web_save_action(action: Dictionary) -> Dictionary:
	if _web_pending_publish.is_valid():
		var replay: bool = action.get("action_id") == _web_pending_id and action.get("type") == _web_pending_reply.get("action_type")
		var pending := _web_pending_reply
		if not await _publish_synchronized_checkpoint(): return _web_sync_failure()
		if replay:
			var response := pending.duplicate(true)
			response["replayed"] = true
			return response
		return _fail("STALE_VERSION",SaveService.web_save_message("checkpoint_applied"))
	if action.get("type") in ["new_game","load_game","delete_game"] and not await SaveService.flush_web_progress():
		return _web_sync_failure()
	var reply := await _execute_action_async(action)
	if reply.success and not await _publish_synchronized_checkpoint(): return _web_sync_failure()
	return reply


func flush_web_save_barrier() -> bool:
	if _web_command_locked: return false
	_web_command_locked = true
	var ok: bool = await SaveService.flush_web_progress()
	if ok: ok = await _publish_synchronized_checkpoint()
	_web_command_locked = false
	return ok


func _web_sync_failure() -> Dictionary:
	return _fail("SAVE_SYNC_FAILED",SaveService.web_save_message("sync_failed"))


func _stage_web_publication(action: Dictionary, reply: Dictionary, publish: Callable) -> void:
	_web_pending_id = str(action.get("action_id",""))
	_web_pending_reply = reply
	_web_pending_publish = publish


func _publish_synchronized_checkpoint() -> bool:
	if not await SaveService.synchronize_web_storage(): return false
	if _web_pending_publish.is_valid():
		var publish := _web_pending_publish
		_web_pending_publish = Callable()
		_web_pending_reply = {}
		_web_pending_id = ""
		publish.call()
	return true


func _execute_action_async(action: Dictionary) -> Dictionary:
	if _provider_pending:
		return _fail("BUSY", "正在等待对话回复，请稍候。")
	var kind: Variant = action.get("type","")
	if kind == "set_free_question" and action.get("modelscope_followup") == true:
		return await _modelscope_followup_action(action)
	var studio_daily: bool = kind in ["next_day","read_morning_letters","next_customer"]
	if modelscope_available():
		if studio_daily:
			return await _modelscope_daily_action(action)
		if kind == "set_free_question" and action.get("commission_kind") == "chat":
			return await _modelscope_commission_open(action)
	elif studio_daily:
		refresh_modelscope_availability()
	if kind != "talk":
		return execute_action(action)
	var preliminary: Dictionary = _preflight(action)
	if not preliminary.is_empty():
		return preliminary
	var prepared: Dictionary = _prepare_talk(action)
	if not prepared.success:
		return prepared
	var version: int = int(state.state_version)
	var save_id: String = state.save_id
	prepared.request["action_id"] = action.action_id
	prepared.request["request_id"] = make_id("request")
	_set_talk_pending(true)
	var online_reply: Dictionary = {}
	var active := active_visit()
	var active_id := str(active.get("visit_id",""))
	var online_request: Dictionary = {}
	if action.get("topic_id","").is_empty() and not active_id.is_empty() and state.processed_actions.has(CommissionFlow.action_id(save_id,active_id,"chat")):
		online_request = _modelscope_commission_request(active,prepared.input_text)
	if not online_request.is_empty():
		_modelscope_talk_active = true
		_modelscope_talk_cancelled = false
		online_reply = await _modelscope_ask(online_request)
		_modelscope_talk_active = false
		if _modelscope_talk_cancelled:
			_set_talk_pending(false)
			return _fail("CANCELLED",str(modelscope_copy().cancelled))
	var response: Variant
	if online_reply.is_empty():
		response = await dialogue_provider.request_reply(prepared.request)
	else:
		response = {"reply_text":online_reply.reply_text,"intent":"clarify","clue_ids":[],"error_code":"",
			"needs_clarification":true,"branch_id":"","mood":online_reply.mood}
	_set_talk_pending(false)
	if state.is_empty() or state.save_id != save_id or state.state_version != version:
		return _fail("STALE_VERSION", "对话期间状态已变化，请重新发送。")
	return _complete_talk(action, prepared.input_text, response,str(online_reply.get("item_id","")))

func _set_talk_pending(pending: bool) -> void:
	_provider_pending = pending
	if people_generator != null:
		people_generator.set_dialogue_busy(pending)

## Synchronous convenience for CLI tests/local mock; HTTP callers use async entry.
func execute_action(action: Dictionary) -> Dictionary:
	if _provider_pending:
		return _fail("BUSY", "正在等待对话回复，请稍候。")
	if not content_error.is_empty() or content.is_empty() or not _case_configuration_valid():
		return _fail("CONTENT_INVALID", _content_failure_message() + content_error)
	if not action.get("type") is String:
		return _fail("INVALID_ACTION", "动作缺少有效的 type。")
	match action.type:
		"new_game":
			return _new_game(action)
		"load_game":
			return _load_game(action)
		"delete_game":
			return _delete_game(action)
	var preliminary: Dictionary = _preflight(action)
	if not preliminary.is_empty():
		return preliminary
	if action.type in ["reading","quote_service","settle_service","record_prediction","give_advice"] and case_board_view().get("enabled",false):
		return _fail("CASE_WORKFLOW_REQUIRED",CaseSchema.load_rules().copy.wrong_phase)
	if _sequential() and action.type in ["wait","rest","start_visit","start_arrival","admit_generated_person","book_arrival","invite_contact"]:
		return _fail("SEQUENTIAL_MODE",daily_loop_config.copy.legacy_disabled)
	if action.type == "admit_generated_case":
		return _admit_generated_case(action)
	if action.type in DailyLoop.ACTIONS:
		return _daily_action(action)
	if action.type == "set_free_question":
		return _set_free_question(action)
	if action.type == "story_choice":
		return _story_choice(action)
	match action.type:
		"start_visit":
			return _start_visit(action)
		"talk":
			var prepared: Dictionary = _prepare_talk(action)
			if not prepared.success:
				return prepared
			return _complete_talk(action, prepared.input_text, dialogue_provider.request_reply(prepared.request))
		"reading":
			return _divination_action(action)
		"end_visit":
			return _end_visit(action)
		"rest":
			return _rest(action)
		"next_day":
			return _next_day(action)
		"admit_generated_person":
			return _admit_generated_person(action)
	if action.type in DivinationSession.ACTIONS:
		return _divination_action(action)
	if action.type == "start_arrival":
		var candidate := state.duplicate(true)
		var proposal := action.duplicate(true)
		proposal["visit_id"] = make_id("visit")
		var outcome: Dictionary = PeopleBridge.start(candidate, proposal, _divination, people_config)
		if not outcome.success:
			return _fail(outcome.error_code, outcome.message)
		return _commit(candidate, action, outcome.message, outcome.result,outcome.get("presentation_events",[]))
	if action.type in LearningStore.ACTIONS: return _learning_action(action)
	if action.type in SHOP_ACTIONS or action.type in PEOPLE_ACTIONS:
		return _shop_action(action)
	if action.type == "use_unlocked_option":
		return _use_unlocked_option(action)
	return _fail("UNKNOWN_ACTION", "不支持此动作。")

func _preflight(action: Dictionary) -> Dictionary:
	if not content_error.is_empty() or content.is_empty() or not _case_configuration_valid():
		return _fail("CONTENT_INVALID", _content_failure_message() + content_error)
	if state.is_empty():
		return _fail("NO_SAVE", "请先新建或选择存档。")
	if not action.get("type") is String or not action.get("action_id") is String or action.action_id.is_empty() or action.action_id.length() > 128:
		return _fail("INVALID_ACTION", "动作需要 type 和唯一 action_id。")
	if state.processed_actions.has(action.action_id):
		var prior: Dictionary = state.processed_actions[action.action_id].duplicate(true)
		if prior.get("action_type", action.type) != action.type:
			return _fail("ACTION_ID_REUSED", "同一个动作 ID 不能用于不同动作。")
		prior["replayed"] = true
		return prior
	# Business idempotency wins over stale versions and resource checks.
	var visit: Dictionary = active_visit()
	if action.type == "reading" and not visit.is_empty() and not visit.reading.is_empty():
		return _ok("本次接待已结算，展示原牌面。", {"reading": visit.reading, "visit_id": visit.visit_id, "replayed": true})
	if action.type == "settle_service":
		var paid := _divination.paid_service(state, visit, action.get("service_id"))
		if not paid.is_empty():
			return _ok("展示本次服务的原结果。", {"service_id": paid.service_id, "visit_id": visit.visit_id, "service_result": paid.result.duplicate(true), "replayed": true})
	if action.type == "start_visit" and not visit.is_empty():
		if action.get("npc_id", visit.npc_id) != visit.npc_id or action.get("case_id", state.divination.cases[visit.visit_id].case_id) != state.divination.cases[visit.visit_id].case_id:
			return _fail("ACTIVE_VISIT", "请先结束当前接待。")
		return _ok("继续原接待。", {"visit_id": visit.visit_id, "replayed": true})
	if action.has("expected_version"):
		if not (action.expected_version is int or action.expected_version is float) or action.expected_version != state.state_version:
			return _fail("STALE_VERSION", "画面状态已变化，请刷新后重试。")
	return {}

func _new_game(action: Dictionary) -> Dictionary:
	var rules: Dictionary = SaveService.new_game_rules()
	if rules.is_empty():
		return _fail("CONTENT_INVALID",SaveService.new_game_public_message("NEW_GAME_CONFIG_INVALID"))
	var creation_id := ""
	var target_id := ""
	if action.has("action_id"):
		var target: Dictionary = SaveService.inspect_new_game(action.action_id)
		if not target.success:
			var failure := _fail(target.error_code,target.message)
			failure["backup_available"] = target.get("backup_available",false)
			return failure
		creation_id = action.action_id
		if not target.empty:
			var replay: Dictionary = target.receipt.duplicate(true)
			var restored := _apply_loaded_game(target,false)
			if not restored.success:
				return restored
			replay["replayed"] = true
			return replay
		target_id = target.save_id
	if not action.get("name", "新店铺") is String:
		return _fail("INVALID_NAME", "存档名称应为文本。")
	var save_name: String = action.get("name", "新店铺").strip_edges()
	if save_name.is_empty():
		save_name = "新店铺"
	if save_name.length() > 32:
		return _fail("INVALID_NAME", "存档名称最多 32 个字符。")
	var candidate: Dictionary = {
		"schema_version": 2,
		"save_id": make_id("save") if creation_id.is_empty() else target_id,
		"name": save_name,
		"state_version": int(rules.initial_state_version),
		"clock_minutes": int(content.rules.opening_minute),
		"player": {"coins": int(content.rules.starting_coins), "energy": int(content.rules.max_energy)},
		"npcs": {"npc_lin": {"coins": int(content.rules.npc_coins)}},
		"active_visit_id": "",
		"visits": [],
		"processed_actions": {}
	}
	_divination.initialize(candidate)
	if not _initialize_integrated(candidate,true):
		return _fail("INVALID_APPEARANCE",Appearance.load_config().get("copy",{}).get("migration_failed",content_error))
	if _sequential():
		candidate.player.energy = int(daily_loop_config.daily_energy)
		if not _plan_daily(candidate):
			return _case_failure()
	if not _sync_person_variation(candidate): return _case_failure()
	candidate = SaveService._normalize_numbers(candidate)
	var prepared := _divination.candidate_for(candidate)
	if not prepared.get("success",false):
		return _case_failure()
	# Capture the first receipt before write/publication and any signal reentry.
	var reply := {"success":true,"error_code":"","message":rules.copy.saved,"state_version":candidate.state_version,"result":{"save_id":candidate.save_id}}
	if not creation_id.is_empty():
		reply["action_type"] = "new_game"
		candidate.processed_actions[creation_id] = reply.duplicate(true)
	var save_started := preload("res://scripts/ui/r4_performance.gd").begin()
	var saved: Dictionary = SaveService.write_save(candidate) if creation_id.is_empty() else SaveService.write_new_game(candidate,creation_id)
	preload("res://scripts/ui/r4_performance.gd").record("save",str(action.type),save_started,saved.get("success",false))
	if not saved.success:
		return _fail(saved.get("error_code", "SAVE_FAILED"), str(rules.copy.write_failed_prefix) + saved.get("message", ""))
	var publish := _publish_new_game.bind(candidate,prepared.session)
	if SaveService.web_saves_enabled():
		SaveService.mark_web_storage_changed()
		_stage_web_publication(action,reply,publish)
	else:
		publish.call()
	return reply


func _publish_new_game(candidate: Dictionary, session: Variant) -> void:
	_publish_case_session(session)
	state = candidate
	_reset_people_generator()
	_reset_case_generator()
	state_changed.emit()


func _load_game(action: Dictionary) -> Dictionary:
	if not action.get("save_id") is String or not action.get("recover_backup", false) is bool:
		return _fail("INVALID_ACTION", "请选择有效的存档。")
	var loaded: Dictionary = SaveService.read_save(action.save_id, action.get("recover_backup", false))
	if not loaded.success:
		var failure: Dictionary = _fail(loaded.get("error_code", "LOAD_FAILED"), loaded.get("message", "读取失败，当前游戏仍保留。"))
		failure["backup_available"] = loaded.get("backup_available", false)
		return failure
	return _apply_loaded_game(loaded)

## Reuse the entire current AICASE load pipeline, never fresh planning/writing.
func _apply_loaded_game(loaded: Dictionary, publish_unchanged: bool = true) -> Dictionary:
	var candidate: Dictionary = loaded.state.duplicate(true)
	var initial := _divination.candidate_for(candidate) if int(candidate.schema_version)>1 else {"success":true,"session":DivinationSession.new(_divination._base_catalog.duplicate(true),content)}
	if not initial.get("success",false):
		return _case_failure()
	if int(candidate.schema_version)==1:
		initial.session.board_config = _divination.board_config.duplicate(true)
		initial.session.initialize(candidate)
	if not _initialize_integrated(candidate,false,initial.session):
		return _fail("INVALID_APPEARANCE",Appearance.load_config().get("copy",{}).get("migration_failed",content_error))
	DailyLoop.sync_mode(candidate,_sequential())
	if int(candidate.schema_version) >= 16 and not _sync_person_variation(candidate): return _case_failure()
	candidate = SaveService._normalize_numbers(candidate)
	var prepared: Dictionary = initial.session.candidate_for(candidate)
	if not prepared.get("success",false):
		return _case_failure()
	var story_error := StoryProgress.validate(candidate,prepared.session.data,story_config)
	if not story_error.is_empty():
		return _fail("INVALID_STORY",story_error)
	if not publish_unchanged and state==candidate:
		return _ok(loaded.get("message",""),{"save_id":candidate.save_id})
	_publish_case_session(prepared.session)
	state = candidate
	_reset_people_generator()
	_reset_case_generator()
	state_changed.emit()
	return _ok(loaded.get("message", "存档已载入。"), {"save_id": state.save_id})

func _delete_game(action: Dictionary) -> Dictionary:
	if not action.get("save_id") is String:
		return _fail("INVALID_SAVE_ID", "请先选择要删除的存档。")
	var was_active: bool = state.get("save_id", "") == action.save_id
	var deleted: Dictionary = SaveService.delete_save(action.save_id)
	if not deleted.success:
		return _fail(deleted.error_code, deleted.message)
	if _case_coordinator != null:
		_case_coordinator.clear_save(action.save_id)
	if was_active:
		state = {}
		_sync_generated_catalog()
		_reset_people_generator()
		_reset_case_generator()
		state_changed.emit()
	return _ok(deleted.message, {"deleted_save_id":action.save_id,"active_deleted":was_active,"cleanup_pending":deleted.get("cleanup_pending",false)})

func _start_visit(action: Dictionary) -> Dictionary:
	var npc_id: Variant = action.get("npc_id", content.npc.npc_id)
	var case_id: Variant = action.get("case_id", "invitation" if npc_id == content.npc.npc_id else "archive")
	if not npc_id is String or not case_id is String or not _divination.guest_options(state).any(func(guest: Dictionary) -> bool: return guest.npc_id == npc_id and guest.case_id == case_id):
		return _fail("INVALID_GUEST", "请选择当前来客与案例。")
	var day := floori(float(state.clock_minutes) / 1440.0)
	var has_visited := false
	for visit: Dictionary in state.visits:
		if visit.npc_id == npc_id:
			has_visited = true
			if int(visit.day) == day:
				return _fail("ALREADY_VISITED_TODAY", "这位来客今天已经来过了。")
	if int(state.clock_minutes) % 1440 >= int(content.rules.closing_minute):
		return _fail("NOT_ENOUGH_TIME", "今天已打烊，请进入下一天。")
	var candidate: Dictionary = state.duplicate(true)
	var opening := _divination.opening(npc_id, case_id, has_visited)
	var visit: Dictionary = {
		"visit_id": make_id("visit"), "npc_id": npc_id, "day": day,
		"phase": "talking", "clue_ids": [],
		"dialogue": [{"speaker": "npc", "text": opening}], "reading": {},
		"started_at": int(state.clock_minutes), "ended_at": -1
	}
	candidate.visits.append(visit)
	candidate.active_visit_id = visit.visit_id
	if not _divination.add_case(candidate, visit, case_id):
		return _fail("CASE_INVALID", "无法建立这位来客的案例。")
	var presentation_events: Array = []
	if not PeopleBridge.register_legacy_visit(candidate, visit, _divination,presentation_events,people_config):
		return _fail("FAMILY_QUOTA_UNAVAILABLE",People._family_policy(people_config).copy.ratio_unavailable)
	return _commit(candidate, action, "接待已开始并保存。", {"visit_id": visit.visit_id},presentation_events)

func _prepare_talk(action: Dictionary) -> Dictionary:
	if case_board_view().get("prelude",{}).get("blocks_progress",false):
		return _fail("STORY_PRELUDE_REQUIRED",story_config.rules.copy.prelude_required)
	if case_board_view().get("enabled",false) and not free_question_enabled():
		return _fail("FREE_QUESTION_DISABLED",CaseSchema.load_rules().copy.free_question_disabled)
	var visit: Dictionary = active_visit()
	if visit.is_empty():
		return _fail("NO_VISIT", "请先接待顾客。")
	if not action.get("text") is String:
		return _fail("INVALID_INPUT", "请输入问题。")
	var input_text: String = action.text.strip_edges()
	if input_text.is_empty() or input_text.length() > 500:
		return _fail("INVALID_INPUT", "问题需为 1 至 500 个字符。")
	if not _has_time(int(content.rules.talk_minutes)):
		return _fail("NOT_ENOUGH_TIME", "今天剩余营业时间不足以继续交谈。请先结束接待。")
	var case: Dictionary = state.divination.cases[visit.visit_id]
	var allowed := _divination.talks(visit, case, int(state.clock_minutes), state)
	var topic_id: Variant = action.get("topic_id", "")
	if not topic_id is String or (not topic_id.is_empty() and (topic_id == "clarify" or not allowed.has(topic_id))):
		return _fail("TOPIC_NOT_AVAILABLE", "本案尚未开放这个提问。")
	var clues: Array = []
	var branches: Array = []
	for effects: Dictionary in allowed.values():
		for clue: String in effects.clue_ids:
			if not clue in clues:
				clues.append(clue)
		if not effects.branch_id.is_empty():
			branches.append(effects.branch_id)
	# Only public NPC details, visible dialogue and prior visit summaries are shared.
	var history: Array = []
	for previous: Dictionary in state.visits:
		if previous.phase == "ended" and previous.npc_id == visit.npc_id:
			history.append({"visit_id": previous.visit_id, "day": previous.day, "dialogue": CaseEcho.filter_dialogue(state,str(previous.visit_id),previous.dialogue), "clue_ids": previous.clue_ids.duplicate()})
	history = history.slice(-5)
	var request := {
		"npc": _divination.guest_view(visit.npc_id, case.case_id, case.get("public_npc", {})), "visit_id": visit.visit_id, "case_id": case.case_id,
		"visible_history": history, "current_dialogue": visit.dialogue.duplicate(true),
		"input_text": input_text, "topic_id": topic_id, "allowed_intents": allowed.keys(),
		"allowed_clue_ids": clues, "allowed_branch_ids": branches, "allowed_effects": allowed
	}
	if state.get("people", {}).get("profiles", {}).has(visit.npc_id):
		request["known_memories"] = Memory.dialogue_context(state.people, visit.npc_id, 16)
		var persona := People.model_persona(state.people, visit.npc_id)
		request.npc.merge({"personality": persona.get("personality", ""), "speech_style": persona.get("speech_style", "")})
		for field: String in ["catchphrase","information_boundaries"]:
			if persona.has(field):
				request.npc[field] = persona[field].duplicate(true) if persona[field] is Array else persona[field]
		var family_guard := People.model_family_guard(state.people,visit.npc_id)
		if not family_guard.is_empty():
			request["_family_guard"] = family_guard
		var profile: Dictionary = state.people.profiles[visit.npc_id]
		request["relationship"] = {"familiarity":int(profile.familiarity),"trust":int(profile.trust)}
	if visit.npc_id == "npc_lin" and str(request.npc.get("speech_style", "")).is_empty():
		request.npc["speech_style"] = "说话温和，有点迟疑，愿意听人慢慢问。谈到旧书时更自在，谈到那位朋友时会斟酌措辞。用平常的口语，不堆神秘学术语。"
	request["safe_persona"] = {}
	for field: String in ["name","role","personality","speech_style"]:
		request.safe_persona[field] = str(request.npc.get(field,""))
	for field: String in ["catchphrase","information_boundaries"]:
		if request.npc.has(field):
			request.safe_persona[field] = request.npc[field].duplicate(true) if request.npc[field] is Array else request.npc[field]
	# UI labels may include developer annotations; they are not the NPC's job title.
	request.safe_persona.role = str(request.safe_persona.role).split(" · ")[0]
	var sources: Array = []
	var generated_profile: Dictionary = state.get("people",{}).get("profiles",{}).get(visit.npc_id,{})
	if generated_profile.has("generation_id"):
		# Only approved public biographical fields enter dialogue. The complete
		# creation package also holds private case facts and must stay local.
		for field: String in ["background","preferences"]:
			var value: Variant = generated_profile.get(field,"")
			var text: String = "、".join(value) if value is Array else str(value)
			if not text.is_empty():
				sources.append({"source_id":"profile:" + field,"kind":"persona","text":text,"certainty":"approved_public_profile","audience":"both"})
	if visit.npc_id == "npc_lin":
		sources.append({"source_id":"knowledge:book_repair","kind":"persona","text":"受潮的纸张处理时要轻一些，用力容易使纸页破损。纸页通常需要一张张慢慢晾干，急不得。这是旧书修复的一般经验，不代表本案那本书已经裂开或被揭开过。","certainty":"general_professional_knowledge","audience":"both"})
	var shared_clues := {}
	for previous: Dictionary in state.visits:
		if previous.npc_id != visit.npc_id:
			continue
		for id: String in previous.clue_ids:
			shared_clues[id] = true
	for id: String in shared_clues:
		var clue: Dictionary = _divination.data.clues.get(id,{}).duplicate(true)
		clue.merge(_divination.case_clue_overrides(state,visit).get(id,{}),true)
		if not clue.is_empty():
			sources.append({"source_id":"clue:" + id,"kind":"clue","text":str(clue.text),"certainty":"disclosed_clue","audience":"both"})
	for previous: Dictionary in history:
		var turns: Array = previous.dialogue
		for index: int in range(maxi(0,turns.size()-12),turns.size()):
			if turns[index].speaker == "npc":
				sources.append({"source_id":"history:%s:%d" % [previous.visit_id,index],"kind":"history","text":str(turns[index].text).left(600),"certainty":"character_statement","audience":"both"})
	for memory: Dictionary in request.get("known_memories",[]):
		if memory.get("audience") == "both":
			sources.append({"source_id":"memory:" + str(memory.memory_id),"kind":memory.kind,"topic_id":str(memory.get("topic_id","")),"text":str(memory.text),"certainty":"shared_statement" if memory.kind in ["statement","prediction"] else "disclosed_report","audience":"both"})
	for index: int in range(maxi(0,visit.dialogue.size()-20),visit.dialogue.size()):
		if visit.dialogue[index].speaker == "npc":
			sources.append({"source_id":"history:%s:%d" % [visit.visit_id,index],"kind":"statement","text":str(visit.dialogue[index].text).left(600),"certainty":"character_statement","audience":"both"})
	request["dialogue_sources"] = sources
	if _divination.data.cases[case.case_id].get("generated",false):
		# Only our trusted gateway sees this catalog. Its classifier sees labels,
		# and only the selected authorized topic reaches the dialogue generator.
		var custom: Array = []
		for topic: Dictionary in _divination.data.topics:
			if allowed.has(topic.topic_id):
				var row := {}
				for field: String in ["topic_id","label","reply_text","keywords","clue_ids","branch_id","default_mood"]:
					if topic.has(field):
						row[field] = topic[field]
				custom.append(row)
		request["custom_topics"] = custom
	# These anchors are local-only rejection rules, never prompt content. A selected
	# topic can authorize the same wording; unknown clues cannot be volunteered.
	request["private_guardrails"] = ["替你留了靠窗的位置", "侧门", "临时入口告示", "另一处档案柜编号"]
	request.private_guardrails.append_array(GeneratedCases.private_anchors(case))
	return {"success": true, "input_text": input_text, "request": request}

func _complete_talk(action: Dictionary, input_text: String, response: Variant, recommended_item: String = "") -> Dictionary:
	if not response is Dictionary or not response.get("reply_text") is String or not response.get("intent") is String or not response.get("clue_ids") is Array or not response.get("needs_clarification") is bool or not response.get("error_code") is String:
		return _fail("PROVIDER_INVALID", "对话返回格式无效，未消耗时间。")
	if not response.error_code.is_empty():
		if response.error_code == "CANCELLED":
			return _fail("CANCELLED", "已取消这次对话，未消耗时间。")
		return _fail("PROVIDER_ERROR", "对话未能完成，未消耗时间。")
	if response.reply_text.is_empty() or response.reply_text.length() > 4000:
		return _fail("PROVIDER_INVALID", "对话文本长度无效。")
	for key in response:
		if not key in ["reply_text", "intent", "clue_ids", "needs_clarification", "error_code", "branch_id", "followup_questions", "mood"]:
			return _fail("PROVIDER_INVALID", "对话返回了案例契约之外的提案。")
	var mood: Variant = response.get("mood",DialoguePolicy.default_mood())
	if not DialoguePolicy.mood_valid(mood):
		return _fail("PROVIDER_INVALID", "对话返回了案例契约之外的提案。")
	var active := active_visit()
	var case: Dictionary = state.divination.cases[active.visit_id]
	var allowed := _divination.talks(active, case, int(state.clock_minutes), state)
	var selected: String = action.get("topic_id", "")
	if not allowed.has(response.intent) or (not selected.is_empty() and response.intent != selected) or response.needs_clarification != (response.intent == "clarify"):
		return _fail("PROVIDER_INVALID", "对话返回了本案未授权的话题。")
	var effects: Dictionary = allowed[response.intent]
	for clue_id: Variant in response.clue_ids:
		if not clue_id is String or not clue_id in effects.clue_ids:
			return _fail("PROVIDER_INVALID", "对话返回了未授权的线索。")
	var branch: Variant = response.get("branch_id", "")
	if not branch is String or (not branch.is_empty() and (branch != effects.branch_id or not effects.clue_ids.all(func(id: String) -> bool: return id in response.clue_ids or id in active.clue_ids))):
		return _fail("PROVIDER_INVALID", "对话返回了未授权的事件分支。")
	var candidate: Dictionary = state.duplicate(true)
	var visit: Dictionary = _candidate_visit(candidate)
	var new_clues: Array = []
	for clue_id: String in response.clue_ids:
		if not clue_id in visit.clue_ids:
			visit.clue_ids.append(clue_id)
			new_clues.append(clue_id)
	visit.dialogue.append({"speaker": "player", "text": input_text})
	visit.dialogue.append({"speaker": "npc", "text": response.reply_text,"mood":mood})
	_divination.record_talk(candidate, visit, action, response, new_clues)
	PeopleBridge.record_talk(candidate, visit, action, response)
	PeopleBridge.observe(candidate, action, "question", response.intent, allowed.keys())
	if _sequential():
		candidate.player.energy = maxi(0,int(candidate.player.energy)-int(daily_loop_config.question_energy))
	# Async callers arrive here only after the provider await and stale-version
	# check. Nothing in this transaction's collector survives across that await.
	var talk_minutes: int = int(daily_loop_config.question_minutes) if _sequential() else int(content.rules.talk_minutes)
	if _sequential():
		talk_minutes = mini(talk_minutes,maxi(0,int(content.rules.closing_minute)-int(candidate.clock_minutes)%1440))
	var presentation_events: Array = _advance(candidate,talk_minutes)
	visit = _candidate_visit(candidate)
	var questions: Array = DialoguePolicy.parse_questions(response.get("followup_questions",[]),_question_context(candidate,visit))
	visit["followup_questions"] = questions
	visit["followup_action_id"] = action.action_id
	var message: String = "交谈已保存。" if new_clues.is_empty() else "获得新线索，交谈已保存。"
	var result := {"visit_id": visit.visit_id, "reply_text": response.reply_text, "clue_ids": new_clues, "intent": response.intent,
		"branch_id": branch, "needs_clarification": response.needs_clarification,"followup_questions":questions,"mood":mood}
	if not recommended_item.is_empty() and commission_view().get("items",[]).any(func(item: Dictionary) -> bool: return item.item_id == recommended_item):
		result["item_id"] = recommended_item
	return _commit(candidate,action,message,result,presentation_events)

func _divination_action(action: Dictionary) -> Dictionary:
	var candidate: Dictionary = state.duplicate(true)
	var visit: Dictionary = _candidate_visit(candidate)
	if action.type == "give_advice" and not visit.is_empty():
		var case: Dictionary = candidate.divination.cases[visit.visit_id]
		PeopleBridge.observe(candidate, action, "advice", str(action.get("advice_key", "")), _divination.data.cases[case.case_id].get("event", {}).get("advice", {}).keys())
	elif action.type == "quote_service":
		PeopleBridge.observe(candidate, action, "service", str(action.get("method_id", "")), _divination.data.methods.keys())
	var outcome := _divination.handle(candidate, visit, action)
	if not outcome.success:
		return _fail(outcome.error_code, outcome.message)
	var minutes: int = int(outcome.minutes)
	if _sequential() and action.type.begins_with("case_"):
		minutes = mini(minutes,maxi(0,int(content.rules.closing_minute)-int(candidate.clock_minutes)%1440))
	var presentation_events: Array = _advance(candidate, minutes)
	if action.type == "case_close":
		# Existing receipt payload records the presentation boundary. Stored
		# closure, scores and effects retain their original schema and timing.
		outcome.result["echo_deferred"] = true
		outcome.result["visit_id"] = str(visit.get("visit_id",""))
		outcome.message = str(CaseEcho.load_config().copy.saved_pending)
	return _commit(candidate, action, outcome.message, outcome.result,presentation_events)

func _end_visit(action: Dictionary) -> Dictionary:
	if active_visit().is_empty():
		return _fail("NO_VISIT", "没有正在进行的接待。")
	var board_view := case_board_view()
	if board_view.get("enabled",false) and not board_view.get("closed",false):
		return _fail("CASE_INCOMPLETE",CaseSchema.load_rules().copy.case_finish_required)
	if action.has("return_at") and (not action.get("guest_agreed",false) is bool or not action.get("guest_agreed",false) or not People._integer(action.return_at, int(state.clock_minutes)+1,2147483647) or next_return_time() == 0):
		return _fail("RETURN_NOT_AGREED", "请先交谈，并与来客确认合适的回访时间。")
	var candidate: Dictionary = state.duplicate(true)
	var visit: Dictionary = _candidate_visit(candidate)
	_divination.cancel_open_service(candidate.divination.cases[visit.visit_id])
	visit.phase = "ended"
	visit.ended_at = int(candidate.clock_minutes)
	var presentation_events: Array = PeopleBridge.finish(candidate, visit)
	candidate.active_visit_id = ""
	var ordered: bool = not str(candidate.daily_loop.active_arrival_id).is_empty()
	if ordered:
		DailyLoop.finish(candidate,visit)
		if not _plan_daily(candidate):
			return _case_failure()
	if _sequential():
		presentation_events.append_array(_advance(candidate,mini(int(daily_loop_config.close_minutes),maxi(0,int(content.rules.closing_minute)-int(candidate.clock_minutes)%1440))))
	var output := {"visit_id": visit.visit_id}
	if action.has("return_at"):
		var arrival_id := "return_" + str(action.action_id)
		if not People.schedule_return(candidate.people,visit.npc_id,arrival_id,int(action.return_at),people_config):
			return _fail("RETURN_UNAVAILABLE", "这个时段不适合回访，请重新协商；本次接待仍保留。")
		candidate.people.arrivals[arrival_id]["agreed_return"] = true
		candidate.people.arrivals[arrival_id]["source_visit_id"] = visit.visit_id
		candidate.people.arrivals[arrival_id]["source_action_id"] = action.action_id
		output["return_appointment"] = {"arrival_id":arrival_id,"at":int(action.return_at)}
	return _commit(candidate, action, "接待已结束，回访时间也记下了。" if action.has("return_at") else "接待已结束，经历已保存。", output,presentation_events)

func next_return_time() -> int:
	var visit := active_visit()
	if visit.is_empty() or visit.dialogue.size() < 3:
		return 0
	var profile: Dictionary = state.get("people",{}).get("profiles",{}).get(visit.npc_id,{})
	if not profile.has("generation_id"):
		return 0
	var tomorrow := (floori(float(state.clock_minutes)/1440.0)+1)*1440+540
	var proposed: int = People.next_available_arrival(state.people,people_config,maxi(tomorrow,int(profile.get("cooldown_until",0))),profile)
	return maxi(0,proposed)

func _rest(action: Dictionary) -> Dictionary:
	if int(state.player.energy) >= int(content.rules.max_energy):
		return _fail("ENERGY_FULL", "精力已满，无需休息。")
	if not _has_time(int(content.rules.rest_minutes)):
		return _fail("NOT_ENOUGH_TIME", "今天剩余时间不足以休息，请处理接待后进入下一天。")
	var candidate: Dictionary = state.duplicate(true)
	candidate.player.energy = mini(int(content.rules.max_energy), int(candidate.player.energy) + int(content.rules.rest_energy))
	var presentation_events: Array = _advance(candidate, int(content.rules.rest_minutes))
	return _commit(candidate, action, "休息已完成并保存。", {},presentation_events)

func _next_day(action: Dictionary) -> Dictionary:
	var prepared := _prepare_next_day()
	return _finish_daily_action(action,prepared) if prepared.success else prepared

func _prepare_next_day() -> Dictionary:
	if not state.active_visit_id.is_empty():
		return _fail("ACTIVE_VISIT", "还有未结束的接待，请先返回咨询区处理并结束接待。")
	if _sequential() and state.daily_loop.phase != "closing":
		return _fail("CLOSING_REQUIRED",daily_loop_config.copy.closing_required)
	var candidate: Dictionary = state.duplicate(true)
	var next_opening: int = (int(candidate.clock_minutes / 1440) + 1) * 1440 + int(content.rules.opening_minute)
	var presentation_events: Array = _advance(candidate, next_opening - int(candidate.clock_minutes))
	var letters: Array = []
	candidate.player.energy = int(content.rules.max_energy)
	if _sequential():
		candidate.player.energy = int(daily_loop_config.daily_energy)
		DailyLoop.new_day(candidate)
		var story_result := StoryProgress.sync(candidate,_divination.data,story_config,people_config)
		if not story_result.get("success",false):
			return _fail(story_result.get("error_code","STORY_INVALID"),story_result.get("message",""))
		if not _plan_daily(candidate):
			return _case_failure()
		# Morning displays saved event reports while the read receipt is still pending.
		letters = DailyLoop.deliver_letters(candidate,_divination.data)
	return {"success":true,"candidate":candidate,"message":"已进入下一天，已处理到期的案例事项。",
		"result":{},"events":presentation_events,"letters":letters}

func _candidate_visit(candidate: Dictionary) -> Dictionary:
	for visit: Dictionary in candidate.visits:
		if visit.visit_id == candidate.active_visit_id:
			return visit
	return {}

func _has_time(minutes: int) -> bool:
	if _sequential():
		return true
	return int(state.clock_minutes) % 1440 + minutes <= int(content.rules.closing_minute)

func _advance(candidate: Dictionary, minutes: int, candidate_session: Variant = null) -> Array:
	var session: Variant = candidate_session if candidate_session != null else _divination
	var current: Dictionary = candidate.get("divination",{}).get("cases",{}).get(candidate.get("active_visit_id",""),{})
	var board: Dictionary = current.get("board",{})
	var event: Dictionary = current.get("event",{})
	if not board.is_empty() and board.get("phase") != "closed" and event.get("occurrence") == "pending":
		# Atmosphere cannot resolve the customer's event before advice is saved.
		# Closing the board releases the unchanged original G3 deadline.
		minutes = mini(minutes,maxi(0,int(event.due_at)-int(candidate.clock_minutes)-1))
	var presentation_events: Array = PeopleBridge.advance(candidate, people_config, minutes, session,_sequential())
	# The commit repeats validation and refuses a failed sync; this sweep makes
	# disclosures reached during the clock advance available to closing summaries.
	StoryProgress.sync(candidate,session.data,story_config,people_config)
	Shop.sync_effects(candidate, shop_config)
	return presentation_events

func _commit(candidate: Dictionary, action: Dictionary, message: String, result: Dictionary, presentation_events: Variant = null) -> Dictionary:
	var prepared := _divination.candidate_for(candidate)
	if not prepared.get("success",false):
		return _case_failure()
	var practice: bool = action.type in LearningStore.PRACTICE_ACTIONS
	if practice:
		if LearningStore.world_projection(candidate) != LearningStore.world_projection(state): return _fail("PRACTICE_WORLD_CHANGED",LearningStore.message())
	else:
		Shop.sync_effects(candidate, shop_config)
		PeopleBridge.sync(candidate, people_config, prepared.session,_sequential())
		var story_result := StoryProgress.sync(candidate,prepared.session.data,story_config,people_config)
		if not story_result.get("success",false):
			return _fail(story_result.get("error_code","STORY_INVALID"),story_result.get("message",""))
		DailyLoop.sync_mode(candidate,_sequential())
		if int(candidate.schema_version) >= 16 and not _sync_person_variation(candidate): return _case_failure()
	candidate = SaveService._normalize_numbers(candidate)
	result = SaveService._normalize_numbers(result)
	candidate.state_version = int(state.state_version) + 1
	var reply: Dictionary = {"success": true, "error_code": "", "message": message, "state_version": candidate.state_version, "result": result, "action_type": action.type}
	candidate.processed_actions[action.action_id] = reply.duplicate(true)
	if int(candidate.schema_version) >= 18 and not LearningStore.sync_action(candidate,action,prepared.session.data): return _fail("LEARNING_INVALID",LearningStore.message())
	if practice and LearningStore.world_projection(candidate) != LearningStore.world_projection(state): return _fail("PRACTICE_WORLD_CHANGED",LearningStore.message())
	var web: bool = SaveService.web_saves_enabled()
	var checkpoint: bool = web and SaveService.web_checkpoint(action.type)
	if web and not checkpoint:
		SaveService.queue_web_progress(candidate)
	else:
		var save_started := preload("res://scripts/ui/r4_performance.gd").begin()
		var saved: Dictionary = SaveService.write_web_checkpoint(candidate) if checkpoint else SaveService.write_save(candidate)
		preload("res://scripts/ui/r4_performance.gd").record("save",str(action.type),save_started,saved.get("success",false))
		if not saved.success:
			return _fail(saved.get("error_code", "SAVE_FAILED"), "未能保存，本次动作未生效，可重试。" + saved.get("message", ""))
	# Capture this commit's identity before state_changed: a listener may
	# synchronously commit another action while this local call is still active.
	var committed_events := _presentation_payload(candidate,presentation_events)
	if checkpoint:
		_stage_web_publication(action,reply,_publish_commit.bind(candidate,prepared.session,committed_events))
	else:
		_publish_commit(candidate,prepared.session,committed_events)
	return reply


func _publish_commit(candidate: Dictionary, session: Variant, committed_events: Array) -> void:
	_publish_case_session(session)
	state = candidate
	state_changed.emit()
	if not committed_events.is_empty():
		presentation_events_committed.emit(committed_events)

## Whitelist only actual past transitions, never a private person or future plan.
## The returned array is local; no collector enters candidate, state or result.
func _presentation_payload(candidate: Dictionary, raw: Variant) -> Array:
	var result: Array = []
	if not raw is Array:
		return result
	var arrivals: Dictionary = candidate.get("people",{}).get("arrivals",{})
	var seen: Dictionary = {}
	for index: int in range(raw.size()):
		var event: Variant = raw[index]
		if not event is Dictionary or not event.get("arrival_id") is String or event.arrival_id.is_empty() or not arrivals.has(event.arrival_id) or not event.get("kind") in ["guest_entered","guest_left"] or not People._integer(event.get("at"),0,int(candidate.clock_minutes)):
			continue
		var arrival: Dictionary = arrivals[event.arrival_id]
		if int(event.at) < int(arrival.at):
			continue
		var key: String = str(event.arrival_id)+":"+str(event.kind)
		if seen.has(key):
			continue
		seen[key] = true
		result.append({"save_id":str(candidate.save_id),"state_version":int(candidate.state_version),"arrival_id":str(event.arrival_id),"kind":str(event.kind),"at":int(event.at),"sequence":index})
	result.sort_custom(func(left: Dictionary, right: Dictionary) -> bool: return left.at < right.at if left.at != right.at else left.sequence < right.sequence)
	for index: int in range(result.size()):
		result[index].sequence = index
	return result

func _initialize_integrated(candidate: Dictionary, fresh: bool = false, candidate_session: Variant = null) -> bool:
	var session: Variant = candidate_session if candidate_session != null else _divination
	Shop.initialize(candidate)
	PeopleBridge.initialize(candidate,people_config,session,fresh,_sequential())
	while int(candidate.schema_version) < SaveService.CURRENT_SCHEMA:
		var previous := int(candidate.schema_version)
		if not _migrate_integrated_step(candidate,fresh) or int(candidate.schema_version) != previous+1:
			return false
	return LearningStore.initialize(candidate,fresh) and People.validate(candidate.people).is_empty()

## The v1 divination import runs first in _apply_loaded_game. Each remaining
## step advances one real version on the private candidate before publication.
func _migrate_integrated_step(candidate: Dictionary, fresh: bool = false) -> bool:
	var previous := int(candidate.schema_version)
	match previous:
		2:
			# The shop and people namespaces were initialized above.
			if not candidate.has("shop") or not candidate.has("people"): return false
		3:
			_migrate_arrival_schema(candidate)
		4:
			_migrate_event_schema(candidate)
		5:
			if not _migrate_appearance_schema(candidate): return false
			if fresh:
				var fixed_lin := Appearance.fixed_npc_appearance("npc_lin")
				if fixed_lin.is_empty() or not candidate.people.profiles.has("npc_lin"): return false
				candidate.people.profiles.npc_lin.appearance = fixed_lin
		6:
			People.initialize_family_library(candidate.people,people_config.get("family_library",{}),"since_migration")
		7:
			Shop.migrate_content(candidate)
			People.initialize_ordinary_content(candidate.people,people_config)
		8:
			candidate.divination["past_lines"] = {"version":1,"instances":{}}
			for case: Dictionary in candidate.divination.cases.values():
				if not case.has("cause"): case["cause"] = DivinationCatalog.case_cause(case.case_id)
		9:
			DailyLoop.initialize(candidate,_sequential())
		10:
			candidate.divination["settings"] = {"free_question":false}
			for case: Dictionary in candidate.divination.cases.values():
				case["board"] = {}
		11:
			StoryProgress.initialize(candidate,story_config)
		12:
			if not People.initialize_birth_identity(candidate.people): return false
		13:
			if not EmergentStore.migrate_schema13(candidate).get("success",false): return false
		SaveService.PRE_TITLE_SCHEMA:
			_migrate_creation_receipt_schema(candidate)
		SaveService.NEW_GAME_RECEIPT_SCHEMA:
			if not _sync_person_variation(candidate): return false
		16:
			pass # Crafting schema 17 changes the contract without inventing past batches.
		17:
			if not LearningStore.initialize(candidate,fresh): return false
		_:
			return false
	candidate.schema_version = previous+1
	return true

func _sync_person_variation(candidate: Dictionary) -> bool:
	# Fixed story dossiers are authoritative for the public age and type.
	# The old generic opening profile could otherwise show Lin as 30/INFJ.
	for npc_id: String in story_config.get("npcs",{}):
		if not candidate.people.profiles.has(npc_id): continue
		var descriptor: Dictionary = story_config.npcs[npc_id]
		candidate.people.profiles[npc_id]["age"] = int(descriptor.age)
		candidate.people.profiles[npc_id]["mbti"] = str(descriptor.mbti)
	return Nationality.sync(candidate.people) and FaceDetails.sync(candidate.people,Appearance.load_config(),func(profile: Dictionary, mapped: Dictionary) -> bool: return GeneratedPerson.migrate_appearance(profile,mapped))

func _migrate_creation_receipt_schema(candidate: Dictionary) -> void:
	# Contract-only 14 -> 15. Do not invent receipts/markers or rewrite old data.
	if int(candidate.schema_version)==SaveService.PRE_TITLE_SCHEMA:
		candidate.schema_version = SaveService.NEW_GAME_RECEIPT_SCHEMA

func _set_free_question(action: Dictionary, online_chat: Dictionary = {}) -> Dictionary:
	var copy: Dictionary = CaseSchema.load_rules().copy
	if not action.get("enabled") is bool or str(action.action_id).begins_with(ModelScopeGameplay.FOLLOWUP_ACTION_ID_PREFIX):
		return _fail("INVALID_FREE_QUESTION",copy.invalid_free_question)
	var receipt: Dictionary = {"enabled":action.enabled}
	var message: String = copy.free_question_saved
	if (str(action.action_id).begins_with("r4_echo_") and not action.has("review_visit_id")) or (str(action.action_id).begins_with("r4_commission_") and not action.has("commission_visit_id")):
		return _fail("INVALID_PRESENTATION_RECEIPT",copy.invalid_free_question)
	if action.has("review_visit_id"):
		var id := str(action.get("review_visit_id",""))
		if not action.get("review_visit_id") is String or action.enabled != free_question_enabled() or str(action.action_id) != CaseEcho.receipt_id(state,id) or not CaseEcho.review_available(state,id):
			return _fail("ECHO_UNAVAILABLE",copy.invalid_free_question)
		receipt.merge({"echo_revealed":true,"visit_id":id})
		message = str(CaseEcho.load_config().copy.review_saved)
	elif action.has("commission_visit_id"):
		var view := commission_view()
		var id := str(action.get("commission_visit_id",""))
		var kind := str(action.get("commission_kind",""))
		var choice := str(action.get("commission_choice_id",""))
		var allowed: bool = bool(view.get("enabled",false)) and id == str(state.get("active_visit_id","")) and action.enabled == free_question_enabled() and str(action.action_id) == CommissionFlow.action_id(str(state.get("save_id","")),id,kind)
		match kind:
			"chat": allowed = allowed and choice == "chat"
			"refusal": allowed = allowed and not view.get("completed",false) and view.get("kind") == "shopping" and view.get("items",[]).is_empty() and choice == "refuse"
			"epilogue": allowed = allowed and not view.get("completed",false) and view.get("kind") == "epilogue" and CommissionFlow.load_config().get("options",{}).get("epilogue",[]).any(func(row: Dictionary) -> bool: return row.id == choice)
			_: allowed = false
		if not allowed: return _fail("INVALID_COMMISSION",copy.invalid_free_question)
		receipt.merge({"commission_visit_id":id,"commission_kind":kind,"commission_choice_id":choice})
		var words: Dictionary = CommissionFlow.load_config().get("copy",{})
		message = str(words.get("chat",copy.free_question_saved) if kind == "chat" else words.get("complete_hint",copy.free_question_saved))
	var candidate: Dictionary = state.duplicate(true)
	candidate.divination.settings.free_question = action.enabled
	if action.get("commission_kind") == "chat" and not online_chat.is_empty():
		var visit := _candidate_visit(candidate)
		visit.dialogue.append({"speaker":"npc","text":online_chat.reply_text,"mood":online_chat.mood})
		var item_id := str(online_chat.item_id)
		if not item_id.is_empty() and commission_view().get("items",[]).any(func(item: Dictionary) -> bool: return item.item_id == item_id):
			receipt["item_id"] = item_id
	return _commit(candidate,action,message,receipt)

func _story_choice(action: Dictionary) -> Dictionary:
	var candidate := state.duplicate(true)
	var outcome := StoryProgress.choice(candidate,_candidate_visit(candidate),action.get("choice_id",""),story_config,people_config)
	if not outcome.get("success",false):
		return _fail(outcome.get("error_code","INVALID_STORY_CHOICE"),outcome.get("message",""))
	var events := _advance(candidate,int(outcome.get("minutes",0)))
	return _commit(candidate,action,outcome.get("message",""),outcome.get("result",{}),events)

func _daily_action(action: Dictionary) -> Dictionary:
	var prepared := _prepare_daily_action(action)
	return _finish_daily_action(action,prepared) if prepared.success else prepared

func _finish_daily_action(action: Dictionary, prepared: Dictionary) -> Dictionary:
	var result := _commit(prepared.candidate,action,prepared.message,prepared.result,prepared.events)
	var binding: Dictionary = prepared.get("retire_binding",{})
	if result.success and not binding.is_empty():
		_case_coordinator.retire(binding)
	return result

func _prepare_daily_action(action: Dictionary) -> Dictionary:
	if not _sequential():
		return _fail("SEQUENTIAL_DISABLED",daily_loop_config.copy.legacy_disabled)
	var candidate: Dictionary = state.duplicate(true)
	var loop: Dictionary = candidate.daily_loop
	var copy: Dictionary = daily_loop_config.copy
	var events: Array = []
	match action.type:
		"read_morning_letters":
			if loop.phase != "morning":
				return _fail("MORNING_ALREADY_READ",copy.already_read)
			if not _plan_daily(candidate):
				return _case_failure()
			var letters := DailyLoop.read_letters(candidate,_divination.data,daily_loop_config)
			candidate.daily_loop.phase = "reception"
			return {"success":true,"candidate":candidate,"message":copy.letters_read,"result":{},"events":events,"letters":letters}
		"next_customer":
			if not candidate.active_visit_id.is_empty():
				return _fail("ACTIVE_VISIT",copy.active_visit)
			if loop.phase != "reception":
				return _fail("MORNING_REQUIRED",copy.morning_required)
			if not _plan_daily(candidate):
				return _case_failure()
			var id := DailyLoop.next_arrival(candidate)
			if id.is_empty():
				return _fail("DAY_COMPLETE",copy.all_done)
			var chosen := _prepare_daily_case(candidate,id)
			if not chosen.get("success",false):
				return _case_failure()
			candidate = chosen.candidate
			loop = candidate.daily_loop
			var candidate_session: Variant = chosen.session
			var row: Dictionary = candidate.people.arrivals[id]
			events.append_array(_advance(candidate,maxi(0,int(row.at)-int(candidate.clock_minutes)),candidate_session))
			row = candidate.people.arrivals[id]
			row.state = "queued"
			row.deadline = People.MAX_INT
			if not People._physical_arrival(candidate.people,people_config,row,int(candidate.clock_minutes)):
				return _fail("ARRIVAL_UNAVAILABLE",copy.invalid_state)
			People._presentation_event(events,row,"guest_entered",int(candidate.clock_minutes))
			var proposal := action.duplicate(true)
			proposal["arrival_id"] = id
			proposal["visit_id"] = make_id("visit")
			var outcome: Dictionary = PeopleBridge.start(candidate,proposal,candidate_session,people_config,true)
			if not outcome.success:
				return _fail(outcome.error_code,outcome.message)
			loop.active_arrival_id = id
			return {"success":true,"candidate":candidate,"message":copy.next_started,"result":outcome.result,
				"events":events,"retire_binding":chosen.get("binding",{})}
		"close_shop":
			if not candidate.active_visit_id.is_empty():
				return _fail("ACTIVE_VISIT",copy.active_visit)
			if loop.phase == "closing":
				return _fail("ALREADY_CLOSED",copy.already_closed)
			if loop.phase != "reception" or not loop.planned or int(loop.cursor) != loop.arrival_ids.size():
				return _fail("DAY_INCOMPLETE",copy.not_done)
			var night: int = int(loop.day)*1440+int(daily_loop_config.night_minute)
			events = _advance(candidate,maxi(0,night-int(candidate.clock_minutes)))
			candidate.player.energy = int(daily_loop_config.daily_energy)
			DailyLoop.close(candidate,daily_loop_config)
			return {"success":true,"candidate":candidate,"message":copy.closed,"result":{},"events":events}
	return _fail("UNKNOWN_ACTION",copy.invalid_state)

func _migrate_appearance_schema(candidate: Dictionary) -> bool:
	if int(candidate.schema_version) >= 6:
		return true
	var config := Appearance.load_config()
	if config.is_empty() or not GeneratedPerson.validate_people(candidate.people).is_empty():
		return false
	var people: Dictionary = candidate.people.duplicate(true)
	var selected := Appearance.normalize(people.player_appearance,config,"player")
	if selected.is_empty() or selected.has("preset"):
		return false
	people.player_appearance = selected
	var ids: Array = people.profiles.keys()
	ids.sort()
	for id: String in ids:
		var profile: Dictionary = people.profiles[id]
		var mapped := Appearance.normalize(profile.appearance,config,id)
		if mapped.is_empty() or not GeneratedPerson.migrate_appearance(profile,mapped):
			return false
	people.appearance_catalog_version = int(config.version)
	if not People.validate(people).is_empty():
		return false
	candidate.people = people
	candidate.schema_version = 6
	return true

func _migrate_arrival_schema(candidate: Dictionary) -> void:
	# Add only schema metadata. Persisted day plans and arrivals remain unchanged;
	# loading keeps the migration in memory until the next successful transaction.
	if int(candidate.schema_version) < 4:
		if not candidate.people.stats.has("lost_customers"):
			candidate.people.stats["lost_customers"] = 0
		candidate.schema_version = 4

func _migrate_event_schema(candidate: Dictionary) -> void:
	# A load changes memory only. Preserve world outcomes/effects, withdraw old
	# unreported verdicts, and mark visits that predate the generated event rules.
	# The next successfully committed action persists this metadata atomically.
	if int(candidate.schema_version) < 5:
		var eventless: Array = []
		for visit_id: String in candidate.divination.cases:
			if candidate.divination.cases[visit_id].event.is_empty():
				eventless.append(visit_id)
		eventless.sort()
		candidate.divination["legacy_eventless_visits"] = eventless
		for case: Dictionary in candidate.divination.cases.values():
			var event: Dictionary = case.get("event",{})
			if not event.is_empty() and event.get("feedback",{}).get("report",{}).is_empty():
				event.evaluation = "pending"
				event.evaluated_at = -1
		if not candidate.people.has("unlocked_topics"):
			candidate.people["unlocked_topics"] = {}
		candidate.schema_version = 5

func _shop_action(action: Dictionary) -> Dictionary:
	var candidate := state.duplicate(true)
	var outcome: Dictionary
	var components: Array = []
	var use_context := {}
	if action.type == "use_product" and shop_config.get("items",{}).has(action.get("item_id")):
		var resolved := Shop.effective_product_components(candidate,action,shop_config)
		if not resolved.success: return _fail(resolved.error_code,resolved.message)
		components = resolved.components
		use_context = {"item_use_id":"use_"+action.action_id,"transaction_id":str(action.get("transaction_id","")),"item_id":action.item_id,"at":int(candidate.clock_minutes)}
		var preview: Dictionary = _divination.preview_product_components(candidate,_candidate_visit(candidate),components,use_context)
		if not preview.success:
			return _fail(preview.error_code,preview.message)
	if action.type in PEOPLE_ACTIONS:
		outcome = PeopleBridge.handle(candidate, action, people_config)
	else:
		outcome = Shop.handle(candidate, action, shop_config,people_config)
	if not outcome.success:
		return _fail(outcome.error_code, outcome.message)
	if outcome.get("result", {}).has("item_use"):
		var use: Dictionary = outcome.result.item_use
		if use.get("version") in [2,3]:
			var applied: Dictionary = _divination.apply_product_components(candidate,_candidate_visit(candidate),components,use_context)
			if not applied.success:
				return _fail(applied.error_code,applied.message)
			var final_use: Dictionary = Shop.attach_case_components(candidate,use,applied.components)
			if final_use.is_empty():
				return _fail("ITEM_USE_BLOCKED",Shop._content_copy(shop_config,"component_blocked"))
			outcome.result.item_use = final_use
		elif not str(use.get("event_id", "")).is_empty() and not _divination.link_item_use(candidate, _candidate_visit(candidate), use):
			return _fail("ITEM_USE_BLOCKED", "商品不能用于当前事件，本次未消耗。")
	var presentation_events: Array = _advance(candidate, int(outcome.get("minutes", 0)))
	return _commit(candidate, action, outcome.message, outcome.get("result", {}),presentation_events)

func _use_unlocked_option(action: Dictionary) -> Dictionary:
	var visit := active_visit()
	if visit.is_empty() or not _has_time(5):
		return _fail("FOLLOWUP_UNAVAILABLE", "请在接待中、打烊前追问。")
	var candidate := state.duplicate(true)
	var memories := Memory.dialogue_context(candidate.people, visit.npc_id)
	if memories.is_empty():
		return _fail("FOLLOWUP_UNAVAILABLE", "先交谈了解来客，再温和追问。")
	for option: Dictionary in candidate.shop.unlocked_options:
		if option.item_use_id != action.get("item_use_id") or option.npc_id != visit.npc_id or option.get("used", false):
			continue
		var source: Dictionary = memories.back()
		var current := _candidate_visit(candidate)
		current.dialogue.append({"speaker":"player","text":"你先前提到的这件事，愿意再谈谈你的感受吗？"})
		# An intent/topic ID is not proof that its authored fact was disclosed.
		# Recall the actual mutually known words, preserving them as something
		# discussed rather than promoting a statement or prediction to world truth.
		var remembered_text: String = str(source.text).replace("\n", " ").strip_edges()
		var reply: String = "嗯，我们先前聊到过：“%s”。你慢慢问，我也愿意接着说。" % remembered_text
		current.dialogue.append({"speaker":"npc","text":reply})
		option["used"] = true
		option["action_id"] = action.action_id
		option["memory_id"] = source.memory_id
		option["source_visit_id"] = source.visit_id
		option["source_kind"] = source.kind
		var presentation_events: Array = _advance(candidate,5)
		return _commit(candidate,action,"已温和追问，原话与商品来源已保留。",{"item_use_id":option.item_use_id,"visit_id":visit.visit_id,"memory_id":source.memory_id},presentation_events)
	return _fail("FOLLOWUP_UNAVAILABLE", "当前来客没有可用的澄心晶追问。")

func _ok(message: String, result: Dictionary) -> Dictionary:
	return {"success": true, "error_code": "", "message": message, "state_version": state.get("state_version", 0), "result": result}

func _content_failure_message() -> String:
	return "内容配置不可用。"

func _fail(error_code: String, message: String) -> Dictionary:
	message=BirthIdentityCopy.public_message(message)
	if message.is_empty():
		message=_content_failure_message()
	action_failed.emit(message)
	return {"success": false, "error_code": error_code, "message": message, "state_version": state.get("state_version", 0), "result": {}}

## Transient case drafts never enter a save until this authority commits them.
func _case_failure() -> Dictionary:
	return _fail("AICASE_INVALID",str(_case_copy.get("invalid",_content_failure_message())))

func _publish_case_session(session: Variant) -> void:
	_divination = session
	var topics: Array = session.data.topics + content.topics
	if dialogue_provider.has_method("update_topics"):
		dialogue_provider.update_topics(topics)
	elif dialogue_provider is MockProvider:
		dialogue_provider.configure(topics)

func _reset_case_generator() -> void:
	_case_attempted.clear()
	_case_admission_scheduled = false
	if _case_coordinator == null:
		_case_coordinator = CaseCoordinator.new()
		_case_coordinator.case_ready.connect(_case_ready)
	_case_coordinator.configure(self,_api_url,_api_model,_api_key,CaseTransport.load_config(),_case_runtime.get("policy",{}))

func _plan_daily(candidate: Dictionary) -> bool:
	DailyLoop.sync_mode(candidate,_sequential())
	var prior: Dictionary = candidate.people.arrivals.duplicate(false)
	DailyLoop.plan(candidate,daily_loop_config,people_config,_story_enabled(),_divination.data)
	if not candidate.daily_loop.planned:
		return false
	if not _sequential() or not _case_runtime.get("policy",{}).get("enabled",false) or not _divination.board_config.get("enabled",true):
		return true
	for id: String in candidate.daily_loop.arrival_ids:
		if prior.has(id):
			continue
		var row: Dictionary = candidate.people.arrivals[id]
		if row.source=="daily_loop" and row.daily_kind=="case" and row.daily_loop_index==0 and row.intent=="divination" and not row.has("story_rule_id"):
			if not EmergentStore.reserve_new(candidate,id,_case_runtime.policy).get("success",false):
				return false
	return true

func _case_binding(snapshot_state: Dictionary, arrival_id: String) -> Dictionary:
	var record: Dictionary = snapshot_state.get("divination",{}).get("emergent_cases",{}).get("instances",{}).get(arrival_id,{})
	if record.is_empty():
		return {}
	return {"save_id":str(snapshot_state.save_id),"arrival_id":arrival_id,"npc_id":str(record.npc_id),"case_id":str(record.case_id)}

func _prepare_daily_case(candidate: Dictionary, arrival_id: String) -> Dictionary:
	var binding := _case_binding(candidate,arrival_id)
	var instances: Dictionary = candidate.get("divination",{}).get("emergent_cases",{}).get("instances",{})
	if not binding.is_empty() and instances[arrival_id].status=="reserved":
		var selection: Dictionary = _case_coordinator.selected_for(binding)
		if selection.is_empty():
			selection = _case_coordinator.ready_for(binding)
		var proposed: Dictionary
		if selection.is_empty():
			proposed = EmergentStore.fallback(candidate,arrival_id,_case_runtime.policy,_case_runtime.codecs,_case_runtime.schema)
		else:
			proposed = EmergentStore.admit(candidate,arrival_id,selection.payload,selection.source,_case_runtime.policy,_case_runtime.codecs,_case_runtime.schema)
		if not proposed.get("success",false):
			return {"success":false}
		candidate = proposed.candidate
		var checked := _divination.candidate_for(candidate)
		if not checked.get("success",false):
			return {"success":false}
		var record: Dictionary = candidate.divination.emergent_cases.instances[arrival_id]
		var payload := {"definition":record.definition,"proof":record.proof,"expected_context":record.expected_context}
		if not _case_coordinator.remember_selected(binding,payload,record.source):
			return {"success":false}
		return {"success":true,"candidate":candidate,"session":checked.session,"binding":binding}
	var prepared := _divination.candidate_for(candidate)
	if not prepared.get("success",false):
		return {"success":false}
	return {"success":true,"candidate":candidate,"session":prepared.session,"binding":binding}

func pump_background_cases(ui_busy: bool = false) -> void:
	if ui_busy or _provider_pending or state.is_empty() or not _sequential() or _case_coordinator==null or OS.has_feature("web") or not _case_runtime.get("policy",{}).get("enabled",false):
		return
	var loop: Dictionary = state.get("daily_loop",{})
	if loop.get("phase") not in ["morning","reception"] or int(loop.get("cursor",-1))!=0 or not str(state.get("active_visit_id","")).is_empty():
		return
	var id := DailyLoop.next_arrival(state)
	var record: Dictionary = state.get("divination",{}).get("emergent_cases",{}).get("instances",{}).get(id,{})
	if record.get("status")!="reserved":
		return
	var binding := _case_binding(state,id)
	if not _case_coordinator.ready_for(binding).is_empty():
		_case_ready(binding)
		return
	var key := CaseSchema.definition_hash(binding)
	if _case_attempted.has(key) or _api_url.is_empty() or not _case_coordinator.status().configured:
		return
	# Only actual disclosed reports may cross the request boundary. Empty is the
	# smallest valid public whitelist; no fixed facts, plans, tools or proofs leave.
	var context := EmergentStore.context_for(state,id,[],_case_runtime.policy)
	if context.is_empty():
		return
	var profile: Dictionary = state.people.profiles[record.npc_id]
	_case_attempted[key] = true
	_case_coordinator.enqueue(binding,context,{"name":profile.name,"role":profile.role})

func _case_ready(binding: Dictionary) -> void:
	if _case_admission_scheduled or state.is_empty() or binding!=_case_binding(state,str(binding.get("arrival_id",""))):
		return
	_case_admission_scheduled = true
	_admit_ready_case.call_deferred(binding.duplicate(true))

func _admit_ready_case(binding: Dictionary) -> void:
	_case_admission_scheduled = false
	if _provider_pending or state.is_empty() or binding!=_case_binding(state,str(binding.get("arrival_id",""))):
		return
	var record: Dictionary = state.divination.emergent_cases.instances[binding.arrival_id]
	if record.get("status")!="reserved" or _case_coordinator.ready_for(binding).is_empty():
		return
	var id := "case_admit_"+CaseSchema.definition_hash(binding)
	await execute_action_async({"type":"admit_generated_case","action_id":id,"arrival_id":binding.arrival_id})

func _admit_generated_case(action: Dictionary) -> Dictionary:
	if not action.get("arrival_id") is String or _case_coordinator==null:
		return _case_failure()
	var binding := _case_binding(state,action.arrival_id)
	if binding.is_empty():
		return _case_failure()
	var held: Dictionary = _case_coordinator.selected_for(binding)
	if held.is_empty():
		held = _case_coordinator.ready_for(binding)
	if held.is_empty() or held.get("source",{}).get("kind")!="model":
		return _case_failure()
	var proposed := EmergentStore.admit(state,action.arrival_id,held.payload,held.source,_case_runtime.policy,_case_runtime.codecs,_case_runtime.schema)
	if not proposed.get("success",false):
		return _case_failure()
	var checked := _divination.candidate_for(proposed.candidate)
	if not checked.get("success",false) or not _case_coordinator.remember_selected(binding,held.payload,held.source):
		return _case_failure()
	var result := {"reservation_id":action.arrival_id,"case_id":proposed.case_id,"definition_hash":proposed.definition_hash}
	var committed := _commit(proposed.candidate,action,_case_copy.admitted,result)
	if committed.success:
		_case_coordinator.retire(binding)
	return committed

func _exit_tree() -> void:
	if _case_coordinator != null:
		_case_coordinator.shutdown()

func learning_view() -> Dictionary:
	return LearningStore.view(state,_divination.data) if not state.is_empty() else {}

func _learning_action(action: Dictionary) -> Dictionary:
	var candidate := state.duplicate(true)
	var outcome := LearningStore.handle(candidate,action,_divination.data)
	if not outcome.get("success",false): return _fail(outcome.get("error_code","LEARNING_UNAVAILABLE"),outcome.get("message",LearningStore.message()))
	return _commit(candidate,action,outcome.message,outcome.result)
