extends RefCounted
## Read-only projection of existing saved completions. Never adds save fields.
const PAGE_PATH := "res://data/story/ending_page.json"
static var _case_titles: Dictionary = {}

static func _integer(value: Variant, minimum: int = 0) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value==floor(float(value)) and value>=minimum

static func config_valid(value: Variant) -> bool:
	if not value is Dictionary or value.get("version")!=1 or not _integer(value.get("max_stars"),1) or not _integer(value.get("epilogue_min_stars"),1):
		return false
	if value.epilogue_min_stars>value.max_stars or not value.get("layout") is Dictionary or not value.get("copy") is Dictionary or not value.get("colors") is Dictionary:
		return false
	for key: String in ["lights_total","lights_heading","lights_score","epilogues_heading","new_game","return_title"]:
		if not value.copy.get(key) is String or str(value.copy[key]).strip_edges().is_empty(): return false
	if not "{count}" in value.copy.lights_total or not "{count}" in value.copy.lights_score or not "{maximum}" in value.copy.lights_score: return false
	for key: String in ["window_width","window_height","compact_width","compact_height","padding","gap","title_font","body_font","small_font","button_font","button_height","lamp_width","lamp_height","epilogue_min_height","compact_padding","compact_gap","compact_title_font","compact_body_font","compact_small_font","compact_button_font","compact_button_height","compact_lamp_width","compact_lamp_height"]:
		if not _integer(value.layout.get(key),1): return false
	for key: String in ["ink","muted","amber","dark"]:
		if not value.colors.get(key) is String or not Color.html_is_valid(value.colors[key]): return false
	if not value.get("lamp_brightness") is Array or value.lamp_brightness.size()!=int(value.max_stars)+1: return false
	var previous := -1.0
	for amount: Variant in value.lamp_brightness:
		if not (amount is int or amount is float) or not is_finite(float(amount)) or amount<0 or amount>1 or amount<previous: return false
		previous = float(amount)
	return true

static func load_config() -> Dictionary:
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(PAGE_PATH))
	return value if config_valid(value) else {}

static func _title(case_id: String) -> String:
	if not _case_titles.has(case_id):
		var value: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://data/cases/"+case_id+".json"))
		_case_titles[case_id] = str(value.get("title","")) if value is Dictionary else ""
	return str(_case_titles[case_id])

static func case_stars(state: Dictionary, case_id: String, maximum: int) -> int:
	var completion: Variant = state.get("story",{}).get("completions",{}).get(case_id,{})
	if not completion is Dictionary or not _integer(completion.get("stars")): return 0
	return mini(int(completion.stars),maximum)

static func lights(state: Dictionary, config: Dictionary, include_cases: bool) -> Dictionary:
	var page := load_config()
	if page.is_empty(): return {}
	var result := {"total":0,"text":""}
	if include_cases:
		result["maximum"] = config.rules.case_order.size()*int(page.max_stars)
		result["cases"] = []
	for id: String in config.rules.case_order:
		var stars := case_stars(state,id,int(page.max_stars))
		result.total += stars
		if include_cases:
			result.cases.append({"case_id":id,"name":_title(id),"stars":stars,"brightness":float(page.lamp_brightness[stars])})
	result.text = str(page.copy.lights_total).format({"count":result.total})
	return result

static func epilogue_text(state: Dictionary, row: Dictionary, page: Dictionary = {}) -> String:
	if page.is_empty(): page = load_config()
	if not page.is_empty() and row.has("case_id") and row.has("regret_text") and case_stars(state,str(row.case_id),int(page.max_stars))<int(page.epilogue_min_stars):
		return str(row.regret_text)
	return str(row.text)

static func ending(state: Dictionary, config: Dictionary, route_id: String, light_view: Dictionary) -> Dictionary:
	var rules: Dictionary = config.rules.ending
	var route: Dictionary = rules.routes[route_id]
	var result := {"title":str(route.get("title","")),"closing_text":"","tier_id":"","lights":light_view.duplicate(true),"epilogues":[]}
	var total := int(light_view.get("total",0))
	var tiers: Array = rules.get("tiers",[])
	# Incomplete old games can finish below the first normally attainable sum.
	var tier_total := total if tiers.is_empty() else maxi(total,int(tiers.back().min_lights))
	for tier: Dictionary in tiers:
		if tier_total>=int(tier.min_lights) and tier_total<=int(tier.max_lights):
			result.closing_text = tier.text
			result.tier_id = tier.id
			break
	for title_rule: Dictionary in rules.get("title_rules",[]):
		if total>=int(title_rule.min_lights) and total<=int(title_rule.max_lights) and (str(title_rule.route_id).is_empty() or title_rule.route_id==route_id):
			result.title = title_rule.title
			break
	var page := load_config()
	var rows: Array = config.rules.epilogues.duplicate(true)
	# Missing legacy associations retain their authored order and original prose.
	rows.sort_custom(func(a: Dictionary,b: Dictionary) -> bool:
		var first: int = config.rules.case_order.find(a.get("case_id",""))
		var second: int = config.rules.case_order.find(b.get("case_id",""))
		return (first if first>=0 else config.rules.case_order.size())<(second if second>=0 else config.rules.case_order.size()))
	for row: Dictionary in rows:
		result.epilogues.append({"id":row.id,"npc_id":row.npc_id,"name":str(config.npcs.get(row.npc_id,{}).get("name","")),"text":epilogue_text(state,row,page)})
	return result
