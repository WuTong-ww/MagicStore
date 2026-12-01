extends RefCounted
## Read-only small-commission projection. Never expose case truth or mutate saves.
const Shop = preload("res://scripts/shop/shop.gd")
const CONFIG_PATH := "res://data/ui/commission.json"
const COPY_KEYS := ["heading","shopping_title","epilogue_title","choose","give","dismiss","respond","refuse","chat","chat_back","shopping_hint","selection_hint","empty_hint","closing_hint","epilogue_hint","complete_hint","sale_reaction","refusal_reaction","income","item","selected_item","saving","unavailable"]
const PRONOUN_COPY := ["choose","give","shopping_hint","selection_hint","empty_hint","closing_hint","epilogue_hint"]
const LAYOUT_KEYS := ["top","bottom","edge","gap","padding","portrait_width","panel_width","panel_minimum_width","title_font","body_font","small_font","button_height","primary_width","primary_height","item_height","columns","z_index"]
const PURPOSES := ["physical","psychological","environment"]

static func _keys(value: Variant, fields: Array) -> bool:
	return value is Dictionary and value.size() == fields.size() and fields.all(func(key: String) -> bool: return value.has(key))

static func _text(value: Variant) -> bool:
	return value is String and not value.strip_edges().is_empty()

static func _integer(value: Variant, minimum: int, maximum: int) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value == floor(float(value)) and value >= minimum and value <= maximum

static func config_valid(value: Variant) -> bool:
	if not _keys(value,["version","max_items","pronouns","shopping_purposes","purpose_labels","options","layout","copy"]) or not _integer(value.version,1,1) or not _integer(value.max_items,1,4): return false
	if not _keys(value.pronouns,["female","male","neutral"]) or not value.pronouns.values().all(_text): return false
	if not value.shopping_purposes is Array or value.shopping_purposes.is_empty() or value.shopping_purposes.size() > PURPOSES.size(): return false
	var seen := {}
	for purpose: Variant in value.shopping_purposes:
		if not purpose is String or purpose not in PURPOSES or seen.has(purpose): return false
		seen[purpose] = true
	if not _keys(value.purpose_labels,PURPOSES) or not value.purpose_labels.values().all(_text): return false
	if not _keys(value.options,["epilogue"]) or not value.options.epilogue is Array or value.options.epilogue.is_empty() or value.options.epilogue.size() > 3: return false
	seen.clear()
	for option: Variant in value.options.epilogue:
		if not _keys(option,["id","label","reaction"]) or not option.values().all(_text) or seen.has(option.id) or not String(option.id).is_valid_identifier(): return false
		seen[option.id] = true
	if not _keys(value.layout,LAYOUT_KEYS): return false
	for key: String in LAYOUT_KEYS:
		if not _integer(value.layout[key],1,2048): return false
	if not _integer(value.layout.columns,1,2) or value.layout.panel_minimum_width > value.layout.panel_width or value.layout.primary_height < value.layout.button_height: return false
	if not _keys(value.copy,COPY_KEYS) or not value.copy.values().all(_text): return false
	for key: String in PRONOUN_COPY:
		if not String(value.copy[key]).contains("{pronoun}"): return false
	for entry: Array in [["income",["{coins}","{reputation}"]],["item",["{name}","{use}","{price}"]],["selected_item",["{name}"]]]:
		for token: String in entry[1]:
			if not String(value.copy[entry[0]]).contains(token): return false
	return true

static func load_config() -> Dictionary:
	return preload("res://scripts/ui/packed_ui_data.gd").load_web(CONFIG_PATH,config_valid)

static func action_id(save_id: String, visit_id: String, kind: String) -> String:
	return "r4_commission_"+(save_id+"|"+visit_id+"|"+kind).sha256_text().substr(0,40)

static func daily_kind(state: Dictionary, visit: Dictionary) -> String:
	if visit.get("intent") != "shopping": return ""
	var arrival: Dictionary = state.get("people",{}).get("arrivals",{}).get(visit.get("arrival_id",""),{})
	if arrival.get("visit_id") != visit.get("visit_id") or arrival.get("npc_id") != visit.get("npc_id") or arrival.get("intent") != "shopping": return ""
	var kind := str(arrival.get("daily_kind",""))
	return kind if kind in ["commission","epilogue"] else ""

