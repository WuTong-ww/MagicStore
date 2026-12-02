extends SceneTree

const PATH := "res://scripts/core/modelscope_gameplay.gd"
var checks := 0
var failed := 0

class FollowupUiHost extends Control:
	var busy := false

class FollowupUiBoard extends Control:
	signal request_completed
	var host := FollowupUiHost.new()
	var config := {"flow":{"font_size":18}}
	var _pending := false
	var sent := {}
	var result := {}

	func show_disabled_reason(_message: String) -> void:
		pass

	func _submit(action: String, values: Dictionary, action_id: String) -> Dictionary:
		sent = {"action":action,"values":values,"id":action_id}
		_pending = true
		await request_completed
		_pending = false
		return result

func _initialize() -> void:
	call_deferred("_run")

func _check(condition: bool, description: String) -> void:
	checks += 1
	if not condition:
		failed += 1
		printerr("MODELSCOPE GAMEPLAY FAIL: " + description)

func _reply(intent: String, clues: Array = [], extra: Dictionary = {}) -> Dictionary:
	var reply := {"intent":intent,"clue_ids":clues,"reply_text":"我还记得上次来过。","error_code":"","needs_clarification":false,"branch_id":"","mood":"neutral"}
	reply.merge(extra,true)
	return {"ok":true,"reply":reply}

func _run() -> void:
	_check(FileAccess.file_exists(PATH),"gameplay projection and response policy are installed")
	if failed:
		_finish()
		return
	var policy = load(PATH)
	var cfg: Dictionary = policy.load_config()
	_check(not cfg.is_empty() and cfg.followup_max_chars == 80,"configured followup accepts at most 80 characters")
	var guest := {"name":"照晚","role":"旧书修复师","private_birth_date":"PRIVATE"}
	var clue := "fixed_invitation_followup"
	var evidence := [
		{"id":"letter","kind":"fact","text":"书信上提到窗边。","source":"不上传原始字段"},
		{"id":"reply","kind":"testimony","text":"她说会在门口等。"},
		{"id":"tool","kind":"tool","text":"HIDDEN"},
		{"id":"secret","kind":"testimony","text":"HIDDEN","bonus":true},
	]
	var request: Dictionary = policy.request("followup",guest,"她常坐哪个位置？","fixed_invitation","visit_1",{"clue_id":clue,"statement":"HIDDEN","evidence":evidence})
	_check(request.get("dialogue_sources",[]) == [
		{"source_id":"case:letter","kind":"fact","text":"书信上提到窗边。"},
		{"source_id":"case:reply","kind":"statement","text":"她说会在门口等。"}
	],"followup sends only already visible typed evidence")
	_check(request.get("allowed_clue_ids")==[clue] and request.get("topic_id")=="","followup grants exactly the selected case clue to classifier")
	_check(not JSON.stringify(request).contains("HIDDEN") and not JSON.stringify(request).contains("PRIVATE"),"hidden witness statement and profile are kept local")
	_check(not policy.approve(_reply("reveal_clue",[clue]),request).is_empty(),"authorized reveal can be used")
	_check(policy.approve(_reply("reveal_clue",["wrong"]),request).is_empty(),"foreign clue cannot be published")
	_check(policy.approve(_reply("clarify",[clue]),request).is_empty(),"clarification never carries an effect")
	_check(policy.approve(_reply("reveal_clue",[clue],{"branch_id":"finish_story"}),request).is_empty(),"model cannot open a branch")
	_check(policy.approve(_reply("clarify",[],{"stars":5}),request).is_empty(),"extra settlement data fails closed")
	var stock: Dictionary = policy.request("commission_chat",guest,"挑哪件好？","ordinary","visit_2",{"item_ids":["night_tea"]})
	_check(not policy.approve(_reply("recommend_item",[],{"item_id":"night_tea"}),stock).is_empty(),"known available item is accepted")
	_check(policy.approve(_reply("recommend_item",[],{"item_id":"old_key"}),stock).is_empty(),"out of stock item is rejected")
	var no_stock: Dictionary = policy.request("commission_chat",guest,"挑哪件好？","ordinary","visit_2",{"item_ids":[]})
	_check(no_stock.allowed_intents == ["clarify"],"no stock has no recommendation intent")
	var memories := [{"kind":"statement","text":"两人谈过旧书。","audience":"both","memory_id":"m1"},
		{"kind":"event","text":"HIDDEN","audience":"private","memory_id":"m2"},
		{"kind":"world_fact","text":"HIDDEN","audience":"both","memory_id":"m3"}]
	var greeting: Dictionary = policy.request("returning_guest",guest,"打声招呼。","fixed_invitation","visit_3",{"memories":memories})
	_check(greeting.known_memories.size()==1 and not JSON.stringify(greeting).contains("HIDDEN"),"returning opening shares only typed mutual memories")
	var original := "事情到这里暂时有了结果。我会在这里等你。"
	var letter: Dictionary = policy.request("letter_polish",guest,"保留结果，润色来信。","fixed_invitation","visit_3",{"letter_text":original})
	_check(letter.get("letter_text")==original and letter.allowed_clue_ids.is_empty(),"letter sends the original presentation and grants no game effects")
	_check(policy.approve({"ok":false,"reason":"UPSTREAM_TIMEOUT"},letter).is_empty(),"timeout can retain the authored letter")
	_check_followup_ui()
	_finish()

