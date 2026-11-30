extends RefCounted
## Shared cover parameters; live title lettering is never baked into game art.
const PATH := "res://data/ui/cover_typography.json"
const Units = preload("res://scripts/ui/ui_units.gd")

static func valid(c: Variant) -> bool:
	if not c is Dictionary or c.get("version") != 1: return false
	for key: String in ["font","runtime_font","subtitle_font","runtime_subtitle_font"]:
		if not c.get(key) is String or not c[key].begins_with("assets/") or not c[key].ends_with(".ttf") or ".." in c[key]: return false
	if c.get("lines") != ["零点","杂货铺"] or not c.get("subtitle") is String or c.subtitle.is_empty(): return false
	if not c.get("palettes") is Dictionary or not c.palettes.has(c.get("palette")): return false
	for colors: Variant in c.palettes.values():
		if not colors is Array or colors.size() != 2 or not colors.all(func(v: Variant) -> bool: return v is String and Color.html_is_valid(v)): return false
	for key: String in ["outline_color","shadow_color"]:
		if not c.get(key) is String or not Color.html_is_valid(c[key]): return false
	for key: String in ["outline_px","shadow_blur"]:
		if not c.get(key) is float and not c.get(key) is int: return false
		if not is_finite(float(c[key])) or c[key] <= 0: return false
	if not c.get("shadow_opacity") is float and not c.get("shadow_opacity") is int: return false
	if c.shadow_opacity < 0 or c.shadow_opacity > 1 or not _numbers(c.get("shadow_offset"),2): return false
	if not c.get("shadow_layers") is Array or c.shadow_layers.is_empty(): return false
	for layer: Variant in c.shadow_layers:
		if not _numbers(layer,2) or layer[0] < 0 or layer[1] <= 0 or layer[1] > 1: return false
	if not c.get("reference") is Dictionary or not c.get("seal") is Dictionary or not c.get("game") is Dictionary or not c.get("outputs") is Dictionary: return false
	if not c.reference.get("subtitle_outline") is float and not c.reference.get("subtitle_outline") is int: return false
	if not is_finite(float(c.reference.subtitle_outline)) or c.reference.subtitle_outline <= 0: return false
	var g: Dictionary = c.game
	if not _numbers(g.get("font_sizes"),2) or not g.get("rects") is Array or g.rects.size() != 2: return false
	for r: Variant in g.rects+[g.get("subtitle_rect"),g.get("seal_rect")]:
		if not _numbers(r,4) or r[0] < 0 or r[1] < 0 or r[2] <= 0 or r[3] <= 0 or r[0]+r[2] > 1920 or r[1]+r[3] > 1080: return false
	for key: String in ["subtitle_size","seal_font","seal_border"]:
		if not g.get(key) is float and not g.get(key) is int: return false
		if g[key] <= 0 or not is_finite(float(g[key])): return false
	if not g.get("seal_line_spacing") is float and not g.get("seal_line_spacing") is int: return false
	if c.seal.get("text") != "零点" or not c.seal.get("font") is String: return false
	if not c.seal.font.begins_with("assets/") or not c.seal.font.ends_with(".ttf") or ".." in c.seal.font: return false
	if not c.seal.get("angle") is float and not c.seal.get("angle") is int: return false
	if not is_finite(float(c.seal.angle)) or absf(float(c.seal.angle)) > 3: return false
	for key: String in ["color","paper"]:
		if not c.seal.get(key) is String or not Color.html_is_valid(c.seal[key]): return false
	return g.font_sizes[0] > g.font_sizes[1] and g.font_sizes[1] > 0

static func _numbers(v: Variant, count: int) -> bool:
	return v is Array and v.size() == count and v.all(func(n: Variant) -> bool: return (n is float or n is int) and is_finite(float(n)))

static func load_config() -> Dictionary:
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	return raw if valid(raw) else {}

static func line(parent: Control, text: String, box: Array, pixels: int, color: Color, font: Font, c: Dictionary, outline_size: int) -> Label:
	# Concentric low-alpha Label shadows soften the edge without a raster logo.
	for layer: Array in c.shadow_layers:
		var shade := Color(c.shadow_color)
		shade.a = float(layer[1])
		var shadow := _label(text,pixels,shade,font)
		shadow.add_theme_color_override("font_outline_color",shade)
		parent.add_child(shadow)
		shadow.add_theme_constant_override("outline_size",int(layer[0]))
		_reference(shadow,box,pixels,float(layer[0]),Vector2(c.shadow_offset[0],c.shadow_offset[1]))
	var label := _label(text,pixels,color,font)
	label.add_theme_color_override("font_outline_color",Color(c.outline_color))
	parent.add_child(label)
	label.add_theme_constant_override("outline_size",outline_size)
	_reference(label,box,pixels,outline_size)
	return label

static func _reference(label: Label, box: Array, pixels: int, outline: float, offset: Vector2 = Vector2.ZERO) -> void:
	label.set_meta("cover_reference",{"rect":box.duplicate(),"font":pixels,"outline":outline,"offset":offset})
	label.position = Vector2(box[0],box[1])+offset
	label.size = Vector2(box[2],box[3])

## Cover JSON uses the 1920x1080 art reference, rather than UI design CSS.
static func project(parent: Control, css_per_reference: float, css_per_local: Vector2) -> void:
	for child: Node in parent.get_children():
		if not child is Label or not child.has_meta("cover_reference"): continue
		var source: Dictionary = child.get_meta("cover_reference")
		var box: Array = source.rect
		Units.font_css(child,"font_size",float(source.font)*css_per_reference)
		child.add_theme_constant_override("outline_size",roundi(float(source.outline)*css_per_reference/css_per_local.y))
		# Control.size clamps against the current font's minimum immediately.
		# Rebuild typography first so the first small viewport can also shrink.
		child.position = (Vector2(box[0],box[1])+Vector2(source.offset))*css_per_reference/css_per_local
		child.size = Vector2(box[2],box[3])*css_per_reference/css_per_local

static func project_line_layers(parent: Control, line: Label, font_css: float, units: Vector2) -> void:
	var primary: Dictionary = line.get_meta("cover_reference",{})
	if primary.is_empty(): return
	for shade: Node in parent.get_children():
		if not shade is Label or shade == line or not shade.has_meta("cover_reference"): continue
		var layer: Dictionary = shade.get_meta("cover_reference")
		if layer.rect != primary.rect: continue
		var factor := font_css/float(layer.font)
		Units.font_css(shade,"font_size",font_css)
		shade.add_theme_constant_override("outline_size",roundi(float(layer.outline)*factor/units.y))
		shade.position = line.position+Vector2(layer.offset)*factor/units
		shade.size = line.size

static func _label(text: String, pixels: int, color: Color, font: Font) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size",pixels)
	label.add_theme_color_override("font_color",color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.add_theme_font_override("font",font)
	return label
