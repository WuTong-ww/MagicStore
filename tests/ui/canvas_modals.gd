extends SceneTree
## Exercise the deployed paper dialogs and capture their real Compatibility framebuffer.
const Modal = preload("res://scripts/ui/modal_panel.gd")
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Teardown = preload("res://tests/ui_teardown.gd")
const VIEWPORTS: Array[Vector2i] = [Vector2i(1280,529),Vector2i(1276,441),Vector2i(1024,528),Vector2i(800,600),Vector2i(844,390)]
const CAPTURES := "res://.tools/c-ui-captures/r4-modal-hotfix"
var main: Control
var game: Node
var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, detail: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	printerr("CANVAS MODAL FAIL: "+detail)

func settle() -> void:
	for frame: int in range(12): await process_frame

func act(kind: String, fields: Dictionary = {}) -> bool:
	var result: Dictionary = await main.run_action(kind,fields)
	check(result.get("success",false),kind+" / "+str(result.get("message","")))
	return result.get("success",false)

func prepare_morning() -> String:
	if not await act("new_game",{"name":"纸页验收"}) or not await act("read_morning_letters") or not await act("next_customer"): return ""
	var visit_id: String = game.active_visit().visit_id
	for round_index: int in range(3):
		var questions: Array = game.case_board_view().questions.filter(func(row: Dictionary) -> bool: return row.enabled)
		if questions.is_empty() or not await act("case_question",{"question_id":questions[0].id}): return ""
	for index: int in range(3):
		if not await act("case_flip_card",{"card_index":index}): return ""
	var authored: Dictionary = game._divination.definitions_for(game.snapshot()).fixed_invitation
	for slot: Dictionary in authored.deduction_slots:
		var evidence: Array = game.case_board_view().evidence.filter(func(row: Dictionary) -> bool: return row.id in slot.unlock_evidence)
		if evidence.is_empty() or not await act("case_attach_evidence",{"slot_id":slot.id,"evidence_id":evidence[0].id}): return ""
		if not await act("case_choose_answer",{"slot_id":slot.id,"answer_id":slot.correct_answer}): return ""
	if not await act("case_close",{"advice_id":"message"}) or not await act("end_visit"): return ""
	var view: Dictionary = game.daily_loop_view()
	for remaining: int in range(int(view.total)-int(view.completed)):
		if not await act("next_customer") or not await act("end_visit"): return ""
	if not await act("close_shop") or not await act("next_day"): return ""
	check(game.daily_loop_view().letters.any(func(row: Dictionary) -> bool: return row.get("visit_id")==visit_id),"day two opens with Lin's letter")
	return visit_id

func mouse_click(point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion,true)
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = point
	event.global_position = point
	event.pressed = true
	root.push_input(event,true)
	event = event.duplicate()
	event.pressed = false
	root.push_input(event,true)

func escape() -> void:
	var event := InputEventKey.new()
	event.keycode = KEY_ESCAPE
	event.pressed = true
	root.push_input(event,true)
	event = event.duplicate()
	event.pressed = false
	root.push_input(event,true)

func audit(modal: Modal, dimensions: Vector2i, label: String) -> void:
	var metrics := Metrics.measure(modal)
	var bounds := Metrics.css_rect(modal,metrics)
	var client := Rect2(Vector2.ZERO,Vector2(dimensions))
	check(Vector2i(metrics.visible_css)==dimensions,label+" / client "+str(metrics.visible_css))
	check(modal.get_window()==root and modal==main._top_modal(),label+" / the root canvas owns the top modal")
	check(client.grow(-float(preload("res://scripts/ui/responsive_config.gd").load_config().safe_margin)+1.0).encloses(bounds),label+" / the paper stays inside the viewport with safety margins")
	check(bounds.get_center().distance_to(client.get_center())<=1.5,label+" / paper centered")
	var mask: ColorRect = main._material_backdrop
	var shade := Metrics.css_rect(mask,metrics)
	check(mask.visible and mask.color.a>0 and mask.color.a<1 and shade.grow(1).encloses(client),label+" / dimmer covers the full canvas")
	check(bounds.grow(1).encloses(Metrics.css_rect(modal.paper_close,metrics)),label+" / close is inside the paper")
	for node: Node in modal.find_children("*","Label",true,false):
		var line := node as Label
		if not line.is_visible_in_tree() or line.text.is_empty(): continue
		var css_font: float = line.get_theme_font_size("font_size")*metrics.css_per_local_unit.y
		check(css_font>=14.0,label+" / readable type "+str(line.name)+" "+str(css_font))
		check(line.get_visible_line_count()==line.get_line_count(),label+" / text wraps without being cut "+str(line.name))

