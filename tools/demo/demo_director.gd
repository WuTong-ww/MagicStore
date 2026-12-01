extends Node
## Offline Movie Maker director. Gameplay advances through production UI handlers.
const PLAN := "res://tools/demo/plan.json"
const MAIN := preload("res://scenes/main.tscn")
const SCENE_ART := preload("res://scripts/shop/scene_visual.gd")
const TEARDOWN := preload("res://tests/ui_teardown.gd")
const MOUSE := preload("res://tools/demo/demo_pointer.gd")
const UNITS := preload("res://scripts/ui/ui_units.gd")

@onready var game: Node = get_node("/root/GameState")
@onready var window: Window = get_tree().root
var plan: Dictionary
var main: Control
var overlay: CanvasLayer
var card: Control
var pointer: Control
var markers: Array[Dictionary] = []
var fps: int
var point: Vector2
var held := false
var probe := false
var checks := 0
var failures: Array[String] = []
var output := "res://.tools/demo/shots.json"
var visit_id := ""
var routes := {
	"exterior_open": exterior_open, "cover_open": cover_open, "title": title,
	"opening_notes": opening_notes, "first_guest": first_guest, "questions": questions,
	"cards": cards, "deductions": deductions, "advice": advice, "echo_night": echo_night,
	"echo": echo, "commission": commission, "market": market, "gather": gather_material,
	"craft": craft, "study": study, "exterior_daily": exterior_daily,
	"teaser": teaser, "cover_close": cover_close,
}

func _ready() -> void:
	direct.call_deferred()

func direct() -> void:
	probe = "--probe" in OS.get_cmdline_user_args()
	var expected_user_dir := OS.get_environment("MAGICSTORE_DEMO_APPDATA").replace("\\","/").simplify_path()
	var actual_user_dir := OS.get_user_data_dir().replace("\\","/").simplify_path()
	if not check(not expected_user_dir.is_empty() and actual_user_dir.begins_with(expected_user_dir+"/"),"isolated user://"):
		get_tree().quit(1)
		return
	var content: Variant = JSON.parse_string(FileAccess.get_file_as_string(PLAN))
	if not check(valid_plan(content),"validated director plan"):
		get_tree().quit(1)
		return
	plan = content
	fps = int(plan.fps)
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--markers="):
			output = arg.trim_prefix("--markers=")
	if not check(probe or (DisplayServer.get_name() != "headless" and OS.has_feature("movie")),"graphical Movie Maker"):
		get_tree().quit(1)
		return
	seed(int(plan.seed))
	window.gui_embed_subwindows = true
	window.size = Vector2i(plan.width,plan.height)
	window.content_scale_size = window.size
	point = rest_point()
	Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
	game.configure_api("","","")
	game.set_people_generation_options(false)
	main = MAIN.instantiate()
	add_child(main)
	# Only the background generation pumps run in Main._process.
	# The child presentation and normal UI handlers still process every frame.
	main.set_process(false)
	# Prevent a host pointer hovering hidden title controls under the prologue.
	main.hide()
	var music := AudioServer.get_bus_index("Music")
	if music >= 0: AudioServer.set_bus_mute(music,true)
	overlay = CanvasLayer.new()
	overlay.layer = 90
	add_child(overlay)
	card = Control.new()
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(card)
	card.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pointer = MOUSE.new()
	pointer.position = point
	pointer.ring_seconds = float(plan.cursor_ring)
	pointer.fps = fps
	overlay.add_child(pointer)
	await settle()
	var capture_order: Array = plan.shots.duplicate()
	# The ordered first day guarantees a commission. Shoot it before advancing
	# time, then place it after the next-morning echo in the edit.
	var commission_index := capture_order.find_custom(func(row: Dictionary) -> bool: return row.id == "commission")
	var commission_shot: Dictionary = capture_order.pop_at(commission_index)
	var night_index := capture_order.find_custom(func(row: Dictionary) -> bool: return row.id == "echo_night")
	capture_order.insert(night_index,commission_shot)
	for shot: Dictionary in capture_order:
		var id: String = shot.id
		print("DEMO SHOT ",id," at ",Engine.get_frames_drawn())
		var started := Engine.get_frames_drawn()
		var failure_count := failures.size()
		await routes[id].call()
		if failures.size() != failure_count:
			break
		var done := Engine.get_frames_drawn()
		var frame_count := maxi(1,roundi(float(shot.source)*fps))
		if not probe and done-started < frame_count:
			await frames(frame_count-(done-started))
			done = Engine.get_frames_drawn()
		var row := {"id":id,"start_frame":started,"end_frame":done}
		row["edit_start_frame"] = int(row.start_frame)
		if _highlights.has(id):
			row.edit_start_frame = int(_highlights[id])
			if not probe and row.edit_start_frame+frame_count > done:
				await frames(row.edit_start_frame+frame_count-done)
				row.end_frame = Engine.get_frames_drawn()
		row["start_seconds"] = float(row.start_frame)/fps
		row["end_seconds"] = float(row.end_frame)/fps
		markers.append(row)
	Engine.time_scale = 1.0
	var receipt := {"version":1,"fps":fps,"width":window.size.x,"height":window.size.y,
		"seed":plan.seed,"probe":probe,"checks":checks,"failures":failures,"shots":markers}
	var file := FileAccess.open(output,FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(receipt,"\t")+"\n")
		file.close()
	else:
		check(false,"write markers")
	print("DEMO RESULT: %d checks, %d failures, %d/%d marked shots" % [checks,failures.size(),markers.size(),plan.shots.size()])
	await TEARDOWN.release_audio(main)
	main.queue_free()
	await settle()
	await TEARDOWN.drain(get_tree())
	get_tree().quit(0 if failures.is_empty() else 1)

