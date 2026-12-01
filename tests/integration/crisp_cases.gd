extends SceneTree
## Production CASE controls keep ordinary, unscaled text ancestry at every size.
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Teardown = preload("res://tests/ui_teardown.gd")
var checks := 0
var failures := 0
var main: Control
var board: Control
var game: Node
var saves: Node

func _initialize() -> void: call_deferred("run")

func check(ok: bool, message: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	printerr("CRISP CASE FAIL: "+message)

func settle() -> void:
	for frame: int in range(18): await process_frame
	var remaining := 600
	while is_instance_valid(main) and (main.busy or (is_instance_valid(board) and board._pending)) and remaining > 0:
		await process_frame
		remaining -= 1

func text_branches(scope: Node) -> Array[String]:
	var bad: Array[String] = []
	var seen := {}
	for node: Node in scope.find_children("*","Control",true,false):
		if not (node is Label or node is RichTextLabel or node is Button or node is TextEdit): continue
		var current: Node = node
		while current is Control:
			if not seen.has(current.get_instance_id()):
				seen[current.get_instance_id()] = true
				var scale: Vector2 = current.get_global_transform_with_canvas().get_scale()
				if absf(scale.x-1.0) > 0.001 or absf(scale.y-1.0) > 0.001 or current.is_set_as_top_level(): bad.append(str(current.get_path()))
			current = current.get_parent()
	return bad

func audit(label: String) -> void:
	if main.notice_paper.is_visible_in_tree():
		var transient_metrics := Metrics.measure(board)
		var transient_steps := Metrics.css_rect(board.flow.steps,transient_metrics)
		var transient_content := Metrics.css_rect(board.flow.content,transient_metrics)
		var transient_footer := Metrics.css_rect(board.flow.action_bar,transient_metrics)
		check(transient_steps.end.y <= transient_content.position.y+1 and transient_content.end.y <= transient_footer.position.y+1,label+" / visible operation notice keeps the three CASE bands separate")
		while main.notice_paper.is_visible_in_tree(): await process_frame
		await settle()
	var bad := text_branches(main.screen)
	check(bad.is_empty(),label+" / every text branch has scale ONE and ordinary ancestry / "+str(bad.slice(0,5)))
	var m := Metrics.measure(board)
	var expected := roundi(float(board.config.flow.font_size)*float(m.ui_scale)/float(m.css_per_local_unit.y))
	check(board.flow.primary.get_theme_font_size("font_size") == expected,label+" / primary uses rounded design CSS font once")
	check(board.speech_label.get_theme_font_size("normal_font_size") == expected,label+" / public reply uses the same local text units")
	var content := Metrics.css_rect(board.flow.content,m)
	var steps := Metrics.css_rect(board.flow.steps,m)
	var footer := Metrics.css_rect(board.flow.action_bar,m)
	print("CRISP CASE BANDS: ",label," header=",Metrics.css_rect(main.shell_header,m)," dock=",Metrics.css_rect(main.shell_dock,m)," notice=",main.notice_band_height()," steps=",steps," content=",content," footer=",footer)
	check(steps.end.y <= content.position.y+1 and content.end.y <= footer.position.y+1,label+" / middle content does not intersect steps or footer")
	if m.visible_css.y >= 720:
		var ratio: float = content.size.y/m.visible_css.y
		check(ratio >= 0.65 and ratio <= 0.75,label+" / middle content occupies 65–75 percent / "+str(ratio))

func run() -> void:
	root.gui_embed_subwindows = true
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	root.content_scale_size = Vector2i(1920,1080)
	root.size = Vector2i(1280,720)
	game = root.get_node("GameState")
	saves = root.get_node("SaveService")
	saves.base_dir = "res://.tools/crisp-cases-saves/"+game.make_id("run")
	game.configure_api("","","")
	game.set_people_generation_options(false)
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await settle()
	print("CRISP CASES: Main settled")
	check((await main.run_action("new_game",{"name":"案件文字单位专项"})).get("success",false),"create real isolated save")
	print("CRISP CASES: new game saved")
	check((await main.run_action("read_morning_letters")).get("success",false),"read actual morning letter")
	print("CRISP CASES: morning letter saved")
	check((await main.run_action("next_customer")).get("success",false),"enter actual first CASE")
	print("CRISP CASES: entered actual first CASE")
	board = main.screen.get("case_board")
	await settle()
	if not is_instance_valid(board):
		check(false,"actual consultation exposes its CASE board")
		await finish()
		return
	for dimensions: Vector2i in [Vector2i(1920,1080),Vector2i(1280,720),Vector2i(1024,528)]:
		root.size = dimensions
		await settle()
		await audit("arrival / "+str(dimensions))
	root.size = Vector2i(1280,720)
	await settle()
	board.flow.primary.pressed.emit()
	await settle()
	print("CRISP CASES: opened public questions")
	check(board.question_buttons.get_child_count() > 0,"first real click opens public question choices")
	var m := Metrics.measure(board)
	check(not Metrics.css_rect(board.flow.question_scroll,m).intersects(Metrics.css_rect(main.screen.guest_portrait,m)),"questions leave the portrait lane unobstructed")
	for round_index: int in range(3):
		var available: Array[Node] = board.question_buttons.get_children().filter(func(node: Node) -> bool: return not node.disabled)
		check(not available.is_empty(),"real base question is available / "+str(round_index))
		if available.is_empty(): break
		available[0].pressed.emit()
		await settle()
	board.flow.primary.pressed.emit()
	await settle()
	check(board.cards_row.is_visible_in_tree(),"real questions reach the card stage")
	print("CRISP CASES: reached saved card stage")
	var card: Button = board.card_nodes[0]
	var before: Dictionary = game.snapshot()
	saves.fail_next_write = true
	card.pressed.emit()
	await settle()
	check(game.snapshot() == before and not card.get_meta("revealed",false),"failed card save preserves anonymous face and committed state")
	card.pressed.emit()
	var moving_text := false
	for frame: int in range(90):
		await process_frame
		if not text_branches(board).is_empty(): moving_text = true
	check(not moving_text,"saved card animation never scales Button, card name, clue strip, or their ancestors")
	await settle()
	check(card.get_meta("revealed",false) and card.get_node("CardClueStrip").visible,"saved flip retains the visible public clue strip")
	for child: Node in card.get_children():
		if child is Control: check(child.mouse_filter == Control.MOUSE_FILTER_IGNORE,"card display child preserves the full-card hit target / "+str(child.name))
	board.show_card_zoom(0)
	await settle()
	check(is_instance_valid(board.card_zoom),"revealed card opens its real zoom")
	if is_instance_valid(board.card_zoom):
		check(text_branches(board.card_zoom).is_empty(),"zoom text also keeps unit-scale ancestry")
		board.card_zoom.queue_free()
	for index: int in range(1,3):
		board.card_nodes[index].pressed.emit()
		await settle()
	board.flow.primary.pressed.emit()
	await settle()
	check(board.paper.visible,"saved three-card path opens the deduction notebook")
	print("CRISP CASES: reached deduction notebook")
	for dimensions: Vector2i in [Vector2i(1920,1080),Vector2i(1280,720),Vector2i(1024,528)]:
		root.size = dimensions
		await settle()
		await audit("deduction / "+str(dimensions))
		check(board.book_slot_scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED and board.evidence_scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED,"short notebook keeps independent vertical page scrolling / "+str(dimensions))
	check((await main.run_action("set_free_question",{"enabled":true})).get("success",false),"saved opt-in exposes the real free-question editor")
	board.flow.navigate(2)
	for dimensions: Vector2i in [Vector2i(1280,720),Vector2i(1024,528)]:
		root.size = dimensions
		await settle()
		var editor_metrics := Metrics.measure(board)
		var editor := Metrics.css_rect(main.screen.dialogue_panel,editor_metrics)
		check(main.screen.input.is_visible_in_tree(),"saved free-question input remains visible / "+str(dimensions))
		check(not editor.intersects(Metrics.css_rect(main.screen.guest_portrait,editor_metrics)) and not editor.intersects(Metrics.css_rect(board.flow.steps,editor_metrics)),"free-question paper clears portrait and steps / "+str(dimensions))
		check(not Metrics.css_rect(main.screen._material_nameplate,editor_metrics).intersects(Metrics.css_rect(board.flow.steps,editor_metrics)),"free-question nameplate also clears the step band / "+str(dimensions))
		check(not editor.intersects(Metrics.css_rect(board.flow.card_scroll,editor_metrics)),"free-question paper and independently scrolling card page do not intersect / "+str(dimensions))
		check(Rect2(Vector2.ZERO,editor_metrics.visible_css).grow(1).encloses(Metrics.css_rect(main.screen.input,editor_metrics)),"free-question editor keeps its input inside the visible CSS window / "+str(dimensions))
	check((await main.run_action("set_free_question",{"enabled":false})).get("success",false),"saved opt-out restores the default CASE question controls")
	await commission_projection()
	await finish()

func commission_projection() -> void:
	var panel: Control = main.screen.commission_panel
	var before: Dictionary = game.snapshot()
	var copy: Dictionary = panel.config.copy
	board.hide()
	var preview := str(copy.shopping_hint).format({"pronoun":"来客"})
	panel.refresh({"enabled":true,"save_id":before.save_id,"visit_id":"crisp_commission_projection","kind":"shopping","guest_name":str(game.divination_view().get("guest",{}).get("name","")),"opening":preview,"items":[{"item_id":"crisp_item","name":str(copy.heading),"use":preview,"price":4}]})
	await panel.advance()
	for dimensions: Vector2i in [Vector2i(1920,1080),Vector2i(1280,720),Vector2i(1024,528)]:
		root.size = dimensions
		await settle()
		panel.layout()
		var m := Metrics.measure(panel)
		var bad := text_branches(panel)
		check(bad.is_empty(),"commission text branches keep unit scale / "+str(dimensions)+" / "+str(bad.slice(0,3)))
		var expected := roundi(float(panel.config.layout.body_font)*float(m.ui_scale)/float(m.css_per_local_unit.y))
		check(panel.primary.get_theme_font_size("font_size") == expected,"commission fonts convert design CSS once / "+str(dimensions))
		check(Rect2(Vector2.ZERO,m.visible_css).grow(1).encloses(Metrics.css_rect(panel.paper,m)),"commission paper fits its actual CSS window / "+str(dimensions))
		check(panel.scroll.horizontal_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED,"commission body keeps independent vertical scrolling / "+str(dimensions))
	check(game.snapshot() == before,"commission projection and local item-stage navigation do not mutate committed state")

func finish() -> void:
	if is_instance_valid(main):
		await Teardown.release_audio(main)
		main.queue_free()
		await process_frame
	await Teardown.drain(self)
	print("CRISP CASES: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