static func daily_visit_kinds(state: Dictionary) -> Dictionary:
	var visits := {}
	for visit: Dictionary in state.get("visits",[]):
		var kind := daily_kind(state,visit)
		if not kind.is_empty(): visits[visit.visit_id] = kind
	return visits

static func _committed_item(state: Dictionary, entry: Dictionary, visit: Dictionary) -> String:
	var sale: Dictionary = entry.result
	var receipt: Dictionary = state.get("processed_actions",{}).get(entry.action_id,{})
	if receipt.get("success") != true or receipt.get("action_type") != "sell_product" or sale.get("npc_id") != visit.npc_id:
		return ""
	if int(entry.at) < int(visit.started_at) or int(entry.at) > int(visit.ended_at) or sale.get("transaction_id") != "sale_"+str(entry.action_id):
		return ""
	var saved_sale: Dictionary = receipt.get("result",{})
	for field: String in ["transaction_id","visit_id","npc_id","item_id"]:
		if sale.get(field) != saved_sale.get(field): return ""
	return str(sale.get("item_id",""))

static func letters_view(state: Dictionary, template: String) -> Array:
	var letters: Array = []
	if template.is_empty(): return letters
	var day_start := int(state.get("daily_loop",{}).get("day",0))*1440
	var past_commissions := {}
	for visit: Dictionary in state.get("visits",[]):
		if visit.get("phase") == "ended" and int(visit.ended_at) < day_start and daily_kind(state,visit) == "commission":
			past_commissions[visit.visit_id] = visit
	if past_commissions.is_empty(): return letters
	# The first saved handover completes this visit in the commission panel.
	var items: Dictionary = {}
	for entry: Dictionary in state.get("shop",{}).get("ledger",[]):
		if entry.get("category") != "product": continue
		var visit: Dictionary = past_commissions.get(entry.result.get("visit_id",""),{})
		if visit.is_empty(): continue
		var item_id := _committed_item(state,entry,visit)
		if item_id.is_empty(): continue
		if items.is_empty():
			items = Shop.load_config().get("items",{})
			if items.is_empty(): break
		var item: Dictionary = items.get(item_id,{})
		var name := str(state.people.profiles.get(visit.npc_id,{}).get("name",""))
		if name.is_empty() or item.get("kind") != "product" or str(item.get("name","")).is_empty(): continue
		letters.append({"kind":"shopping","name":name,"text":template.format({"item_name":item.name}),"visit_id":str(visit.visit_id)})
		past_commissions.erase(visit.visit_id)
	return letters

static func _visit(state: Dictionary) -> Dictionary:
	var active: String = str(state.get("active_visit_id",""))
	for row: Dictionary in state.get("visits",[]):
		if row.get("visit_id") == active and row.get("phase") != "ended": return row
	return {}

static func _receipt(state: Dictionary, visit_id: String, kind: String) -> Dictionary:
	var id := action_id(str(state.get("save_id","")),visit_id,kind)
	var receipt: Variant = state.get("processed_actions",{}).get(id,{})
	if not receipt is Dictionary or receipt.get("success") != true or receipt.get("action_type") != "set_free_question" or not receipt.get("result") is Dictionary: return {}
	var result: Dictionary = receipt.result
	return result if result.get("commission_visit_id") == visit_id and result.get("commission_kind") == kind else {}

static func _price(state: Dictionary, item_id: String, item: Dictionary) -> int:
	var multiplier := 1.0
	for batch: Dictionary in state.get("shop",{}).get("batches",[]):
		if batch.get("item_id") == item_id and int(batch.get("remaining",0)) > 0:
			multiplier = float(batch.get("sell_multiplier",1.0))
			break
	return roundi(float(item.get("sell",0))*multiplier)

static func _needs(state: Dictionary, visit_id: String) -> Array:
	var result: Array = []
	for demand: Dictionary in state.get("shop",{}).get("demands",{}).values():
		if demand.get("visit_id") != visit_id: continue
		for tag: Variant in demand.get("need_tags",[]):
			if tag is String and tag not in result: result.append(tag)
	return result

