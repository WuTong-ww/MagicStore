extends SceneTree
const Config = preload("res://scripts/ui/title_config.gd")
const Readability = preload("res://scripts/ui/readability.gd")

var checks := 0
var failures := 0
var captures := 0
var main: Control

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error("COVER TITLE FAIL: "+message)

func settle() -> void:
	for frame in range(18): await process_frame

func run() -> void:
	var game: Node = root.get_node("GameState")
	game.configure_api("","","")
	game.set_people_generation_options(false)
	root.get_node("SaveService").base_dir = "res://.tools/r4-cover/title-saves/"+game.make_id("run")
	var before: Dictionary = game.snapshot()
	var config: Dictionary = Config.load_config()
	check(not config.is_empty(),"new cover configuration passes its strict validator")
	var typography := preload("res://scripts/ui/cover_typography.gd")
	var style: Dictionary = typography.load_config()
	check(not style.is_empty(),"shared typography JSON is validated")
	for mutation: String in ["palette","font","angle","bounds"]:
		var malformed := style.duplicate(true)
		if mutation == "palette": malformed.palette = "missing"
		elif mutation == "font": malformed.runtime_subtitle_font = "assets/../private.ttf"
		elif mutation == "angle": malformed.seal.angle = INF
		else: malformed.game.rects[1][0] = 1920
		check(not typography.valid(malformed),"typography rejects malformed "+mutation)
	if config.is_empty():
		quit(1)
		return
	var legacy := config.duplicate(true)
	legacy.version = 1
	legacy.assets.background = "res://assets/generated_scenes/runtime/title/S01_dusk_unlit.png"
	legacy.layout.erase("title_shadow_color")
	legacy.layout.erase("title_shadow_offset")
	check(Config.config_valid(legacy),"the original title configuration remains supported")
	var invalid := config.duplicate(true)
	invalid.version = 3
	check(not Config.config_valid(invalid),"unknown presentation versions are rejected")
	var metrics: Dictionary = Readability.load_config()
	check(not metrics.is_empty(),"readability supplies the four capture sizes")
	if metrics.is_empty():
		quit(1)
		return
	main = load("res://scenes/main.tscn").instantiate()
	root.size = Vector2i(metrics.capture_sizes[0][0],metrics.capture_sizes[0][1])
	root.content_scale_size = root.size
	root.add_child(main)
	await settle()
	var title: Control = main.title_control
	check(title.config.version == 2 and title.visible,"normal startup uses the cover presentation")
	check(title.title_visual is Label and title.title_secondary is Label and title.title_visual.text+title.title_secondary.text == title.config.copy.title,"five Chinese title characters are two live text lines")
	check(title.title_subtitle.get_theme_font("font").resource_path == "res://assets/fonts/LongCang-Regular.ttf","subtitle uses the supplied Long Cang face")
	check(title.title_visual.get_theme_font("font").resource_path == title.config.assets.font,"the title uses the registered Zhi Mang Xing font")
	var background: TextureRect = title.native_art_root.get_child(0)
	check(background.texture != null and background.texture.resource_path == title.config.assets.background,"the actual title texture is the supplied B artwork")
	check(title.layer_nodes.is_empty() and title.window_glow.texture == null and title._leaves == null,"the interior has no exterior sign, canopy, glass or leaf overlay")
	check(Config.missing_resources(title.config).is_empty(),"all required title resources import")
	var directory := "res://.tools/c-ui-captures"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(directory))
	for dimensions: Array in metrics.capture_sizes:
		var failures_before := failures
		root.size = Vector2i(dimensions[0],dimensions[1])
		root.content_scale_size = root.size
		await settle()
		var viewport := Rect2(Vector2.ZERO,Vector2(root.size))
		var heading: Rect2 = title.title_visual.get_global_rect()
		var second: Rect2 = title.title_secondary.get_global_rect()
		var subtitle: Rect2 = title.title_subtitle.get_global_rect()
		check(viewport.encloses(second) and viewport.encloses(subtitle),"both lines and caption remain visible / "+str(dimensions))
		check(second.position.x > heading.position.x and second.position.y > heading.position.y and second.position.y < heading.end.y,"the second line is offset right and overlaps the first line's vertical span")
		check(is_equal_approx(heading.size.x/500.0,heading.size.y/290.0),"title line preserves its art-reference box aspect in real local geometry / "+str(dimensions))
		check(viewport.encloses(heading),"title is inside "+str(root.size))
		var rectangles: Array[Rect2] = []
		for button: Button in title.buttons.values():
			var rectangle := button.get_global_rect()
			check(viewport.encloses(rectangle) and not heading.intersects(rectangle) and not second.intersects(rectangle) and not subtitle.intersects(rectangle),"menu and complete title have separate visible bounds / "+button.text+" / "+str(dimensions))
			var scale: Vector2 = Readability.css_scale(button)
			check(button.get_theme_font_size("font_size")*scale.y >= float(metrics.button_font) and button.size.y*scale.y+1 >= float(metrics.button_height),"menu text and hit area are physically readable / "+button.text+" / "+str(dimensions))
			for previous: Rect2 in rectangles: check(not previous.intersects(rectangle),"menu controls have separate hit areas")
			rectangles.append(rectangle)
		check(game.snapshot() == before,"resizing the title preserves the game snapshot")
		if failures != failures_before:
			print("COVER TITLE GEOMETRY wanted=",dimensions," window=",root.size," logical=",root.get_visible_rect().size," metrics=",preload("res://scripts/ui/viewport_metrics.gd").measure(title)," heading=",heading," second=",second," caption=",subtitle)
			for button: Button in title.buttons.values(): print("COVER TITLE BUTTON ",button.name," rect=",button.get_global_rect()," font=",button.get_theme_font_size("font_size")," css_scale=",Readability.css_scale(button)," font_css=%.9f height_css=%.9f" % [button.get_theme_font_size("font_size")*Readability.css_scale(button).y,button.size.y*Readability.css_scale(button).y]," sources=",button.get_meta("ui_units_font_sources",{}))
		if DisplayServer.get_name() != "headless":
			await RenderingServer.frame_post_draw
			var image: Image = root.get_texture().get_image()
			check(image != null and image.get_size() == root.size,"capture uses the actual viewport")
			if image != null:
				var filename := "r4-title-"+str(root.size.x)+"x"+str(root.size.y)+".png"
				check(image.save_png(directory.path_join(filename)) == OK,"save "+filename)
				captures += 1
	check(await main.prepare_close_async(),"title teardown releases its presentation")
	main.queue_free()
	await process_frame
	await process_frame
	print("COVER TITLE: %d checks, %d failures, %d captures" % [checks,failures,captures])
	quit(1 if failures else 0)