func _check_followup_ui() -> void:
	# The production flow owns presentation-only state. Give it a controlled
	# action boundary so no network call or saved game is needed for this check.
	var flow := Control.new()
	root.add_child(flow)
	flow.set_script(load("res://scripts/ui/case_flow.gd"))
	var board := FollowupUiBoard.new()
	board.add_child(board.host)
	flow.add_child(board)
	flow.board = board
	flow.body = VBoxContainer.new()
	flow.add_child(flow.body)
	flow.followup_row = HBoxContainer.new()
	flow.add_child(flow.followup_row)
	flow._followup_waiting = PanelContainer.new()
	flow._followup_waiting_text = Label.new()
	flow._followup_waiting.add_child(flow._followup_waiting_text)
	flow.add_child(flow._followup_waiting)
	flow._followup_waiting.hide()

	flow._build_ai_followup({"available":true,"limit":80,"action_id":"pending-followup"})
	var editor := flow.followup_row.get_node("CaseFollowupInput") as LineEdit
	var send := flow.followup_row.get_node("CaseFollowupSubmit") as Button
	_check(editor.max_length == 80 and send.disabled,"followup starts empty and the native input is limited to 80 characters")
	_check(send.get_meta("disabled_reason","") == root.get_node("GameState").modelscope_copy().invalid_input,"empty follow-up explains why it cannot submit")
	editor.text = "我想再问一句。"
	editor.text_changed.emit(editor.text)
	_check(not send.disabled and str(send.get_meta("disabled_reason","")).is_empty(),"valid text clears the disabled reason")
	send.pressed.emit()
	_check(board.sent.get("id") == "pending-followup" and board._pending,"followup waits for the controlled action boundary")
	_check(flow._followup_waiting.visible and flow._followup_waiting_text.text == "……","pending follows the configured avatar hint")
	_check(flow.body.get_node_or_null("CaseFollowupAnswer") == null,"waiting publishes no reply")
	board.result = {"success":false,"error_code":"FOLLOWUP_RETRY","followup_fallback":"我有点没跟上。"}
	board.request_completed.emit()
	var fallback := flow.body.get_node_or_null("CaseFollowupFallback") as Label
	_check(fallback != null and fallback.visible and fallback.text == "我有点没跟上。","authored retry sentence is shown ephemerally")
	var retry := flow.body.get_node_or_null("CaseFollowupRetry") as Label
	_check(retry != null and retry.visible and retry.text == "客人好像没听清，换个说法再问问？","an ineffective reply shows the localized retry prompt beside the input")
	_check(editor.editable and editor.text == "我想再问一句。" and not send.disabled,"the same followup field and draft survive the failure")
	for parent: Container in [flow.body,flow.followup_row]:
		for child: Node in parent.get_children():
			parent.remove_child(child)
			child.queue_free()
	flow._build_ai_followup({"available":true,"limit":80,"action_id":"pending-followup"})
	editor = flow.followup_row.get_node("CaseFollowupInput") as LineEdit
	send = flow.followup_row.get_node("CaseFollowupSubmit") as Button
	_check(editor.text == "我想再问一句。" and not send.disabled,"a redraw keeps the same editable draft")
	send.pressed.emit()
	board.result = {"success":false,"error_code":"FOLLOWUP_RETRY"}
	board.request_completed.emit()
	fallback = flow.body.get_node_or_null("CaseFollowupFallback") as Label
	_check(fallback != null and not fallback.visible and flow.body.get_node("CaseFollowupRetry").visible,"timeout or missing envelope only shows the retry hint")
	editor.text = "那本旧笔记是谁装订的？"
	editor.text_changed.emit(editor.text)
	send.pressed.emit()
	_check(board.sent.get("id") == "pending-followup" and board.sent.get("values",{}).get("text") == editor.text,"rephrasing keeps the same action ID and submits the new words")
	var reply := "我想了想，能跟你说的是窗边一直空着。"
	var committed := {"used":true,"action_id":"pending-followup","reply_text":reply,"found":false}
	flow._build_ai_followup(committed)
	var answer := flow.body.get_node("CaseFollowupAnswer") as Label
	_check(not flow._followup_waiting.visible and answer.visible_characters == 0,"signed-off reply starts a single typewriter sequence")
	flow._followup_tween.pause()
	flow._followup_tween.custom_step(0.16)
	_check(answer.visible_characters > 0 and answer.visible_characters < reply.length(),"typewriter reveals an intermediate reply prefix")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	answer.gui_input.emit(click)
	_check(answer.visible_characters == -1,"clicking shows the full committed reply")
	board.request_completed.emit()
	flow.body.remove_child(answer)
	answer.queue_free()
	flow._build_ai_followup(committed)
	_check(flow.body.get_node("CaseFollowupAnswer").visible_characters == -1,"redrawing the same saved reply does not restart animation")
	flow.queue_free()

func _finish() -> void:
	print("MODELSCOPE GAMEPLAY: %d checks, %d failures" % [checks,failed])
	quit(0 if failed == 0 else 1)
