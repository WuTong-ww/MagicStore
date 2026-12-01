extends SceneTree
## Real drawer and artwork pointers; opening a journal is presentation only.
const Teardown = preload("res://tests/ui_teardown.gd")
const Drawer = preload("res://scripts/ui/paper_drawer.gd")
const SceneArt = preload("res://scripts/shop/scene_visual.gd")
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Shell = preload("res://scripts/ui/shell_config.gd")
var checks := 0
var failures := 0
var shop_script: Script

func _initialize() -> void: call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("DRAWER DEFAULTS FAIL: "+label)

func settle() -> void:
	for frame: int in range(12): await process_frame

func click(control: Control) -> void:
	var metrics := Metrics.measure(control)
	var viewport_bounds := Rect2(Vector2.ZERO,metrics.visible_css)
	var target_bounds := Metrics.css_rect(control,metrics)
	check(control.is_visible_in_tree() and viewport_bounds.encloses(target_bounds),"click target is fully visible / %s / viewport=%s / target=%s / end=%s / overflow_x=%.12f / local_size=%s / minimum=%s / css_scale=%s"%[control.name,viewport_bounds,target_bounds,target_bounds.end,target_bounds.end.x-viewport_bounds.end.x,control.size,control.get_combined_minimum_size(),metrics.css_per_local_unit])
	var point := control.get_global_transform_with_canvas()*(control.size*0.5)
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.global_position = point
	root.push_input(motion,true)
	await process_frame
	check(root.gui_get_hovered_control() == control,"actual pointer reaches target / "+str(control.name))
	for pressed: bool in [true,false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = point
		event.global_position = point
		event.pressed = pressed
		root.push_input(event,true)
		await process_frame
	await settle()

func wait_slide(drawer: Control) -> void:
	if drawer.slide != null and drawer.slide.is_running(): await drawer.slide.finished
	await settle()

func config_checks() -> void:
	var config := Shell.load_config()
	check(Drawer.config_valid(config),"production cloth bookmark and notification settings validate")
	check(float(config.drawer_seconds) <= 0.2,"journal slide is at most 200ms")
	check(is_equal_approx(float(config.drawer_notification.seconds),2.5),"notification duration includes its fade within 2.5 seconds")
	var invalid := config.duplicate(true)
	invalid.drawer_seconds = 0.21
	check(not Drawer.config_valid(invalid),"reject a slide over 200ms")
	invalid = config.duplicate(true)
	invalid.drawer_bookmark.size = [0,52]
	check(not Drawer.config_valid(invalid),"reject an empty bookmark hit area")
	invalid = config.duplicate(true)
	invalid.drawer_notification.dot_color = "invalid"
	check(not Drawer.config_valid(invalid),"reject an invalid notification color")
	var settings := SceneArt.load_hotspot_settings()
	var visuals := SceneArt.load_config()
	check(shop_script.drawer_hotspots_valid(settings,visuals),"three production artwork journal targets validate")
	var bad_hotspots := settings.duplicate(true)
	bad_hotspots.drawer_targets.workshop.rect = [0,0,0,0]
	check(not shop_script.drawer_hotspots_valid(bad_hotspots,visuals),"reject an unreachable workbench rectangle")

func drawer_checks(dimensions: Vector2i) -> void:
	root.size = dimensions
	await settle()
	var drawer := Drawer.new()
	root.add_child(drawer)
	drawer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var readable := preload("res://scripts/ui/ui_kit.gd").label(str(drawer.config.drawer_notification.new_letter),int(drawer.config.drawer_notification.font_size))
	drawer.content.add_child(readable)
	await settle()
	var metrics := Metrics.measure(drawer)
	var fixed := Metrics.css_rect(drawer.bookmark,metrics)
	check(not drawer.expanded and not drawer.panel.visible and not drawer.backdrop.visible,"new journal starts closed / "+str(dimensions))
	check(drawer.bookmark.text == str(drawer.config.drawer_bookmark.label),"only the fixed journal label is rendered")
	check(is_equal_approx(fixed.end.x+float(drawer.config.drawer_bookmark.edge_width),float(dimensions.x)),"cloth bookmark reserves its stroke at the right screen edge / "+str(dimensions))
	await click(drawer.bookmark)
	check(drawer.expanded,"real bookmark pointer opens the journal")
	check(Metrics.css_rect(drawer.bookmark,metrics).is_equal_approx(fixed),"bookmark stays fixed while opening")
	await wait_slide(drawer)
	check(drawer.panel.visible and drawer.input_overlay_open(),"open panel advertises its input overlay")
	check(Metrics.css_rect(drawer.bookmark,metrics).is_equal_approx(fixed),"bookmark stays fixed after opening")
	var panel := Metrics.css_rect(drawer.panel,metrics)
	var backdrop := Metrics.css_rect(drawer.backdrop,metrics)
	var ui_scale := float(metrics.ui_scale)
	var header := float(drawer.config.top_height)*ui_scale
	var dock := float(drawer.config.dock_height)*ui_scale
	var margin := float(drawer.responsive_config.safe_margin)*ui_scale
	# A standalone drawer has no Main feedback paper to reserve space for.
	var chrome_bounds := Metrics.snap_css_rect(Rect2(0,header,metrics.visible_css.x,metrics.visible_css.y-header-dock),metrics)
	var paper_bounds := Metrics.snap_css_rect(Rect2(0,header+margin,metrics.visible_css.x,metrics.visible_css.y-header-dock-margin*2),metrics)
	check((panel.position.y >= paper_bounds.position.y or is_equal_approx(panel.position.y,paper_bounds.position.y)) and (panel.end.y <= paper_bounds.end.y or is_equal_approx(panel.end.y,paper_bounds.end.y)),"paper keeps its safe margin between header and dock / "+str(dimensions))
	var local_css := float(metrics.css_per_local_unit.y)
	var design_font := float(drawer.config.drawer_notification.font_size)
	var minimum_font := float(drawer.responsive_config.ui_scale.minimum_text_css)
	var expected_font := maxi(roundi(design_font*ui_scale/local_css),ceili(minimum_font/local_css))
	var font_transform := readable.get_global_transform_with_canvas().get_scale()
	check(readable.get_theme_font_size("font_size") == expected_font and font_transform.is_equal_approx(Vector2.ONE),"notebook body uses its rounded CSS font size without a scaled transform / "+str(dimensions))
	check(backdrop.is_equal_approx(chrome_bounds),"input backdrop reserves header and dock / "+str(dimensions))
	for y: float in [header*0.5,float(metrics.visible_css.y)-dock*0.5]:
		var event := InputEventMouseButton.new()
		event.pressed = true
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = Vector2(float(dimensions.x)*0.5,y)/metrics.css_per_local_unit
		check(not drawer.consume_drawer_event(event),"header or dock input bypasses the open notebook")
	await click(drawer.bookmark)
	await wait_slide(drawer)
	check(not drawer.expanded and not drawer.panel.visible,"the same bookmark closes the journal")
	check(Metrics.css_rect(drawer.bookmark,metrics).is_equal_approx(fixed),"bookmark stays fixed after closing")
	drawer.set_notification(str(drawer.config.drawer_notification.new_letter))
	await settle()
	check(not drawer.expanded and drawer.notification_dot.visible and drawer.notification_panel.visible,"new content marks the bookmark without auto opening")
	check(drawer.notification_panel.mouse_filter == Control.MOUSE_FILTER_IGNORE and drawer.notification_label.mouse_filter == Control.MOUSE_FILTER_IGNORE,"notification paper never takes pointer input")
	check(Rect2(Vector2.ZERO,metrics.visible_css).encloses(Metrics.css_rect(drawer.notification_panel,metrics)),"notification paper stays inside the viewport")
	if dimensions == Vector2i(1024,528):
		await drawer.notification_fade.finished
		check(not drawer.notification_panel.visible and drawer.notification_dot.visible and not drawer.expanded,"paper fades after its configured hold while the unread red dot remains")
	drawer.clear_notification()
	check(not drawer.notification_dot.visible and not drawer.notification_panel.visible,"explicitly clearing a notification removes its paper and red dot")
	drawer.queue_free()
	await settle()

func hotspot_checks() -> void:
	var game := root.get_node("GameState")
	var before: Dictionary = game.snapshot()
	for dimensions: Vector2i in [Vector2i(1024,528),Vector2i(1280,720)]:
		root.size = dimensions
		for page: String in ["inventory","workshop","gathering"]:
			var screen: Control = shop_script.new()
			screen.page = page
			root.add_child(screen)
			screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			await settle()
			check(not screen.drawer.expanded,"artwork page starts with its scene visible / "+page)
			var key: String = str(SceneArt.load_hotspot_settings().drawer_targets[page].hotspot)
			var hotspot := screen.scene_visual.get_node_or_null("Hotspot_"+key) as Button
			check(hotspot != null,"configured artwork target exists / "+page)
			if hotspot != null:
				await click(hotspot)
				await wait_slide(screen.drawer)
				check(screen.drawer.expanded,"one actual artwork click opens its journal page / "+page)
				if page == "inventory": check(screen.cabinet_open,"cabinet artwork click keeps the original shelf presentation")
			check(game.snapshot() == before,"artwork and drawer clicks never mutate saved state / "+page)
			screen.queue_free()
			await settle()

func run() -> void:
	# SceneTree --script compiles before autoload globals are registered.
	shop_script = load("res://scripts/shop/shop_screen.gd")
	config_checks()
	for dimensions: Vector2i in [Vector2i(1024,528),Vector2i(1280,529),Vector2i(1366,625),Vector2i(1280,720),Vector2i(1920,1080)]: await drawer_checks(dimensions)
	await hotspot_checks()
	await Teardown.drain(self)
	print("DRAWER DEFAULTS: %d checks, %d failures"%[checks,failures])
	quit(1 if failures else 0)
