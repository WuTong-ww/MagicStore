extends SceneTree
## R4-HOTFIX2: committed shopping/short-return receipts drive the button flow.
const Flow = preload("res://scripts/shop/commission_flow.gd")
const CommissionPanel = preload("res://scripts/ui/commission_panel.gd")
const Shop = preload("res://scripts/shop/shop.gd")
const CAPTURES := "res://.tools/r4-topbar-audit"
var checks := 0
var failures := 0
var game: Node
var saves: Node

class ActionHost:
	extends Control
	var busy := false
	var game: Node
	var shell_header: Control
	var shell_dock: Control
	func run_action(kind: String, extra: Dictionary = {}, command_id: String = "") -> Dictionary:
		var command := extra.duplicate(true)
		command["type"] = kind
		command["action_id"] = command_id
		return await game.execute_action_async(command)

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("COMMISSION FLOW FAIL: "+label)

func fixture() -> Dictionary:
	return {"save_id":"commission_fixture","active_visit_id":"v_shop","clock_minutes":600,
		"visits":[{"visit_id":"v_shop","npc_id":"n_shop","phase":"talking","intent":"shopping","arrival_id":"a_shop","dialogue":[{"speaker":"npc","text":"我想看看店里的商品，挑一件合适的就回去。"}]}],
		"people":{"profiles":{"n_shop":{"name":"测试来客","world_secret":"不要公开的隐情"}},"arrivals":{"a_shop":{"arrival_id":"a_shop","visit_id":"v_shop","daily_kind":"commission","intent":"shopping"}}},
		"player":{"energy":int(Shop.load_config().rules.max_energy),"items":{"a":1,"b":1,"c":1,"d":1,"e":1,"f":1,"g":1,"material":1}},"npcs":{"n_shop":{"coins":10}},
		"shop":{"batches":[{"item_id":"a","remaining":0,"sell_multiplier":9},{"item_id":"a","remaining":1,"sell_multiplier":1.5},{"item_id":"a","remaining":1,"sell_multiplier":1}],"ledger":[],"demands":{}},"processed_actions":{}}

func catalog_fixture() -> Dictionary:
	var items := {}
	for id: String in ["a","b","c","d","e","f","g"]:
		items[id] = {"name":"商品"+id,"kind":"product","sell":4,"purposes":["psychological"]}
	items.f.sell = 30
	items.g.purposes = ["unknown"]
	items.material = {"name":"原料","kind":"material","sell":1}
	var production := Shop.load_config()
	return {"items":items,"recipes":{},"need_tags":{},"rules":production.rules.duplicate(true),"sale_minutes":production.sale_minutes}

