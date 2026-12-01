extends VBoxContainer
## Pure public-view reader. It has no GameState, save, clock or action access.
const UI = preload("res://scripts/ui/ui_kit.gd")
const StoryUI = preload("res://scripts/ui/story_ui_config.gd")
const Units = preload("res://scripts/ui/ui_units.gd")
signal close_requested
signal page_read_requested(id: String)
const Tabs = preload("res://scripts/ui/note_tabs_config.gd")
var tab_config: Dictionary = {}
var unlock_titles: Dictionary = {}
var config: Dictionary = {}
var page_buttons: HFlowContainer
var page_title: Label
var progress_label: Label
var body: RichTextLabel
var ending_label: RichTextLabel
var close_button: Button
var _rows: Array[Dictionary] = []
var _selected_id := ""
var _identity := ""
var _enabled := false
var _ending: Dictionary = {}

func _ready() -> void:
	config = StoryUI.load_config()
	tab_config = Tabs.load_config()
	unlock_titles = Tabs.unlock_titles()
	if config.is_empty():
		hide()
		return
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	clip_contents = true
	Units.constant(self,"separation",float(config.layout.gap))
	var heading := UI.label(config.copy.heading,int(config.layout.heading_font))
	add_child(heading)
	Units.font(heading,"font_size",float(config.layout.heading_font))
	progress_label = UI.label("",int(config.layout.small_font),UI.MUTED)
	add_child(progress_label)
	Units.font(progress_label,"font_size",float(config.layout.small_font))
	page_buttons = HFlowContainer.new()
	page_buttons.name = "StoryNotePages"
	Units.constant(page_buttons,"separation",float(config.layout.gap))
	add_child(page_buttons)
	page_title = UI.label("",int(config.layout.body_font))
	page_title.name = "StoryNoteTitle"
	add_child(page_title)
	Units.font(page_title,"font_size",float(config.layout.body_font))
	body = UI.rich()
	body.name = "StoryNoteBody"
	body.bbcode_enabled = false
	body.scroll_following = false
	add_child(body)
	Units.minimum(body,Vector2(0,float(config.layout.body_minimum_height)))
	Units.font(body,"normal_font_size",float(config.layout.body_font))
	ending_label = UI.rich()
	ending_label.name = "StoryEndingPublicText"
	ending_label.bbcode_enabled = false
	ending_label.scroll_following = false
	ending_label.fit_content = true
	ending_label.size_flags_vertical = Control.SIZE_FILL
	add_child(ending_label)
	Units.minimum(ending_label,Vector2(0,float(config.layout.ending_minimum_height)))
	Units.font(ending_label,"normal_font_size",float(config.layout.body_font))
	close_button = UI.button(config.copy.close,func(): close_requested.emit())
	close_button.name = "CloseStoryNotes"
	add_child(close_button)
	Units.minimum(close_button,Vector2(0,float(config.layout.button_height)))
	_refresh()
	visibility_changed.connect(_request_read)
	resized.connect(_fit_body_typography)
	visibility_changed.connect(_fit_body_typography)

var _manage_visibility := true

func available() -> bool:
	return _enabled and not config.is_empty()

func set_view(value: Dictionary, identity: String = "", manage_visibility: bool = true) -> void:
	_manage_visibility = manage_visibility
	if identity != _identity:
		_identity = identity
		_selected_id = ""
		if is_instance_valid(body):
			body.text = ""
		if is_instance_valid(ending_label):
			ending_label.text = ""
	_enabled = bool(value.get("enabled",false))
	_rows.clear()
	var rows: Variant = value.get("notes",[])
	if rows is Array:
		for supplied: Variant in rows:
			if not supplied is Dictionary or not supplied.get("id") is String or not (supplied.get("page_number") is int or supplied.get("page_number") is float):
				continue
			var page := float(supplied.page_number)
			if not is_finite(page) or page <= 0 or page != floor(page):
				continue
			var row := {"id":str(supplied.id),"page_number":int(page),"unlocked":bool(supplied.get("unlocked",false)),"read":bool(supplied.get("read",false))}
			# Locked text is never kept in this component, even if incorrectly supplied.
			if row.unlocked:
				if supplied.get("title") is String: row["title"] = str(supplied.title)
				if supplied.get("text") is String: row["text"] = str(supplied.text)
			_rows.append(row)
	_rows.sort_custom(func(a: Dictionary,b: Dictionary) -> bool: return int(a.page_number)<int(b.page_number))
	_ending = value.get("ending",{}).duplicate(true) if value.get("ending") is Dictionary else {}
	if is_node_ready():
		_refresh()

func select_page(id: String) -> void:
	if not _rows.any(func(row: Dictionary) -> bool: return row.id == id and row.unlocked): return
	_selected_id = id
	if is_node_ready():
		_render_page()

