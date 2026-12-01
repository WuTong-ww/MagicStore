extends SceneTree

const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Teardown = preload("res://tests/ui_teardown.gd")
const PublicWeb = preload("res://scripts/core/public_web.gd")
const Responsive = preload("res://scripts/ui/responsive_config.gd")
const SIZES := [Vector2i(1280,529),Vector2i(1276,441),Vector2i(1024,528),Vector2i(800,600),Vector2i(844,390),Vector2i(1920,1080)]
const CAPTURE_DIR := "res://.tools/settings-availability"

var main: Control
var checks := 0
var failures := 0
var captures := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("SETTINGS AVAILABILITY FAIL: "+label)

func settle() -> void:
	for frame: int in range(12):
		await process_frame

func run() -> void:
	var game: Node = root.get_node("GameState")
	var saves: Node = root.get_node("SaveService")
	saves.base_dir = "res://.tools/settings-availability-saves/"+game.make_id("run")
	game.configure_api("","","")
	game.set_people_generation_options(false)
	root.gui_embed_subwindows = true
	if DisplayServer.get_name() != "headless":
		root.borderless = true
		root.unresizable = true
		root.unfocusable = true
		root.mouse_passthrough = true
		root.position = Vector2i.ZERO
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await settle()
	check((await main.run_action("new_game",{"name":"设置界面验收"})).success, "create a real isolated save")
	DisplayServer.window_set_min_size(Vector2i.ONE)
	for dimensions: Vector2i in SIZES:
		for attempt: int in range(3):
			root.size = dimensions
			await settle()
			if root.size == dimensions: break
		var metrics := Metrics.measure(main)
		check(metrics.visible_css == Vector2(dimensions), "settings use the requested viewport "+str(dimensions))
		main._open_public_settings()
		await settle()
		var settings := main.find_child("PublicSettings",true,false)
		check(settings != null and settings.is_visible(), "public settings open "+str(dimensions))
		if settings == null: continue
		check(settings.find_child("FreeQuestionCheck",true,false) == null, "public settings omit the free-question row")
		check(settings.find_child("Volume_music",true,false) != null and settings.find_child("Volume_ui",true,false) != null, "public audio controls remain available")
		var labels := settings.find_children("*","Label",true,false)
		check(not labels.any(func(label: Label) -> bool: return label.text.contains("网页版使用本地固定剧情")), "public settings omit the player-facing development note")
		var background := settings.get_node("PaperWindowBackground") as Control
		var heading := labels.filter(func(label: Label) -> bool: return label.text == "设置")[0] as Label
		var paper := Metrics.css_rect(background,metrics)
		var title := Metrics.css_rect(heading,metrics)
		var surface := Metrics.measure(heading)
		var font_css: float = float(heading.get_theme_font_size("font_size"))*surface.css_per_local_unit.y
		check(title.position.x-paper.position.x >= font_css-1.0 and paper.end.x-title.end.x >= font_css-1.0,"settings give both paper edges at least the title's font size")
		var min_height: float = float(main.shell_config.dialogs.content_min_height)*metrics.ui_scale
		check(paper.size.y >= min_height-1.0 and paper.size.y < metrics.visible_css.y-32.0,"short settings honor the minimum height and leave room around the paper")
		var body := heading.get_parent().get_parent() as VBoxContainer
		var scroll := body.get_parent() as ScrollContainer
		var long_row := Label.new()
		long_row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		long_row.text = "调整音量和动画后，可以随时收好设置。".repeat(120)
		body.add_child(long_row)
		await settle()
		var expanded := Metrics.css_rect(background,metrics)
		var safe_height: float = metrics.visible_css.y-2.0*float(Responsive.load_config().safe_margin)*metrics.ui_scale
		var max_height := minf(safe_height,float(PublicWeb.load_config().window_size[1])*float(metrics.ui_scale))
		check(expanded.size.y > paper.size.y and absf(expanded.size.y-max_height) <= 1.0 and scroll.get_v_scroll_bar().visible,"wrapped content grows to the configured or viewport limit and scrolls")
		check(paper.position.x == expanded.position.x,"content growth preserves the centered width")
		body.remove_child(long_row)
		long_row.queue_free()
		await settle()
		var restored := Metrics.css_rect(background,metrics).size.y
		# The readability fitter may adjust font rounding once the dialog has reflowed.
		check(absf(restored-paper.size.y) <= 4.0,"shortening content restores paper at %s (%.1f to %.1f CSS pixels)" % [dimensions,paper.size.y,restored])
		await capture(dimensions)
		var close := settings.find_child("ClosePublicSettings",true,false) as Button
		check(close != null and close.is_visible_in_tree(), "public settings retain the close action")
		if close != null: close.pressed.emit()
		await settle()
	root.size = Vector2i(1280,720)
	await settle()
	main.open_network_settings()
	await settle()
	var toggle := main.find_child("FreeQuestionCheck",true,false) as CheckButton
	check(toggle != null and toggle.is_visible_in_tree() and not toggle.disabled, "AI-capable settings expose an enabled free-question toggle")
	if toggle != null:
		var before: bool = game.free_question_enabled()
		toggle.button_pressed = not before
		await settle()
		check(game.free_question_enabled() != before and toggle.button_pressed == game.free_question_enabled(), "toggle displays the saved change")
	await Teardown.release_audio(main)
	main.queue_free()
	await Teardown.drain(self)
	print("SETTINGS AVAILABILITY: %d checks, %d failures, %d captures" % [checks,failures,captures])
	quit(1 if failures else 0)

func capture(dimensions: Vector2i) -> void:
	if DisplayServer.get_name() == "headless": return
	await RenderingServer.frame_post_draw
	var picture := root.get_texture().get_image()
	check(picture.get_size() == dimensions, "capture has the requested physical size")
	DirAccess.make_dir_recursive_absolute(CAPTURE_DIR)
	var path := "%s/settings-%dx%d.png" % [CAPTURE_DIR,dimensions.x,dimensions.y]
	check(picture.save_png(path) == OK, "save "+path)
	captures += 1
