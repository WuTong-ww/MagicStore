extends PanelContainer
## Read-only title paper; the footer never participates in content scrolling.
const UI = preload("res://scripts/ui/ui_kit.gd")
const Fonts = preload("res://scripts/ui/font_policy.gd")
const Materials = preload("res://scripts/ui/panel_materials.gd")
const Units = preload("res://scripts/ui/ui_units.gd")
signal close_requested
var config: Dictionary = {}
var scroll: ScrollContainer
var content: VBoxContainer
var back_button: Button
var style: Dictionary = {}
var _dragging := false

func configure(value: Dictionary) -> void:
	config = value
	style = value.layout.get("credits_style",{
		"heading_size":value.layout.menu_font,"body_size":value.layout.body_font,
		"team_size":value.layout.menu_font,"section_gap":value.layout.gap,
		"line_gap":value.layout.gap,"scroll_step":value.layout.button_height})

func _ready() -> void:
	name = "TitleCredits"
	theme = load("res://themes/paper.tres")
	Materials.apply_panel(self,"paper")
	var margin := UI.margin(int(config.layout.panel_margin))
	add_child(margin)
	var box := VBoxContainer.new()
	Units.constant(box,"separation",float(config.layout.gap))
	margin.add_child(box)
	box.add_child(_label(str(config.copy.credits_title),int(style.heading_size),true,true))
	scroll = ScrollContainer.new()
	scroll.name = "CreditsScroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.focus_mode = Control.FOCUS_ALL
	scroll.gui_input.connect(_on_scroll_input)
	box.add_child(scroll)
	content = VBoxContainer.new()
	content.name = "CreditsSections"
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	Units.constant(content,"separation",float(style.section_gap))
	scroll.add_child(content)
	if not config.copy.has("credits_sections"):
		content.add_child(_label(str(config.copy.credits_body),int(style.body_size),false,false))
	else:
		for section: Dictionary in config.copy.credits_sections:
			var group := VBoxContainer.new()
			group.name = str(section.id).validate_node_name()
			group.mouse_filter = Control.MOUSE_FILTER_IGNORE
			Units.constant(group,"separation",float(style.line_gap))
			content.add_child(group)
			group.add_child(_label(str(section.title),int(style.heading_size),true,true))
			for line: Variant in section.lines:
				if line is Dictionary and not ResourceLoader.exists(str(line.resource)): continue
				var text: String = line.text if line is Dictionary else line
				group.add_child(_label(text,int(style.team_size if section.id == "team" else style.body_size),false,section.id != "licenses"))
	# Leave real paper below the last line, including fractional CSS positions.
	var bottom_space := Control.new()
	bottom_space.mouse_filter = Control.MOUSE_FILTER_IGNORE
	Units.minimum(bottom_space,Vector2(0,float(style.section_gap)))
	content.add_child(bottom_space)
	back_button = UI.button(str(config.copy.cancel),func(): close_requested.emit())
	back_button.name = "CreditsReturn"
	Units.minimum(back_button,Vector2(0,float(config.layout.button_height)))
	box.add_child(back_button)
	Units.ensure_tree(self)

func _label(text: String, font_size: int, heading: bool, centered: bool) -> Label:
	var label := UI.label(text,font_size)
	var body_font: Dictionary = Fonts.load_config()
	label.add_theme_font_override("font",load(str(config.assets.font if heading else body_font.regular)) as Font)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if centered else HORIZONTAL_ALIGNMENT_LEFT
	label.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	label.clip_text = false
	Units.font(label,"font_size",font_size)
	return label

func open() -> void:
	_dragging = false
	scroll.scroll_vertical = 0
	show()
	scroll.grab_focus()

func _input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not event is InputEventKey or not event.pressed: return
	match event.keycode:
		KEY_ESCAPE: close_requested.emit()
		KEY_UP: scroll.scroll_vertical -= roundi(Units.local(self,float(style.scroll_step)))
		KEY_DOWN: scroll.scroll_vertical += roundi(Units.local(self,float(style.scroll_step)))
		KEY_PAGEUP: scroll.scroll_vertical -= int(scroll.size.y)
		KEY_PAGEDOWN: scroll.scroll_vertical += int(scroll.size.y)
		KEY_HOME: scroll.scroll_vertical = 0
		KEY_END: scroll.scroll_vertical = int(scroll.get_v_scroll_bar().max_value)
		_: return
	get_viewport().set_input_as_handled()

func _on_scroll_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
		if _dragging: scroll.grab_focus()
		scroll.accept_event()
	elif event is InputEventMouseMotion and _dragging:
		if event.button_mask & MOUSE_BUTTON_MASK_LEFT:
			scroll.scroll_vertical -= roundi(event.relative.y)
			scroll.accept_event()
		else: _dragging = false
