extends "res://tests/integration/title_ui.gd"
## Real title pointer paths; no save action or simulated credits callback.

func run() -> void:
	config = Config.load_config()
	check(not config.is_empty(),"credits configuration loads")
	check(config.get("copy",{}).get("credits_sections") is Array,"credits have structured sections")
	if failures:
		await finish()
		return
	var sections: Array = config.copy.credits_sections
	var team: Array = sections.filter(func(section: Dictionary) -> bool: return section.id == "team")
	check(team.size() == 1 and team[0].lines == ["糖葫芦","Pastry","Flipped","冉汀兰"],"four team names keep exact order and no roles")
	for invalid: Variant in [null,[],"credits",[{"id":"team","title":"制作团队","lines":[""]}]]:
		var rejected := config.duplicate(true)
		rejected.copy.credits_sections = invalid
		check(not Config.config_valid(rejected),"malformed credits sections rejected")
	var unsafe := config.duplicate(true)
	unsafe.copy.credits_sections[0].lines.append({"text":"invalid reference","resource":"res://assets/../private.ttf"})
	check(not Config.config_valid(unsafe),"credits cannot reference paths outside assets")
	var repeated := config.duplicate(true)
	repeated.copy.credits_sections.append(sections[0].duplicate(true))
	check(not Config.config_valid(repeated),"duplicate section identifiers are rejected")
	var legacy := config.duplicate(true)
	legacy.copy.erase("credits_sections")
	legacy.layout.erase("credits_style")
	check(Config.config_valid(legacy),"old credits_body configuration remains valid")
	if not await setup():
		await finish()
		return
	var before: Dictionary = game.snapshot()
	var title: Control = main.title_control
	for dimensions: Vector2i in [Vector2i(1024,528),Vector2i(1280,720),Vector2i(1920,1080)]:
		if DisplayServer.get_name() != "headless": DisplayServer.window_set_size(dimensions)
		root.size = dimensions
		root.content_scale_size = dimensions
		await settle()
		await click(title.buttons["credits"])
		var panel: Control = title.credits_panel
		var scroll: ScrollContainer = panel.get("scroll")
		var back: Button = panel.get("back_button")
		check(panel.is_visible_in_tree() and scroll != null and back != null,"real credits menu opens scroll paper and fixed return")
		if scroll == null or back == null: break
		var bounds := Rect2(Vector2.ZERO,Vector2(dimensions))
		check(bounds.encloses(panel.get_global_rect()),"credits paper fits / "+str(dimensions))
		check(bounds.encloses(back.get_global_rect()) and back.is_visible_in_tree(),"return remains in viewport / "+str(dimensions))
		check(not scroll.get_global_rect().intersects(back.get_global_rect()),"fixed return never overlaps scrolling text")
		var labels: Array[Node] = panel.find_children("*","Label",true,false)
		var names: Array = []
		for label: Label in labels:
			check(not label.clip_text and label.size.x >= label.get_theme_font_size("font_size")*4 and label.size.y+1 >= label.get_minimum_size().y,"credit text has readable width and complete wrapped height / "+label.text)
			if label.text in ["糖葫芦","Pastry","Flipped","冉汀兰"]:
				names.append(label.text)
				check(label.horizontal_alignment == HORIZONTAL_ALIGNMENT_CENTER and label.get_theme_font_size("font_size") > int(config.layout.credits_style.body_size),"team names centered and larger")
		check(names == ["糖葫芦","Pastry","Flipped","冉汀兰"],"rendered team order")
		var bar := scroll.get_v_scroll_bar()
		check(bar.max_value > bar.page,"paper has internal overflow")
		await credit_key(KEY_DOWN)
		check(scroll.scroll_vertical > 0,"keyboard down scrolls credits")
		await credit_key(KEY_UP)
		check(scroll.scroll_vertical == 0,"keyboard up scrolls back")
		var point := scroll.get_global_rect().get_center()
		var move := InputEventMouseMotion.new()
		move.position = point
		Input.parse_input_event(move)
		var wheel := InputEventMouseButton.new()
		wheel.position = point
		wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
		wheel.pressed = true
		Input.parse_input_event(wheel)
		Input.flush_buffered_events()
		await settle()
		check(scroll.scroll_vertical > 0,"mouse wheel scrolls credits")
		var previous := scroll.scroll_vertical
		for pressed: bool in [true,false]:
			var event := InputEventMouseButton.new()
			event.position = point if pressed else point-Vector2(0,70)
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = pressed
			Input.parse_input_event(event)
			if pressed:
				var drag := InputEventMouseMotion.new()
				drag.position = point-Vector2(0,70)
				drag.relative = Vector2(0,-70)
				drag.button_mask = MOUSE_BUTTON_MASK_LEFT
				Input.parse_input_event(drag)
		Input.flush_buffered_events()
		await settle()
		check(scroll.scroll_vertical > previous,"dragging the paper scrolls credits")
		await credit_key(KEY_END)
		check(absf(scroll.scroll_vertical-(bar.max_value-bar.page)) <= 1,"keyboard reaches final thanks")
		var thanks: Label = labels.filter(func(label: Label) -> bool: return label.text == "感谢游玩").front()
		if not scroll.get_global_rect().encloses(thanks.get_global_rect()):
			print("CREDITS BOTTOM ",dimensions," scroll=",scroll.get_global_rect()," thanks=",thanks.get_global_rect()," offset=",scroll.scroll_vertical," max=",bar.max_value," page=",bar.page)
		check(scroll.get_global_rect().encloses(thanks.get_global_rect()),"last section fully visible at bottom / "+str(dimensions))
		check(back.is_visible_in_tree() and bounds.encloses(back.get_global_rect()),"return remains visible at bottom")
		if DisplayServer.get_name() != "headless" and dimensions == Vector2i(1280,720):
			await credit_key(KEY_HOME)
			await RenderingServer.frame_post_draw
			var picture := root.get_texture().get_image()
			check(picture.get_size() == dimensions,"credits JPG uses actual 1280x720 framebuffer")
			DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://docs/screenshots/round4"))
			check(picture.save_jpg("res://docs/screenshots/round4/credits.jpg",0.85) == OK,"save requested credits JPG")
			captures += 1
		await credit_key(KEY_ESCAPE)
		check(not panel.visible,"Esc closes credits")
		await click(title.buttons["credits"])
		check(scroll.scroll_vertical == 0,"reopening begins at title")
		await click(back)
		check(not panel.visible,"fixed return closes credits")
	var fallback: Control = load("res://scripts/ui/title_credits.gd").new()
	fallback.configure(legacy)
	title.overlay_root.add_child(fallback)
	fallback.size = Vector2(config.layout.credits_rect[2],config.layout.credits_rect[3])
	fallback.open()
	await settle()
	var fallback_text: Array = fallback.find_children("*","Label",true,false).map(func(label: Label) -> String: return label.text)
	check(str(legacy.copy.credits_body) in fallback_text,"missing sections render legacy credits_body without crashing")
	var legacy_body: Array = fallback.find_children("*","Label",true,false).filter(func(label: Label) -> bool: return label.text == str(legacy.copy.credits_body))
	check(legacy_body.size() == 1 and legacy_body[0].is_visible_in_tree() and fallback.scroll.get_global_rect().encloses(legacy_body[0].get_global_rect()),"legacy fallback body is visibly inside the paper scroll area")
	check(fallback.back_button.is_visible_in_tree(),"legacy fallback retains its fixed return")
	fallback.queue_free()
	var conditional_config := config.duplicate(true)
	conditional_config.copy.credits_sections[0].lines.append({"text":"not distributed","resource":"res://assets/fonts/credits_missing_fixture.ttf"})
	var conditional: Control = load("res://scripts/ui/title_credits.gd").new()
	conditional.configure(conditional_config)
	title.overlay_root.add_child(conditional)
	await settle()
	var conditional_text: Array = conditional.find_children("*","Label",true,false).map(func(label: Label) -> String: return label.text)
	check(not "not distributed" in conditional_text,"absent package resources do not receive a credits entry")
	conditional.queue_free()
	check(game.snapshot() == before,"reading scrolling and closing credits never modifies game state")
	await finish()

func credit_key(code: Key) -> void:
	for pressed: bool in [true,false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.pressed = pressed
		Input.parse_input_event(event)
	Input.flush_buffered_events()
	await settle()
