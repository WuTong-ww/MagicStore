extends Control
## Only local navigation/selection is ephemeral; outcomes come from saved receipts.
signal chat_opened(visit_id: String)
signal chat_closed(visit_id: String)

const Flow = preload("res://scripts/shop/commission_flow.gd")
const UI = preload("res://scripts/ui/ui_kit.gd")
const Units = preload("res://scripts/ui/ui_units.gd")
const Materials = preload("res://scripts/ui/panel_materials.gd")
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Layout = preload("res://scripts/ui/responsive_layout.gd")

var host: Node
var config: Dictionary = {}
var public_view: Dictionary = {}
var paper: PanelContainer
var heading: Label
var guest_name: Label
var opening: Label
var hint: Label
var reaction: Label
var income: Label
var items: GridContainer
var options: VBoxContainer
var primary: Button
var chat_button: Button
var chat_return: Button
var scroll: ScrollContainer
var _footer: HBoxContainer
var _identity := ""
var _mode := "arrival"
var _selected_item := ""
var _selected_choice := ""
var _chat_open := false
var _pending := false
var _last_busy := false
var _signature := ""
var _content_bounds := Rect2()

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(layout)
	get_tree().root.size_changed.connect(layout)

func setup(owner_host: Node) -> bool:
	host = owner_host
	if is_instance_valid(host):
		for property: String in ["shell_header","shell_dock"]:
			var chrome := host.get(property) as Control
			if is_instance_valid(chrome) and not chrome.item_rect_changed.is_connected(_queue_layout): chrome.item_rect_changed.connect(_queue_layout)
	config = Flow.load_config()
	if config.is_empty():
		hide()
		return false
	z_index = int(config.layout.z_index)
	if not is_instance_valid(paper): _build()
	layout.call_deferred()
	return true

func _queue_layout() -> void:
	layout.call_deferred()

func _build() -> void:
	var f: Dictionary = config.layout
	paper = UI.panel("letter")
	paper.name = "CommissionPaper"
	paper.set_meta("material_fixed_layout",true)
	add_child(paper)
	var margin := UI.margin(int(f.padding))
	paper.add_child(margin)
	var column := VBoxContainer.new()
	Units.constant(column,"separation",f.gap,1)
	margin.add_child(column)
	var title_row := HBoxContainer.new()
	Units.constant(title_row,"separation",f.gap,0)
	column.add_child(title_row)
	heading = UI.label(str(config.copy.heading),int(f.title_font))
	heading.name = "CommissionHeading"
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(heading)
	guest_name = UI.label("",int(f.body_font))
	guest_name.name = "CommissionGuestName"
	guest_name.autowrap_mode = TextServer.AUTOWRAP_OFF
	guest_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	title_row.add_child(guest_name)
	scroll = ScrollContainer.new()
	scroll.name = "CommissionContentScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Units.constant(body,"separation",f.gap,1)
	scroll.add_child(body)
	opening = UI.label("",int(f.body_font))
	opening.name = "CommissionOpening"
	body.add_child(opening)
	hint = UI.label("",int(f.small_font),UI.MUTED)
	hint.name = "CommissionHint"
	body.add_child(hint)
	items = GridContainer.new()
	items.name = "CommissionItems"
	items.columns = int(f.columns)
	Units.constant(items,"h_separation",f.gap,0)
	Units.constant(items,"v_separation",f.gap,1)
	body.add_child(items)
	options = VBoxContainer.new()
	options.name = "CommissionOptions"
	Units.constant(options,"separation",f.gap,1)
	body.add_child(options)
	reaction = UI.label("",int(f.body_font))
	reaction.name = "CommissionReaction"
	body.add_child(reaction)
	income = UI.label("",int(f.small_font),UI.MUTED)
	income.name = "CommissionIncome"
	body.add_child(income)
	_footer = HBoxContainer.new()
	_footer.name = "CommissionFooter"
	Units.constant(_footer,"separation",f.gap,0)
	column.add_child(_footer)
	chat_button = UI.button(str(config.copy.chat),_toggle_chat)
	chat_button.name = "CommissionChat"
	chat_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Units.font(chat_button,"font_size",float(f.small_font))
	Units.minimum(chat_button,Vector2(0,float(f.button_height)))
	_footer.add_child(chat_button)
	primary = UI.button("",advance,"primary")
	primary.name = "CommissionPrimary"
	Units.minimum(primary,Vector2(f.primary_width,f.primary_height))
	Units.font(primary,"font_size",float(f.body_font))
	_footer.add_child(primary)
	chat_return = UI.button(str(config.copy.chat_back),_toggle_chat)
	chat_return.name = "CommissionChatReturn"
	Units.font(chat_return,"font_size",float(f.small_font))
	chat_return.hide()
	add_child(chat_return)
	hide()

