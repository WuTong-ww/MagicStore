extends SceneTree
## Real editor, generation and legacy render contracts for removed hairstyles.
const Appearance = preload("res://scripts/people/appearance.gd")
const Portrait = preload("res://scripts/people/portrait.gd")
const PeoplePanelScene = preload("res://scenes/people/people_panel.tscn")
var checks := 0
var failures := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("RETIRED PART FAIL: "+label)

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var config := Appearance.load_config()
	check(not config.is_empty() and Appearance.config_valid(config),"production catalog validates retired part and replacement")
	if config.is_empty():
		quit(1)
		return
	var original := config.duplicate(true)
	var before: Dictionary = root.get_node("GameState").snapshot()
	var legacy: Dictionary = config.defaults.duplicate(true)
	legacy.parts.hair_front = "hair_front_03"
	var saved := legacy.duplicate(true)
	check(Appearance.appearance_valid(legacy,config),"stored retired ID remains readable")
	check(Appearance.normalize(legacy,config).parts.hair_front == "hair_front_03","normalization does not rewrite a saved identity during display")
	check(Appearance.for_display(legacy,"",config).parts.hair_front == "hair_front_01","retired bangs display as short side part")
	var plan := Appearance.render_plan(legacy,"neutral",config)
	var hair: Dictionary = plan.layers.filter(func(row: Dictionary) -> bool: return row.layer == "hair_front")[0]
	check(hair.id == "hair_front_01" and hair.path.ends_with("hair_front_01.png"),"actual render plan never loads the retired painting")
	var portrait := Portrait.new()
	root.add_child(portrait)
	portrait.configure(legacy,"neutral",config)
	await process_frame
	check(portrait.appearance.parts.hair_front == "hair_front_01" and portrait.get_node("PortraitLayers/hair_front").get_meta("part_id") == "hair_front_01","live portrait uses the replacement")
	check(legacy == saved,"legacy caller data remains intact")
	portrait.queue_free()
	var panel = PeoplePanelScene.instantiate()
	root.add_child(panel)
	await process_frame
	for age: String in config.age_stages:
		panel.draft = config.defaults.duplicate(true)
		panel.draft.age_stage = age
		for feature: Dictionary in config.parts.features:
			if age in feature.ages:
				panel.draft.parts.features = feature.id
				break
		panel._sync_pickers()
		var picker = panel._pickers["part:hair_front"]
		var ids: Array = []
		for i: int in range(picker.item_count): ids.append(picker.get_item_metadata(i))
		check(picker.item_count == 11 and "hair_front_03" not in ids,"real editor excludes retired bangs / "+age)
		check("hair_front_01" in ids and "hair_front_04" in ids,"other hairstyles remain selectable / "+age)
	panel.queue_free()
	for i: int in range(64):
		var value := Appearance.generate(config,"retired-hair-check","person-"+str(i))
		check(not value.is_empty() and value.parts.hair_front != "hair_front_03","new generation excludes retired ID / "+str(i))
	for target: Variant in [true,"unknown","hair_front_03"]:
		var bad := config.duplicate(true)
		bad.parts.hair_front[2].retired_to = target
		check(not Appearance.config_valid(bad),"invalid/self replacement rejects cleanly")
	var bad := config.duplicate(true)
	bad.parts.hair_front[2].ages = ["adult"]
	check(not Appearance.config_valid(bad),"retired entry cannot become selectable again")
	bad = config.duplicate(true)
	bad.parts.hair_front[2].retired_to = "hair_front_04"
	bad.parts.hair_front[3].retired_to = "hair_front_01"
	bad.parts.hair_front[3].ages = []
	check(not Appearance.config_valid(bad),"replacement chains reject instead of changing identity unpredictably")
	check(config == original and root.get_node("GameState").snapshot() == before,"editor, generation and rendering do not mutate catalog or game state")
	await process_frame
	print("RETIRED PARTS: %d checks, %d failures" % [checks,failures])
	quit(0 if failures == 0 else 1)