func valid_plan(content: Variant) -> bool:
	if not content is Dictionary or content.get("version") != 1:
		return false
	if content.get("width") != 1920 or content.get("height") != 1080 or content.get("fps") != 30:
		return false
	if not content.get("shots") is Array or content.shots.size() != routes.size():
		return false
	if not content.get("seed") is float or str(content.get("creation_id","")).is_empty():
		return false
	if not content.get("cover") is Dictionary or not FileAccess.file_exists(str(content.cover.get("image",""))):
		return false
	if str(content.cover.get("cta","")).is_empty() or content.cover.get("title_seconds",0.0) <= 0.0 or content.cover.get("seal_seconds",0.0) <= 0.0:
		return false
	if not content.get("questions") is Array or content.questions.size() != 3 or not content.questions.all(func(text: Variant) -> bool: return text is String and not text.is_empty()):
		return false
	var insert: Variant = content.get("teaser")
	if not insert is Dictionary or not insert.get("box_crop") is Array or insert.box_crop.size() != 4:
		return false
	if not insert.box_crop.all(func(value: Variant) -> bool: return value is float and value >= 0.0 and value <= 1.0):
		return false
	if insert.box_crop[2] <= 0 or insert.box_crop[3] <= 0 or insert.box_crop[0]+insert.box_crop[2] > 1.0 or insert.box_crop[1]+insert.box_crop[3] > 1.0:
		return false
	for duration: String in ["outside_seconds","box_seconds","notes_seconds"]:
		if not insert.get(duration) is float or insert[duration] <= 0.0: return false
	var seen := {}
	for row: Variant in content.shots:
		if not row is Dictionary or not routes.has(row.get("id")) or seen.has(row.id):
			return false
		if not row.get("length") is float or not row.get("source") is float or row.length <= 0 or row.source < row.length:
			return false
		seen[row.id] = true
	return true

