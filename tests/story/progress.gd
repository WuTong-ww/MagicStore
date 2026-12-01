extends SceneTree
const Summary = preload("res://scripts/story/ending_summary.gd")
const Progress = preload("res://scripts/story/story_progress.gd")
const Content = preload("res://scripts/story/story_content.gd")
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Catalog = preload("res://scripts/divination/catalog.gd")
const Loader = preload("res://scripts/core/content_loader.gd")
var checks := 0
var failures := 0
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("STORY PROGRESS FAIL: "+label)
func fixture(config: Dictionary, day: int = 0) -> Dictionary:
	var state := {"schema_version":12,"save_id":"story_rules","clock_minutes":day*int(config.rules.minutes_per_day)+540,"visits":[],"active_visit_id":"","divination":{"cases":{}},"people":{"arrivals":{},"profiles":{},"effect_ids":[]},"npcs":{},"daily_loop":{"day":day,"arrival_ids":[],"active_arrival_id":"","history":{}}}
	Progress.initialize(state,config)
	return state
func _initialize() -> void:
	call_deferred("run")
func run() -> void:
	var config := Content.load_config()
	var catalog := Catalog.load_data(Loader.load_content().content)
	check(not config.is_empty() and not catalog.is_empty(),"real story config and complete catalog validate")
	if config.is_empty() or catalog.is_empty():
		finish()
		return
	var state := fixture(config)
	check(Progress.validate(state,catalog,config).is_empty(),"initial ledger validates")
	check(state.story.completions.is_empty() and state.story.notes.size()==1,"initialization awards only the opening notebook page")
	var old: Dictionary = state.duplicate(true)
	Progress.initialize(state,config)
	check(state==old,"initialization is idempotent")
	var view := Progress.public_view(state,config)
	check(view.enabled and view.notes.size()==4 and view.ending.status=="none","public progress exposes four page placeholders")
	for note: Dictionary in view.notes:
		if not note.unlocked:
			check(not note.has("title") and not note.has("text"),"locked page contains no future title or body")
	check(not JSON.stringify(view).contains('"truth"') and not JSON.stringify(view).contains('"correct_answer"'),"public story view contains no private case records")
	check(Progress.select_case(state,0,config).get("definition_id")=="fixed_invitation","new day1 retains original teaching visitor")
	var historic := fixture(config,2)
	historic.people.arrivals.old_bread = {"arrival_id":"old_bread","story_rule_id":"fixed_bread","state":"planned","daily_loop_day":1,"visit_id":""}
	historic.daily_loop.history["1"] = {"status":"interrupted","arrival_ids":["old_bread"]}
	check(Progress.select_case(historic,2,config).get("definition_id")=="fixed_bread","an interrupted historic planned row cannot reserve an unfinished case forever")
	historic.daily_loop.arrival_ids = ["old_bread"]
	historic.people.arrivals.old_bread.daily_loop_day = 2
	check(Progress.select_case(historic,2,config).get("definition_id","")!="fixed_bread","a current roster reservation still suppresses duplication")
	var legacy := fixture(config,1)
	legacy.visits = [{"visit_id":"legacy_invitation"}]
	legacy.divination.cases.legacy_invitation = {"case_id":"invitation","board":{}}
	check(Progress.select_case(legacy,1,config).get("definition_id")=="fixed_bread" and legacy.story.completions.is_empty(),"old unboarded invitation neither repeats nor fabricates a completion")
	var late := fixture(config,4)
	late.story.completions = {"fixed_invitation":{},"fixed_bread":{}}
	check(Progress.select_case(late,4,config).get("definition_id")=="fixed_music_box","on-time music takes priority over an overdue optional key")
	late.story.completions.fixed_music_box = {}
	check(Progress.select_case(late,5,config).get("definition_id")=="fixed_last_pages","case2 and case4 permit finale without case3")
	late.story.receipts.delay = {"kind":"lead_delay","amount":1}
	check(Progress.select_case(late,5,config).get("definition_id","")!="fixed_last_pages" and Progress.select_case(late,6,config).get("definition_id")=="fixed_last_pages","police consequence postpones earliest finale one configured day")
	for key: String in ["completions","notes","disclosures","preludes","milestones","receipts","days","ending"]:
		var bad: Dictionary = state.duplicate(true)
		bad.story[key] = null
		check(not Progress.validate(bad,catalog,config).is_empty(),"malformed "+key+" fails closed")
	var forged: Dictionary = state.duplicate(true)
	forged.story.completions.fixed_bread = {"visit_id":"unseen","closed_at":540,"stars":3,"advice_id":"leave_bread"}
	check(not Progress.validate(forged,catalog,config).is_empty(),"completion requires an actual closed board source")
	check(Progress.sync(state,catalog,config,{}).success and state==old,"empty milestone sweep is idempotent")
	check_ending_lights()
	check_postgame_epilogues()
	await check_legacy_ending_save()
	await check_ending_page()
	finish()
