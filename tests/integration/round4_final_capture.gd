extends SceneTree
## Graphic acceptance uses byte-for-byte copies of saves from the three-route story regression.
const Driver = preload("res://tests/fixtures/case_flow_driver.gd")
const Teardown = preload("res://tests/ui_teardown.gd")
const Art = preload("res://scripts/ui/case_card_art.gd")
const Appearance = preload("res://scripts/people/appearance.gd")
const Portrait = preload("res://scripts/people/portrait.gd")
const DEST := "res://.tools/r4-final-screens"
const RECEIPT := "res://.tools/r3-story/playthrough-receipt.json"
var game: Node
var saves: Node
var main: Control
var checks := 0
var failures := 0
var photos := 0
var case_id: String
var art: Dictionary

func _initialize() -> void: call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("R4 CROSSLINE FAIL: "+label)

func settle() -> void:
	for frame: int in range(16): await process_frame

func checkpoint(stage: String, board: Control) -> void:
	var public_view: Dictionary = game.case_board_view()
	if stage == "cards":
		for i: int in range(3):
			var face: TextureRect = board.card_nodes[i].get_node("CardArt")
			var row: Dictionary = public_view.cards[i]
			check(row.revealed and face.texture != null and face.texture.resource_path == art.get(row.deck_id) and not board.card_nodes[i].get_node("CardBlankFace").visible,"real deck face / "+case_id+"/"+row.deck_id)
		if case_id != "fixed_invitation": return
	elif stage == "board":
		check(not public_view.closed and public_view.slots.all(func(slot: Dictionary) -> bool: return not slot.selected.is_empty() and not slot.attached_ids.is_empty()),"all three deductions saved before closing / "+case_id)
	else:
		var echo: Dictionary = game.case_echo_view(str(public_view.get("visit_id","")))
		check(public_view.closed and board.flow.reaction_seen and echo.get("pending",false) and echo.get("rows",[]).size() == 3 and public_view.get("review",[]).is_empty() and not public_view.has("stars"),"three pending judgments after saved closure / "+case_id)
		var definition: Dictionary = game._divination.definitions_for(game.snapshot())[case_id]
		check(definition.advice.any(func(row: Dictionary) -> bool: return row.reaction == public_view.reaction),"published authored reaction / "+case_id)
	RenderingServer.force_draw()
	var frame := root.get_texture().get_image()
	check(frame != null and frame.get_size() == Vector2i(1280,720),"physical review size / "+case_id)
	if frame == null or frame.get_size() != Vector2i(1280,720): return
	if stage == "cards":
		check(frame.save_png(DEST+"/three-cards.png") == OK,"three real faces photographed")
		return
	var jpg := frame.save_jpg_to_buffer(0.84)
	if jpg.size() > 300000: jpg = frame.save_jpg_to_buffer(0.70)
	if jpg.size() > 300000: jpg = frame.save_jpg_to_buffer(0.54)
	check(not jpg.is_empty() and jpg.size() <= 300000,"JPEG byte budget / "+case_id)
	var out := FileAccess.open(DEST+"/"+case_id.trim_prefix("fixed_")+"-"+stage+".jpg",FileAccess.WRITE)
	if out == null:
		check(false,"open output / "+case_id)
		return
	out.store_buffer(jpg)
	check(out.get_error() == OK,"write screenshot / "+case_id)
	out.close()
	photos += 1