func check(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures.append(label)
		printerr("DEMO FAIL: ",label)
	return ok

func frames(count: int) -> void:
	for _i: int in range(count):
		await get_tree().process_frame

func settle() -> void:
	await frames(6)

func pause(seconds: float) -> void:
	await frames(2 if probe else roundi(seconds*fps))

func wait_for(predicate: Callable, label: String, limit: int = 120) -> bool:
	for _i: int in range(limit):
		if predicate.call(): return check(true,label)
		await frames(1)
	return check(false,label)

func find(scope: Node, pattern: String) -> Control:
	if not is_instance_valid(scope):
		return null
	for node: Node in scope.find_children(pattern,"Control",true,false):
		if node.is_visible_in_tree() and not (node is BaseButton and node.disabled):
			return node as Control
	return null

func click_named(scope: Node, pattern: String) -> bool:
	return await click(find(scope,pattern),pattern)

func expose(control: Control) -> void:
	var ancestor := control.get_parent()
	while ancestor is Control:
		if ancestor is ScrollContainer:
			ancestor.ensure_control_visible(control)
		ancestor = ancestor.get_parent()
	await frames(2)

func target_point(control: Control, at := Vector2(0.5,0.5)) -> Vector2:
	var local := control.get_global_transform_with_canvas() * (control.size*at)
	var viewport := control.get_viewport()
	return window.get_screen_transform().affine_inverse() * (viewport.get_screen_transform() * local) if viewport != window else local

func mouse(position: Vector2, pressed: Variant = null) -> void:
	if pressed != null: held = bool(pressed)
	var motion := InputEventMouseMotion.new()
	motion.position = position
	motion.global_position = position
	motion.relative = position-point
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT if held else 0
	point = position
	pointer.position = position
	window.push_input(motion,true)
	if pressed != null:
		var button := InputEventMouseButton.new()
		button.position = position
		button.global_position = position
		button.pressed = bool(pressed)
		button.button_index = MOUSE_BUTTON_LEFT
		window.push_input(button,true)

func glide(destination: Vector2, seconds: float) -> void:
	var from := point
	var count := 3 if probe else maxi(3,roundi(seconds*fps))
	for index: int in range(1,count+1):
		var u := float(index)/count
		mouse(from.lerp(destination,smoothstep(0.0,1.0,u)))
		await frames(1)

func rest_point() -> Vector2:
	return Vector2(window.size)*Vector2(0.984,0.971)

func park_pointer() -> void:
	await frames(2 if probe else maxi(0,ceili(float(plan.cursor_ring)*fps)-6))
	await glide(rest_point(),0.18)
	pointer.hide()

func click(control: Control, label: String, at := Vector2(0.5,0.5)) -> bool:
	if not check(is_instance_valid(control) and control.is_visible_in_tree() and not (control is BaseButton and control.disabled),"visible control "+label):
		return false
	await expose(control)
	var center := target_point(control,at)
	if not check(window.get_visible_rect().has_point(center),"on-frame control "+label+" at "+str(center)):
		return false
	pointer.show()
	await glide(center,float(plan.cursor_move))
	pointer.ripple()
	mouse(center,true)
	await frames(1)
	mouse(center,false)
	await settle()
	var idle := await wait_for(ui_idle,"settled UI "+label)
	await park_pointer()
	return idle

func ui_idle() -> bool:
	if main.busy: return false
	if main.current_screen != "consultation": return true
	var board: Control = main.screen.case_board
	return not is_instance_valid(board) or not board._pending

func drag(token: Control, destination: Control) -> bool:
	if not check(is_instance_valid(token) and is_instance_valid(destination),"public drag controls"):
		return false
	await expose(token)
	var origin := target_point(token)
	pointer.show()
	await glide(origin,float(plan.cursor_move))
	mouse(origin,true)
	await frames(1)
	await glide(target_point(destination,Vector2(0.5,0.16)),0.48)
	mouse(point,false)
	pointer.ripple()
	await settle()
	var idle := await wait_for(func() -> bool: return not main.busy,"settled evidence drop")
	await park_pointer()
	return idle

func cue(key: String) -> void:
	if is_instance_valid(main.presentation_audio): main.presentation_audio.play_ui(key)

func clear_card() -> void:
	for child: Node in card.get_children():
		card.remove_child(child)
		child.queue_free()
	card.scale = Vector2.ONE
	card.modulate.a = 1.0
	pointer.hide()

func image(path: String, parent: Control) -> TextureRect:
	var layer := TextureRect.new()
	if ResourceLoader.exists(path):
		layer.texture = load(path) as Texture2D
	else:
		var pixels := Image.load_from_file(ProjectSettings.globalize_path(path))
		if pixels != null and not pixels.is_empty(): layer.texture = ImageTexture.create_from_image(pixels)
	layer.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	layer.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(layer)
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return layer

func exterior(period: String) -> TextureRect:
	clear_card()
	var scene: Dictionary = SCENE_ART.load_config().scenes.S01
	return image(SCENE_ART.background_path(scene,period,"open"),card)

func dissolve(layer: CanvasItem, seconds: float) -> void:
	layer.modulate.a = 0.0
	create_tween().tween_property(layer,"modulate:a",1.0,seconds if not probe else 0.06)

func push(layer: Control, factor: float, seconds: float) -> void:
	if probe: return
	layer.pivot_offset = Vector2(window.size)*0.5
	create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT).tween_property(layer,"scale",Vector2.ONE*factor,seconds)