func ending_fixture(config: Dictionary, total: int, route: String = "phone") -> Dictionary:
	var state := {"story":{"completions":{},"notes":{},"disclosures":{},"ending":{"route_id":route,"status":"complete","source_visit_id":"final"}},"divination":{"cases":{}},"visits":[]}
	var remaining := total
	for id: String in config.rules.case_order:
		var stars := mini(3,remaining-(4-state.story.completions.size()))
		state.story.completions[id] = {"stars":stars,"visit_id":id}
		remaining -= stars
	return state

func check_ending_lights() -> void:
	var config := Content.load_config()
	check(not config.is_empty(),"story config loads")
	var first := Progress.public_view(ending_fixture(config,15),config)
	check(first.ending.has("lights"),"completed public ending contains the saved five-case light summary")
	if not first.ending.has("lights"):
		return
	for total: int in [5,8,9,12,13,15]:
		var state := ending_fixture(config,total)
		var before := state.duplicate(true)
		var ending: Dictionary = Progress.public_view(state,config).ending
		check(ending.lights.total==total and ending.lights.maximum==15,"exact saved light sum / "+str(total))
		check(ending.tier_id==("high" if total>=13 else ("mid" if total>=9 else "low")),"tier boundary / "+str(total))
		check(ending.title==("真正的店主" if total>=13 else ("灯一直亮着" if total>=9 else "还没说完的话")),"phone title boundary / "+str(total))
		check(state==before,"projection never mutates legacy snapshot / "+str(total))
	check(Progress.public_view(ending_fixture(config,15,"travel"),config).ending.title=="灯一直亮着","travel + 15 keeps the general title")
	check(Progress.public_view(ending_fixture(config,13,"phone"),config).ending.title=="真正的店主","phone + 13 earns the special title")
	for stars: int in [1,2]:
		var state := ending_fixture(config,stars*5)
		for row: Dictionary in state.story.completions.values(): row.stars = stars
		var ending: Dictionary = Progress.public_view(state,config).ending
		check(ending.epilogues.map(func(row: Dictionary) -> String: return row.id)==["epilogue_lin","epilogue_pieter","epilogue_shen","epilogue_marianne","epilogue_gu_nian"],"epilogues follow case order")
		for authored: Dictionary in config.rules.epilogues:
			var actual: Dictionary = ending.epilogues.filter(func(row: Dictionary) -> bool: return row.id==authored.id)[0]
			check(actual.text==str(authored.get("regret_text",authored.text) if stars==1 else authored.text),"epilogue at "+str(stars)+" stars / "+authored.id)
	var missing := ending_fixture(config,15)
	missing.story.completions.erase("fixed_key")
	missing.story.completions.dynamic_case = {"stars":3}
	var missing_ending: Dictionary = Progress.public_view(missing,config).ending
	check(missing_ending.lights.total==12 and missing_ending.lights.cases[2].stars==0,"missing fixed case is zero and dynamic case is excluded")
	var incomplete := ending_fixture(config,5)
	incomplete.story.completions.erase("fixed_key")
	var incomplete_ending: Dictionary = Progress.public_view(incomplete,config).ending
	check(incomplete_ending.lights.total==4 and incomplete_ending.tier_id=="low" and incomplete_ending.title=="还没说完的话","incomplete legacy ending below five lights keeps its true total with the lowest closing")
	var waiting := ending_fixture(config,5,"letter")
	waiting.story.ending.status = "waiting"
	var waiting_view := Progress.public_view(waiting,config)
	check(waiting_view.ending.text==config.rules.ending.routes.letter.waiting_text and not waiting_view.ending.has("epilogues") and not waiting_view.ending.has("closing_text"),"letter waiting exposes only its existing waiting prose")
	check(waiting_view.lights.total==5 and not waiting_view.lights.has("cases"),"ongoing view exposes only the cumulative light count")
	var legacy := config.duplicate(true)
	legacy.rules.ending.erase("tiers")
	legacy.rules.ending.erase("title_rules")
	for row: Dictionary in legacy.rules.epilogues:
		row.erase("case_id")
		row.erase("regret_text")
	check(Content.validate_rules(legacy.rules),"missing extensions validate with a warning")
	var old: Dictionary = Progress.public_view(ending_fixture(legacy,5),legacy).ending
	check(old.text==legacy.rules.ending.routes.phone.text and old.title==legacy.rules.ending.routes.phone.title and old.closing_text.is_empty(),"legacy config uses its original route title and prose")
	check(old.epilogues.all(func(row: Dictionary) -> bool: return legacy.rules.epilogues.any(func(authored: Dictionary) -> bool: return authored.id==row.id and authored.text==row.text)),"legacy epilogues retain original prose")
	var page_config := Summary.load_config()
	check(Summary.config_valid(page_config),"new page JSON validates")
	for field: String in ["title_font","body_font","small_font","compact_body_font"]:
		var bad := page_config.duplicate(true)
		bad.layout.erase(field)
		check(not Summary.config_valid(bad),"missing page metric rejects config / "+field)
	for field: String in ["tiers","title_rules"]:
		var bad: Dictionary = config.rules.duplicate(true)
		bad.ending[field][0].min_lights = "13"
		check(not Content.validate_rules(bad),"malformed ending threshold rejects config / "+field)
	var bad_epilogue: Dictionary = config.rules.duplicate(true)
	bad_epilogue.epilogues[0].case_id = "dynamic_case"
	check(not Content.validate_rules(bad_epilogue),"epilogue association must reference a fixed case")
	var malformed_brightness := page_config.duplicate(true)
	malformed_brightness.lamp_brightness[1] = -0.5
	check(not Summary.config_valid(malformed_brightness),"lamp brightness rejects negative values")


