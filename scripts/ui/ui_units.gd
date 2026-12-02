extends RefCounted
## Immutable design sources replay into each Control's owning Window units.
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Config = preload("res://scripts/ui/responsive_config.gd")
const FONT_SOURCES := "ui_units_font_sources"
const FONT_FLOOR := "ui_units_font_floor_css"
const CONSTANT_SOURCES := "ui_units_constant_sources"
const MINIMUM_SOURCE := "ui_units_minimum_source"
const MINIMUM_APPLIED := "ui_units_minimum_applied"
const RECT_SOURCE := "ui_units_rect_source"
const THEME_SOURCE := "ui_units_theme_source"
const THEME_APPLIED := "ui_units_theme_applied"
const THEME_ORIGINAL := "ui_units_theme_original"
const STYLE_SOURCES := "ui_units_style_sources"
const STYLE_APPLIED := "ui_units_style_applied"
const STYLE_ORIGINAL := "ui_units_style_original"
const STYLE_FACTOR := "ui_units_style_factor"
const STYLE_LOCAL := "ui_units_style_local"
static var _themes: Dictionary = {}
static var _policy: Dictionary = Config.load_config()

static func css(host: Node, design_scalar: float) -> float:
	var m := Metrics.measure(host)
	return design_scalar*float(m.get("ui_scale",1.0))

static func css_vector(host: Node, design_vector: Vector2) -> Vector2:
	var m := Metrics.measure(host)
	return design_vector*float(m.get("ui_scale",1.0))

static func local(host: Node, design_scalar: float) -> float:
	return design_scalar*_factor(Metrics.measure(host)).y

static func vector(host: Node, design_vector: Vector2) -> Vector2:
	return design_vector*_factor(Metrics.measure(host))

static func _factor(metrics: Dictionary) -> Vector2:
	return Vector2.ONE*float(metrics.get("ui_scale",1.0))/metrics.css_per_local_unit if Metrics.valid(metrics) else Vector2.ONE

static func _number(value: float) -> bool:
	return is_finite(value) and value >= 0

static func font(node: Node, slot: StringName, design_css: float) -> void:
	_set_font(node,slot,design_css,false)

static func font_css(node: Node, slot: StringName, actual_css: float) -> void:
	_set_font(node,slot,actual_css,true)

static func font_floor(node: Control, css_minimum: float) -> void:
	if not is_instance_valid(node) or not _number(css_minimum): return
	node.set_meta(FONT_FLOOR,css_minimum)
	var metrics := Metrics.measure(node)
	var sources: Dictionary = node.get_meta(FONT_SOURCES,{})
	for slot: String in sources: _apply_font(node,slot,sources[slot],metrics)

static func _set_font(node: Node, slot: StringName, value: float, actual_css: bool) -> void:
	if not is_instance_valid(node) or not node.has_method("add_theme_font_size_override") or not _number(value) or value <= 0: return
	var sources: Dictionary = node.get_meta(FONT_SOURCES,{})
	sources[str(slot)] = {"value":value,"actual_css":actual_css}
	node.set_meta(FONT_SOURCES,sources)
	_apply_font(node,slot,sources[str(slot)],Metrics.measure(node))

static func _apply_font(node: Node, slot: StringName, source: Dictionary, metrics: Dictionary) -> void:
	var factor := 1.0
	if Metrics.valid(metrics): factor = 1.0/float(metrics.css_per_local_unit.y) if source.actual_css else _factor(metrics).y
	var pixels := maxi(_font_floor(metrics,node),roundi(float(source.value)*factor))
	if not node.call("has_theme_font_size_override",slot) or int(node.call("get_theme_font_size",slot)) != pixels:
		node.call("add_theme_font_size_override",slot,pixels)

