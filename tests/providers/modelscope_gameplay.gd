extends SceneTree

const PATH := "res://scripts/core/modelscope_gameplay.gd"
var checks := 0
var failed := 0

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
	_check(not cfg.is_empty() and cfg.followup_max_chars == 60,"configured followup accepts at most 60 characters")
	var guest := {"name":"照晚","role":"旧书修复师","private_birth_date":"PRIVATE"}
	var clue := "fixed_invitation_followup"
	var request: Dictionary = policy.request("followup",guest,"她常坐哪个位置？","fixed_invitation","visit_1",{"clue_id":clue,"statement":"HIDDEN"})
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
	_finish()

func _finish() -> void:
	print("MODELSCOPE GAMEPLAY: %d checks, %d failures" % [checks,failed])
	quit(0 if failed == 0 else 1)
