extends SceneTree
## Core unit contracts: CSS geometry never changes text ancestry transforms.
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Layout = preload("res://scripts/ui/responsive_layout.gd")
const Config = preload("res://scripts/ui/responsive_config.gd")
const Materials = preload("res://scripts/ui/panel_materials.gd")
var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("CRISP CORE FAIL: "+label)

func near(value: float, wanted: float) -> bool:
	return absf(value-wanted) < 0.001

func box(width: float, height: float, dpr: float = 1.0) -> Dictionary:
	return {"width":width,"height":height,"dpr":dpr,"backing_width":1920,"backing_height":1080,"client_width":int(width),"client_height":int(height),"inner_width":int(width),"inner_height":int(height)}

func run() -> void:
	var cfg := Config.load_config()
	check(cfg.has("ui_scale"),"responsive data declares validated UI scale policy")
	if cfg.has("ui_scale"):
		var altered := cfg.duplicate(true)
		altered.ui_scale.reference_height = 0
		check(not Config.config_valid(altered),"zero UI reference height is rejected")
		altered = cfg.duplicate(true)
		altered.ui_scale.maximum = 0.5
		check(not Config.config_valid(altered),"inverted UI scale range is rejected")
	var adapter: RefCounted = Metrics.new()
	check(adapter.has_method("from_web_box"),"web measurements have a shared validated adapter")
	if adapter.has_method("from_web_box"):
		var previous: Dictionary = adapter.call("from_web_box",box(1280,720),Vector2(1920,1080))
		check(near(previous.ui_scale,1),"720 CSS height preserves base typography")
		var density: Dictionary = adapter.call("from_web_box",box(1280,720,2),Vector2(1920,1080))
		check(density.revision > previous.revision,"DPR changes invalidate metrics even with identical backing and CSS")
		check(density.ui_scale_revision == previous.ui_scale_revision,"DPR changes do not invalidate CSS-only UI scale")
		var taller: Dictionary = adapter.call("from_web_box",box(1920,1080,2),Vector2(1920,1080))
		check(near(taller.ui_scale,1.5),"1080 CSS height increases text to the configured maximum")
		var short: Dictionary = adapter.call("from_web_box",box(1280,529,2),Vector2(1920,1080))
		check(near(short.ui_scale,1),"short windows preserve base text rather than shrinking it")
		var reserved := box(1280,529,2)
		reserved.top_right_control = [112.5,49]
		var with_button: Dictionary = adapter.call("from_web_box",reserved,Vector2(1920,1080))
		check(with_button.top_right_control == Vector2(112.5,49) and with_button.visible_css == short.visible_css,"fullscreen paper reserves CSS space without changing the canvas size")
		check(with_button.revision > short.revision and with_button.ui_scale_revision == short.ui_scale_revision,"fullscreen control changes invalidate header layout without rescaling text")
		reserved.top_right_control = [1281,49]
		check(not Metrics.web_box_valid(reserved),"a reservation outside the canvas is invalid")
		for css: Vector2i in [Vector2i(1276,441),Vector2i(844,390),Vector2i(915,412),Vector2i(800,360),Vector2i(759,480)]:
			var compact: Dictionary = adapter.call("from_web_box",box(css.x,css.y,3),Vector2(1920,1080))
			check(compact.get("compact",false) and near(compact.ui_scale,1),"compact from CSS size at any DPR / "+str(css))
		for css: Vector2i in [Vector2i(760,480),Vector2i(1280,529),Vector2i(1024,768)]:
			var regular: Dictionary = adapter.call("from_web_box",box(css.x,css.y,2),Vector2(1920,1080))
			check(regular.has("compact") and not regular.get("compact",true),"regular at the exact boundary and above / "+str(css))
		check(not adapter.call("from_web_box",box(0,720),Vector2(1920,1080)).get("ready",false),"invalid web samples do not become usable metrics")
	var m := {"ready":true,"visible_css":Vector2(1280,720),"logical_size":Vector2(1920,1080),"css_per_local_unit":Vector2(2.0/3.0,2.0/3.0),"short":false,"dpr":1.5,"physical_per_css":Vector2(1.5,1.5),"surface_origin_css":Vector2.ZERO}
	var fitted := Layout.fit_minimum(Vector2(300,200),Rect2(10,20,100,80),m)
	check(fitted.scale.is_equal_approx(Vector2.ONE),"fitting a small panel never returns a transform scale")
	check(fitted.size.is_equal_approx(Vector2(150,120)),"CSS bounds become direct local dimensions")
	check(near(fitted.effective_scale,1),"small windows do not report a text shrink factor")
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_size = Vector2i(1920,1080)
	root.size = Vector2i(1280,720)
	await process_frame
	var parent := Control.new()
	parent.position = Vector2(31,41)
	root.add_child(parent)
	var child := Label.new()
	child.text = "清晰文字"
	parent.add_child(child)
	check(Layout.apply(child,fitted),"unit-scale parent accepts direct CSS layout")
	check(child.get_global_transform_with_canvas().get_scale().is_equal_approx(Vector2.ONE),"fitted text global scale remains one")
	parent.scale = Vector2.ONE*2
	check(not Layout.apply(child,fitted),"scaled text ancestors are rejected instead of counter-scaled")
	parent.scale = Vector2.ONE
	var popup := Window.new()
	root.add_child(popup)
	popup.size = Vector2i(600,400)
	check(Layout.fit_window(popup,Vector2(400,240),Metrics.measure(parent),16),"embedded window fits its CSS bounds")
	check(popup.content_scale_mode == Window.CONTENT_SCALE_MODE_CANVAS_ITEMS,"embedded text renders at target resolution")
	var paper := Control.new()
	popup.add_child(paper)
	Layout.fit_window(popup,Vector2(400,240),Metrics.measure(parent),16)
	check(not paper.is_set_as_top_level(),"window content keeps ordinary ancestry")
	var inside := Label.new()
	paper.add_child(inside)
	var inside_metrics := Metrics.measure(inside)
	check(inside_metrics.logical_size.is_equal_approx(popup.get_visible_rect().size),"embedded metrics use the owning viewport")
	check(inside_metrics.visible_css.x < Metrics.measure(parent).visible_css.x,"embedded metrics do not claim root CSS dimensions")
	root.size = Vector2i(844,390)
	await process_frame
	var compact_metrics := Metrics.measure(parent)
	check(Layout.fit_window(popup,Vector2(400,240),compact_metrics,16,0,true),"compact embedded window fills the CSS viewport")
	check(popup.position == Vector2i.ZERO and Vector2(popup.size).is_equal_approx(compact_metrics.logical_size),"compact window reaches all edges in parent units")
	check(popup.get_visible_rect().size.is_equal_approx(Vector2(popup.size)) and popup.get_stretch_transform().get_scale().is_equal_approx(Vector2.ONE),"compact embedded content has a single parent stretch")
	root.size = Vector2i(1280,720)
	await process_frame
	check(Layout.fit_window(popup,Vector2(400,240),Metrics.measure(parent),16) and popup.content_scale_mode == Window.CONTENT_SCALE_MODE_CANVAS_ITEMS,"leaving compact restores the desktop window projection")
	popup.queue_free()
	var units_path := "res://scripts/ui/ui_units.gd"
	check(ResourceLoader.exists(units_path),"UI units implementation is available")
	if ResourceLoader.exists(units_path):
		var units: RefCounted = load(units_path).new()
		units.call("font",child,"font_size",18.0)
		units.call("minimum",child,Vector2(20,10))
		units.call("constant",child,"outline_size",2.0)
		units.call("ensure_tree",parent)
		check(child.get_theme_font_size("font_size") == 27,"design text converts CSS to root local units once")
		check(child.custom_minimum_size.is_equal_approx(Vector2(30,15)),"registered design minima convert once")
		check(child.get_theme_constant("outline_size") == 3,"registered design constants convert once")
		units.call("ensure_tree",parent)
		check(child.get_theme_font_size("font_size") == 27,"replaying font registration is idempotent")
		check(child.custom_minimum_size.is_equal_approx(Vector2(30,15)),"replaying design dimensions is idempotent")
		var measured_button := Button.new()
		measured_button.text = "保留合法换行测量"
		parent.add_child(measured_button)
		units.call("minimum",measured_button,Vector2(0,48))
		measured_button.custom_minimum_size = Vector2(150,72)
		units.call("ensure_tree",measured_button)
		check(measured_button.custom_minimum_size.is_equal_approx(Vector2(150,72)),"same-unit replay preserves a button's measured width and height")
		units.call("minimum",measured_button,Vector2(0,48))
		check(measured_button.custom_minimum_size.is_equal_approx(Vector2(0,72)),"an explicit minimum call reapplies even an unchanged design source")
		units.call("minimum",measured_button,Vector2(20,50))
		check(measured_button.custom_minimum_size.is_equal_approx(Vector2(30,75)),"a new design minimum immediately replaces the prior measurement")
		measured_button.custom_minimum_size = Vector2(150,75)
		units.call("ensure_tree",measured_button)
		check(measured_button.custom_minimum_size.is_equal_approx(Vector2(150,75)),"new-source measurements converge until their units change")
		units.call("font",measured_button,"font_size",16.0)
		check(units.has_method("font_floor"),"controls can register an independent CSS font floor")
		if units.has_method("font_floor"): units.call("font_floor",measured_button,18.0)
		check(measured_button.get_theme_font_size("font_size") == 27,"an eighteen-CSS floor immediately raises sixteen-design text")
		units.call("ensure_tree",measured_button)
		check(measured_button.get_theme_font_size("font_size") == 27,"font replay agrees with the control's registered readability floor")
		var measured_fonts: Dictionary = measured_button.get_meta("ui_units_font_sources")
		check(near(float(measured_fonts.font_size.value),16),"readability floors preserve the original design font source")
		units.call("capture",child)
		units.call("ensure_tree",parent)
		check(child.get_theme_font_size("font_size") == 27 and child.custom_minimum_size.is_equal_approx(Vector2(30,15)),"capture preserves previously registered design sources")
		units.call("font",child,"font_size",16.2)
		check(child.get_theme_font_size("font_size") == 24,"font conversion rounds to the nearest local pixel")
		units.call("font",child,"font_size",8.0)
		check(child.get_theme_font_size("font_size") == 21,"small requested text retains at least fourteen actual CSS pixels")
		units.call("font",child,"font_size",24.0)
		units.call("ensure_tree",parent)
		check(child.get_theme_font_size("font_size") == 36,"a new design font replaces the original registration")
		units.call("font_css",child,"font_size",20.0)
		units.call("ensure_tree",parent)
		check(child.get_theme_font_size("font_size") == 30,"actual CSS typography receives no second UI multiplier")
		var raw := Label.new()
		raw.add_theme_font_size_override("font_size",14)
		parent.add_child(raw)
		units.call("ensure_tree",parent)
		check(raw.get_theme_font_size("font_size") == 14,"unregistered overrides are never guessed as design values")
		units.call("capture",raw)
		units.call("ensure_tree",parent)
		check(raw.get_theme_font_size("font_size") == 21,"explicit capture replays known design overrides")
		units.call("capture",raw)
		units.call("ensure_tree",parent)
		check(raw.get_theme_font_size("font_size") == 21,"repeated capture never captures the displayed font again")
		var material_panel := PanelContainer.new()
		Materials.apply_panel(material_panel,"paper")
		var original_style := material_panel.get_theme_stylebox("panel")
		original_style.content_margin_left = 4
		var original_margin := original_style.content_margin_left
		parent.add_child(material_panel)
		units.call("capture",material_panel)
		units.call("ensure_tree",parent)
		var drawn_style := material_panel.get_theme_stylebox("panel")
		var motion := material_panel.get_node("PanelMaterialMotion")
		check(drawn_style != original_style,"material style overrides receive a surface-local clone")
		check(near(drawn_style.content_margin_left,original_margin*1.5),"material override margins use registered design sources")
		check(motion.get("surface") == drawn_style,"material motion follows the installed style clone")
		check(drawn_style.get("config") == original_style.get("config") and drawn_style.get("asset") == original_style.get("asset"),"material clones retain runtime asset and drawing configuration")
		motion.set("pointer_hover",true)
		motion.call("_process",1.0)
		check(float(drawn_style.get("hover_mix")) > 0,"hover feedback updates the displayed material")
		check(near(float(original_style.get("hover_mix")),0),"hover feedback leaves the original style immutable")
		units.call("ensure_tree",parent)
		check(material_panel.get_theme_stylebox("panel") == drawn_style and near(drawn_style.content_margin_left,original_margin*1.5),"repeated material replay retains the clone without margin growth")
		var source := Theme.new()
		source.default_font_size = 20
		source.set_font_size("font_size","Label",20)
		source.set_constant("separation","VBoxContainer",8)
		var style := StyleBoxFlat.new()
		style.content_margin_left = 4
		source.set_stylebox("panel","PanelContainer",style)
		parent.theme = source
		units.call("ensure_tree",parent)
		check(parent.theme != source and parent.theme.get_font_size("font_size","Label") == 30,"surface themes convert original typography")
		check(parent.theme.get_constant("separation","VBoxContainer") == 12,"surface themes convert length constants")
		check(near(parent.theme.get_stylebox("panel","PanelContainer").content_margin_left,6),"surface themes convert original content margins")
		check(source.get_font_size("font_size","Label") == 20 and near(style.content_margin_left,4),"shared theme resources remain immutable")
		var late_surface := Control.new()
		late_surface.theme = parent.theme
		parent.add_child(late_surface)
		units.call("ensure_tree",late_surface)
		check(late_surface.theme.get_font_size("font_size","Label") == 30,"a late surface resolves a displayed theme back to its design source")
		check(units.has_method("design_theme"),"design theme sources are available to local theme builders")
		if units.has_method("design_theme"):
			check(units.call("design_theme",late_surface.theme) == source,"theme resource canonical lookup returns the original immutable theme")
		var seal := Panel.new()
		var projected_style := StyleBoxFlat.new()
		projected_style.set_border_width_all(2)
		parent.add_child(seal)
		check(units.has_method("local_style"),"projected local styles have an explicit source API")
		if units.has_method("local_style"):
			units.call("local_style",seal,"panel",projected_style)
		else:
			seal.add_theme_stylebox_override("panel",projected_style)
		units.call("ensure_tree",seal)
		var drawn_seal := seal.get_theme_stylebox("panel") as StyleBoxFlat
		check(drawn_seal.border_width_left == 2,"an already projected two-pixel border receives no second UI multiplier")
		units.call("ensure_tree",seal)
		check(seal.get_theme_stylebox("panel") == drawn_seal and drawn_seal.border_width_left == 2,"local style replay reuses the clone without border growth")
		if units.has_method("local_style"):
			drawn_seal.set_border_width_all(4)
			units.call("local_style",seal,"panel",drawn_seal)
			units.call("ensure_tree",seal)
			check((seal.get_theme_stylebox("panel") as StyleBoxFlat).border_width_left == 4,"reprojecting an installed clone establishes a fresh local source")
		check(projected_style.border_width_left == 2,"local style replay leaves the original border unchanged")
		parent.scale = Vector2.ONE*0.75
		check(not units.call("ensure_tree",parent),"font replay reports scaled text ancestry")
		check(parent.scale.is_equal_approx(Vector2.ONE*0.75),"font replay does not hide a missed ancestor migration")
		parent.scale = Vector2.ONE
		root.size = Vector2i(1920,1080)
		await process_frame
		units.call("font_css",child,"font_size",20.0)
		units.call("ensure_tree",parent)
		check(child.get_theme_font_size("font_size") == 20,"actual CSS fonts avoid UI scaling when the root UI factor is above one")
		root.size = Vector2i(960,540)
		await process_frame
		units.call("font",child,"font_size",18.0)
		units.call("ensure_tree",parent)
		check(child.get_theme_font_size("font_size") == 36,"CSS resizing replays the original font rather than converted output")
		check(child.custom_minimum_size.is_equal_approx(Vector2(40,20)),"CSS resizing replays original dimension registration")
		check(measured_button.custom_minimum_size.is_equal_approx(Vector2(40,100)),"changing units replaces derived dimensions with the registered design minimum")
		check(measured_button.get_theme_font_size("font_size") == 36,"a CSS font floor follows density without changing its design source")
	parent.queue_free()
	await process_frame
	print("CRISP CORE: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