static func _matches_needs(item_id: String, needs: Array, shop_config: Dictionary) -> bool:
	if needs.is_empty(): return true
	for recipe: Dictionary in shop_config.get("recipes",{}).values():
		if recipe.get("output") == item_id and recipe.get("need_tags",[]).any(func(tag: Variant) -> bool: return tag in needs): return true
	return false

static func _items(state: Dictionary, visit: Dictionary, shop_config: Dictionary, config: Dictionary) -> Array:
	var result: Array = []
	var catalog: Dictionary = shop_config.get("items",{})
	var stock: Dictionary = state.get("player",{}).get("items",{})
	var funds := int(state.get("npcs",{}).get(visit.npc_id,{}).get("coins",0))
	var needs := _needs(state,visit.visit_id)
	var ids: Array = catalog.keys()
	ids.sort()
	for id: String in ids:
		var item: Dictionary = catalog[id]
		if item.get("kind") != "product" or int(stock.get(id,0)) < 1: continue
		var uses: Array = []
		for purpose: Variant in item.get("purposes",[]):
			if purpose in config.shopping_purposes and config.purpose_labels.has(purpose): uses.append(config.purpose_labels[purpose])
		if uses.is_empty() or not _matches_needs(id,needs,shop_config): continue
		var price := _price(state,id,item)
		if price < 0 or price > funds: continue
		result.append({"item_id":id,"name":str(item.get("name","")),"use":"、".join(uses),"price":price,"stock":int(stock[id])})
		if result.size() >= int(config.max_items): break
	return result

static func public_view(state: Dictionary, shop_config: Dictionary, config: Dictionary = {}) -> Dictionary:
	if config.is_empty(): config = load_config()
	var view := {"enabled":false,"kind":"","save_id":"","visit_id":"","guest_name":"","opening":"","items":[],"options":[],"completed":false,"chat_opened":false,"reaction":"","income":0,"reputation_delta":0,"completion_kind":"","sale_error_code":""}
	if not config_valid(config): return view
	var visit := _visit(state)
	if visit.is_empty() or visit.get("intent") != "shopping": return view
	var arrival: Dictionary = state.get("people",{}).get("arrivals",{}).get(visit.get("arrival_id",""),{})
	var kind := "epilogue" if arrival.get("daily_kind") == "epilogue" else "shopping"
	var dialogue: Array = visit.get("dialogue",[])
	var guest: Dictionary = state.get("people",{}).get("profiles",{}).get(visit.npc_id,{})
	var gender := str(guest.get("gender_group","neutral"))
	view.merge({"enabled":true,"kind":kind,"save_id":str(state.get("save_id","")),"visit_id":str(visit.visit_id),
		"guest_name":str(guest.get("name","")),"guest_pronoun":str(config.pronouns.get(gender,config.pronouns.neutral)),
		"opening":str(dialogue.front().get("text","")) if not dialogue.is_empty() else ""},true)
	view.chat_opened = _receipt(state,visit.visit_id,"chat").get("commission_choice_id") == "chat"
	if kind == "epilogue":
		view.options = config.options.epilogue.duplicate(true)
		var receipt := _receipt(state,visit.visit_id,"epilogue")
		for option: Dictionary in config.options.epilogue:
			if receipt.get("commission_choice_id") == option.id:
				view.merge({"completed":true,"completion_kind":"epilogue","reaction":option.reaction},true)
		return view
	var availability := Shop.sale_availability(state,shop_config)
	view.sale_error_code = str(availability.error_code)
	if availability.available: view.items = _items(state,visit,shop_config,config)
	# A cabinet sale made before this panel existed also restores the send-off.
	for entry: Dictionary in state.get("shop",{}).get("ledger",[]):
		var sale: Dictionary = entry.get("result",{})
		if entry.get("category") == "product" and sale.get("visit_id") == visit.visit_id and sale.get("npc_id") == visit.npc_id:
			view.merge({"completed":true,"completion_kind":"sale","income":int(sale.get("unit_price",entry.get("coins",0))),"reaction":str(config.copy.sale_reaction)},true)
			return view
	if _receipt(state,visit.visit_id,"refusal").get("commission_choice_id") == "refuse":
		view.merge({"completed":true,"completion_kind":"refusal","reaction":str(config.copy.refusal_reaction)},true)
	return view