func exterior_open() -> void:
	exterior("closed")
	push(card,1.12,7.0)
	await pause(4.0)
	var night := image(str(SCENE_ART.load_config().scenes.S01.night),card)
	dissolve(night,1.5)
	cue("entry_chime")
	await pause(2.8)

func make_label(text: String, box: Rect2, pixels: int, font_path: String, color: Color = Color("#f6ead0")) -> Label:
	var label := Label.new()
	var dimensions := Vector2(window.size)
	label.position = box.position*dimensions
	label.size = box.size*dimensions
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.text = text
	label.add_theme_font_override("font",load(font_path))
	label.add_theme_font_size_override("font_size",roundi(pixels*dimensions.y/720.0))
	label.add_theme_color_override("font_color",color)
	label.add_theme_color_override("font_outline_color",Color("#3a2416"))
	label.add_theme_constant_override("outline_size",3)
	card.add_child(label)
	return label

func cover_open() -> void:
	await cover(false)

func cover_close() -> void:
	if is_instance_valid(main.people_window): main.people_window.hide()
	await cover(true)

func cover(closing: bool) -> void:
	clear_card()
	var cover_plan: Dictionary = plan.cover
	image(cover_plan.image,card)
	var first := make_label(cover_plan.title[0],Rect2(0.075,0.12,0.31,0.17),108,cover_plan.title_font)
	var second := make_label(cover_plan.title[1],Rect2(0.075,0.27,0.31,0.20),108,cover_plan.title_font)
	if closing:
		make_label(cover_plan.tagline,Rect2(0.02,0.51,0.49,0.08),32,cover_plan.font)
		make_label(cover_plan.cta,Rect2(0.035,0.62,0.50,0.07),31,cover_plan.font)
		var panel := ColorRect.new()
		panel.color = Color(0.09,0.06,0.05,0.72)
		panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel.position = Vector2(0.10,0.80)*Vector2(window.size)
		panel.size = Vector2(0.80,0.14)*Vector2(window.size)
		card.add_child(panel)
		for index: int in range(cover_plan.credits.size()):
			make_label(cover_plan.credits[index],Rect2(0.11,0.81+index*0.05,0.78,0.06),24,cover_plan.font)
	else:
		dissolve(first,float(cover_plan.title_seconds))
		dissolve(second,float(cover_plan.title_seconds))
		await pause(float(cover_plan.seal_seconds))
		var seal := make_label(cover_plan.seal,Rect2(0.36,0.39,0.055,0.06),30,cover_plan.font)
		var red := StyleBoxFlat.new()
		red.bg_color = Color("#8d3930")
		red.border_color = Color("#daaa81")
		red.set_border_width_all(2)
		seal.add_theme_stylebox_override("normal",red)
		var rest := seal.position
		seal.position.y -= Vector2(window.size).y*0.022
		create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN).tween_property(seal,"position",rest,0.10 if not probe else 0.01)
		cue("stamp")

func title() -> void:
	clear_card()
	main.show()
	mouse(rest_point())
	await pause(1.2)
	if not await click_named(main,"TitleMenu_new"): return
	var name_field := find(main,"TitleNewName") as LineEdit
	if not check(name_field != null,"new game name field"): return
	name_field.text = str(plan.save_name)
	# Main derives the durable seed from this action ID. Preload the same retry
	# intent that its Create handler would make, then click the real button.
	main._new_game_intent = {"id":str(plan.creation_id),"name":name_field.text}
	await pause(0.75)
	if not await click_named(main,"TitleCreate"): return
	await wait_for(func() -> bool: return main.title_control.awaiting_note,"first page after committed creation")

