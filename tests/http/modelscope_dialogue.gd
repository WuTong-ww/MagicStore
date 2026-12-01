extends SceneTree

const PROVIDER_PATH := "res://scripts/providers/modelscope_dialogue_provider.gd"
var checks := 0
var failures := 0

class ControlledProvider extends "res://scripts/providers/modelscope_dialogue_provider.gd":
	var sent: Array[Dictionary] = []

	func _can_request() -> bool:
		return true

	func _start_request(method: String, body: String, pending: PendingRequest) -> void:
		var complete := pending.complete
		var request := {"method": method, "body": JSON.parse_string(body) if not body.is_empty() else {}, "complete": complete, "aborted": false}
		pending.abort = func() -> void:
			request.aborted = true
		sent.append(request)

func _initialize() -> void:
	call_deferred("run")

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures += 1
		printerr("MODELSCOPE DIALOGUE FAIL: " + label)

func run() -> void:
	check(FileAccess.file_exists(PROVIDER_PATH), "ModelScope provider exists")
	if FileAccess.file_exists(PROVIDER_PATH):
		var provider: RefCounted = load(PROVIDER_PATH).new()
		provider.configure(root)
		check(not provider.is_available() and not await provider.check_availability(), "native runs have no public Web transport")
		check((await provider.request_reply({"dialogue_mode": "followup"})).reason == "AI_DISABLED", "native runs cannot post")
		var body := {
			"dialogue_mode": "commission_chat", "input_text": "想买点茶",
			"allowed_item_ids": ["tea"], "letter_text": "不应发给委托", "custom_topics": [{}],
			"world_facts": [{"private": true}], "action_id": "local-only"
		}
		check(provider._request_body(body) == {"dialogue_mode": "commission_chat", "input_text": "想买点茶", "allowed_item_ids": ["tea"]}, "only public contract keys for the active mode leave the client")
		check(provider._request_body({"dialogue_mode": "letter_polish", "letter_text": "来信原文", "allowed_item_ids": ["tea"]}) == {"dialogue_mode": "letter_polish", "letter_text": "来信原文"}, "letters send the original and omit stock metadata")
		check(provider._request_body({"dialogue_mode": "unknown"}).is_empty(), "unrecognized modes cannot post")
		var reply := {"reply_text": "可以看看这款。", "intent": "recommend_item", "clue_ids": [], "needs_clarification": false, "error_code": "", "item_id": "tea"}
		check(provider._reply_result(200, "online", JSON.stringify(reply), "") == {"ok": true, "reply": reply}, "parsed online reply is available to the game for effect validation")
		check(provider._reply_result(200, "offline", JSON.stringify(reply), "").reason == "UPSTREAM_INVALID_OR_UNAVAILABLE", "a 200 offline response does not count as generation")
		check(provider._reply_result(200, "online", "{", "").reason == "UPSTREAM_INVALID_OR_UNAVAILABLE", "malformed online reply falls back")
		check(provider._reply_result(503, "offline", '{"error_code":"AI_DISABLED"}', "").reason == "AI_DISABLED", "disabled response preserves the fixed reason")
		check(provider._reply_result(429, "offline", '{"error_code":"RATE_LIMITED"}', "").reason == "RATE_LIMITED", "rate-limited response preserves the fixed reason")
		check(provider._reply_result(0, "", "", "UPSTREAM_TIMEOUT").reason == "UPSTREAM_TIMEOUT", "deadline triggers the timeout fallback")
	_check_overlapping_letters()
	_check_cancel_dialogue()
	_check_availability_boundaries()
	print("MODELSCOPE DIALOGUE: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)

func _check_overlapping_letters() -> void:
	var provider := ControlledProvider.new()
	provider._set_available(true)
	var replies := {}
	_collect_letter(provider, "第一封", replies)
	_collect_letter(provider, "第二封", replies)
	check(provider.sent.size() == 2, "both letter requests reach the browser transport while pending")
	if provider.sent.size() != 2:
		return
	check(provider.sent[0].body.letter_text == "第一封" and provider.sent[1].body.letter_text == "第二封", "requests preserve their own letter bodies")
	provider.sent[1].complete.call([200, "online", '{"error_code":"","reply_text":"第二封润色"}', ""])
	check(replies.size() == 1 and replies.get("第二封", {}).get("reply", {}).get("reply_text") == "第二封润色", "second reply settles only its own request")
	provider.sent[0].complete.call([0, "", "", "UPSTREAM_TIMEOUT"])
	check(replies.size() == 2 and replies.get("第一封", {}).get("reason") == "UPSTREAM_TIMEOUT", "first timeout stays attached to the first request")
	check(not provider.is_available(), "a network timeout marks online dialogue unavailable")

func _collect_letter(provider: ControlledProvider, text: String, replies: Dictionary) -> void:
	replies[text] = await provider.request_reply({"dialogue_mode": "letter_polish", "letter_text": text})

func _collect_availability(provider: ControlledProvider, outcome: Dictionary) -> void:
	outcome.available = await provider.check_availability()

func _check_cancel_dialogue() -> void:
	var provider := ControlledProvider.new()
	var probe := {}
	_collect_availability(provider, probe)
	provider.cancel_dialogue()
	check(provider.sent[0].method == "HEAD" and not provider.sent[0].aborted, "cancel leaves the capability probe active")
	provider.sent[0].complete.call([204, "online", "", ""])
	check(probe.get("available", false), "the capability probe can complete after cancel")

	var replies := {}
	_collect_letter(provider, "取消甲", replies)
	_collect_letter(provider, "取消乙", replies)
	provider.cancel_dialogue()
	check(provider.sent[1].aborted and provider.sent[2].aborted, "cancel aborts both active POSTs")
	provider.sent[1].complete.call([200, "online", '{"error_code":"","reply_text":"取消后的回复"}', ""])
	provider.sent[2].complete.call([0, "", "", "CANCELLED"])
	check(replies.get("取消甲", {}).get("reason") == "CANCELLED" and replies.get("取消乙", {}).get("reason") == "CANCELLED", "both active POSTs settle as cancelled")
	_collect_letter(provider, "新请求", replies)
	if provider.sent[1].complete.is_valid():
		provider.sent[1].complete.call([200, "online", '{"error_code":"","reply_text":"过期回复"}', ""])
	check(not replies.has("新请求"), "a stale callback cannot settle a new request")
	provider.sent[3].complete.call([200, "online", '{"error_code":"","reply_text":"新回复"}', ""])
	check(replies.get("新请求", {}).get("reply", {}).get("reply_text") == "新回复", "a new POST can complete after cancel")

func _check_availability_boundaries() -> void:
	var provider := ControlledProvider.new()
	var probe := {}
	_collect_availability(provider, probe)
	provider.sent[0].complete.call([204, "", "", ""])
	check(probe.get("available") == false and not provider.is_available(), "an unmarked 204 cannot enable dialogue")
	_collect_availability(provider, probe)
	provider.sent[1].complete.call([204, "online", "", ""])
	check(probe.get("available") == true and provider.is_available(), "the gateway's marked 204 enables dialogue")

	var replies := {}
	_collect_letter(provider, "限额", replies)
	provider.sent[2].complete.call([429, "offline", '{"error_code":"RATE_LIMITED"}', ""])
	check(provider.is_available(), "HTTP 429 leaves the dialogue feature available")
	_collect_letter(provider, "本轮审核回退", replies)
	provider.sent[3].complete.call([502, "offline", '{"error_code":"UPSTREAM_INVALID_OR_UNAVAILABLE"}', ""])
	check(provider.is_available(), "HTTP 502 leaves the dialogue feature available")
