extends RefCounted
## Read-only disclosure policy. Persistence belongs to existing action receipts;
## the original board, event effects and story records remain authoritative.
const Schema = preload("res://scripts/divination/case_schema.gd")
const StoryContent = preload("res://scripts/story/story_content.gd")
const CommissionFlow = preload("res://scripts/shop/commission_flow.gd")
const CONFIG_PATH := "res://data/ui/case_echo.json"
const COPY_KEYS := ["saved_pending","review_saved","title","pending_stamp","correct_stamp","later_answer","fallback_answer","pending_footer","delayed_footer","departure","revisit","stats","sale_message","note_message","close"]
const LAYOUT_KEYS := ["row_seconds","gap","padding","body_font","small_font","title_font","stamp_font","stamp_width","close_height","lamp_count","lamp_width","lamp_height","lamp_gap","line_width"]
const COLOR_KEYS := ["ink","muted","pending","correct","amber","dark","strike"]

static func load_config() -> Dictionary:
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(CONFIG_PATH))
	return value if config_valid(value) else {}

static func _keys(value: Variant, expected: Array) -> bool:
	return value is Dictionary and value.size()==expected.size() and expected.all(func(key: String) -> bool: return value.has(key))

static func _text(value: Variant) -> bool:
	return value is String and not value.strip_edges().is_empty() and value.length()<=2000

static func _number(value: Variant, low: float, high: float) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value)>=low and float(value)<=high

static func config_valid(value: Variant) -> bool:
	if not _keys(value,["version","copy","layout","colors","pronouns"]) or value.version is bool or value.version!=1:
		return false
	if not _keys(value.copy,COPY_KEYS) or not value.copy.values().all(func(item: Variant) -> bool: return _text(item)):
		return false
	for pair: Array in [["title",["guest_name","case_title"]],["later_answer",["answer"]],["pending_footer",["pronoun"]],["delayed_footer",["pronoun"]],["departure",["pronoun"]],["stats",["income","reputation"]],["sale_message",["item_name","income"]],["note_message",["title"]]]:
		for field: String in pair[1]:
			if not str(value.copy[pair[0]]).contains("{"+field+"}"): return false
	if not _keys(value.layout,LAYOUT_KEYS) or not _number(value.layout.row_seconds,0.1,2.0):
		return false
	for key: String in LAYOUT_KEYS:
		if key=="row_seconds": continue
		if not _number(value.layout[key],1,128) or floor(float(value.layout[key]))!=float(value.layout[key]): return false
	if int(value.layout.lamp_count)!=3:
		return false
	if not _keys(value.colors,COLOR_KEYS) or not value.colors.values().all(func(item: Variant) -> bool: return item is String and Color.html_is_valid(item)):
		return false
	if not _keys(value.pronouns,["female","male","neutral","by_npc"]) or not value.pronouns.by_npc is Dictionary or value.pronouns.by_npc.is_empty():
		return false
	for key: String in ["female","male","neutral"]:
		if not _text(value.pronouns[key]): return false
	for id: Variant in value.pronouns.by_npc:
		if not id is String or not id.begins_with("npc_") or value.pronouns.by_npc[id] not in [value.pronouns.female,value.pronouns.male,value.pronouns.neutral]: return false
	return true

static func _case(state: Dictionary, visit_id: String) -> Dictionary:
	return state.get("divination",{}).get("cases",{}).get(visit_id,{})

static func _closed(state: Dictionary, visit_id: String) -> bool:
	return _case(state,visit_id).get("board",{}).get("phase")=="closed"

static func receipt_id(state: Dictionary, visit_id: String) -> String:
	return "r4_echo_"+(str(state.get("save_id",""))+":"+visit_id).sha256_text()

static func is_deferred(state: Dictionary, visit_id: String) -> bool:
	if not _closed(state,visit_id): return false
	for receipt: Dictionary in state.get("processed_actions",{}).values():
		var result: Dictionary = receipt.get("result",{})
		if receipt.get("success",false) and receipt.get("action_type")=="case_close" and result.get("visit_id")==visit_id and result.get("echo_deferred")==true:
			return true
	return false

static func is_revealed(state: Dictionary, visit_id: String) -> bool:
	if not _closed(state,visit_id): return false
	# Every pre-hotfix closed board already exposed its result. No migration,
	# fabricated receipt or animation is required for those historical cases.
	if not is_deferred(state,visit_id): return true
	var receipt: Dictionary = state.get("processed_actions",{}).get(receipt_id(state,visit_id),{})
	return receipt.get("success")==true and receipt.get("action_type")=="set_free_question" and receipt.get("result",{}).get("echo_revealed")==true and receipt.result.get("visit_id")==visit_id

