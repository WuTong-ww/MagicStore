extends RefCounted
## Sends the game's public dialogue projection to the ModelScope page's own
## endpoint. Gameplay validates the returned dialogue and effects.

signal availability_changed(available: bool)
signal status_changed

const PublicWeb = preload("res://scripts/core/public_web.gd")
const Gateway = preload("res://scripts/providers/http_dialogue_provider.gd")
const MODES := ["followup", "returning_guest", "commission_chat", "letter_polish"]
const STATUS_REASONS := {
	400: "INVALID_REQUEST", 429: "RATE_LIMITED", 502: "UPSTREAM_INVALID_OR_UNAVAILABLE",
	503: "AI_DISABLED", 504: "UPSTREAM_TIMEOUT"
}
const UNAVAILABLE := "UPSTREAM_INVALID_OR_UNAVAILABLE"
const FOLLOWUP_RETRY := "FOLLOWUP_RETRY"
const FOLLOWUP_RETRY_FIELDS := ["intent","error_code","reply_text","clue_ids","branch_id","needs_clarification","mood","followup_questions"]

class PendingRequest extends RefCounted:
	signal completed(response: Array)
	var callback: JavaScriptObject
	var abort: Callable
	var cancelled := false

	func cancel() -> void:
		if cancelled:
			return
		cancelled = true
		if abort.is_valid():
			abort.call()

	func complete(args: Array) -> void:
		if cancelled:
			completed.emit([0, "", "", "CANCELLED"])
		else:
			completed.emit([int(args[0]), str(args[1]), str(args[2]), str(args[3])])

var _host: Node
var _bridge: JavaScriptObject
var _session_id := ""
var _available := false
var _availability_reason := "CHECKING"
var _checking_availability := false
var _pending_posts: Array[PendingRequest] = []

func configure(host: Node) -> void:
	_host = host
	if not PublicWeb.modelscope_ai_enabled() or OS.get_name() != "Web":
		return
	_bridge = JavaScriptBridge.get_interface("MagicStoreDialogue")
	if _bridge != null and _session_id.is_empty():
		_session_id = Crypto.new().generate_random_bytes(16).hex_encode()

func is_available() -> bool:
	return _available and _can_request()

func availability_reason() -> String:
	return _availability_reason

func check_availability() -> bool:
	if not _can_request():
		_set_available(false)
		return false
	if _checking_availability or not _pending_posts.is_empty():
		return _available
	_checking_availability = true
	var response := await _request("GET", "")
	_checking_availability = false
	var reason := _status_reason(response[0], response[2], response[3])
	_set_available(reason.is_empty(), reason)
	return is_available()

func _status_reason(status: int, text: String, transport_error: String) -> String:
	if status != 200 or not transport_error.is_empty():
		return UNAVAILABLE
	var json := JSON.new()
	if json.parse(text) != OK or not json.data is Dictionary:
		return UNAVAILABLE
	var payload: Dictionary = json.data
	if not payload.get("configured") is bool or not payload.get("missing") is Array \
			or not payload.get("upstream") is String:
		return UNAVAILABLE
	if not payload.configured:
		return "AI_DISABLED"
	if not payload.missing.is_empty() or not payload.upstream in ["ok", "not_checked"]:
		return UNAVAILABLE
	return ""

func request_reply(body: Dictionary) -> Dictionary:
	if not is_available():
		return {"ok": false, "reason": "AI_DISABLED"}
	var request := _request_body(body)
	if request.is_empty():
		return {"ok": false, "reason": "INVALID_REQUEST"}
	if _checking_availability:
		return {"ok": false, "reason": UNAVAILABLE}
	var response := await _request("POST", JSON.stringify(request))
	var followup: bool = request.dialogue_mode == "followup"
	var result := _reply_result(response[0], response[1], response[2], response[3], followup)
	if not followup:
		var reason: String = result.get("reason", "")
		if reason == "AI_DISABLED":
			_set_available(false, reason)
		elif response[0] == 0 and reason != "CANCELLED":
			_set_available(false)
	return result

func cancel_dialogue() -> void:
	for pending: PendingRequest in _pending_posts.duplicate():
		pending.cancel()

func _can_request() -> bool:
	return is_instance_valid(_host) and _host.is_inside_tree() and _bridge != null and not _session_id.is_empty()

func _set_available(available: bool, reason: String = UNAVAILABLE) -> void:
	var availability_changed_now := _available != available
	var next_reason := "" if available else reason
	var reason_changed := _availability_reason != next_reason
	_available = available
	_availability_reason = next_reason
	if availability_changed_now:
		availability_changed.emit(available)
	if availability_changed_now or reason_changed:
		status_changed.emit()

func _request(method: String, body: String) -> Array:
	var pending := PendingRequest.new()
	# Keep this callback alive until its own fetch finishes, including when a
	# later request completes first.
	if method == "POST":
		_pending_posts.append(pending)
	_start_request(method, body, pending)
	var response: Array = await pending.completed
	_pending_posts.erase(pending)
	pending.callback = null
	pending.abort = Callable()
	return response

func _start_request(method: String, body: String, pending: PendingRequest) -> void:
	pending.callback = JavaScriptBridge.create_callback(pending.complete)
	var controller: JavaScriptObject = _bridge.request(method, _session_id, body, pending.callback)
	pending.abort = func() -> void: controller.abort("CANCELLED")

func _request_body(body: Dictionary) -> Dictionary:
	var mode: Variant = body.get("dialogue_mode")
	if not mode is String or not mode in MODES:
		return {}
	var request := {"dialogue_mode": mode}
	# The public server owns its topic catalog. In particular, no locally
	# unlocked custom topics or action bookkeeping should leave the game.
	for key: String in Gateway.BODY_KEYS:
		if key != "custom_topics" and body.has(key):
			request[key] = body[key]
	if mode == "commission_chat" and body.has("allowed_item_ids"):
		request["allowed_item_ids"] = body["allowed_item_ids"]
	if mode == "letter_polish" and body.has("letter_text"):
		request["letter_text"] = body["letter_text"]
	return request

func _reply_result(status: int, mode: String, text: String, reason: String, followup: bool = false) -> Dictionary:
	if not reason.is_empty():
		return {"ok": false, "reason": reason}
	var json := JSON.new()
	if json.parse(text) != OK or not json.data is Dictionary:
		return {"ok": false, "reason": UNAVAILABLE}
	var reply: Dictionary = json.data
	if status == 200 and mode == "online":
		if reply.get("error_code") == "":
			return {"ok": true, "reply": reply}
		if followup and reply.get("error_code") == FOLLOWUP_RETRY:
			return _followup_retry_result(reply)
	var code: String = STATUS_REASONS.get(status, UNAVAILABLE)
	return {"ok": false, "reason": code if mode == "offline" and reply.get("error_code") == code else UNAVAILABLE}

func _followup_retry_result(reply: Dictionary) -> Dictionary:
	var rejected := {"ok":false,"reason":UNAVAILABLE}
	for key: String in reply:
		if key not in FOLLOWUP_RETRY_FIELDS:
			return rejected
	if reply.get("intent") != "clarify" or reply.get("branch_id") != "" or reply.get("clue_ids") != [] \
			or reply.get("followup_questions",[]) != [] or reply.get("needs_clarification") != true:
		return rejected
	var fallback: Variant = reply.get("reply_text")
	if not fallback is String or fallback.strip_edges().is_empty():
		return rejected
	return {"ok":false,"reason":FOLLOWUP_RETRY,"fallback_text":fallback.strip_edges()}