static func _font_floor(metrics: Dictionary, node: Node = null) -> int:
	var css_floor := float(_policy.ui_scale.minimum_text_css) if not _policy.is_empty() else 1.0
	if is_instance_valid(node): css_floor = maxf(css_floor,float(node.get_meta(FONT_FLOOR,0.0)))
	return maxi(1,ceili(css_floor/float(metrics.css_per_local_unit.y))) if Metrics.valid(metrics) else maxi(1,ceili(css_floor))

static func constant(node: Control, slot: StringName, design_scalar: float, axis: int = 1) -> void:
	if not is_instance_valid(node) or not _number(design_scalar) or axis < 0 or axis > 1: return
	var sources: Dictionary = node.get_meta(CONSTANT_SOURCES,{})
	sources[str(slot)] = {"value":design_scalar,"axis":axis}
	node.set_meta(CONSTANT_SOURCES,sources)
	_apply_constant(node,slot,sources[str(slot)],Metrics.measure(node))

static func _apply_constant(node: Control, slot: StringName, source: Dictionary, metrics: Dictionary) -> void:
	var pixels := roundi(float(source.value)*_factor(metrics)[int(source.axis)])
	if not node.has_theme_constant_override(slot) or node.get_theme_constant(slot) != pixels: node.add_theme_constant_override(slot,pixels)

static func minimum(node: Control, design_vector: Vector2) -> void:
	if not is_instance_valid(node) or not design_vector.is_finite() or design_vector.x < 0 or design_vector.y < 0: return
	node.set_meta(MINIMUM_SOURCE,design_vector)
	_apply_minimum(node,design_vector,Metrics.measure(node),true)

static func _apply_minimum(node: Control, source: Vector2, metrics: Dictionary, force: bool = false) -> void:
	var factor := _factor(metrics)
	var tap := Vector2.ZERO
	if metrics.get("compact",false) and not _policy.is_empty() and _tap_control(node):
		tap = (Vector2.ONE*float(_policy.compact.tap_target)/metrics.css_per_local_unit).ceil()
	var previous: Dictionary = node.get_meta(MINIMUM_APPLIED,{})
	# Readability owns dimensions derived from current wrapping between unit changes.
	if not force and previous.get("source") == source and previous.get("factor") == factor and previous.get("tap",Vector2.ZERO) == tap: return
	node.set_meta(MINIMUM_APPLIED,{"source":source,"factor":factor,"tap":tap})
	var wanted := (source*factor).max(tap)
	if node.custom_minimum_size != wanted: node.custom_minimum_size = wanted

static func _tap_control(node: Control) -> bool:
	return node is BaseButton or node is LineEdit or node is TextEdit

static func design_theme(theme: Theme) -> Theme:
	# Canonical provenance lives on the Resource so another surface can reuse it.
	var seen: Dictionary = {}
	var source := theme
	while source != null and source.has_meta(THEME_ORIGINAL) and not seen.has(source.get_instance_id()):
		seen[source.get_instance_id()] = true
		var original: Variant = source.get_meta(THEME_ORIGINAL)
		if not original is Theme or original == source: break
		source = original
	return source

static func local_style(node: Control, slot: StringName, style: StyleBox) -> void:
	if not is_instance_valid(node) or style == null: return
	# Snapshot final local values without modifying a shared Theme's StyleBox.
	var source := _style_copy(style,Vector2.ONE)
	if source.has_meta(STYLE_ORIGINAL): source.remove_meta(STYLE_ORIGINAL)
	if source.has_meta(STYLE_FACTOR): source.remove_meta(STYLE_FACTOR)
	source.set_meta(STYLE_LOCAL,true)
	var sources: Dictionary = node.get_meta(STYLE_SOURCES,{})
	sources[str(slot)] = source
	node.set_meta(STYLE_SOURCES,sources)
	node.add_theme_stylebox_override(slot,source)
	var metrics := Metrics.measure(node)
	if Metrics.valid(metrics): _apply_style_overrides(node,metrics)

