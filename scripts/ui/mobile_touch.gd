extends Node
## Touch uses Godot's normal GUI press/release path. A drag moves scrollbars
## directly so a button with MOUSE_FILTER_STOP can still start a scroll.
const Config = preload("res://scripts/ui/responsive_config.gd")
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const UI = preload("res://scripts/ui/ui_kit.gd")
const Units = preload("res://scripts/ui/ui_units.gd")

var _config := Config.load_config()
var _target: Control
var _start := Vector2.ZERO
var _last := Vector2.ZERO
var _css := Vector2.ONE
var _hold_timer: Timer
var _hint_candidate := ""
var _down := false
var _dragged := false
var _hint: PanelContainer
var _hint_text: Label

func _ready() -> void:
	if _config.is_empty(): return
	_hold_timer = Timer.new()
	_hold_timer.one_shot = true
	_hold_timer.wait_time = float(_config.compact.hold_seconds)
	_hold_timer.timeout.connect(_hold_hint)
	add_child(_hold_timer)

func _input(event: InputEvent) -> void:
	if _config.is_empty() or not event is InputEventMouse: return
	if event is InputEventMouseButton and event.pressed and is_instance_valid(_hint):
		_hint.hide()
	if event.device != InputEvent.DEVICE_ID_EMULATION: return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed: _start_touch(event.position)
		else:
			if _dragged and _down: get_viewport().set_input_as_handled()
			_down = false
			_target = null
			_hold_timer.stop()
	elif event is InputEventMouseMotion and _down:
		_move_touch(event.position)
		get_viewport().set_input_as_handled()

func _start_touch(position: Vector2) -> void:
	_target = get_viewport().gui_get_hovered_control()
	_start = position
	_last = position
	_css = Metrics.measure(self).get("css_per_local_unit",Vector2.ONE)
	_down = not is_instance_valid(_target) or not _target.get_meta("touch_gesture_surface",false)
	_dragged = false
	if not _down: return
	var node := _target
	while is_instance_valid(node):
		var message := node.get_tooltip(node.get_global_transform_with_canvas().affine_inverse()*position)
		if not message.is_empty():
			_hint_candidate = message
			_hold_timer.start()
			break
		node = node.get_parent_control()

func _move_touch(position: Vector2) -> void:
	if not _dragged:
		var distance := ((position-_start)*_css).length()
		if distance <= float(_config.compact.drag_threshold): return
		_dragged = true
		_hold_timer.stop()
		_cancel_button()
	var delta := position-_last
	_last = position
	var horizontal := absf(delta.x*_css.x) > absf(delta.y*_css.y)
	var node := _target
	while is_instance_valid(node):
		var bar: ScrollBar
		if node is ScrollContainer:
			bar = node.get_h_scroll_bar() if horizontal else node.get_v_scroll_bar()
		elif node is RichTextLabel and not horizontal:
			bar = node.get_v_scroll_bar()
		if is_instance_valid(bar) and bar.max_value > bar.min_value+bar.page:
			var offset := delta.x if horizontal else delta.y
			var previous := bar.value
			bar.value -= offset
			if bar.value != previous: return
		node = node.get_parent_control()

func _cancel_button() -> void:
	var node := _target
	while is_instance_valid(node):
		if node is BaseButton:
			node.notification(Control.NOTIFICATION_SCROLL_BEGIN)
			return
		node = node.get_parent_control()

func _hold_hint() -> void:
	if not _down or _dragged or not is_instance_valid(_target) or not _target.is_visible_in_tree(): return
	_cancel_button()
	if not is_instance_valid(_hint):
		var layer := CanvasLayer.new()
		layer.layer = int(_config.overlay_z)
		add_child(layer)
		_hint = UI.panel("smalltag","cream")
		_hint.name = "TouchHint"
		_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
		layer.add_child(_hint)
		var margin := UI.margin(int(_config.compact.gap))
		margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_hint.add_child(margin)
		_hint_text = UI.label("",int(_config.ui_scale.minimum_text_css))
		margin.add_child(_hint_text)
	var gap := Vector2.ONE*float(_config.compact.gap)/_css
	var surface := get_viewport().get_visible_rect().size
	_hint_text.text = _hint_candidate
	Units.ensure_tree(_hint)
	_hint.custom_minimum_size.x = minf(float(_config.compact.hint_width)/_css.x,surface.x-gap.x*2)
	_hint.reset_size()
	_hint.position = (_start+gap).clamp(gap,(surface-_hint.size-gap).max(gap))
	_hint.show()