func _process(_delta: float) -> void:
	if visible and is_instance_valid(primary) and _last_busy != _busy(): _render()

func _busy() -> bool:
	return _pending or (is_instance_valid(host) and bool(host.get("busy")))

func refresh(view: Dictionary) -> void:
	public_view = view.duplicate(true)
	var identity := str(view.get("visit_id",""))
	if identity != _identity:
		_identity = identity
		_mode = "arrival"
		_selected_item = ""
		_selected_choice = ""
		_chat_open = false
		_signature = ""
	visible = bool(view.get("enabled",false)) and not config.is_empty()
	if not visible or not is_instance_valid(primary): return
	if view.get("completed",false): _mode = "complete"
	if not view.get("items",[]).any(func(row: Dictionary) -> bool: return row.item_id == _selected_item): _selected_item = ""
	if not view.get("options",[]).any(func(row: Dictionary) -> bool: return row.id == _selected_choice):
		_selected_choice = str(view.options.front().id) if not view.get("options",[]).is_empty() else ""
	_render()
	layout.call_deferred()

func set_chat_open(opened: bool) -> void:
	_chat_open = opened
	if visible and is_instance_valid(primary): _render()

func _clear(container: Node) -> void:
	for child: Node in container.get_children():
		container.remove_child(child)
		child.queue_free()