func opening_notes() -> void:
	pointer.hide()
	var notes := find(main,"StoryNoteBody") as RichTextLabel
	if not check(notes != null,"current opening note"): return
	var note_panel: Control = main.title_control.opening_notes
	for name: String in ["StoryNotePage_3","StoryNotePage_4"]:
		var tab := note_panel.find_child(name,true,false) as Button
		if not check(tab != null and tab.disabled,"locked opening tab "+name): return
	await pause(2.0)
	if notes.get_v_scroll_bar().max_value > notes.get_v_scroll_bar().page:
		create_tween().tween_property(notes.get_v_scroll_bar(),"value",notes.get_v_scroll_bar().max_value,2.0 if not probe else 0.06)
	await pause(4.8)

func front_primary() -> Control:
	var front: Control = main.screen
	return front.begin_button if front.drawer.expanded else front.primary_paper

func first_guest() -> void:
	cue("page")
	if not await click_named(main.title_control,"CloseStoryNotes"): return
	if not await click_named(main.screen,"ReadMorningLetters"): return
	await pause(0.4)
	if not await click(front_primary(),"ShopFront.begin_button"): return
	if not await wait_for(func() -> bool: return main.current_screen == "consultation" and game.active_visit().get("npc_id") == "npc_lin","committed first arrival"): return
	visit_id = str(game.active_visit().visit_id)
	await pause(1.8)

func questions() -> void:
	if find(main.screen,"CaseQuestion_*") == null and not await click_named(main.screen,"CaseFlowPrimary"): return
	for index: int in range(plan.questions.size()):
		await pause(0.7)
		var choice: Button
		for button: Node in main.screen.find_children("CaseQuestion_*","Button",true,false):
			if button.visible and button.text == plan.questions[index]:
				choice = button
				break
		if not await click(choice,str(plan.questions[index])): return
		if not check(game.case_board_view().phase == ("cards" if index == 2 else "questions"),"saved question %d" % (index+1)): return
		await pause(2.9)

func cards() -> void:
	if not await click_named(main.screen,"CaseFlowPrimary"): return
	Engine.time_scale = 0.5
	for index: int in [0,2,4]:
		await pause(0.65)
		var target := find(main.screen,"CaseCard_"+str(index))
		if not await click(target,"CaseCard_"+str(index),Vector2(0.5,0.15)): break
		if not check(game.case_board_view().cards[index].revealed,"saved card %d" % index): break
		await pause(0.6)
	Engine.time_scale = 1.0

func deductions() -> void:
	var board: Control = main.screen.case_board
	if not await click_named(board,"CaseFlowPrimary"): return
	for slot: Dictionary in game.case_board_view().slots:
		var related: Array = game.case_board_view().evidence.filter(func(row: Dictionary) -> bool: return slot.id in row.slot_ids)
		if not check(not related.is_empty(),"available public evidence for "+str(slot.id)): return
		var token: Control
		for node: Node in board.evidence_box.get_children():
			if node.get("evidence_id") == related[0].id: token = node
		var slot_control: Control = board.slot_nodes[slot.id]
		await expose(slot_control)
		if not await drag(token,slot_control): return
		var attached: Array = game.case_board_view().slots.filter(func(row: Dictionary) -> bool: return row.id == slot.id)[0].attached_ids
		if attached.is_empty():
			if not await click(token,"material selection "+str(slot.id)): return
			if not await click(slot_control,"material placement "+str(slot.id),Vector2(0.5,0.12)): return
		Engine.time_scale = 0.5
		var selected := await click_named(slot_control,"CaseAnswer_*")
		await pause(0.65)
		Engine.time_scale = 1.0
		if not selected: return
	check(game.case_board_view().slots.all(func(row: Dictionary) -> bool: return not str(row.get("selected","")).is_empty()),"three saved answer seals")

func advice() -> void:
	if not await click_named(main.screen,"CaseFlowPrimary"): return
	if not await click_named(main.screen,"CaseAdvicePaper_0"): return
	if not await click_named(main.screen,"CaseFlowPrimary"): return
	if not check(game.case_board_view().get("closed",false),"saved first-case advice"): return
	pointer.hide()

func command(action: String, data: Dictionary = {}) -> bool:
	var result: Dictionary = await main.run_action(action,data)
	await settle()
	return check(result.get("success",false),"committed "+action+" "+str(result.get("error_code","")))