func capture_portraits(fixture: Dictionary) -> void:
	var config := Appearance.load_config()
	saves.base_dir = fixture.base_dir
	var disk: Dictionary = saves.read_save(fixture.save_id)
	check(disk.success,"verified source of the six people")
	if not disk.success: return
	for id: String in game.story_config.rules.case_order:
		var completion: Dictionary = disk.state.story.completions[id]
		var event: Dictionary = disk.state.divination.cases[completion.visit_id].event
		var report: Dictionary = event.feedback.report
		var definition: Dictionary = game._divination.definitions_for(disk.state)[id]
		check(floori(float(report.at)/1440.0) == floori(float(completion.closed_at)/1440.0)+1 and report.text == definition.outcomes.outcomes[event.outcome_id].text,"next morning delivers the authored letter / "+id)
	var profiles: Dictionary = disk.state.people.profiles
	var others: Array = profiles.values().filter(func(row: Dictionary) -> bool: return row.origin == "random_first" and row.appearance.get("parts") is Dictionary)
	var selected: Array = [profiles.npc_lin]
	for accessory: String in ["accessory_14","accessory_07"]:
		var matching: Array = others.filter(func(row: Dictionary) -> bool: return row.appearance.parts.accessory == accessory)
		check(not matching.is_empty(),"actual guest with accessory / "+accessory)
		if matching.is_empty(): return
		selected.append(matching.front())
	for row: Dictionary in others:
		if row not in selected: selected.append(row)
		if selected.size() == 6: break
	check(selected.size() == 6,"Lin and five distinct generated people")
	var viewport := SubViewport.new()
	viewport.size = Vector2i(450,560)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var paper := ColorRect.new()
	paper.color = Color("dfd2bb")
	paper.size = Vector2(viewport.size)
	viewport.add_child(paper)
	var portrait := Portrait.new()
	portrait.size = paper.size
	viewport.add_child(portrait)
	for i: int in selected.size():
		var profile: Dictionary = selected[i]
		var value := Appearance.for_display(profile.appearance,profile.npc_id,config)
		portrait.configure(value,config.default_mood,config)
		await settle()
		await RenderingServer.frame_post_draw
		var path := DEST+"/portrait-%d.png"%[i+1]
		check(viewport.get_texture().get_image().save_png(path) == OK,"portrait / "+str(profile.name))
		print("R4 portrait ",i+1," ",profile.name," ",value.parts.accessory," ",value.parts.hair_front)
	viewport.queue_free()
	await process_frame

func run() -> void:
	game = root.get_node("GameState")
	saves = root.get_node("SaveService")
	check(DisplayServer.get_name() != "headless","real graphical renderer required")
	var receipt: Variant = JSON.parse_string(FileAccess.get_file_as_string(RECEIPT))
	check(receipt is Dictionary and receipt.get("fixtures") is Dictionary,"completed story receipt is present")
	if failures: quit(1); return
	root.size = Vector2i(1280,720)
	root.gui_embed_subwindows = true
	game.configure_api("","","")
	game.set_people_generation_options(false)
	DirAccess.make_dir_recursive_absolute(DEST)
	art = Art.load_index()
	check(art.size() == 78 and art.values().all(func(path: String) -> bool: return ResourceLoader.exists(path)),"78 registered card resources")
	var sound_config := preload("res://scripts/audio/shop_audio.gd").load_config()
	var keys: Array = preload("res://scripts/audio/ui_sound_catalog.gd").KEYS.duplicate()
	keys.append("entry_chime")
	check(keys.all(func(key: String) -> bool: return sound_config.sounds.has(key) and ResourceLoader.exists(sound_config.sounds[key])),"all material, board, workshop and title cues resolve")
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await settle()
	for id: String in game.story_config.rules.case_order:
		case_id = id
		var sample: Dictionary = receipt.fixtures.get("ui-start-"+id,{})
		check(not sample.is_empty(),"recorded start / "+id)
		if sample.is_empty(): break
		var src: String = sample.base_dir.path_join(sample.save_id+".json")
		check(FileAccess.get_sha256(src) == sample.sha256,"unchanged source / "+id)
		saves.base_dir = DEST.path_join(game.make_id("case"))
		DirAccess.make_dir_recursive_absolute(saves.base_dir)
		check(DirAccess.copy_absolute(ProjectSettings.globalize_path(src),saves._path(sample.save_id)) == OK,"copy genuine case start")
		var loaded: Dictionary = await main.run_action("load_game",{"save_id":sample.save_id})
		check(loaded.success and main.current_screen == "consultation" and game.case_board_view().id == id,"open the isolated saved visit / "+id)
		if failures: break
		await settle()
		var driver := Driver.new(self,main,check)
		driver.checkpoint.connect(checkpoint)
		await driver.exercise(id == "fixed_invitation",false)
		if failures: break
	check(photos == 10,"five completed boards and their results")
	await capture_portraits(receipt.fixtures["best-ending"])
	await Teardown.release_audio(main)
	main.queue_free()
	await process_frame
	await Teardown.drain(self)
	print("R4 CROSSLINE: %d checks, %d failures, %d case shots" % [checks,failures,photos])
	quit(1 if failures else 0)
