extends SceneTree
const Schema = preload("res://scripts/divination/case_schema.gd")
const CASE_IDS := ["fixed_invitation","fixed_bread","fixed_key","fixed_music_box","fixed_last_pages"]
var checks := 0
var failures := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("R4 STORY FAIL: "+label)

func check_texts(value: Variant, location: String) -> void:
	if value is Dictionary:
		for key: String in value:
			var child: Variant = value[key]
			if child is String and key in ["text","title","question","answer","source","reaction","personality","speech_style","opening","followup"]:
				if not (location.ends_with("/private") and key == "text") and not (key == "title" and child.is_empty()):
					check(Schema._text(child),location+"/"+key)
			check_texts(child,location+"/"+key)
	elif value is Array:
		for i: int in value.size():
			check_texts(value[i],location+"/"+str(i))

func script_maps() -> Dictionary:
	var cases := {}
	var case_id := ""
	var in_table := false
	for line: String in FileAccess.get_file_as_string("res://docs/story/round4_script.md").split("\n"):
		line = line.strip_edges()
		if line.begins_with("### 案件 "):
			case_id = line.get_slice("（",1).trim_suffix("）")
			in_table = false
		elif line == "#### 证据 → 推理格":
			check(case_id in CASE_IDS and not cases.has(case_id),"one evidence table / "+case_id)
			cases[case_id] = {}
			in_table = true
		elif in_table and line.begins_with("|"):
			var cells := line.split("|",false)
			if cells.size() != 4 or cells[0].strip_edges() in ["证据 ID","---"]:
				continue
			var evidence_id := cells[0].strip_edges()
			check(not cases[case_id].has(evidence_id),"unique evidence table row / "+case_id+"/"+evidence_id)
			cases[case_id][evidence_id] = Array(cells[2].strip_edges().split(", ",false))
		elif not line.is_empty():
			in_table = false
	return cases

func check_routes(d: Dictionary, table: Dictionary) -> void:
	check(table.size() == d.evidence.size(),"documented evidence count / "+d.id)
	for material: Dictionary in d.evidence:
		check(table.get(material.id) == material.slot_ids,"documented slots / "+d.id+"/"+material.id)
	for slot: Dictionary in d.deduction_slots:
		for material: Dictionary in d.evidence:
			check((material.id in slot.unlock_evidence) == (slot.id in table.get(material.id,[])),"slot agrees with script / "+d.id+"/"+slot.id+"/"+material.id)
	var count := 0
	for first: Dictionary in d.questions[0]:
		for second: Dictionary in d.questions[1]:
			for third: Dictionary in d.questions[2]:
				count += 1
				var route := [first,second,third]
				for i: int in route.size():
					var slot: Dictionary = d.deduction_slots[i]
					var ids: Array = route[i].evidence_ids
					check(ids.any(func(id: String) -> bool: return id in slot.unlock_evidence and slot.id in table.get(id,[])),d.id+"/"+route[i].id+"/"+slot.id)
	check(count == 27,"all 27 three-round combinations / "+d.id)
	for card: Dictionary in d.cards:
		check(d.deduction_slots.any(func(slot: Dictionary) -> bool: return slot.id == card.slot_id),"card refers to a real inference / "+d.id+"/"+card.deck_id)

func _initialize() -> void:
	var maps := script_maps()
	check(maps.size() == CASE_IDS.size(),"one script evidence table per case")
	for id: String in CASE_IDS:
		var raw := FileAccess.get_file_as_string("res://data/cases/"+id+".json")
		var d: Variant = JSON.parse_string(raw)
		check(d is Dictionary,id)
		if not d is Dictionary:
			continue
		check_texts(d,id)
		check_routes(d,maps.get(id,{}))
		check(not raw.contains("溫"),id+" traditional name")
		for old: String in ["零钱罐每天早上多一枚硬币","邀请上有一句手写的附言","我翻到一张更新的告示","我可以说我还记得靠窗的位置","回信其实已经写好了。"]:
			check(not raw.contains(old),id+" stale text")
	for path: String in ["res://data/story/notes.json","res://data/story/npcs.json","res://data/story/rules.json"]:
		var raw := FileAccess.get_file_as_string(path)
		check(not raw.contains("溫"),path+" traditional name")
		check_texts(JSON.parse_string(raw),path)
	print("R4 STORY TEXT: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