static func capture(node: Node, include_rect: bool = false) -> void:
	# The caller invokes this only while unregistered overrides are design values.
	if not is_instance_valid(node) or not (node is Control or node is Window) or node.get_meta("ui_units_captured",false): return
	node.set_meta("ui_units_captured",true)
	var fonts: Dictionary = node.get_meta(FONT_SOURCES,{})
	var constants: Dictionary = node.get_meta(CONSTANT_SOURCES,{})
	var styles: Dictionary = node.get_meta(STYLE_SOURCES,{})
	for property: Dictionary in node.get_property_list():
		var name := str(property.name)
		if name.begins_with("theme_override_font_sizes/"):
			var slot := name.trim_prefix("theme_override_font_sizes/")
			if not fonts.has(slot) and node.call("has_theme_font_size_override",slot):
				fonts[slot] = {"value":float(node.get(name)),"actual_css":false}
		elif node is Control and name.begins_with("theme_override_constants/"):
			var slot := name.trim_prefix("theme_override_constants/")
			if not constants.has(slot) and node.has_theme_constant_override(slot): constants[slot] = {"value":float(node.get(name)),"axis":_axis(slot,node.get_class())}
		elif name.begins_with("theme_override_styles/"):
			var slot := name.trim_prefix("theme_override_styles/")
			if not styles.has(slot) and node.call("has_theme_stylebox_override",slot): styles[slot] = _original_style(node.call("get_theme_stylebox",slot))
	if not fonts.is_empty(): node.set_meta(FONT_SOURCES,fonts)
	if not constants.is_empty(): node.set_meta(CONSTANT_SOURCES,constants)
	if not styles.is_empty(): node.set_meta(STYLE_SOURCES,styles)
	if node is Control and not node.get_meta("material_fixed_layout",false):
		if not node.has_meta(MINIMUM_SOURCE) and node.custom_minimum_size != Vector2.ZERO: node.set_meta(MINIMUM_SOURCE,node.custom_minimum_size)
		if include_rect and not node.has_meta(RECT_SOURCE): node.set_meta(RECT_SOURCE,Rect2(node.position,node.size))

static func ensure_tree(root: Node) -> bool:
	if not is_instance_valid(root): return false
	var scaled_text: Array[String] = []
	_ensure_node(root,scaled_text,Metrics.measure(root))
	root.set_meta("ui_units_scaled_text",scaled_text)
	return scaled_text.is_empty()

static func ensure_control(node: Control) -> void:
	_apply_node_units(node,Metrics.measure(node))


static func _ensure_node(node: Node, scaled_text: Array[String], metrics: Dictionary) -> void:
	# Every Control on the same surface shares the CSS conversion for this pass.
	var surface := Metrics.measure(node) if node is Window and node.get_instance_id() != metrics.get("surface_window_id",-1) else metrics
	_apply_node_units(node,surface,scaled_text)
	for child: Node in node.get_children(): _ensure_node(child,scaled_text,surface)


static func _apply_node_units(node: Node, m: Dictionary, scaled_text: Variant = null) -> void:
	if node is Control or node is Window:
		if Metrics.valid(m):
			_apply_theme(node,m)
			_apply_style_overrides(node,m)
			var fonts: Dictionary = node.get_meta(FONT_SOURCES,{})
			for slot: String in fonts: _apply_font(node,slot,fonts[slot],m)
			if node is Control:
				var constants: Dictionary = node.get_meta(CONSTANT_SOURCES,{})
				for slot: String in constants: _apply_constant(node,slot,constants[slot],m)
				if node.has_meta(MINIMUM_SOURCE) or (_tap_control(node) and (m.get("compact",false) or node.has_meta(MINIMUM_APPLIED))):
					_apply_minimum(node,Vector2(node.get_meta(MINIMUM_SOURCE,Vector2.ZERO)),m)
				if node.has_meta(RECT_SOURCE):
					var original: Rect2 = node.get_meta(RECT_SOURCE)
					node.position = original.position*_factor(m)
					node.size = original.size*_factor(m)
				if scaled_text != null and _text_control(node) and not _unit_ancestry(node): scaled_text.append(str(node.get_path()))