func capture(label: String, dimensions: Vector2i) -> void:
	if DisplayServer.get_name()=="headless": return
	await process_frame
	RenderingServer.force_draw()
	var shot := root.get_texture().get_image()
	check(shot.get_size()==dimensions,label+" / capture matches the requested dimensions")
	var path := "%s/%s-%dx%d.png" % [CAPTURES,label,dimensions.x,dimensions.y]
	check(shot.save_png(path)==OK,label+" / production framebuffer saved "+path)

func exercise(visit_id: String) -> void:
	for dimensions: Vector2i in VIEWPORTS:
		root.size = dimensions
		await settle()
		check(await main.open_case_echo(visit_id),"saved morning letter opens the review")
		await settle()
		if not is_instance_valid(main.echo_window): continue
		if dimensions==VIEWPORTS[0]: await create_timer(3.0).timeout
		var label := str(dimensions)+" / review"
		audit(main.echo_window,dimensions,label)
		var result: Dictionary = main.echo_page.public_view
		check(result.revealed and result.lamps==3 and result.rows.all(func(row: Dictionary) -> bool: return row.correct),label+" / three committed correct judgments and lamps")
		var stamps: Array[Node] = main.echo_page.find_children("CaseEchoStamp_*","Label",true,false)
		check(stamps.size()==3 and stamps.all(func(stamp: Label) -> bool: return stamp.is_visible_in_tree() and stamp.text==result.copy.correct_stamp),label+" / three applied red stamps")
		var scroll: ScrollContainer = main.echo_page.find_child("CaseEchoScroll",true,false)
		check(stamps.all(func(stamp: Label) -> bool: return scroll.get_global_rect().grow(1).encloses(stamp.get_global_rect())),label+" / all three correct stamps fit together")
		await capture("echo",dimensions)
		mouse_click(main.echo_window.paper_close.get_global_rect().get_center())
		await settle()
		check(not main.echo_window.visible,label+" / close button receives a real pointer click")
		main._open_public_settings()
		await settle()
		var settings: Modal = main._top_modal()
		if not is_instance_valid(settings):
			check(false,"settings opens on the canvas")
			continue
		label = str(dimensions)+" / public settings"
		audit(settings,dimensions,label)
		check(settings.find_child("FreeQuestionCheck",true,false)==null,label+" / AI-only row absent")
		check(not settings.find_children("*","Label",true,false).any(func(node: Label) -> bool: return node.text.contains("不连接外部对话服务")),label+" / retired copy absent")
		check(settings.find_child("ClosePublicSettings",true,false) is Button,label+" / settings body remains scrollable to its final button")
		await capture("settings",dimensions)
		mouse_click(Vector2.ONE)
		await settle()
		check(not main._material_backdrop.visible,label+" / click on the scrim closes the paper")
	main.open_saves()
	var confirm: Modal = main.make_confirmation("ModalRegressionConfirmation","删除存档","确定后将删除这家店。","删除存档","取消")
	confirm.present()
	await settle()
	check(main._top_modal()==confirm and main._material_backdrop.get_index()+1==confirm.get_index(),"nested request dims and blocks its parent paper")
	escape()
	await settle()
	check(not confirm.visible and main._top_modal()==main.save_window,"Escape closes one stacked modal at a time")
	escape()
	await settle()
	check(not main.save_window.visible and not main._material_backdrop.visible,"Escape returns the original canvas to input")
	main._ending_to_title(false)
	main.title_control._activate("credits")
	await settle()
	check(is_instance_valid(main.title_control.credits_modal) and main._top_modal()==main.title_control.credits_modal,"credits share the same modal layer")
	escape()
	await settle()
	check(not main.title_control.credits_modal.visible and not main._material_backdrop.visible,"credits close through Escape")

func run() -> void:
	root.size = VIEWPORTS[0]
	if DisplayServer.get_name()!="headless":
		DirAccess.make_dir_recursive_absolute(CAPTURES)
	game = root.get_node("GameState")
	root.get_node("SaveService").base_dir = "res://.tools/canvas-modal-saves/"+game.make_id("run")
	game.configure_api("","","")
	game.set_people_generation_options(false)
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	root.min_size = Vector2i.ZERO
	await settle()
	var visit_id := await prepare_morning()
	check(not visit_id.is_empty(),"first case, full first day, and second morning commit")
	if not visit_id.is_empty(): await exercise(visit_id)
	await Teardown.release_audio(main)
	main.queue_free()
	await process_frame
	await Teardown.drain(self)
	print("CANVAS MODALS: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
