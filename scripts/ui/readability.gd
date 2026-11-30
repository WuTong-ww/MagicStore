extends Node
## Event-driven sizing: register new controls once, then react to their resize.
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const PATH := "res://data/ui/readability.json"
var host: Control
var config: Dictionary = {}
var _queued: Dictionary = {}
var _buttons: Dictionary = {}
static func valid(value: Variant) -> bool:
	if not value is Dictionary or value.get("version") != 1: return false
	for key: String in ["button_height","button_font","horizontal_padding","vertical_padding","window_padding","wrap_characters","layout_ready_scale","header_icon_size","long_text_factor"]:
		if not (value.get(key) is int or value.get(key) is float) or not is_finite(float(value[key])) or float(value[key]) <= 0: return false
	if not value.get("header_icons") is Dictionary or not value.get("capture_sizes") is Array: return false
	for role: String in ["save","settings","notes"]:
		if not value.header_icons.get(role) is String or value.header_icons[role].is_empty(): return false
	return value.capture_sizes.size() >= 4 and value.capture_sizes.all(func(s: Variant) -> bool: return s is Array and s.size() == 2 and s.all(func(n: Variant) -> bool: return (n is int or n is float) and is_finite(float(n)) and n > 0))
static func load_config() -> Dictionary:
	return preload("res://scripts/ui/packed_ui_data.gd").load_web(PATH,valid)
static func css_scale(control: Control) -> Vector2:
	var metrics := Metrics.measure(control)
	if not Metrics.valid(metrics): return Vector2.ONE
	var window := control.get_window()
	var physical: Vector2 = metrics.visible_css
	if window != control.get_tree().root:
		physical = Vector2(window.size)
		if control.get_tree().root.gui_embed_subwindows and not window.force_native: physical *= metrics.css_per_local_unit
	var logical: Vector2 = window.get_visible_rect().size
	if logical.x <= 0 or logical.y <= 0: return Vector2.ONE
	return (control.get_global_transform_with_canvas().get_scale()*physical/logical).abs()
func _ready() -> void:
	config = load_config()
	set_process(false)
	get_tree().node_added.connect(register)
	get_tree().root.size_changed.connect(refit)
	for node: Node in host.find_children("*","Button",true,false): register(node)

func _exit_tree() -> void:
	if get_tree().node_added.is_connected(register): get_tree().node_added.disconnect(register)
	if get_tree().root.size_changed.is_connected(refit): get_tree().root.size_changed.disconnect(refit)
	_queued.clear()
	_buttons.clear()
	set_process(false)

func register(node: Node) -> void:
	if not node is Button or not is_instance_valid(host) or host.is_queued_for_deletion() or not host.is_ancestor_of(node): return
	var id := node.get_instance_id()
	_buttons[id] = true
	var changed := queue_fit.bind(id)
	if not node.resized.is_connected(changed): node.resized.connect(changed)
	if not node.visibility_changed.is_connected(changed): node.visibility_changed.connect(changed)
	var exiting := _forget.bind(id)
	if not node.tree_exiting.is_connected(exiting): node.tree_exiting.connect(exiting,CONNECT_ONE_SHOT)
	queue_fit(id)

func _forget(id: int) -> void:
	_buttons.erase(id)
	_queued.erase(id)

func refit() -> void:
	for id: int in _buttons: queue_fit(id)

func queue_fit(id: int) -> void:
	if not _buttons.has(id) or _queued.has(id) or is_queued_for_deletion(): return
	_queued[id] = true
	set_process(true)

func _process(_delta: float) -> void:
	# Resize and visibility signals can fire while a dialog is releasing children.
	# Resolve the live controls on the next frame, outside the signal callback.
	set_process(false)
	var pending := _queued.keys()
	_queued.clear()
	for id: int in pending:
		if not _buttons.has(id) or not is_instance_id_valid(id): continue
		var button := instance_from_id(id) as Button
		if button != null and button.is_inside_tree() and not button.is_queued_for_deletion():
			fit(button)

func fit(button: Button) -> void:
	if config.is_empty(): return
	if not button.is_visible_in_tree(): return
	button.clip_text = false
	button.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	for state: String in ["normal","hover","pressed","disabled"]:
		var padding_style := button.get_theme_stylebox(state)
		if padding_style != null:
			padding_style.content_margin_left = maxf(padding_style.content_margin_left,float(config.horizontal_padding))
			padding_style.content_margin_right = maxf(padding_style.content_margin_right,float(config.horizontal_padding))
			padding_style.content_margin_top = maxf(padding_style.content_margin_top,float(config.vertical_padding))
			padding_style.content_margin_bottom = maxf(padding_style.content_margin_bottom,float(config.vertical_padding))
	if not button.has_meta("r4_requested_font"):
		button.set_meta("r4_requested_font",button.get_theme_font_size("font_size"))
		button.set_meta("r4_requested_minimum",button.custom_minimum_size)
	var physical := css_scale(button)
	if physical.x <= 0 or physical.y <= 0: return
	if physical.y < float(config.layout_ready_scale):
		return
	var original: Vector2 = button.get_meta("r4_requested_minimum")
	var font_size := maxi(int(button.get_meta("r4_requested_font")),ceili(float(config.button_font)/physical.y))
	if not button.has_theme_font_size_override("font_size") or button.get_theme_font_size("font_size") != font_size:
		button.add_theme_font_size_override("font_size",font_size)
	if button.text.is_empty():
		# Image buttons keep the current height supplied by their responsive layout.
		button.custom_minimum_size.y = maxf(button.custom_minimum_size.y,float(config.button_height)/physical.y)
		return
	button.custom_minimum_size.y = maxf(original.y,float(config.button_height)/physical.y)
	if button.get_meta("r4_chrome",false): return
	button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var style := button.get_theme_stylebox("normal")
	var padding := style.get_minimum_size() if style != null else Vector2(config.horizontal_padding*2,config.vertical_padding*2)
	var icon_width := float(button.icon.get_width())+float(config.horizontal_padding) if button.icon != null else 0.0
	var natural_width := button.get_theme_font("font").get_string_size(button.text,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x
	var minimum_width: float = minf(natural_width,float(font_size)*float(config.wrap_characters))+padding.x+icon_width
	button.custom_minimum_size.x = maxf(original.x,minimum_width)
	var width := maxf(1,button.size.x-padding.x)
	if button.icon != null: width = maxf(1,width-button.icon.get_width()-float(config.horizontal_padding))
	var text_size := button.get_theme_font("font").get_multiline_string_size(button.text,HORIZONTAL_ALIGNMENT_LEFT,width,font_size)
	button.custom_minimum_size.y = maxf(maxf(original.y,float(config.button_height)/physical.y),text_size.y+padding.y)
