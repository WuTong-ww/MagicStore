extends RefCounted
## All rectangle inputs are actual CSS pixels, never unconverted design values.
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Config = preload("res://scripts/ui/responsive_config.gd")

static func fit_minimum(minimum: Vector2, available_css: Rect2, metrics: Dictionary, alignment: Vector2 = Vector2(0.5,0.5), fill_box: bool = false) -> Dictionary:
	if not Metrics.valid(metrics) or not Metrics.positive_vector(minimum) or not Metrics.positive_vector(available_css.size): return {}
	if not available_css.position.is_finite() or not alignment.is_finite() or alignment.x < 0 or alignment.x > 1 or alignment.y < 0 or alignment.y > 1: return {}
	var extent := available_css.size if fill_box else minimum.min(available_css.size)
	var bounds := Metrics.snap_css_rect(Rect2(available_css.position+(available_css.size-extent)*alignment,extent),metrics)
	var origin: Vector2 = metrics.get("surface_origin_css",Vector2.ZERO)
	return {"size":bounds.size/metrics.css_per_local_unit,"scale":Vector2.ONE,"position":(bounds.position-origin)/metrics.css_per_local_unit,"css_bounds":bounds,"effective_scale":1.0}

static func apply(node: Control, layout: Dictionary) -> bool:
	if not is_instance_valid(node) or layout.is_empty() or not layout.get("size") is Vector2 or not layout.get("position") is Vector2: return false
	var config := Config.load_config()
	if config.is_empty(): return false
	var tolerance: float = float(config.ui_scale.scale_tolerance)
	var parent_transform := Transform2D.IDENTITY
	var parent := node.get_parent()
	if parent is CanvasItem: parent_transform = parent.get_global_transform_with_canvas()
	var ancestor := parent
	while ancestor != null and not ancestor is Window:
		if ancestor is CanvasItem:
			var ancestor_scale: Vector2 = ancestor.get_global_transform_with_canvas().get_scale()
			if absf(ancestor_scale.x-1.0) > tolerance or absf(ancestor_scale.y-1.0) > tolerance:
				node.set_meta("ui_units_layout_error","scaled ancestor: "+str(ancestor.get_path()))
				return false
		ancestor = ancestor.get_parent()
	if is_zero_approx(parent_transform.determinant()): return false
	node.scale = Vector2.ONE
	node.rotation = -parent_transform.get_rotation()
	node.position = parent_transform.affine_inverse()*Vector2(layout.position)
	node.size = layout.size
	if node.has_meta("ui_units_layout_error"): node.remove_meta("ui_units_layout_error")
	return true

static func safe_box(metrics: Dictionary, margin: float) -> Rect2:
	if not Metrics.valid(metrics) or not is_finite(margin) or margin < 0: return Rect2()
	return Rect2(Vector2(metrics.get("surface_origin_css",Vector2.ZERO))+Vector2.ONE*margin,Vector2(metrics.visible_css)-Vector2.ONE*margin*2.0)

static func drawer_box(metrics: Dictionary, width: float) -> Rect2:
	if not Metrics.valid(metrics) or not is_finite(width) or width <= 0: return Rect2()
	var actual_width := minf(width,float(metrics.visible_css.x))
	return Rect2(Vector2(metrics.get("surface_origin_css",Vector2.ZERO))+Vector2(float(metrics.visible_css.x)-actual_width,0),Vector2(actual_width,float(metrics.visible_css.y)))

static func fit_window(window: Window, preferred_css: Vector2, metrics: Dictionary, margin: float, top_inset: float = 0.0, fullscreen: bool = false, content_sized: bool = false) -> bool:
	if not is_instance_valid(window) or not window.is_inside_tree() or not Metrics.valid(metrics) or not Metrics.positive_vector(preferred_css): return false
	if not window.get_parent().get_window().gui_embed_subwindows or window.force_native: return false
	var minimum := preferred_css
	if not content_sized:
		var surface := Metrics.measure(window)
		var content_css: Vector2 = window.get_contents_minimum_size()*surface.css_per_local_unit if Metrics.valid(surface) else Vector2.ZERO
		minimum = preferred_css.max(Vector2(window.min_size)*metrics.css_per_local_unit).max(content_css)
	var available := safe_box(metrics,0.0 if fullscreen else margin)
	var bottom := available.end.y
	if not fullscreen: available.position.y = maxf(available.position.y,top_inset)
	available.size.y = maxf(1,bottom-available.position.y)
	if not Metrics.positive_vector(available.size): return false
	var actual_css := available.size if fullscreen else minimum.min(available.size)
	if not window.has_meta("responsive_borderless"):
		window.set_meta("responsive_borderless",window.borderless)
	window.borderless = fullscreen or content_sized or bool(window.get_meta("responsive_borderless"))
	window.min_size = Vector2i.ZERO
	# Embedded rendering inherits the parent's stretch. Use the same logical
	# units for paper that lays out its contents at the fitted window size.
	var parent_units := fullscreen or content_sized or bool(window.get_meta("responsive_parent_units",false))
	window.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED if parent_units else Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	window.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_IGNORE
	window.content_scale_factor = 1.0
	window.size = Vector2i((actual_css/metrics.css_per_local_unit).round()).max(Vector2i.ONE)
	actual_css = Vector2(window.size)*metrics.css_per_local_unit
	window.content_scale_size = window.size if parent_units else Vector2i(actual_css.round()).max(Vector2i.ONE)
	var origin: Vector2 = metrics.get("surface_origin_css",Vector2.ZERO)
	var bounds := Metrics.snap_css_rect(Rect2(available.position+(available.size-actual_css)*0.5,actual_css),metrics)
	window.position = Vector2i(((bounds.position-origin)/metrics.css_per_local_unit).round())
	var top_band := 0.0
	var close := window.get_node_or_null("CompactWindowClose") as Control
	if fullscreen or (content_sized and close != null and close.visible):
		var compact: Dictionary = Config.load_config().compact
		top_band = (float(compact.tap_target)+float(compact.gap)*2.0)*float(window.content_scale_size.y)/actual_css.y
	for child: Node in window.get_children():
		if not child is Control or child.get_meta("compact_window_close",false): continue
		if window is AcceptDialog and not child.get_meta("material_window_content",false): continue
		child.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
		var inset := top_band if child.name != "PaperWindowBackground" else 0.0
		var actions := inset if fullscreen and window is AcceptDialog else 0.0
		child.position = Vector2(0,inset)
		child.size = Vector2(window.content_scale_size)-Vector2(0,inset+actions)
	return actual_css.x <= available.size.x+1.0 and actual_css.y <= available.size.y+1.0