static func _text_control(node: Control) -> bool:
	return node is Label or node is RichTextLabel or node is BaseButton or node is LineEdit or node is TextEdit or node is SpinBox or node is ItemList or node is Tree or node is TabBar or node is ProgressBar

static func _unit_ancestry(node: Control) -> bool:
	if _policy.is_empty(): return false
	var tolerance := float(_policy.ui_scale.scale_tolerance)
	var ancestor: Node = node
	while ancestor != null and not ancestor is Window:
		if ancestor is CanvasItem:
			var scale: Vector2 = ancestor.get_global_transform_with_canvas().get_scale()
			if absf(scale.x-1.0) > tolerance or absf(scale.y-1.0) > tolerance: return false
		ancestor = ancestor.get_parent()
	return true

static func _apply_theme(node: Node, metrics: Dictionary) -> void:
	var current: Theme = node.get("theme")
	if current == null: return
	var applied: Variant = node.get_meta(THEME_APPLIED) if node.has_meta(THEME_APPLIED) else null
	var source: Theme = design_theme(node.get_meta(THEME_SOURCE) if applied == current and node.has_meta(THEME_SOURCE) else current)
	var factor := _factor(metrics)
	var identity: int = source.get_instance_id()
	var cache: Dictionary = _themes.get(identity,{})
	var floor_size := _font_floor(metrics)
	var key := Vector3(factor.x,factor.y,float(floor_size))
	if not cache.has(key):
		cache[key] = _theme_copy(source,factor,floor_size)
		_themes[identity] = cache
	var theme: Theme = cache[key]
	node.set_meta(THEME_SOURCE,source)
	node.set_meta(THEME_APPLIED,theme)
	if current != theme: node.set("theme",theme)

static func _original_style(style: StyleBox) -> StyleBox:
	var original: Variant = style.get_meta(STYLE_ORIGINAL) if style.has_meta(STYLE_ORIGINAL) else null
	return original if original is StyleBox else style

static func _has_property(value: Object, name: StringName) -> bool:
	for property: Dictionary in value.get_property_list():
		if property.name == name: return true
	return false

static func _apply_style_overrides(node: Node, metrics: Dictionary) -> void:
	var sources: Dictionary = node.get_meta(STYLE_SOURCES,{})
	var applied: Dictionary = node.get_meta(STYLE_APPLIED,{})
	var copies: Dictionary = {}
	var factor := _factor(metrics)
	for property: Dictionary in node.get_property_list():
		var name := str(property.name)
		if not name.begins_with("theme_override_styles/"): continue
		var slot := name.trim_prefix("theme_override_styles/")
		if not node.call("has_theme_stylebox_override",slot): continue
		var current: StyleBox = node.call("get_theme_stylebox",slot)
		if current == null: continue
		var previous: StyleBox = applied.get(slot) as StyleBox
		if not sources.has(slot) or current != previous: sources[slot] = _original_style(current)
		var source: StyleBox = sources[slot]
		var style_factor := Vector2.ONE if source.get_meta(STYLE_LOCAL,false) else factor
		var identity: int = source.get_instance_id()
		var wanted: StyleBox = copies.get(identity) as StyleBox
		if wanted == null:
			if previous != null and _original_style(previous) == source and previous.get_meta(STYLE_FACTOR,Vector2.ZERO) == style_factor:
				wanted = previous
			else:
				wanted = _style_copy(source,style_factor)
				for pose: String in ["hover_mix","angle_degrees","external_pose"]:
					if _has_property(current,pose) and _has_property(wanted,pose): wanted.set(pose,current.get(pose))
			copies[identity] = wanted
		if current != wanted:
			node.call("add_theme_stylebox_override",slot,wanted)
			_sync_material_motion(node,current,wanted)
		applied[slot] = wanted
	if not sources.is_empty(): node.set_meta(STYLE_SOURCES,sources)
	if not applied.is_empty(): node.set_meta(STYLE_APPLIED,applied)