func settle_ending_page() -> void:
	for frame: int in range(6): await process_frame

func check_legacy_ending_save() -> void:
	const SOURCE := "res://tests/fixtures/music_ending_v15.json"
	const SAVE_ID := "save_new_9e93d477f7652767fc41e5464fd80702a0b1eaeac265c6e041593021fafcd835"
	var game := root.get_node("GameState")
	var saves := root.get_node("SaveService")
	var previous_directory: String = saves.base_dir
	saves.base_dir = "res://.tools/r4-ending/legacy-save/"+game.make_id("run")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(saves.base_dir))
	var path: String = saves.base_dir.path_join(SAVE_ID+".json")
	var copied := DirAccess.copy_absolute(ProjectSettings.globalize_path(SOURCE),ProjectSettings.globalize_path(path))
	var source_hash := FileAccess.get_sha256(SOURCE)
	check(copied==OK and not source_hash.is_empty() and FileAccess.get_sha256(path)==source_hash,"copy the genuine pre-feature ending save byte for byte")
	if copied==OK:
		game.configure_api("","","")
		game.set_people_generation_options(false)
		var disk: Dictionary = saves.read_save(SAVE_ID)
		check(disk.get("success",false) and disk.get("state",{}).get("schema_version")==15,"the original ending save still validates")
		var loaded: Dictionary = await game.execute_action_async({"type":"load_game","save_id":SAVE_ID})
		check(loaded.get("success",false),"load the genuine old ending through the shared action")
		var view: Dictionary = game.story_view().ending
		check(view.get("status")=="complete" and view.get("title")=="真正的店主" and view.get("lights",{}).get("total")==15,"old ending derives its title from the five saved three-star cases")
		check(FileAccess.get_sha256(path)==source_hash,"loading a historical ending does not rewrite its envelope")
	saves.base_dir = previous_directory

