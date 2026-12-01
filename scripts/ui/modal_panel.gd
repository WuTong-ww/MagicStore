extends Panel
## A paper dialog in the root canvas. The shared host supplies its dimmer and input order.
signal close_requested

const _UI = preload("res://scripts/ui/ui_kit.gd")
const _Units = preload("res://scripts/ui/ui_units.gd")
const _Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const _Layout = preload("res://scripts/ui/responsive_layout.gd")
const _Responsive = preload("res://scripts/ui/responsive_config.gd")

var title := "":
	set(value):
		title = value
		if is_instance_valid(_title_label):
			_title_label.text = title
var design_size := Vector2.ZERO
var paper_role := "dialogue"
var top_inset_from: Control
var content_root: Control
var paper_close: Button
var _title_label: Label
var _paper_margin: MarginContainer
var _fit_scroll: ScrollContainer
var _fit_body: Control
var _content_min_height := 0.0
var _content_fit_queued := false
var _header_right_spacer: Control
var _previous_focus: WeakRef

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	add_theme_stylebox_override("panel",StyleBoxEmpty.new())
	var background := Panel.new()
	background.name = "PaperWindowBackground"
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	background.set_meta("material_fixed_layout",true)
	_UI.Materials.apply_panel(background,paper_role)
	mount(background,self)
	var style := _UI.Style.load_config()
	var margin := _UI.margin(int(style.metrics.gap))
	_paper_margin = margin
	for side: String in ["left","right"]:
		_Units.constant(margin,"margin_"+side,float(_Responsive.load_config().safe_margin),0)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mount(margin,self)
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_Units.constant(column,"separation",float(style.metrics.gap))
	margin.add_child(column)
	var header := HBoxContainer.new()
	header.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(header)
	_title_label = _UI.label(title,int(style.metrics.dialogue_size),_UI.Palette.INK)
	_title_label.name = "ModalTitle"
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(_title_label)
	var compact: Dictionary = _Responsive.load_config().compact
	paper_close = _UI.button(str(compact.copy.close),func(): close_requested.emit())
	paper_close.name = "CloseModal"
	_Units.minimum(paper_close,Vector2.ONE*float(compact.tap_target))
	header.add_child(paper_close)
	_header_right_spacer = Control.new()
	_header_right_spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	header.add_child(_header_right_spacer)
	content_root = Control.new()
	content_root.name = "ModalContent"
	content_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content_root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(content_root)
	visibility_changed.connect(_restore_focus)

func mount(control: Control, parent: Control = null) -> void:
	var target := content_root if parent == null else parent
	target.add_child(control)
	control.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func scroll_column(scroll_name: String, parent: VBoxContainer = null) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.name = scroll_name
	scroll.follow_focus = true
	if parent == null:
		mount(scroll)
	else:
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		parent.add_child(scroll)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(column)
	return column

func fit_to_content(scroll: ScrollContainer, body: Control, minimum_height: float, side_padding: float) -> void:
	_fit_scroll = scroll
	_fit_body = body
	_content_min_height = minimum_height
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE
	for side: String in ["left","right"]:
		_Units.constant(_paper_margin,"margin_"+side,side_padding,0)
	if not body.minimum_size_changed.is_connected(_queue_content_fit):
		body.minimum_size_changed.connect(_queue_content_fit)

func _queue_content_fit() -> void:
	if not visible or _content_fit_queued: return
	_content_fit_queued = true
	_refit_content.call_deferred()

func _refit_content() -> void:
	_content_fit_queued = false
	if visible: fit()

func present() -> void:
	if not visible:
		var focused := get_viewport().gui_get_focus_owner()
		_previous_focus = weakref(focused) if is_instance_valid(focused) else null
	get_parent().move_child(self,-1)
	fit()
	show()
	paper_close.grab_focus()

func fit() -> void:
	var metrics := _Metrics.measure(self)
	if not _Metrics.valid(metrics): return
	var margin := _Units.css(self,float(_Responsive.load_config().safe_margin))
	margin = minf(margin,minf(metrics.visible_css.x,metrics.visible_css.y)*0.25)
	var compact: bool = metrics.compact
	var content_sized := is_instance_valid(_fit_body) and is_instance_valid(_fit_scroll)
	var fullscreen := compact and not content_sized
	var available := _Layout.safe_box(metrics,0.0 if fullscreen else margin)
	if not compact and is_instance_valid(top_inset_from) and top_inset_from.is_visible_in_tree():
		var bottom := available.end.y
		available.position.y = minf(bottom-1.0,maxf(available.position.y,_Metrics.css_rect(top_inset_from,metrics).end.y))
		available.size.y = bottom-available.position.y
	var preferred := _Units.css_vector(self,design_size)
	if content_sized:
		var scroll_layout := _fit_scroll.get_parent() as VBoxContainer
		var outer_height := _paper_margin.get_combined_minimum_size().y
		var footer_height := scroll_layout.get_combined_minimum_size().y-_fit_scroll.get_combined_minimum_size().y
		var content_height := (outer_height+footer_height+_fit_body.get_combined_minimum_size().y)*float(metrics.css_per_local_unit.y)
		var minimum_height := minf(_Units.css(self,_content_min_height),preferred.y)
		preferred.y = clampf(ceilf(content_height),minimum_height,preferred.y)
	var layout := _Layout.fit_minimum(preferred,available,metrics,Vector2(0.5,0.5),fullscreen)
	if not _Layout.apply(self,layout): return
	var bounds: Rect2 = layout.css_bounds
	var reserved: Vector2 = metrics.get("top_right_control",Vector2.ZERO)
	var width_css := maxf(0.0,bounds.end.x-(metrics.visible_css.x-reserved.x)) if reserved.y > bounds.position.y else 0.0
	_header_right_spacer.custom_minimum_size.x = width_css/metrics.css_per_local_unit.x
	_Units.ensure_tree(self)

func cycle_focus(backwards: bool) -> void:
	var choices: Array[Control] = []
	for node: Node in find_children("*","Control",true,false):
		if node.is_visible_in_tree() and node.focus_mode == Control.FOCUS_ALL and (not node is BaseButton or not node.disabled):
			choices.append(node)
	if choices.is_empty(): return
	var index := choices.find(get_viewport().gui_get_focus_owner())
	choices[posmod(index+(-1 if backwards else 1),choices.size())].grab_focus()

func _restore_focus() -> void:
	if visible or _previous_focus == null: return
	var focused := _previous_focus.get_ref() as Control
	_previous_focus = null
	if is_instance_valid(focused) and focused.is_visible_in_tree(): focused.grab_focus()