static func _sync_material_motion(node: Node, previous: StyleBox, next: StyleBox) -> void:
	var motion := node.get_node_or_null("PanelMaterialMotion")
	if motion == null: return
	for slot: String in ["surface","style"]:
		if _has_property(motion,slot) and motion.get(slot) == previous: motion.set(slot,next)

static func _axis(slot: String, type: String) -> int:
	if slot in ["margin_left","margin_right","h_separation","icon_max_width","h_scroll_bar_separation"] or slot.ends_with("_width"): return 0
	if slot == "separation" and (type.begins_with("HBox") or type.begins_with("HFlow")): return 0
	return 1

static func _length_constant(slot: String) -> bool:
	return slot in ["separation","h_separation","v_separation","margin_left","margin_right","margin_top","margin_bottom","outline_size","shadow_outline_size","icon_max_width","title_height","title_outline_size","h_scroll_bar_separation","v_scroll_bar_separation"] or slot.ends_with("_margin") or slot.ends_with("_offset")

static func _theme_copy(source: Theme, factor: Vector2, floor_size: int) -> Theme:
	var theme := source.duplicate() as Theme
	theme.set_meta(THEME_ORIGINAL,design_theme(source))
	if source.default_font_size > 0: theme.default_font_size = maxi(floor_size,roundi(source.default_font_size*factor.y))
	for type: String in source.get_type_list():
		for slot: String in source.get_font_size_list(type):
			var size := source.get_font_size(slot,type)
			if size > 0: theme.set_font_size(slot,type,maxi(floor_size,roundi(size*factor.y)))
		for slot: String in source.get_constant_list(type):
			if _length_constant(slot): theme.set_constant(slot,type,roundi(source.get_constant(slot,type)*factor[_axis(slot,type)]))
		for slot: String in source.get_stylebox_list(type): theme.set_stylebox(slot,type,_style_copy(source.get_stylebox(slot,type),factor))
	return theme

static func _style_copy(source: StyleBox, factor: Vector2) -> StyleBox:
	var style := source.duplicate() as StyleBox
	# Plain GDScript material fields are runtime data, not exported Resource fields.
	var script: Script = source.get_script()
	if script != null:
		for property: Dictionary in script.get_script_property_list():
			var name: StringName = property.name
			if name == &"script": continue
			var value: Variant = source.get(name)
			style.set(name,value.duplicate(true) if value is Dictionary or value is Array else value)
	for property: Dictionary in style.get_property_list():
		if property.name == "unit_scale":
			style.set("unit_scale",Vector2(source.get("unit_scale"))*factor)
			break
	for side: int in [SIDE_LEFT,SIDE_TOP,SIDE_RIGHT,SIDE_BOTTOM]:
		var raw := source.get_content_margin(side)
		if raw >= 0: style.set_content_margin(side,raw*factor.x if side in [SIDE_LEFT,SIDE_RIGHT] else raw*factor.y)
	if style is StyleBoxFlat:
		var original := source as StyleBoxFlat
		for side: int in [SIDE_LEFT,SIDE_TOP,SIDE_RIGHT,SIDE_BOTTOM]:
			var axis := 0 if side in [SIDE_LEFT,SIDE_RIGHT] else 1
			style.set_border_width(side,roundi(original.get_border_width(side)*factor[axis]))
			style.set_expand_margin(side,original.get_expand_margin(side)*factor[axis])
		for corner: int in [CORNER_TOP_LEFT,CORNER_TOP_RIGHT,CORNER_BOTTOM_LEFT,CORNER_BOTTOM_RIGHT]: style.set_corner_radius(corner,roundi(original.get_corner_radius(corner)*factor.y))
		style.shadow_size = roundi(original.shadow_size*factor.y)
		style.shadow_offset = original.shadow_offset*factor
	style.set_meta(STYLE_ORIGINAL,source)
	style.set_meta(STYLE_FACTOR,factor)
	return style