func finish_reception() -> bool:
	while int(game.daily_loop_view().completed) < int(game.daily_loop_view().total):
		if game.active_visit().is_empty() and not await command("next_customer"): return false
		if not await command("end_visit"): return false
	return true

func echo_night() -> void:
	exterior("night")
	# Finish other same-day arrivals behind the exterior insert. They appear
	# later from the saved day-two queue, without leaking unrelated cases.
	if not await finish_reception(): return
	if not await command("close_shop"): return
	await pause(1.0)
	await command("next_day")

func echo() -> void:
	clear_card()
	var drawer: Control = main.screen.drawer
	if not drawer.expanded:
		if not await click_named(drawer,"DrawerBookmark"): return
	if not await click_named(main.screen,"ReadMorningLetters"): return
	await pause(0.55)
	var review: Control
	for button: Node in main.screen.find_children("LetterReview_*","Button",true,false):
		if button.get_meta("visit_id","") == visit_id: review = button
	if not await click(review,"LetterReview for first case"): return
	if not await wait_for(func() -> bool: return is_instance_valid(main.echo_window) and main.echo_window.visible,"saved echo opens"): return
	await pause(2.5)

func commission() -> void:
	# The departure takes two buttons in the first-case reply waterfall.
	if main.current_screen == "consultation" and not await click_named(main.screen,"CaseFlowPrimary"): return
	if not await click_named(main.screen,"CaseFlowPrimary"): return
	if not check(main.current_screen == "front","send off the first guest"): return
	if not await click(front_primary(),"ShopFront.begin_button / commission"): return
	if not check(not game.commission_view().get("items",[]).is_empty(),"first-day commission offers an item"): return
	_highlights.commission = Engine.get_frames_drawn()
	if not await click_named(main.screen,"CommissionPrimary"): return
	if not await click_named(main.screen,"CommissionItem_*"): return
	if not await click_named(main.screen,"CommissionPrimary"): return
	if not check(game.commission_view().get("completed",false),"item handed over and saved"): return
	await pause(0.7)
	await click_named(main.screen,"CommissionPrimary")

func navigate(page: String, hotspot: String = "") -> bool:
	if main.current_screen != page and not await click_named(main,"Navigate_"+page): return false
	if not check(main.current_screen == page,"navigate to "+page): return false
	if hotspot.is_empty() or main.screen.drawer.expanded: return true
	var target := find(main.screen,hotspot)
	if target == null: target = find(main.screen,"DrawerBookmark")
	return await click(target,"open "+page+" notebook")

func market() -> void:
	if is_instance_valid(main.echo_window) and main.echo_window.visible:
		if not await click_named(main.echo_page,"CloseCaseEcho"): return
	if not await navigate("market","DrawerBookmark"): return
	var before: int = game.player_snapshot().player.coins
	if not await click_named(main.screen,"BuyMaterial_lavender"): return
	check(int(game.player_snapshot().player.coins) < before,"paid for market supply")

func gather_material() -> void:
	if not await navigate("gathering","Hotspot_basket"): return
	var before: int = game.player_snapshot().player.items.get("spring_water",0)
	if not await click_named(main.screen,"GatherSite_riverside"): return
	check(int(game.player_snapshot().player.items.get("spring_water",0)) > before,"gathered riverside stock")

var _highlights := {}

