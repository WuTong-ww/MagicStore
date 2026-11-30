extends RefCounted
## Shared cover parameters; live title lettering is never baked into game art.
const PATH := "res://data/ui/cover_typography.json"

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
		shadow.add_theme_constant_override("outline_size",int(layer[0]))
		parent.add_child(shadow)
		shadow.position = Vector2(box[0]+c.shadow_offset[0],box[1]+c.shadow_offset[1])
		shadow.size = Vector2(box[2],box[3])
	var label := _label(text,pixels,color,font)
	label.add_theme_color_override("font_outline_color",Color(c.outline_color))
	label.add_theme_constant_override("outline_size",outline_size)
	parent.add_child(label)
	label.position = Vector2(box[0],box[1])
	label.size = Vector2(box[2],box[3])
	return label

static func _label(text: String, pixels: int, color: Color, font: Font) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size",pixels)
	label.add_theme_color_override("font_color",color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.add_theme_font_override("font",font)
	return label
