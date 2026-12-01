extends MarginContainer
## This page only receives committed public prose. Writes belong to its host.
signal new_game_requested
signal return_title_requested
const UI = preload("res://scripts/ui/ui_kit.gd")
const Units = preload("res://scripts/ui/ui_units.gd")
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Summary = preload("res://scripts/story/ending_summary.gd")
const Lamp = preload("res://scripts/ui/ending_lamp.gd")
var config: Dictionary = {}
var public_view: Dictionary = {}
var _column: VBoxContainer
var _reading: VBoxContainer
var _compact_reading: ScrollContainer
var _epilogues: ScrollContainer
var _labels: Array[Dictionary] = []
var _buttons: Array[Button] = []
var _lamps: Array[Control] = []
var _boxes: Array[BoxContainer] = []

func _init() -> void:
	name = "EndingPage"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	resized.connect(_layout)

func setup(view: Dictionary) -> void:
	public_view = view.duplicate(true)
	config = Summary.load_config()
	_labels.clear()
	_buttons.clear()
	_lamps.clear()
	_boxes.clear()
	_compact_reading = null
	_epilogues = null
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	if config.is_empty(): return
	_column = _box()
	add_child(_column)
	_reading = _box()
	_reading.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_column.add_child(_reading)
	var complete: bool = view.get("status")=="complete"
	if complete:
		var heading := _text(str(view.get("title","")),"title_font","EndingTitle")
		heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_reading.add_child(heading)
	_reading.add_child(_text(str(view.get("text","")),"body_font","RevealedEndingText"))
	if complete:
		_reading.add_child(_text(str(view.get("closing_text","")),"body_font","EndingClosing"))
		_add_lights(view.get("lights",{}))
		_reading.add_child(_text(str(config.copy.epilogues_heading),"small_font","EndingEpiloguesHeading",true))
		_add_epilogues(view.get("epilogues",[]))
		_compact_reading = ScrollContainer.new()
		_compact_reading.name = "EndingCompactReading"
		_compact_reading.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		_compact_reading.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_compact_reading.hide()
		_column.add_child(_compact_reading)
		var actions := HBoxContainer.new()
		actions.name = "EndingActions"
		_boxes.append(actions)
		_column.add_child(actions)
		_add_button(actions,str(config.copy.new_game),"EndingNewGame",func(): new_game_requested.emit())
		_add_button(actions,str(config.copy.return_title),"EndingReturnTitle",func(): return_title_requested.emit())
	_layout()
	_layout.call_deferred()

func _box() -> VBoxContainer:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_boxes.append(box)
	return box

func _text(value: String, role: String, node_name: String, muted: bool = false) -> Label:
	var label := UI.label(value,int(config.layout[role]),Color(config.colors.muted if muted else config.colors.ink))
	label.name = node_name
	label.custom_minimum_size.x = 0
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_labels.append({"node":label,"role":role})
	return label

func _add_button(parent: HBoxContainer, text: String, node_name: String, callback: Callable) -> void:
	var button := UI.button(text,callback,"primary" if _buttons.is_empty() else "secondary")
	button.name = node_name
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	button.custom_minimum_size.x = 0
	parent.add_child(button)
	_buttons.append(button)

func _add_lights(lights: Dictionary) -> void:
	var header := HBoxContainer.new()
	_boxes.append(header)
	header.add_child(_text(str(config.copy.lights_heading),"small_font","EndingLightsHeading",true))
	var score := _text(str(config.copy.lights_score).format({"count":lights.get("total",0),"maximum":lights.get("maximum",0)}),"small_font","EndingLightsScore",true)
	score.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	header.add_child(score)
	_reading.add_child(header)
	var row := HBoxContainer.new()
	row.name = "EndingLamps"
	_boxes.append(row)
	_reading.add_child(row)
	for index: int in range(lights.get("cases",[]).size()):
		var case: Dictionary = lights.cases[index]
		var entry := _box()
		row.add_child(entry)
		var lamp := Lamp.new()
		lamp.name = "EndingLamp_"+str(index)
		lamp.brightness = float(case.get("brightness",0))
		lamp.colors = config.colors
		lamp.set_meta("stars",int(case.get("stars",0)))
		lamp.mouse_filter = Control.MOUSE_FILTER_IGNORE
		lamp.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		entry.add_child(lamp)
		_lamps.append(lamp)
		var label := _text(str(case.get("name","")),"small_font","EndingCaseName_"+str(index),true)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		entry.add_child(label)

func _add_epilogues(rows: Array) -> void:
	_epilogues = ScrollContainer.new()
	_epilogues.name = "EndingEpilogues"
	_epilogues.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_epilogues.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_reading.add_child(_epilogues)
	var content := _box()
	_epilogues.add_child(content)
	for index: int in range(rows.size()):
		var row: Dictionary = rows[index]
		var entry := _box()
		content.add_child(entry)
		entry.add_child(_text(str(row.get("name","")),"small_font","EndingGuest_"+str(index),true))
		entry.add_child(_text(str(row.get("text","")),"body_font","EndingEpilogue_"+str(index)))

func _metric(key: String, compact: bool) -> int:
	return int(config.layout.get("compact_"+key,config.layout[key]) if compact else config.layout[key])

func _set_compact_reading(compact: bool) -> void:
	if not is_instance_valid(_compact_reading) or _compact_reading.visible == compact: return
	_compact_reading.visible = compact
	_reading.reparent(_compact_reading if compact else _column,false)
	_epilogues.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED if compact else ScrollContainer.SCROLL_MODE_AUTO
	if not compact: _column.move_child(_reading,0)

func _layout() -> void:
	if config.is_empty() or not is_instance_valid(_column): return
	var mobile: bool = Metrics.measure(self).get("compact",false)
	_set_compact_reading(mobile)
	var compact_limit := Units.vector(self,Vector2(config.layout.compact_width,config.layout.compact_height))
	var compact := mobile or size.x<compact_limit.x or size.y<compact_limit.y
	for side: String in ["left","right","top","bottom"]:
		Units.constant(self,"margin_"+side,_metric("padding",compact),0 if side in ["left","right"] else 1)
	for box: BoxContainer in _boxes:
		Units.constant(box,"separation",_metric("gap",compact),0 if box is HBoxContainer else 1)
	for descriptor: Dictionary in _labels:
		Units.font(descriptor.node,"font_size",_metric(str(descriptor.role),compact))
	for button: Button in _buttons:
		Units.font(button,"font_size",_metric("button_font",compact))
		Units.minimum(button,Vector2(0,_metric("button_height",compact)))
	if is_instance_valid(_epilogues):
		Units.minimum(_epilogues,Vector2(0,config.layout.epilogue_min_height))
	for lamp: Control in _lamps:
		Units.minimum(lamp,Vector2(_metric("lamp_width",compact),_metric("lamp_height",compact)))
		lamp.queue_redraw()