func projection_contract(config: Dictionary) -> void:
	check(Flow.config_valid(config),"production commission copy and layout validate")
	check(Flow.config_valid(JSON.parse_string(JSON.stringify(config))),"JSON float representations retain strict integral layout validation")
	var invalid := config.duplicate(true)
	invalid.extra = true
	check(not Flow.config_valid(invalid),"unknown config field is rejected")
	invalid = config.duplicate(true)
	invalid.max_items = 5
	check(not Flow.config_valid(invalid),"more than four offers is rejected")
	invalid = config.duplicate(true)
	invalid.layout.columns = 1.5
	check(not Flow.config_valid(invalid),"fractional column counts are rejected")
	invalid = config.duplicate(true)
	invalid.layout.columns = 3
	check(not Flow.config_valid(invalid),"column counts outside the one-to-two layout range are rejected")
	invalid = config.duplicate(true)
	invalid.options.epilogue = []
	check(not Flow.config_valid(invalid),"return visits require one to three options")
	var state := fixture()
	var before := state.duplicate(true)
	var catalog := catalog_fixture()
	var view := Flow.public_view(state,catalog,config)
	check(view.enabled and view.kind == "shopping" and not view.completed and not view.chat_opened,"shopping opens a button flow without free chat")
	check(view.items.size() == 4,"offers show at most four affordable suitable products")
	check(view.items[0].item_id == "a" and view.items[0].price == 6,"offer price uses the first remaining batch, including its quality multiplier")
	check(view.items.all(func(row: Dictionary) -> bool: return row.item_id not in ["f","g","material"] and not str(row.get("use","")).is_empty()),"unaffordable items, unknown purposes and raw materials stay out")
	check(state == before and not JSON.stringify(view).contains("不要公开的隐情"),"projection neither mutates saves nor exposes private profile facts")
	state.shop.demands.test = {"visit_id":"v_shop","need_tags":["rest"]}
	catalog.recipes = {"a_recipe":{"output":"a","need_tags":["focus"]},"b_recipe":{"output":"b","need_tags":["rest"]}}
	view = Flow.public_view(state,catalog,config)
	check(view.items.size() == 1 and view.items[0].item_id == "b","a recorded specific purpose filters products by existing recipe need tags")
	state = fixture()
	state.player.items = {}
	view = Flow.public_view(state,catalog_fixture(),config)
	check(view.enabled and view.items.is_empty() and not view.completed,"empty stock still exposes an unfinished refusal path")
	var refusal_id := Flow.action_id(state.save_id,"v_shop","refusal")
	state.processed_actions[refusal_id] = {"success":true,"action_type":"set_free_question","result":{"enabled":false,"commission_visit_id":"v_shop","commission_kind":"refusal","commission_choice_id":"refuse"}}
	view = Flow.public_view(state,catalog_fixture(),config)
	check(view.completed and view.income == 0 and view.reputation_delta == 0,"saved refusal completes without inventing rewards")
	state = fixture()
	state.people.arrivals.a_shop.daily_kind = "epilogue"
	view = Flow.public_view(state,catalog_fixture(),config)
	check(view.kind == "epilogue" and view.items.is_empty() and view.options.size() in [1,2,3],"story returns retain their own short response instead of selling products")
	var response_id := Flow.action_id(state.save_id,"v_shop","epilogue")
	state.processed_actions[response_id] = {"success":true,"action_type":"set_free_question","result":{"enabled":false,"commission_visit_id":"v_shop","commission_kind":"epilogue","commission_choice_id":"heard"}}
	view = Flow.public_view(state,catalog_fixture(),config)
	check(view.completed and not view.reaction.is_empty(),"saved short-return response restores the dismiss stage")
	state = fixture()
	var chat_id := Flow.action_id(state.save_id,"v_shop","chat")
	state.processed_actions[chat_id] = {"success":true,"action_type":"set_free_question","result":{"enabled":false,"commission_visit_id":"v_shop","commission_kind":"chat","commission_choice_id":"chat"}}
	view = Flow.public_view(state,catalog_fixture(),config)
	check(view.chat_opened and not view.completed,"optional chat receipt never completes a commission")
	check(chat_id == Flow.action_id(state.save_id,"v_shop","chat") and chat_id != Flow.action_id(state.save_id,"another_visit","chat") and chat_id.length() <= 128,"stable command IDs distinguish visits within the save limit")

func closing_projection(config: Dictionary) -> void:
	var catalog := catalog_fixture()
	var minutes := int(catalog.sale_minutes)
	var closing := int(catalog.rules.closing_minute)
	var state := fixture()
	state.clock_minutes = closing-minutes
	var before := state.duplicate(true)
	var availability := Shop.sale_availability(state,catalog)
	var view := Flow.public_view(state,catalog,config)
	check(availability.available and not view.items.is_empty() and state == before,"last valid sale minute stays available without mutating inventory, ledger or clock")
	state.clock_minutes += 1
	before = state.duplicate(true)
	availability = Shop.sale_availability(state,catalog)
	view = Flow.public_view(state,catalog,config)
	check(not availability.available and availability.error_code == "NOT_ENOUGH_TIME" and view.items.is_empty() and view.sale_error_code == "NOT_ENOUGH_TIME" and state == before,"less than the real sale duration switches to the saved-refusal path")
	state.clock_minutes = closing
	view = Flow.public_view(state,catalog,config)
	check(view.items.is_empty() and not view.completed,"closing time cannot strand an unfinished commission behind a disabled sale")
	var production := Shop.load_config()
	for malformed: Variant in [0,-1,1.5,"5"]:
		var invalid := production.duplicate(true)
		invalid.sale_minutes = malformed
		check(not Shop.config_valid(invalid),"sale duration is strictly validated / "+str(malformed))

func pronoun_buttons(config: Dictionary) -> void:
	var host := ActionHost.new()
	root.add_child(host)
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := CommissionPanel.new()
	host.add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.setup(host)
	for entry: Array in [["female","她"],["male","他"],["neutral","来客"],["","来客"]]:
		var state := fixture()
		state.visits[0].visit_id += str(entry[0])
		state.active_visit_id = state.visits[0].visit_id
		state.people.arrivals.a_shop.visit_id = state.active_visit_id
		if not entry[0].is_empty(): state.people.profiles.n_shop.gender_group = entry[0]
		var view := Flow.public_view(state,catalog_fixture(),config)
		panel.refresh(view)
		check(panel.primary.text == ("为%s挑一件" % entry[1]),"pick button uses the recorded form / "+str(entry[0]))
		await panel.advance()
		check(panel.primary.text == ("交给%s" % entry[1]),"handover uses the same form / "+str(entry[0]))
		check(panel.hint.text.contains(panel.primary.text),"selection hint agrees with the handover button")
		if DisplayServer.get_name() != "headless" and entry[0] in ["female","male"]:
			await process_frame
			await RenderingServer.frame_post_draw
			DirAccess.make_dir_recursive_absolute(CAPTURES)
			var path := "%s/commission-%s.png" % [CAPTURES,entry[0]]
			check(root.get_texture().get_image().save_png(path) == OK,"rendered handover / "+path)
	host.queue_free()
	await process_frame