func _refresh() -> void:
	if not is_instance_valid(body):
		return
	if _manage_visibility: visible = available()
	for child: Node in page_buttons.get_children():
		page_buttons.remove_child(child)
		child.queue_free()
	if not available():
		body.text = ""
		page_title.text = ""
		ending_label.text = ""
		ending_label.hide()
		return
	for row: Dictionary in _rows:
		var button := UI.button(str(config.copy.page_number).format({"number":int(row.page_number)}),select_page.bind(str(row.id)))
		button.name = "StoryNotePage_"+str(row.page_number)
		page_buttons.add_child(button)
		Units.minimum(button,Vector2(config.layout.page_number_minimum_width,config.layout.button_height))
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.disabled = not row.unlocked
		button.set_meta("note_id",row.id)
		button.toggle_mode = true
		if button.disabled:
			UI.explain_disabled(button,_update_progress)
			UI.set_disabled_reason(button,str(tab_config.get("locked_hint",config.copy.locked)).format({"title":unlock_titles.get(row.id,tab_config.get("unknown_case",""))}))
		if not tab_config.is_empty():
			Units.minimum(button,Vector2(config.layout.page_number_minimum_width,tab_config.height))
			Units.font(button,"font_size",float(tab_config.font_size))
			if not row.unlocked:
				button.modulate = Color(tab_config.locked_color)
				button.text = "    "+button.text
				var lock := Control.new()
				lock.name = "NoteLock"
				lock.mouse_filter = Control.MOUSE_FILTER_IGNORE
				button.add_child(lock)
				lock.position = Units.vector(lock,Vector2.ONE*float(tab_config.gap))
				Units.minimum(lock,Vector2.ONE*float(tab_config.lock_size))
				lock.draw.connect(func():
					var side := Units.local(lock,float(tab_config.lock_size))
					var color := Color(tab_config.lock_color)
					lock.draw_arc(Vector2(side*0.5,side*0.45),side*0.25,PI,TAU,16,color,Units.local(lock,2),true)
					lock.draw_rect(Rect2(side*0.15,side*0.4,side*0.7,side*0.55),color,false,Units.local(lock,2)))
			var dot := Control.new()
			dot.name = "NoteUnreadDot"
			dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
			dot.visible = row.unlocked and not row.read
			button.add_child(dot)
			dot.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
			dot.position = Units.vector(dot,Vector2(-float(tab_config.dot_inset),float(tab_config.dot_inset)))
			dot.draw.connect(func(): dot.draw_circle(Vector2.ZERO,Units.local(dot,float(tab_config.dot_radius)),Color(tab_config.dot_color)))
	ending_label.visible = bool(_ending.get("has_ending",false)) and _ending.get("text") is String and not str(_ending.text).is_empty()
	ending_label.text = str(_ending.get("text","")) if ending_label.visible else ""
	if ending_label.visible and _ending.get("status") == "complete" and _ending.get("title") is String and not str(_ending.title).is_empty():
		ending_label.text = str(_ending.title)+str(config.copy.line_separator)+ending_label.text
	if not _rows.any(func(row: Dictionary) -> bool: return row.id == _selected_id):
		var open: Array = _rows.filter(func(row: Dictionary) -> bool: return row.unlocked)
		_selected_id = str(open[0].id) if not open.is_empty() else (str(_rows[0].id) if not _rows.is_empty() else "")
	_render_page()

func _update_progress(locked_reason: String = "") -> void:
	progress_label.text = str(config.copy.progress).format({"count":_rows.filter(func(row: Dictionary) -> bool: return row.unlocked).size(),"total":int(config.note_count)})
	if not locked_reason.is_empty():
		progress_label.text += " · "+locked_reason

func _render_page() -> void:
	_update_progress()
	for button: Button in page_buttons.get_children():
		var selected: bool = str(button.get_meta("note_id","")) == _selected_id and not button.disabled
		button.set_pressed_no_signal(selected)
		button.set_meta("current_page",selected)
		if not button.disabled: button.modulate = Color(tab_config.get("current_color","#FFFFFF")) if selected else Color.WHITE
	var found: Array = _rows.filter(func(row: Dictionary) -> bool: return row.id == _selected_id)
	if found.is_empty():
		page_title.text = ""
		body.text = str(config.copy.empty)
		return
	var row: Dictionary = found[0]
	var generic := str(config.copy.page_number).format({"number":int(row.page_number)})
	page_title.text = str(row.get("title",generic)) if row.unlocked else generic
	body.text = str(row.get("text",config.copy.empty)) if row.unlocked else str(config.copy.locked)
	body.scroll_to_line(0)
	_fit_body_typography.call_deferred()
	_request_read()

func _fit_body_typography() -> void:
	if not is_visible_in_tree() or config.is_empty(): return
	Units.ensure_tree(self)
	for button: Node in page_buttons.get_children():
		var lock := button.get_node_or_null("NoteLock") as Control
		if lock != null:
			lock.position = Units.vector(lock,Vector2.ONE*float(tab_config.gap))
			lock.queue_redraw()
		var dot := button.get_node_or_null("NoteUnreadDot") as Control
		if dot != null:
			dot.position = Units.vector(dot,Vector2(-float(tab_config.dot_inset),float(tab_config.dot_inset)))
			dot.queue_redraw()

func _request_read() -> void:
	if not is_visible_in_tree(): return
	for row: Dictionary in _rows:
		if row.id == _selected_id and row.unlocked and not row.read:
			page_read_requested.emit(str(row.id))