func _render() -> void:
	if config.is_empty() or not is_instance_valid(primary): return
	_last_busy = _busy()
	var signature := JSON.stringify([public_view,_mode,_selected_item,_selected_choice,_chat_open,_last_busy])
	if signature == _signature: return
	_signature = signature
	var copy: Dictionary = config.copy
	var words := {"pronoun":str(public_view.get("guest_pronoun",config.pronouns.neutral))}
	var complete: bool = bool(public_view.get("completed",false))
	var shopping: bool = public_view.get("kind") == "shopping"
	var has_stock: bool = not public_view.get("items",[]).is_empty()
	paper.visible = not _chat_open
	chat_return.visible = _chat_open
	chat_return.disabled = _last_busy
	heading.text = str(copy.shopping_title) if shopping and _mode == "selection" else str(copy.heading)
	guest_name.text = str(public_view.get("guest_name",""))
	opening.text = str(public_view.get("opening",""))
	opening.visible = not complete and _mode != "selection"
	var empty_hint := str(copy.closing_hint) if public_view.get("sale_error_code") == "NOT_ENOUGH_TIME" else str(copy.empty_hint)
	var hint_text := str(copy.complete_hint) if complete else (empty_hint if shopping and not has_stock else str(copy.selection_hint) if shopping and _mode == "selection" else str(copy.shopping_hint) if shopping else str(copy.epilogue_hint))
	hint.text = hint_text.format(words)
	reaction.text = str(public_view.get("reaction",""))
	reaction.visible = complete
	income.text = str(copy.income).format({"coins":int(public_view.get("income",0)),"reputation":"+"+str(int(public_view.get("reputation_delta",0))) if int(public_view.get("reputation_delta",0)) > 0 else str(int(public_view.get("reputation_delta",0)))})
	income.visible = complete
	_clear(items)
	items.visible = shopping and not complete and _mode == "selection" and has_stock
	if items.visible:
		for item: Dictionary in public_view.items:
			var id := str(item.item_id)
			var values := item.duplicate(true)
			if id == _selected_item: values.name = str(copy.selected_item).format({"name":item.name})
			var label := str(copy.item).format(values)
			var button := UI.button(label,_select_item.bind(id))
			button.name = "CommissionItem_"+id
			button.set_meta("commission_item_id",id)
			button.set_meta("item_price",int(item.price))
			button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			Units.minimum(button,Vector2(0,float(config.layout.item_height)))
			Units.font(button,"font_size",float(config.layout.body_font))
			button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			button.disabled = _last_busy
			Materials.apply_button(button,"wax" if id == _selected_item else "paper_tag")
			items.add_child(button)
	_clear(options)
	options.visible = not shopping and not complete and public_view.get("options",[]).size() > 1
	if options.visible:
		for option: Dictionary in public_view.options:
			var id := str(option.id)
			var button := UI.button(str(option.label),_select_option.bind(id))
			button.name = "CommissionOption_"+id
			button.set_meta("commission_choice_id",id)
			Units.minimum(button,Vector2(0,float(config.layout.button_height)))
			Units.font(button,"font_size",float(config.layout.body_font))
			button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			button.disabled = _last_busy
			Materials.apply_button(button,"wax" if id == _selected_choice else "paper_tag")
			options.add_child(button)
	var primary_text := str(copy.dismiss) if complete else (str(copy.refuse) if shopping and not has_stock else str(copy.choose) if shopping and _mode == "arrival" else str(copy.give) if shopping else str(copy.respond))
	primary.text = primary_text.format(words)
	if not shopping and not complete and public_view.get("options",[]).size() == 1: primary.text = str(public_view.options.front().label)
	primary.disabled = _last_busy or (not complete and shopping and has_stock and _mode == "selection" and _selected_item.is_empty())
	primary.set_meta("available",not primary.disabled)
	chat_button.text = str(copy.chat_back) if _chat_open else str(copy.chat)
	chat_button.disabled = _last_busy
	if _last_busy: hint.text = str(copy.saving)

func show_recommended_item(id: String) -> void:
	if id.is_empty() or _busy() or public_view.get("completed",false) or public_view.get("kind") != "shopping":
		return
	if not public_view.get("items",[]).any(func(row: Dictionary) -> bool: return row.item_id == id):
		return
	_mode = "selection"
	_select_item(id)

func _select_item(id: String) -> void:
	if _busy() or not public_view.get("items",[]).any(func(row: Dictionary) -> bool: return row.item_id == id): return
	_selected_item = id
	_render()

func _select_option(id: String) -> void:
	if _busy() or not public_view.get("options",[]).any(func(row: Dictionary) -> bool: return row.id == id): return
	_selected_choice = id
	_render()

func _marker_fields(kind: String, choice: String) -> Dictionary:
	var game := get_tree().root.get_node_or_null("GameState")
	return {"enabled":bool(game.call("free_question_enabled")) if game != null else false,"commission_visit_id":_identity,"commission_kind":kind,"commission_choice_id":choice}

func _submit(kind: String, extra: Dictionary, identity_kind: String) -> Dictionary:
	if _busy() or not is_instance_valid(host) or not host.has_method("run_action"): return {"success":false}
	_pending = true
	_render()
	var result: Dictionary = await host.run_action(kind,extra,Flow.action_id(str(public_view.get("save_id","")),_identity,identity_kind))
	if not is_instance_valid(self) or is_queued_for_deletion(): return result
	_pending = false
	var game := get_tree().root.get_node_or_null("GameState") if is_inside_tree() else null
	if game != null and game.has_method("commission_view"):
		var committed: Dictionary = game.call("commission_view")
		refresh(committed)
	else:
		_render()
	return result