func late_shopping_fixture(label: String, minute: int) -> bool:
	check((await act("new_game",{"name":label})).success,"create isolated closing-time commission save")
	for kind: String in ["read_morning_letters","next_customer","end_visit","next_customer"]:
		var result := await act(kind)
		check(result.success,"closing-time prerequisite / "+kind)
		if not result.success: return false
	var candidate: Dictionary = game.snapshot()
	var day := floori(float(candidate.clock_minutes)/1440.0)
	game._advance(candidate,day*1440+minute-int(candidate.clock_minutes))
	check(saves.write_save(candidate).success,"isolated closing-time fixture validates and writes through SaveService")
	var loaded := await act("load_game",{"save_id":candidate.save_id})
	check(loaded.success,"closing-time fixture reloads through the real transaction boundary")
	return loaded.success

func closing_transactions(config: Dictionary) -> void:
	await process_frame
	var minutes := int(game.shop_config.sale_minutes)
	var closing := int(game.shop_config.rules.closing_minute)
	if not await late_shopping_fixture("最后可售时刻",closing-minutes): return
	var view: Dictionary = game.commission_view()
	check(not view.items.is_empty(),"actual last valid sale minute still offers the stocked product")
	if view.items.is_empty(): return
	var offered: Dictionary = view.items.front()
	var sold := await act("sell_product",{"item_id":offered.item_id},Flow.action_id(str(view.save_id),str(view.visit_id),"sale"))
	check(sold.success and int(game.snapshot().clock_minutes)%1440 == closing and game.commission_view().completed,"real last-minute sale saves at the unchanged closing boundary")
	check(game.shop_view().shop.ledger.back().cost.minutes == minutes,"real sale receipt retains the original configured duration")
	if not await late_shopping_fixture("晚间婉拒送客",closing-minutes+1): return
	var before: Dictionary = game.snapshot()
	var rejected := await act("sell_product",{"item_id":offered.item_id})
	check(not rejected.success and rejected.error_code == "NOT_ENOUGH_TIME" and game.snapshot() == before,"real insufficient-time sale has no wallet, stock, clock or ledger effects")
	var questions: Array = game.conversation_questions()
	check(not questions.is_empty(),"late guest retains an actual optional conversation topic")
	if not questions.is_empty():
		var reply := await act("talk",{"topic_id":questions.front().topic_id,"text":questions.front().label})
		check(reply.success and int(game.snapshot().clock_minutes)%1440 == closing,"optional conversation can reach the actual closing minute")
	view = game.commission_view()
	var host := ActionHost.new()
	host.game = game
	root.add_child(host)
	var panel := CommissionPanel.new()
	host.add_child(panel)
	panel.setup(host)
	panel.refresh(view)
	check(view.items.is_empty() and panel.primary.text == str(config.copy.refuse) and panel.hint.text == str(config.copy.closing_hint).format({"pronoun":view.get("guest_pronoun","")}),"late panel offers polite refusal with its JSON closing-time explanation")
	before = game.snapshot()
	var bytes := FileAccess.get_sha256(saves._path(before.save_id))
	saves.fail_next_write = true
	await panel.advance()
	check(game.snapshot() == before and FileAccess.get_sha256(saves._path(before.save_id)) == bytes and not game.commission_view().completed and panel.primary.text == str(config.copy.refuse),"failed refusal save keeps the late guest and refusal button retryable")
	await panel.advance()
	view = game.commission_view()
	check(view.completed and view.completion_kind == "refusal" and panel.primary.text == str(config.copy.dismiss) and game.snapshot().player == before.player and game.snapshot().shop.reputation == before.shop.reputation,"saved late refusal shows send-off without charging money, energy or inventory")
	var committed: Dictionary = game.snapshot()
	var fields := {"enabled":game.free_question_enabled(),"commission_visit_id":str(view.visit_id),"commission_kind":"refusal","commission_choice_id":"refuse"}
	var replay := await act("set_free_question",fields,Flow.action_id(str(view.save_id),str(view.visit_id),"refusal"))
	check(replay.success and replay.get("replayed",false) and game.snapshot() == committed,"late refusal replay does not settle twice")
	check((await act("load_game",{"save_id":committed.save_id})).success and game.commission_view().completed,"late refusal survives an exact reload")
	panel.refresh(game.commission_view())
	await panel.advance()
	check(game.active_visit().is_empty() and game.daily_loop_view().completed == 2 and int(game.snapshot().clock_minutes)%1440 == closing,"late send-off completes reception without moving past closing")
	panel.queue_free()
	host.queue_free()