func check_postgame_epilogues() -> void:
	var config := Content.load_config()
	var state := ending_fixture(config,5)
	state["clock_minutes"] = 1980
	state["daily_loop"] = {"day":1,"arrival_ids":[]}
	state["people"] = {"arrivals":{}}
	state.story["milestones"] = {"reunion":{"applied_at":0}}
	state.story.ending["milestone_id"] = "reunion"
	for row: Dictionary in state.story.completions.values(): row["closed_at"] = 0
	state.visits.append({"visit_id":"tao_return","phase":"ended"})
	state.people.arrivals.tao_return = {"story_rule_id":"followup_fixed_key_npc_tao_shuning","visit_id":"tao_return","state":"completed"}
	var first: Dictionary = Progress.select_epilogue(state,1,1,config)
	check(first.get("text")==config.rules.epilogues[0].regret_text,"a one-star real return proposal uses the same regret as the ending page")
	check(Progress.new().has_method("_sync_epilogue_openings"),"candidate sync resolves upcoming return prose before reception")
	if not Progress.new().has_method("_sync_epilogue_openings"): return
	for row: Dictionary in config.rules.epilogues:
		var candidate := state.duplicate(true)
		candidate.daily_loop.arrival_ids = [row.id]
		candidate.people.arrivals[row.id] = {"arrival_id":row.id,"story_rule_id":row.id,"daily_kind":"epilogue","daily_loop_day":1,"visit_id":"","state":"planned","daily_opening":row.text}
		Progress.new().call("_sync_epilogue_openings",candidate,config)
		var expected := str(row.get("regret_text",row.text))
		check(candidate.people.arrivals[row.id].daily_opening==expected,"upcoming return opening follows saved stars / "+row.id)
		check(Progress.new().call("_disclosure_text",{"kind":"epilogue","id":row.id},config,state)==expected,"epilogue disclosure follows the same version / "+row.id)
		candidate.people.arrivals[row.id].visit_id = "historic"
		candidate.people.arrivals[row.id].daily_opening = row.text
		Progress.new().call("_sync_epilogue_openings",candidate,config)
		check(candidate.people.arrivals[row.id].daily_opening==row.text,"previously started returns are never rewritten / "+row.id)

