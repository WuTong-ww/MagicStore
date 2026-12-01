extends RefCounted
## CSS is the layout space; every Window supplies its own local-unit conversion.
const Config = preload("res://scripts/ui/responsive_config.gd")
static var _root_metrics: Dictionary = {}
static var _sample_key: Array = []
static var _revision := 0
static var _ui_css := Vector2.ZERO
static var _ui_scale := 1.0
static var _compact := false
static var _ui_revision := 0
static var _poll_frame := -1
static var _poll_root_id := 0
static var _poll_size := Vector2.ZERO
static var _poll_logical := Vector2.ZERO

static func positive_vector(value: Vector2) -> bool:
	return is_finite(value.x) and is_finite(value.y) and value.x > 0 and value.y > 0

static func _positive(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value > 0

static func web_box_valid(value: Variant) -> bool:
	if not value is Dictionary or value.size() != 9+int(value.has("top_right_control"))+int(value.has("rotated")): return false
	if value.has("rotated") and not value.rotated is bool: return false
	for key: String in ["width","height","dpr","backing_width","backing_height","client_width","client_height","inner_width","inner_height"]:
		if not value.has(key) or not _positive(value[key]): return false
	for key: String in ["backing_width","backing_height","client_width","client_height","inner_width","inner_height"]:
		if float(value[key]) != floor(float(value[key])): return false
	if value.has("top_right_control"):
		var corner: Variant = value.top_right_control
		if not corner is Array or corner.size() != 2 or not corner.all(func(n: Variant) -> bool: return (n is int or n is float) and is_finite(float(n)) and n >= 0): return false
		if corner[0] > value.width or corner[1] > value.height: return false
	return true

static func from_web_box(box: Dictionary, logical_size: Vector2) -> Dictionary:
	return _from_sample(box,logical_size,"web_canvas_css")

static func _from_sample(box: Dictionary, logical: Vector2, source: String) -> Dictionary:
	var config := Config.load_config()
	if config.is_empty() or not web_box_valid(box) or not positive_vector(logical): return {"ready":false}
	var visible_css := Vector2(float(box.width),float(box.height))
	if visible_css != _ui_css:
		_ui_css = visible_css
		_ui_scale = clampf(visible_css.y/float(config.ui_scale.reference_height),float(config.ui_scale.minimum),float(config.ui_scale.maximum))
		_compact = visible_css.y < float(config.compact.height) or visible_css.x < float(config.compact.width)
		_ui_revision += 1
	var corner: Array = box.get("top_right_control",[0,0])
	var top_right := Vector2(corner[0],corner[1])
	var rotated: bool = box.get("rotated",false)
	var key: Array = [source,logical,visible_css,box.dpr,box.backing_width,box.backing_height,box.client_width,box.client_height,box.inner_width,box.inner_height,top_right,rotated]
	if key != _sample_key:
		_sample_key = key
		_revision += 1
	var backing := Vector2(float(box.backing_width),float(box.backing_height))
	return {"ready":true,"visible_css":visible_css,"root_visible_css":visible_css,"logical_size":logical,"css_per_local_unit":visible_css/logical,"surface_origin_css":Vector2.ZERO,"short":visible_css.y < float(config.short_height),"compact":_compact,"source":source,"dpr":float(box.dpr),"backing_size":backing,"physical_per_css":backing/visible_css,"canvas_client_css":Vector2(float(box.client_width),float(box.client_height)),"inner_css":Vector2(float(box.inner_width),float(box.inner_height)),"ui_scale":_ui_scale,"ui_scale_revision":_ui_revision,"revision":_revision,"top_right_control":top_right,"rotated":rotated}

static func poll(root: Window) -> bool:
	if not is_instance_valid(root) or not root.is_inside_tree(): return false
	var logical := root.get_visible_rect().size
	var frame := Engine.get_process_frames()
	if frame == _poll_frame and root.get_instance_id() == _poll_root_id and Vector2(root.size) == _poll_size and logical == _poll_logical: return false
	_poll_frame = frame
	_poll_root_id = root.get_instance_id()
	_poll_size = Vector2(root.size)
	_poll_logical = logical
	var previous: int = int(_root_metrics.get("revision",-1))
	var sample: Dictionary = {}
	var source := "native_window"
	if OS.has_feature("web"):
		if not Engine.has_singleton("JavaScriptBridge"):
			_root_metrics = {"ready":false}
			return false
		var bridge: Object = Engine.get_singleton("JavaScriptBridge")
		# Sample once per frame, including DPR. A fixed backing size is not a cache key.
		var raw: Variant = bridge.call("eval","""(() => {
			const canvas = document.querySelector('canvas');
			if (!canvas) return '';
			const rect = canvas.getBoundingClientRect();
			const rotated = canvas.parentElement.hasAttribute("data-rotated");
			const width = rotated ? rect.height : rect.width;
			const height = rotated ? rect.width : rect.height;
			const button = document.getElementById('fullscreen-toggle');
			const bounds = button && !button.hidden ? button.getBoundingClientRect() : null;
			const corner = bounds && bounds.width > 0 ? [
				Math.max(0, Math.min(width, rotated ? rect.bottom - bounds.top : rect.right - bounds.left)),
				Math.max(0, Math.min(height, rotated ? rect.right - bounds.left : bounds.bottom - rect.top))
			] : [0, 0];
			return JSON.stringify({width,height,rotated,dpr:window.devicePixelRatio,
				backing_width:canvas.width,backing_height:canvas.height,client_width:canvas.clientWidth,
				client_height:canvas.clientHeight,inner_width:window.innerWidth,inner_height:window.innerHeight,
				top_right_control:corner});
		})()""",true)
		var parsed: Variant = JSON.parse_string(raw) if raw is String and not raw.is_empty() else null
		if not web_box_valid(parsed):
			_root_metrics = {"ready":false}
			return false
		sample = parsed
		source = "web_canvas_css"
	else:
		sample = {"width":root.size.x,"height":root.size.y,"dpr":1.0,"backing_width":root.size.x,"backing_height":root.size.y,"client_width":root.size.x,"client_height":root.size.y,"inner_width":root.size.x,"inner_height":root.size.y}
	_root_metrics = _from_sample(sample,logical,source)
	_root_metrics["surface_window_id"] = root.get_instance_id()
	return int(_root_metrics.get("revision",-1)) != previous

static func measure(host: Node) -> Dictionary:
	if not is_instance_valid(host) or not host.is_inside_tree(): return {"ready":false}
	var root: Window = host.get_tree().root
	poll(root)
	if not valid(_root_metrics): return {"ready":false}
	return _window_metrics(host.get_window(),root,_root_metrics)

static func _window_metrics(window: Window, root: Window, root_metrics: Dictionary) -> Dictionary:
	if window == root: return root_metrics.duplicate()
	var parent_window: Window = window.get_parent().get_window() if window.get_parent() != null else root
	var parent_metrics := _window_metrics(parent_window,root,root_metrics)
	var logical := window.get_visible_rect().size
	var embedded: bool = parent_window.gui_embed_subwindows and not window.force_native
	var visible_css: Vector2 = Vector2(window.size)*parent_metrics.css_per_local_unit if embedded else Vector2(window.size)
	if not positive_vector(logical) or not positive_vector(visible_css): return {"ready":false}
	var result := root_metrics.duplicate()
	result.visible_css = visible_css
	result.logical_size = logical
	result.css_per_local_unit = visible_css/logical
	result.surface_origin_css = parent_metrics.surface_origin_css+Vector2(window.position)*parent_metrics.css_per_local_unit if embedded else Vector2.ZERO
	result.backing_size = visible_css*root_metrics.physical_per_css if embedded else Vector2(window.size)
	result.source = "embedded_window" if embedded else "native_child_window"
	result.surface_window_id = window.get_instance_id()
	return result

static func valid(value: Variant) -> bool:
	return value is Dictionary and value.get("ready") is bool and value.ready and value.get("visible_css") is Vector2 and positive_vector(value.visible_css) and value.get("logical_size") is Vector2 and positive_vector(value.logical_size) and value.get("css_per_local_unit") is Vector2 and positive_vector(value.css_per_local_unit) and value.get("short") is bool

static func snap_css_rect(bounds: Rect2, metrics: Dictionary) -> Rect2:
	var pixels: Vector2 = metrics.get("physical_per_css",Vector2.ONE*float(metrics.get("dpr",1.0)))
	if not positive_vector(pixels): return bounds
	var origin := (bounds.position*pixels).round()/pixels
	var end := (bounds.end*pixels).round()/pixels
	return Rect2(origin,(end-origin).max(Vector2.ONE/pixels))

static func css_rect(node: Control, metrics: Dictionary) -> Rect2:
	if not is_instance_valid(node) or not valid(metrics): return Rect2()
	var surface := metrics
	if metrics.has("surface_window_id") and node.is_inside_tree() and int(metrics.surface_window_id) != node.get_window().get_instance_id(): surface = measure(node)
	if not valid(surface): return Rect2()
	var transform := node.get_global_transform_with_canvas()
	var origin: Vector2 = surface.get("surface_origin_css",Vector2.ZERO)
	var bounds := Rect2(origin+(transform*Vector2.ZERO)*surface.css_per_local_unit,Vector2.ZERO)
	for point: Vector2 in [Vector2(node.size.x,0),node.size,Vector2(0,node.size.y)]:
		bounds = bounds.expand(origin+(transform*point)*surface.css_per_local_unit)
	return bounds