func advance() -> void:
	if _busy() or not public_view.get("enabled",false): return
	if public_view.get("completed",false):
		await _submit("end_visit",{},"dismiss")
	elif public_view.get("kind") == "epilogue":
		if not _selected_choice.is_empty(): await _submit("set_free_question",_marker_fields("epilogue",_selected_choice),"epilogue")
	elif public_view.get("items",[]).is_empty():
		await _submit("set_free_question",_marker_fields("refusal","refuse"),"refusal")
	elif _mode == "arrival":
		_mode = "selection"
		_render()
		scroll.scroll_vertical = 0
	elif not _selected_item.is_empty():
		await _submit("sell_product",{"item_id":_selected_item},"sale")

func _toggle_chat() -> void:
	if _busy() or not public_view.get("enabled",false): return
	if _chat_open:
		_chat_open = false
		_render()
		chat_closed.emit(_identity)
		return
	var visit_id := _identity
	var result := await _submit("set_free_question",_marker_fields("chat","chat"),"chat")
	if not is_instance_valid(self) or is_queued_for_deletion() or not is_inside_tree() or not result.get("success",false) or _identity != visit_id: return
	show_recommended_item(str(result.get("result",{}).get("item_id","")))
	_chat_open = true
	_render()
	chat_opened.emit(visit_id)

func layout() -> void:
	if config.is_empty() or not is_instance_valid(paper) or not is_inside_tree(): return
	var metrics := Metrics.measure(self)
	if not Metrics.valid(metrics): return
	Units.ensure_tree(self)
	var f: Dictionary = config.layout
	var client: Vector2 = metrics.visible_css
	var edge := Units.css(self,float(f.edge))
	var gap := Units.css(self,float(f.gap))
	var portrait_width := Units.css(self,float(f.portrait_width))
	var top := Units.css(self,float(f.top))
	var bottom := client.y-Units.css(self,float(f.bottom))
	if is_instance_valid(host):
		var header: Control = host.get("shell_header") as Control
		var dock: Control = host.get("shell_dock") as Control
		if is_instance_valid(header): top = Metrics.css_rect(header,metrics).end.y+gap
		if is_instance_valid(dock): bottom = Metrics.css_rect(dock,metrics).position.y-edge
	var available_width := maxf(1,client.x-edge*2-portrait_width-gap)
	var width := minf(Units.css(self,float(f.panel_width)),available_width)
	var bounds := Rect2(Vector2(edge+portrait_width+gap,top),Vector2(width,maxf(1,bottom-top)))
	_content_bounds = bounds
	Layout.apply(paper,Layout.fit_minimum(bounds.size,bounds,metrics))
	if is_visible_in_tree() and is_instance_valid(host) and host.has_method("_queue_notice_layout"):
		host._queue_notice_layout()
	var close_size := Units.css_vector(self,Vector2(float(f.primary_width),float(f.button_height)))
	var close_bounds := Rect2(Vector2(bounds.end.x-close_size.x,bounds.position.y),close_size)
	Layout.apply(chat_return,Layout.fit_minimum(close_size,close_bounds,metrics))
	items.columns = int(f.columns) if width >= Units.css(self,float(f.panel_minimum_width))*2 else 1
	var effective: Vector2 = paper.get_global_transform_with_canvas().get_scale()*metrics.css_per_local_unit
	paper.set_meta("material_effective_css_scale",effective)
	paper.set_meta("material_effective_font_sizes",{"body":opening.get_theme_font_size("font_size")*effective.y,"title":heading.get_theme_font_size("font_size")*effective.y})

func chat_rect() -> Rect2:
	if config.is_empty(): return Rect2()
	var top_band := Units.css(self,float(config.layout.button_height)+float(config.layout.gap))
	return Rect2(_content_bounds.position+Vector2(0,top_band),Vector2(_content_bounds.size.x,maxf(1,_content_bounds.size.y-top_band)))