static func _ending_source(state: Dictionary, visit_id: String) -> Dictionary:
	var ending: Dictionary = state.get("story",{}).get("ending",{})
	return ending if ending.get("source_visit_id")==visit_id else {}

static func _delayed_ending(state: Dictionary, visit_id: String) -> bool:
	var ending := _ending_source(state,visit_id)
	if ending.is_empty(): return false
	var config := StoryContent.load_config()
	return int(config.get("rules",{}).get("ending",{}).get("delay_by_advice",{}).get(ending.get("route_id",""),0))>0

static func letter_ready(state: Dictionary, visit_id: String) -> bool:
	if not is_deferred(state,visit_id) or not _delayed_ending(state,visit_id): return true
	var ending := _ending_source(state,visit_id)
	var milestone: Dictionary = state.get("story",{}).get("milestones",{}).get(ending.get("milestone_id",""),{})
	return ending.get("status")=="complete" and milestone.get("status")=="complete" and int(state.get("clock_minutes",0))>=int(milestone.get("due_at",2147483647))

static func matching_report(state: Dictionary, visit_id: String) -> Dictionary:
	var event: Dictionary = _case(state,visit_id).get("event",{})
	var report: Dictionary = event.get("feedback",{}).get("report",{})
	if report.is_empty() or report.get("event_id")!=event.get("event_id") or str(report.get("feedback_id","")).is_empty() or str(report.get("text","")).is_empty() or not letter_ready(state,visit_id):
		return {}
	return report

static func review_available(state: Dictionary, visit_id: String) -> bool:
	if not _closed(state,visit_id): return false
	if is_revealed(state,visit_id): return true
	if not matching_report(state,visit_id).is_empty(): return true
	# Direct endings have no next morning to wait for. Their existing private
	# completion opens the same saved notebook review before any ending text.
	var ending := _ending_source(state,visit_id)
	return not _delayed_ending(state,visit_id) and ending.get("status")=="complete"

static func ending_review_pending(state: Dictionary) -> String:
	var ending: Dictionary = state.get("story",{}).get("ending",{})
	var id := str(ending.get("source_visit_id",""))
	return id if ending.get("status")=="complete" and is_deferred(state,id) and not is_revealed(state,id) else ""

static func _pronoun(state: Dictionary, visit_id: String, config: Dictionary) -> String:
	var npc_id := str(_case(state,visit_id).get("npc_id",""))
	var profile: Dictionary = state.get("people",{}).get("profiles",{}).get(npc_id,{})
	return str(config.pronouns.by_npc.get(npc_id,config.pronouns.get(profile.get("gender_group","neutral"),config.pronouns.neutral)))

static func public_view(state: Dictionary, visit_id: String, definitions: Dictionary) -> Dictionary:
	var config := load_config()
	if config.is_empty() or not _closed(state,visit_id): return {"enabled":false}
	var case := _case(state,visit_id)
	var definition := Schema.definition_for_board(case.board,definitions)
	if definition.is_empty(): return {"enabled":false}
	var revealed := is_revealed(state,visit_id)
	var profile: Dictionary = state.get("people",{}).get("profiles",{}).get(case.get("npc_id",""),{})
	var copy: Dictionary = config.copy.duplicate(true)
	var words := {"pronoun":_pronoun(state,visit_id,config)}
	copy.departure = str(copy.departure).format(words)
	copy.pending_footer = str(copy.delayed_footer if _delayed_ending(state,visit_id) else copy.pending_footer).format(words)
	if not _delayed_ending(state,visit_id) and _ending_source(state,visit_id).get("status") == "complete": copy.pending_footer = str(copy.revisit)
	var view := {"enabled":true,"visit_id":visit_id,"title":str(definition.get("title","")),"guest_name":str(profile.get("name","")),"pending":not revealed,"revealed":revealed,"review_available":review_available(state,visit_id),"receipt_id":receipt_id(state,visit_id),"rows":[],"copy":copy}
	for slot: Dictionary in definition.get("deduction_slots",[]):
		var selected_id := str(case.board.answers.get(slot.id,""))
		var selected_text := ""
		var right_text := ""
		for answer: Dictionary in slot.get("answers",[]):
			if answer.id==selected_id: selected_text = str(answer.get("text",""))
			if answer.id==slot.get("correct_answer"): right_text = str(answer.get("text",""))
		var row := {"title":str(slot.get("title","")),"selected_text":selected_text}
		if revealed:
			row.merge({"correct":selected_id==slot.get("correct_answer"),"answer":right_text if not right_text.is_empty() else str(copy.fallback_answer)})
		view.rows.append(row)
	if revealed:
		view["lamps"] = clampi(int(case.get("stars",case.board.closure.get("stars",0))),1,int(config.layout.lamp_count))
		view["income"] = _income(state,visit_id)
		view["reputation"] = _reputation(state,visit_id)
	return view