func act(kind: String, fields: Dictionary = {}, command_id: String = "") -> Dictionary:
	var command := fields.duplicate(true)
	command["type"] = kind
	command["action_id"] = command_id if not command_id.is_empty() else game.make_id("commission_test")
	return await game.execute_action_async(command)

func durable_button_flow() -> void:
	game = root.get_node("GameState")
	saves = root.get_node("SaveService")
	saves.base_dir = "res://.tools/r4-commission-tests/"+game.make_id("run")
	game.configure_api("","","")
	game.set_people_generation_options(false)
	# CASE tests own the first investigation; reach its actual ordered successor.
	game._divination.board_config.enabled = false
	check((await act("new_game",{"name":"小委托按钮测试"})).success,"real ordered save is created")
	for kind: String in ["read_morning_letters","next_customer","end_visit","next_customer"]:
		var result := await act(kind)
		check(result.success,"ordered prerequisite / "+kind+": "+str(result))
	var view: Dictionary = game.commission_view()
	if not view.get("enabled",false) or view.get("items",[]).is_empty():
		check(false,"real first-day second guest exposes initial stock")
		return
	var host := ActionHost.new()
	host.game = game
	root.add_child(host)
	var panel := CommissionPanel.new()
	host.add_child(panel)
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.setup(host)
	panel.refresh(view)
	check(panel.find_children("*","TextEdit",true,false).is_empty() and panel.find_children("*","LineEdit",true,false).is_empty(),"default small-commission panel contains no free text editor")
	var visit_id := str(view.visit_id)
	var chat_id := Flow.action_id(str(game.snapshot().save_id),visit_id,"chat")
	var chat_fields := {"enabled":game.free_question_enabled(),"commission_visit_id":visit_id,"commission_kind":"chat","commission_choice_id":"chat"}
	var before: Dictionary = game.snapshot()
	var bytes := FileAccess.get_sha256(saves._path(before.save_id))
	saves.fail_next_write = true
	var rejected := await act("set_free_question",chat_fields,chat_id)
	check(not rejected.success and game.snapshot() == before and FileAccess.get_sha256(saves._path(before.save_id)) == bytes and not game.commission_view().chat_opened,"failed chat receipt cannot unlock the editor")
	check((await act("set_free_question",chat_fields,chat_id)).success and game.commission_view().chat_opened,"explicit optional chat unlocks only after save")
	var sale_id := Flow.action_id(str(game.snapshot().save_id),visit_id,"sale")
	var offered: Dictionary = view.items.front()
	before = game.snapshot()
	bytes = FileAccess.get_sha256(saves._path(before.save_id))
	saves.fail_next_write = true
	rejected = await act("sell_product",{"item_id":offered.item_id},sale_id)
	check(not rejected.success and game.snapshot() == before and FileAccess.get_sha256(saves._path(before.save_id)) == bytes and not game.commission_view().completed,"failed handover retains stock and the selection stage")
	var sold := await act("sell_product",{"item_id":offered.item_id},sale_id)
	view = game.commission_view()
	check(sold.success and view.completed and view.income == offered.price and view.reputation_delta == 0,"successful handover restores saved reaction and actual income")
	var committed: Dictionary = game.snapshot()
	var replay := await act("sell_product",{"item_id":offered.item_id},sale_id)
	check(replay.success and replay.get("replayed",false) and game.snapshot() == committed,"same-ID handover cannot sell a second item")
	check((await act("load_game",{"save_id":committed.save_id})).success and game.commission_view().completed,"completion stage survives a real reload")
	var dismiss_id := Flow.action_id(str(committed.save_id),visit_id,"dismiss")
	before = game.snapshot()
	saves.fail_next_write = true
	rejected = await act("end_visit",{},dismiss_id)
	check(not rejected.success and game.snapshot() == before and game.daily_loop_view().completed == 1,"failed dismiss leaves the guest and reception count in place")
	check((await act("end_visit",{},dismiss_id)).success and game.daily_loop_view().completed == 2 and game.active_visit().is_empty(),"saved dismiss advances the ordered reception exactly once")
	committed = game.snapshot()
	replay = await act("end_visit",{},dismiss_id)
	check(replay.success and replay.get("replayed",false) and game.snapshot() == committed,"dismiss replay cannot advance the counter again")
	panel.queue_free()
	host.queue_free()

func run() -> void:
	var config := Flow.load_config()
	if config.is_empty():
		check(false,"production commission copy and layout validate")
		print("COMMISSION FLOW: %d checks, %d failures" % [checks,failures])
		quit(1)
		return
	projection_contract(config)
	closing_projection(config)
	await pronoun_buttons(config)
	await durable_button_flow()
	await closing_transactions(config)
	print("COMMISSION FLOW: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
