extends "res://scripts/ui/modal_panel.gd"
signal confirmed
signal canceled

var dialog_text := "":
	set(value):
		dialog_text = value
		if is_instance_valid(_message): _message.text = value
var ok_button_text := "":
	set(value):
		ok_button_text = value
		if is_instance_valid(_ok): _ok.text = value
var cancel_button_text := "":
	set(value):
		cancel_button_text = value
		if is_instance_valid(_cancel): _cancel.text = value

var _message: Label
var _ok: Button
var _cancel: Button

func _ready() -> void:
	super._ready()
	var stack := VBoxContainer.new()
	_Units.constant(stack,"separation",float(_UI.Style.load_config().metrics.gap))
	mount(stack)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stack.add_child(scroll)
	_message = _UI.label(dialog_text)
	_message.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_message)
	var actions := HBoxContainer.new()
	stack.add_child(actions)
	_cancel = _UI.button(cancel_button_text,func(): canceled.emit())
	_cancel.name = "CancelModal"
	actions.add_child(_cancel)
	_ok = _UI.button(ok_button_text,func(): confirmed.emit(),"primary")
	_ok.name = "ConfirmModal"
	actions.add_child(_ok)
	for button: Button in [_cancel,_ok]:
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	close_requested.connect(func(): canceled.emit())
	confirmed.connect(hide)
	canceled.connect(hide)

func get_ok_button() -> Button:
	return _ok

func get_cancel_button() -> Button:
	return _cancel