static func _income(state: Dictionary, visit_id: String) -> int:
	var result := 0
	for entry: Dictionary in state.get("divination",{}).get("ledger",[]):
		if entry.get("visit_id")!=visit_id or entry.get("payment",{}).get("kind")!="coins": continue
		if entry.get("to")=="player": result += int(entry.payment.get("amount",0))
		elif entry.get("from")=="player": result -= int(entry.payment.get("amount",0))
	for entry: Dictionary in state.get("shop",{}).get("ledger",[]):
		if entry.get("category")=="product" and entry.get("result",{}).get("visit_id")==visit_id:
			result += int(entry.get("coins",0))
	return result

static func _reputation(state: Dictionary, visit_id: String) -> int:
	var result := 0
	var applied: Array = state.get("shop",{}).get("effects_applied",[])
	for effect: Dictionary in state.get("divination",{}).get("effects",[]):
		if effect.get("visit_id")==visit_id and effect.get("kind")=="reputation" and effect.get("recipient")=="C" and effect.get("effect_id") in applied:
			result += int(effect.get("amount",0))
	return result

static func letters_view(state: Dictionary) -> Array:
	var rows: Array = []
	var commissions := CommissionFlow.daily_visit_kinds(state)
	for visit_id: String in state.get("divination",{}).get("cases",{}):
		if commissions.has(visit_id): continue
		var case := _case(state,visit_id)
		var report := matching_report(state,visit_id)
		if report.is_empty(): continue
		var name := str(state.get("people",{}).get("profiles",{}).get(case.get("npc_id",""),{}).get("name",""))
		rows.append({"name":name,"text":str(report.text),"visit_id":visit_id,"event_id":str(report.event_id),"feedback_id":str(report.feedback_id),"review_available":review_available(state,visit_id),"revealed":is_revealed(state,visit_id),"at":int(report.get("at",0)),"closed_at":int(case.get("board",{}).get("closure",{}).get("at",0))})
	rows.sort_custom(func(a: Dictionary,b: Dictionary) -> bool:
		if a.at!=b.at: return a.at<b.at
		if a.closed_at!=b.closed_at: return a.closed_at<b.closed_at
		return a.visit_id<b.visit_id)
	for row: Dictionary in rows:
		row.erase("at")
		row.erase("closed_at")
	return rows

static func hidden_reunion_texts(state: Dictionary, visit_id: String) -> Array:
	var texts: Array = []
	if not is_deferred(state,visit_id) or is_revealed(state,visit_id): return texts
	var config := StoryContent.load_config()
	for row: Dictionary in state.get("story",{}).get("disclosures",{}).values():
		if row.get("kind")=="reunion" and row.get("source_visit_id")==visit_id:
			var text := str(config.get("rules",{}).get("ending",{}).get("routes",{}).get(row.get("choice_id",""),{}).get("text",""))
			if not text.is_empty(): texts.append(text)
	return texts

static func filter_dialogue(state: Dictionary, visit_id: String, dialogue: Array) -> Array:
	var hidden := hidden_reunion_texts(state,visit_id)
	return dialogue.filter(func(row: Dictionary) -> bool: return row.get("text","") not in hidden).duplicate(true)

static func filter_event(state: Dictionary, visit_id: String, public_event: Dictionary) -> Dictionary:
	var visible: Dictionary = public_event.duplicate(true)
	if not is_deferred(state,visit_id) or is_revealed(state,visit_id): return visible
	visible["evaluation"] = "pending"
	var report: Dictionary = visible.get("report",{})
	if not letter_ready(state,visit_id):
		visible["report"] = {}
		if visible.get("status")=="reported": visible.status = "awaiting_feedback"
	else:
		for key: String in ["evaluation","outcome","occurrence","actual_action","occurred_at","can_review"]: report.erase(key)
	for key: String in ["stars","correct","answer","outcome","occurrence","actual_action"]: visible.erase(key)
	return visible
