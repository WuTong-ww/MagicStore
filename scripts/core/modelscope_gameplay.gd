extends RefCounted
## Public request fields and local authority checks for the Studio-only calls.

const DialoguePolicy = preload("res://scripts/providers/dialogue_policy.gd")
const PATH := "res://data/ai/modelscope_gameplay.json"
const FOLLOWUP_ACTION_ID_PREFIX := "r4_ai_followup_"
const REPLY_KEYS := ["reply_text","intent","clue_ids","needs_clarification","error_code","branch_id","followup_questions","mood","item_id"]
const COPY_KEYS := ["settings_available","settings_unavailable","settings_reason_missing","settings_reason_connection",
	"settings_reason_checking","followup","followup_placeholder","followup_waiting","followup_skip","thinking","clue_found","clue_source","followup_saved",
	"followup_unavailable","followup_retry","cancelled","offline","commission_prompt","greeting_prompt","advice_memory","letter_prompt","invalid_input"]

static func load_config() -> Dictionary:
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	return value if config_valid(value) else {}

static func config_valid(value: Variant) -> bool:
	if not value is Dictionary or value.size() != 6 or value.get("version") != 1:
		return false
	for key: String in ["followup_max_chars","commission_max_chars","reply_max_chars"]:
		var limit: Variant = value.get(key)
		if not (limit is int or limit is float) or not is_finite(float(limit)) or float(limit) != floorf(float(limit)):
			return false
		var maximum: int = 80 if key == "followup_max_chars" else (120 if key == "commission_max_chars" else 600)
		if int(limit) < 1 or int(limit) > maximum:
			return false
	var animation: Variant = value.get("followup_animation")
	if not animation is Dictionary or animation.size() != 2:
		return false
	for key: String in ["seconds_per_character", "max_seconds"]:
		var duration: Variant = animation.get(key)
		if not (duration is int or duration is float) or not is_finite(float(duration)) or float(duration) <= 0.0:
			return false
	var words: Variant = value.get("copy")
	if not words is Dictionary or words.size() != COPY_KEYS.size():
		return false
	for key: String in COPY_KEYS:
		if not words.get(key) is String or words[key].strip_edges().is_empty():
			return false
	return words.advice_memory.contains("{text}") and words.settings_unavailable.contains("{reason}")

static func followup_action_id(visit_id: String) -> String:
	return FOLLOWUP_ACTION_ID_PREFIX + visit_id.sha256_text()

static func _public_memories(rows: Array) -> Array:
	var result: Array = []
	for row: Variant in rows:
		if not row is Dictionary or row.get("audience") != "both" or row.get("kind") not in ["statement","feedback","event","clue","prediction"]:
			continue
		if not row.get("text") is String or row.text.strip_edges().is_empty():
			continue
		var entry: Dictionary = {"audience":"both","kind":row.kind,"text":row.text.left(500)}
		for key: String in ["memory_id","topic_id"]:
			if row.get(key) is String and not row[key].is_empty():
				entry[key] = row[key]
		result.append(entry)
	return result.slice(-8)

static func _followup_sources(rows: Array) -> Array:
	var sources: Array = []
	for row: Variant in rows:
		if not row is Dictionary or row.get("bonus",false) or row.get("kind") not in ["fact","testimony"]:
			continue
		if not row.get("id") is String or not row.get("text") is String or row.text.strip_edges().is_empty():
			continue
		sources.append({"source_id":"case:"+row.id,"kind":"fact" if row.kind == "fact" else "statement","text":row.text})
	return sources

static func request(mode: String, guest: Dictionary, text: String, case_id: String, visit_id: String, options: Dictionary = {}) -> Dictionary:
	var npc: Dictionary = {}
	for key: String in ["name","role","personality","speech_style"]:
		if guest.get(key) is String:
			npc[key] = guest[key]
	var effects := {"clarify":{"clue_ids":[],"branch_id":""}}
	var clues: Array = []
	var extra: Dictionary = {}
	match mode:
		"followup":
			var clue_id: Variant = options.get("clue_id")
			if not clue_id is String or clue_id.is_empty():
				return {}
			clues = [clue_id]
			effects["reveal_clue"] = {"clue_ids":clues.duplicate(),"branch_id":""}
			extra["dialogue_sources"] = _followup_sources(options.get("evidence",[]))
		"commission_chat":
			var items: Array = options.get("item_ids",[]).duplicate()
			extra["allowed_item_ids"] = items
			if not items.is_empty():
				effects["recommend_item"] = {"clue_ids":[],"branch_id":""}
		"letter_polish":
			extra["letter_text"] = options.get("letter_text","")
			effects["polish_letter"] = {"clue_ids":[],"branch_id":""}
		"returning_guest":
			pass
		_:
			return {}
	var body := {"dialogue_mode":mode,"npc":npc,"safe_persona":npc.duplicate(),"input_text":text,
		"case_id":case_id,"visit_id":visit_id,"topic_id":"","allowed_intents":effects.keys(),
		"allowed_clue_ids":clues,"allowed_branch_ids":[],"allowed_effects":effects,
		"known_memories":_public_memories(options.get("memories",[]))}
	if options.has("dialogue"):
		body["current_dialogue"] = options.dialogue
	body.merge(extra)
	return body

static func approve(envelope: Variant, request_body: Dictionary, reply_limit: int = 600) -> Dictionary:
	if not envelope is Dictionary or envelope.get("ok") != true or not envelope.get("reply") is Dictionary:
		return {}
	var reply: Dictionary = envelope.reply
	for key: Variant in reply:
		if key not in REPLY_KEYS:
			return {}
	var intent: Variant = reply.get("intent")
	var text: Variant = reply.get("reply_text")
	var mood: Variant = reply.get("mood",DialoguePolicy.default_mood())
	if not intent is String or intent not in request_body.get("allowed_intents",[]) or reply.get("error_code") != "" or reply.get("branch_id","") != "":
		return {}
	if not text is String or text.strip_edges().is_empty() or text.length() > reply_limit or not DialoguePolicy.mood_valid(mood):
		return {}
	if not reply.get("needs_clarification") is bool or not reply.get("clue_ids") is Array:
		return {}
	var effects: Dictionary = request_body.allowed_effects[intent]
	if reply.clue_ids != effects.clue_ids:
		return {}
	var item_id: Variant = reply.get("item_id","")
	if not item_id is String or (intent == "recommend_item" and (item_id.is_empty() or item_id not in request_body.get("allowed_item_ids",[]))):
		return {}
	if intent != "recommend_item" and reply.has("item_id"):
		return {}
	return {"intent":intent,"reply_text":text.strip_edges(),"clue_ids":reply.clue_ids.duplicate(),"item_id":item_id,"mood":mood}