func check_ending_page() -> void:
	check(FileAccess.file_exists("res://scripts/ui/ending_page.gd"),"independent ending page exists")
	if failures:
		return
	var script = load("res://scripts/ui/ending_page.gd")
	var config := Content.load_config()
	var state := {"story":{"notes":{},"disclosures":{},"completions":{},"ending":{"route_id":"phone","status":"complete","source_visit_id":"final"}}}
	for id: String in config.rules.case_order: state.story.completions[id] = {"stars":3}
	var ending: Dictionary = Progress.public_view(state,config).ending
	var page: Control = script.new()
	page.theme = load("res://themes/paper.tres")
	root.add_child(page)
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	page.setup(ending)
	for dimensions: Vector2i in [Vector2i(844,390),Vector2i(1024,528),Vector2i(1280,720),Vector2i(1920,1080)]:
		root.content_scale_size = dimensions
		root.size = dimensions
		await settle_ending_page()
		var closing := page.find_child("EndingClosing",true,false) as Label
		var route := page.find_child("RevealedEndingText",true,false) as Label
		var scroll := page.find_child("EndingEpilogues",true,false) as ScrollContainer
		var buttons := page.find_child("EndingActions",true,false) as HBoxContainer
		check(closing!=null and route!=null and scroll!=null and buttons!=null,"ordered ending regions exist / "+str(dimensions))
		if closing==null or route==null or scroll==null or buttons==null: continue
		check(route.text==ending.text and closing.text==ending.closing_text,"route and closing retain exact prose / "+str(dimensions))
		check(route.size.x>dimensions.x*0.7 and closing.size.x>dimensions.x*0.7,"narrative uses the full page width / "+str(dimensions))
		var compact_reading := page.find_child("EndingCompactReading",true,false) as ScrollContainer
		if dimensions.y == 390:
			check(compact_reading.visible and compact_reading.is_ancestor_of(route) and compact_reading.is_ancestor_of(scroll),"compact narrative uses one scrolling region")
			check(compact_reading.get_global_rect().end.y <= buttons.get_global_rect().position.y,"compact reading keeps actions outside the scroll")
		else:
			check(not compact_reading.visible and closing.get_global_rect().end.y<scroll.get_global_rect().position.y and closing.get_global_rect().end.y<dimensions.y,"title, route and closing fit above the scroll / "+str(dimensions))
		check(buttons.get_global_rect().end.y<=dimensions.y and scroll.size.y>0,"ending text and visible bottom actions / "+str(dimensions))
		check(page.find_children("EndingLamp_*","Control",true,false).size()==5,"exactly five case lamps / "+str(dimensions))
		check(page.scale==Vector2.ONE,"page text is never scaled with node.scale / "+str(dimensions))
		var metrics := Metrics.measure(page)
		var multiplier := 1.5 if dimensions.y==1080 else 1.0
		var compact := dimensions.x<=1024
		var layout: Dictionary = page.config.layout
		var body_font := float(layout.compact_body_font if compact else layout.body_font)
		var lamp_width := float(layout.compact_lamp_width if compact else layout.lamp_width)
		var lamp := page.find_child("EndingLamp_0",true,false) as Control
		check(is_equal_approx(float(metrics.get("ui_scale",0)),multiplier),"ending follows the root UI scale / "+str(dimensions))
		check(is_equal_approx(route.get_theme_font_size("font_size")*float(metrics.css_per_local_unit.y),roundf(body_font*multiplier)),"ending prose gets the scaled font size directly / "+str(dimensions))
		check(lamp!=null and is_equal_approx(lamp.custom_minimum_size.x*float(metrics.css_per_local_unit.x),lamp_width*multiplier),"ending lamps get the scaled size directly / "+str(dimensions))
	var state_before := state.duplicate(true)
	var clicks := {"new":0,"title":0}
	page.new_game_requested.connect(func(): clicks.new+=1)
	page.return_title_requested.connect(func(): clicks.title+=1)
	(page.find_child("EndingNewGame",true,false) as Button).pressed.emit()
	(page.find_child("EndingReturnTitle",true,false) as Button).pressed.emit()
	check(clicks=={"new":1,"title":1} and state==state_before,"page delegates both navigation intents without mutating saved state")
	page.setup({"status":"waiting","text":config.rules.ending.routes.letter.waiting_text})
	await settle_ending_page()
	check(page.find_child("EndingEpilogues",true,false)==null and page.find_child("EndingLamps",true,false)==null and page.find_child("EndingClosing",true,false)==null,"waiting page cannot render future lamps, epilogues or closing")
	page.queue_free()
	await process_frame


func finish() -> void:
	print("STORY PROGRESS: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
