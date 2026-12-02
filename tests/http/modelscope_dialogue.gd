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
	_check_followup_retry_transport()
	_check_availability_boundaries()
	var settings_script := load("res://scripts/ui/main.gd") as GDScript
	check(settings_script != null and settings_script.can_instantiate(), "the settings status row script loads")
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

func _collect_followup(provider: ControlledProvider, text: String, replies: Dictionary) -> void:
	replies[text] = await provider.request_reply({"dialogue_mode":"followup","input_text":text})

func _check_followup_retry_transport() -> void:
	var provider := ControlledProvider.new()
	provider._set_available(true)
	var replies := {}
	_collect_followup(provider,"没有听清",replies)
	var fallback := {"intent":"clarify","error_code":"FOLLOWUP_RETRY","reply_text":"  能再说一遍吗？  ",
		"clue_ids":[],"branch_id":"","needs_clarification":true,"mood":"neutral","followup_questions":[]}
	provider.sent[0].complete.call([200,"online",JSON.stringify(fallback),""])
	check(replies.get("没有听清",{}).get("reason") == "FOLLOWUP_RETRY" and not replies["没有听清"].get("ok",true),"HTTP 200 retry envelope is a retryable failure")
	check(replies.get("没有听清",{}).get("fallback_text") == "能再说一遍吗？","the authored fallback is trimmed and available for ephemeral display")
	check(not provider._reply_result(502,"offline",JSON.stringify(fallback),"",true).has("fallback_text"),"an HTTP error cannot display server prose")
	check(not provider._reply_result(200,"online",JSON.stringify(fallback),"",false).has("fallback_text"),"retry text does not enter non-followup dialogue")
	var forged := fallback.duplicate(true)
	forged.clue_ids = ["should_not_unlock"]
	check(not provider._reply_result(200,"online",JSON.stringify(forged),"",true).has("fallback_text"),"forged effects prevent fallback text display")
	_collect_followup(provider,"网络超时",replies)
	provider.sent[1].complete.call([0,"","","UPSTREAM_TIMEOUT"])
	check(replies.get("网络超时",{}).get("reason") == "UPSTREAM_TIMEOUT" and provider.is_available(),"followup timeout leaves the next attempt available")
	_collect_followup(provider,"再问一次",replies)
	check(provider.sent.size() == 3,"a new followup travels through the transport after timeout")
	if provider.sent.size() == 3:
		provider.sent[2].complete.call([200,"online",'{"intent":"clarify","error_code":"","reply_text":"我说的是那本旧笔记。","clue_ids":[]}',""])
		check(replies.get("再问一次",{}).get("ok",false),"a subsequent effective reply can be approved")

func _collect_availability(provider: ControlledProvider, outcome: Dictionary) -> void:
	outcome.available = await provider.check_availability()

func _check_cancel_dialogue() -> void:
	var provider := ControlledProvider.new()
	var probe := {}
	_collect_availability(provider, probe)
	provider.cancel_dialogue()
	check(provider.sent[0].method == "GET" and not provider.sent[0].aborted, "cancel leaves the GET status probe active")
	provider.sent[0].complete.call([200, "", '{"configured":true,"missing":[],"upstream":"ok"}', ""])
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

func _simulate_probe(provider: ControlledProvider, text: String, status: int = 200, error: String = "") -> bool:
	var probe := {}
	_collect_availability(provider, probe)
	var request: Dictionary = provider.sent.back()
	check(request.method == "GET" and request.body.is_empty(), "availability only issues a GET with no body")
	request.complete.call([status, "", text, error])
	return probe.get("available", false)

func _check_availability_boundaries() -> void:
	var provider := ControlledProvider.new()
	var game := root.get_node("GameState")
	var prior: RefCounted = game._modelscope_dialogue
	game._modelscope_dialogue = provider
	var status_changes: Array[String] = []
	provider.status_changed.connect(func() -> void: status_changes.append(game.modelscope_settings_status()))
	check(not provider.is_available(), "the pending initial probe does not enable dialogue")
	check(game.modelscope_settings_status() == "客人今晚话不多（正在联系对话服务）", "settings renders a player-friendly pending status")

	check(not _simulate_probe(provider, "{"), "malformed responses are unavailable")
	check(not _simulate_probe(provider, '{"configured":true,"missing":["DEEPSEEK_MODEL"],"upstream":"ok"}'), "contradictory status cannot enable dialogue")
	check(game.modelscope_settings_status() == "客人今晚话不多（对话服务连不上）", "settings gives a plain-language connection reason")
	check(not _simulate_probe(provider, '{"configured":false,"missing":["DEEPSEEK_API_KEY"],"upstream":"not_checked"}'), "unconfigured status cannot enable dialogue")
	check(status_changes.back() == "客人今晚话不多（对话服务未配置）", "the reason updates even when availability stays false")

	for upstream: String in ["timeout", "dns", "tls", "http_401", "unknown"]:
		var status := JSON.stringify({"configured": true, "missing": [], "upstream": upstream})
		check(not _simulate_probe(provider, status), "failed upstream status cannot enable dialogue / " + upstream)

	var healthy := '{"configured":true,"missing":[],"upstream":"ok"}'
	check(not _simulate_probe(provider, healthy, 405), "HTTP failure cannot enable dialogue even with a healthy body")
	check(not _simulate_probe(provider, "", 0, "UPSTREAM_TIMEOUT"), "a network timeout cannot enable dialogue")
	check(_simulate_probe(provider, healthy), "healthy status enables dialogue without any HEAD result")
	check(game.modelscope_settings_status() == "店里的客人今晚愿意多聊几句", "settings shows the current availability")
	check(_simulate_probe(provider, '{"configured":true,"missing":[],"upstream":"not_checked"}'), "configured status can use the cached unchecked state")

	var replies := {}
	_collect_letter(provider, "限额", replies)
	provider.sent.back().complete.call([429, "offline", '{"error_code":"RATE_LIMITED"}', ""])
	check(provider.is_available(), "HTTP 429 leaves the dialogue feature available")
	_collect_letter(provider, "本轮审核回退", replies)
	provider.sent.back().complete.call([502, "offline", '{"error_code":"UPSTREAM_INVALID_OR_UNAVAILABLE"}', ""])
	check(provider.is_available(), "HTTP 502 leaves the dialogue feature available")
	game._modelscope_dialogue = prior