func craft() -> void:
	if not await navigate("workshop","Hotspot_workbench"): return
	var action := find(main.screen,"CraftRecipe_calming_incense")
	if action == null: action = find(main.screen,"CraftExperiment")
	if not await click(action,"workshop craft entry"): return
	var stock_before: int = game.player_snapshot().player.items.get("calming_incense",0)
	var tools: Control = find(main,"CraftControl")
	if not check(tools != null,"production craft window"): return
	# Leave text at its production CSS size and reserve vertical room for
	# the full footer by reducing only the illustrated work surfaces.
	var board_size := float(tools.config.ui.layout.board_size)*0.62
	UNITS.minimum(tools.disk,Vector2.ONE*board_size)
	UNITS.minimum(tools.mortar,Vector2.ONE*board_size)
	UNITS.minimum(tools.fire,Vector2(board_size,board_size*0.25))
	await settle()
	for material: String in ["spring_water","lavender"]:
		var before: int = tools.draft.ingredients.size()
		if not await click_named(tools,"CraftMaterial_"+material): return
		if not check(tools.draft.ingredients.size() == before+1,"ingredient deposited "+material): return
	if not await click_named(tools,"CraftAdvance"): return
	if not check(tools.stage == "grinding","enter grinding from %s (%s)" % [tools.stage,tools.note.text]): return
	pointer.show()
	var remainder := 0.0
	var started := false
	for _i: int in range(30*fps):
		if tools.stage != "grinding": break
		var radius := minf(tools.mortar.size.x,tools.mortar.size.y)*float(tools.config.ui.visual.mortar_radius_ratio)*0.7
		var local: Vector2 = Vector2(0.5,0.5)+Vector2.from_angle(remainder*deg_to_rad(120.0))*radius/tools.mortar.size
		var at := target_point(tools.mortar,local)
		mouse(at,true if not started else null)
		started = true
		if tools.mortar.progress >= 0.94 and not _highlights.has("craft"):
			_highlights.craft = Engine.get_frames_drawn()
		await frames(1)
		remainder += 1.0/fps
	mouse(target_point(tools.fire_button),false)
	if not check(tools.stage == "heating","grinding completes through mouse input"): return
	var holding := false
	for _i: int in range(30*fps):
		if tools.stage != "heating": break
		var desired: bool = tools.fire.temperature < 0.5
		if desired != holding:
			holding = desired
			mouse(target_point(tools.fire_button),holding)
		await frames(1)
	mouse(target_point(tools.fire_button),false)
	if not check(tools.stage == "ready","heat remained in the target band"): return
	if not await click_named(tools,"CraftAdvance"): return
	if not await wait_for(func() -> bool: return tools.stage == "done","crafted product committed"): return
	if not check(int(game.player_snapshot().player.items.get("calming_incense",0)) > stock_before,"product enters the saved cabinet"): return
	await click(tools.cancel_button,"CraftControl.cancel_button")

func study() -> void:
	if not await navigate("front"): return
	if not main.screen.drawer.expanded and not await click_named(main.screen,"DrawerBookmark"): return
	if not await click(main.screen.study_button,"ShopFront.study_button"): return
	if not check(is_instance_valid(main.learning_window) and main.learning_window.visible,"open actual lessons list"): return
	var learning: Control = main.learning_panel
	_highlights.study = Engine.get_frames_drawn()
	if not check(learning.find_child("*tarot",true,false) != null,"visible tarot lesson"): return
	cue("page")
	await pause(3.05)
	main.learning_window.close_requested.emit()

func exterior_daily() -> void:
	exterior("day")
	await pause(0.65)
	dissolve(image(str(SCENE_ART.load_config().scenes.S01.night),card),1.5)
	await pause(1.6)

func teaser() -> void:
	var insert: Dictionary = plan.teaser
	var outside := exterior("night")
	push(outside,1.03,float(insert.outside_seconds))
	await pause(float(insert.outside_seconds))
	var box := image(str(main.title_control.config.assets.background),card)
	if not check(box.texture != null,"title art for rain window and music-box insert"): return
	var crop: Array = insert.box_crop
	var native := box.texture.get_size()
	var atlas := AtlasTexture.new()
	atlas.atlas = box.texture
	atlas.region = Rect2(Vector2(crop[0],crop[1])*native,Vector2(crop[2],crop[3])*native)
	atlas.filter_clip = true
	box.texture = atlas
	dissolve(box,float(plan.fade))
	push(box,1.025,float(insert.box_seconds))
	await pause(float(insert.box_seconds))
	# Public notebook only. Repeat the unlocked first page beside the locked tabs.
	if not check(main.open_story_notes(),"opened public teaser notebook"): return
	var notes: Control = main.people_panel.story_notes
	if not await wait_for(func() -> bool: return notes.is_visible_in_tree(),"visible public teaser notebook"): return
	for name: String in ["StoryNotePage_3","StoryNotePage_4"]:
		var tab := notes.find_child(name,true,false) as Button
		if not check(tab != null and tab.disabled,"locked teaser tab "+name): return
	create_tween().tween_property(card,"modulate:a",0.0,float(plan.fade) if not probe else 0.06)
	await pause(float(insert.notes_seconds)-0.20)
