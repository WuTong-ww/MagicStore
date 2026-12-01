class_name MidnightUI
extends RefCounted

const Palette = preload("res://scripts/ui/palette.gd")
const Fonts = preload("res://scripts/ui/font_policy.gd")
const Style = preload("res://scripts/ui/style_config.gd")
const Materials = preload("res://scripts/ui/panel_materials.gd")
const Units = preload("res://scripts/ui/ui_units.gd")
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Responsive = preload("res://scripts/ui/responsive_config.gd")
static var GOLD := Palette.PAPER_ACCENT
static var MUTED := Palette.MUTED

static func label(text: String, size: int = 18, color: Color = Color.TRANSPARENT) -> Label:
	var node := Label.new()
	node.text = text
	if size >= 24:
		node.theme_type_variation = "Title"
	Units.font(node,"font_size",size)
	node.add_theme_color_override("font_color", Palette.INK if color == Color.TRANSPARENT else color)
	if Fonts.composite() != null:
		node.add_theme_font_override("font",Fonts.composite())
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	node.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return node

static func button(text: String, callback: Callable, role: String = "secondary") -> Button:
	var node := Button.new()
	node.text = text
	node.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	node.focus_mode = Control.FOCUS_ALL
	node.clip_text = false
	node.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	node.theme_type_variation = "WaxButton" if role == "primary" else "PaperButton"
	var style := Style.load_config()
	if not style.is_empty(): Units.minimum(node,Vector2(0,style.metrics.minimum_button_height))
	var readable := preload("res://scripts/ui/readability.gd").load_config()
	if not readable.is_empty():
		Units.minimum(node,Vector2(0,maxf(float(style.get("metrics",{}).get("minimum_button_height",0)),float(readable.button_height))))
		Units.font(node,"font_size",int(readable.button_font))
	if Fonts.composite() != null: node.add_theme_font_override("font",Fonts.composite())
	Materials.apply_button(node,"wax" if role == "primary" else "paper_tag")
	node.pressed.connect(callback)
	node.pressed.connect(func():
		if node.is_inside_tree():
			var audio := node.get_tree().root.find_child("ShopAudio",true,false)
			if audio != null:
				audio.play_ui(str(node.get_meta("material_audio_key","click"))))
	return node

static func explain_disabled(button: Button, feedback: Callable) -> void:
	button.gui_input.connect(func(event: InputEvent) -> void:
		if not button.disabled or str(button.get_meta("disabled_reason","")).is_empty():
			return
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			button.set_meta("disabled_press_origin",event.global_position)
			return
		if not event is InputEventMouse or not button.has_meta("disabled_press_origin"):
			return
		var started: Vector2 = button.get_meta("disabled_press_origin")
		var scale: Vector2 = Metrics.measure(button).get("css_per_local_unit",Vector2.ONE)
		var distance: float = ((event.global_position-started)*scale).length()
		var threshold := float(Responsive.load_config().get("compact",{}).get("drag_threshold",0))
		if distance > threshold:
			button.remove_meta("disabled_press_origin")
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			button.remove_meta("disabled_press_origin")
			if Rect2(Vector2.ZERO,button.size).has_point(event.position):
				feedback.call(str(button.get_meta("disabled_reason"))))

static func set_disabled_reason(button: Button, reason: String) -> void:
	button.set_meta("disabled_reason",reason)
	button.tooltip_text = reason

static func panel(role: String = "paper", variant: String = "") -> PanelContainer:
	var node := PanelContainer.new()
	if ResourceLoader.exists("res://themes/paper.tres"):
		node.theme = load("res://themes/paper.tres")
	Materials.apply_panel(node,role,variant)
	return node

static func paper_dialog_theme(source: Theme) -> Theme:
	var base := Units.design_theme(source if source != null else load("res://themes/paper.tres") as Theme)
	var local := base.duplicate() as Theme
	var style := Style.load_config()
	for type: String in ["ItemList","Tree","TabContainer"]:
		local.set_stylebox("panel",type,StyleBoxEmpty.new())
	for type: String in ["LineEdit","TextEdit"]:
		var previous: StyleBox = base.get_stylebox("normal",type)
		var empty := StyleBoxEmpty.new()
		for side: int in [SIDE_LEFT,SIDE_TOP,SIDE_RIGHT,SIDE_BOTTOM]:
			empty.set_content_margin(side,previous.get_margin(side))
		local.set_stylebox("normal",type,empty)
		local.set_stylebox("read_only",type,empty)
		local.set_stylebox("focus",type,_paper_focus(style))
	for type: String in ["ItemList","Tree"]:
		local.set_stylebox("focus",type,_paper_focus(style))
		var selected := StyleBoxFlat.new()
		selected.bg_color = Color(style.colors.paper_hover)
		local.set_stylebox("selected",type,selected)
		local.set_stylebox("selected_focus",type,selected)
	return local

static func _paper_focus(style: Dictionary) -> StyleBoxFlat:
	var focus := StyleBoxFlat.new()
	focus.bg_color = Color.TRANSPARENT
	focus.border_color = Color(style.colors.night)
	focus.set_border_width(SIDE_BOTTOM,int(style.metrics.border_width))
	return focus

static func paper_heading(text: String) -> VBoxContainer:
	var box := VBoxContainer.new()
	var style := Style.load_config()
	if style.is_empty(): return box
	box.add_theme_constant_override("separation",int(style.metrics.gap))
	var heading := label(text,int(style.metrics.dialogue_size),Color(style.colors.ink))
	var font_config := Fonts.load_config()
	if not font_config.is_empty() and ResourceLoader.exists(font_config.regular):
		heading.add_theme_font_override("font",load(str(font_config.regular)) as Font)
	box.add_child(heading)
	box.add_child(Materials.make_divider())
	return box

static func image(path: String) -> TextureRect:
	var node := TextureRect.new()
	node.texture = load(path)
	node.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	node.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return node

static func rich() -> RichTextLabel:
	var node := RichTextLabel.new()
	var style := Style.load_config()
	if not style.is_empty():
		for slot: String in ["normal_font_size","bold_font_size","italics_font_size","bold_italics_font_size","mono_font_size"]:
			Units.font(node,slot,float(style.metrics.font_size))
	if Fonts.composite() != null:
		for slot: String in ["normal_font","bold_font","italics_font","bold_italics_font","mono_font"]:
			node.add_theme_font_override(slot,Fonts.composite())
	node.bbcode_enabled = false
	node.selection_enabled = true
	node.scroll_following = true
	node.size_flags_vertical = Control.SIZE_EXPAND_FILL
	return node

static func margin(amount: int = 18) -> MarginContainer:
	var node := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		Units.constant(node,"margin_"+side,amount,0 if side in ["left","right"] else 1)
	return node
