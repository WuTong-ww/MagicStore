extends VBoxContainer
const Units = preload("res://scripts/ui/ui_units.gd")
## A single responsive notebook page, used both at departure and beside letters.
## This control only renders committed public data; its caller saves the receipt.
signal reveal_finished(visit_id: String)
signal close_requested
const Echo = preload("res://scripts/divination/case_echo.gd")
var host: Node
var public_view: Dictionary = {}
var config: Dictionary = {}
var _rows: Array = []
var _stats: HBoxContainer
var _content: VBoxContainer
var _scroll: ScrollContainer
var _generation := 0
var _modal_header := false

func _init() -> void:
	name = "CaseEchoPage"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	custom_minimum_size.x = 0

func setup(owner: Node, view: Dictionary, animate: bool = false, modal_header: bool = false) -> void:
	host = owner
	_modal_header = modal_header
	refresh(view,animate)

func refresh(view: Dictionary, animate: bool = false) -> void:
	_generation += 1
	public_view = view.duplicate(true)
	config = Echo.load_config()
	_rows.clear()
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	set_meta("echo_pending",bool(view.get("pending",false)))
	set_meta("echo_revealed",bool(view.get("revealed",false)))
	if config.is_empty() or not view.get("enabled",false): return
	add_theme_constant_override("separation",int(config.layout.gap))
	var scroll := ScrollContainer.new()
	_scroll = scroll
	scroll.name = "CaseEchoScroll"
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	add_child(scroll)
	_content = VBoxContainer.new()
	_content.name = "CaseEchoContent"
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Units.constant(_content,"separation",int(config.layout.gap))
	scroll.add_child(_content)
	if not _modal_header:
		var title := str(view.copy.title).format({"guest_name":view.get("guest_name",""),"case_title":view.get("title","")})
		var heading := _label(title,int(config.layout.title_font),Color(config.colors.ink))
		heading.name = "CaseEchoHeading"
		_content.add_child(heading)
	var revealed := bool(view.get("revealed",false))
	var motion := animate and revealed and not _reduced_motion()
	for index: int in range(view.get("rows",[]).size()):
		_add_row(view.rows[index],index,revealed and not motion)
	if revealed:
		_add_stats()
		_stats.visible = not motion
	else:
		var footer := _label(str(view.copy.pending_footer),int(config.layout.small_font),Color(config.colors.muted))
		footer.name = "CaseEchoPendingFooter"
		_content.add_child(footer)
	if not _modal_header:
		var close := Button.new()
		close.name = "CloseCaseEcho"
		close.text = str(view.copy.close)
		close.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		Units.minimum(close,Vector2(0,float(config.layout.close_height)))
		Units.font(close,"font_size",int(config.layout.body_font))
		close.pressed.connect(func(): close_requested.emit())
		add_child(close)
	if motion:
		_animate.call_deferred(_generation)

func _label(text: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.custom_minimum_size.x = 0
	Units.font(label,"font_size",font_size)
	label.add_theme_color_override("font_color",color)
	return label

func _add_row(row: Dictionary, index: int, revealed: bool) -> void:
	var box := VBoxContainer.new()
	box.name = "CaseEchoRow_"+str(index)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Units.constant(box,"separation",int(config.layout.gap))
	_content.add_child(box)
	box.add_child(_label(str(row.get("title","")),int(config.layout.small_font),Color(config.colors.muted)))
	var line := HBoxContainer.new()
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Units.constant(line,"separation",int(config.layout.gap))
	box.add_child(line)
	var selected := RichTextLabel.new()
	selected.name = "CaseEchoChoice_"+str(index)
	selected.fit_content = true
	selected.scroll_active = false
	selected.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	selected.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	selected.custom_minimum_size.x = 0
	Units.font(selected,"normal_font_size",int(config.layout.body_font))
	selected.add_theme_color_override("default_color",Color(config.colors.ink))
	line.add_child(selected)
	var stamp := _label(str(public_view.copy.pending_stamp),int(config.layout.stamp_font),Color(config.colors.pending))
	stamp.name = "CaseEchoStamp_"+str(index)
	stamp.autowrap_mode = TextServer.AUTOWRAP_OFF
	stamp.size_flags_horizontal = Control.SIZE_SHRINK_END
	stamp.custom_minimum_size.x = float(config.layout.stamp_width)
	stamp.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	line.add_child(stamp)
	var answer := _label("",int(config.layout.body_font),Color(config.colors.ink))
	answer.name = "CaseEchoCorrection_"+str(index)
	answer.hide()
	box.add_child(answer)
	_rows.append({"data":row.duplicate(true),"choice":selected,"stamp":stamp,"answer":answer,"box":box})
	_show_row(index,revealed)

func _show_row(index: int, revealed: bool) -> void:
	var row: Dictionary = _rows[index]
	var data: Dictionary = row.data
	var choice: RichTextLabel = row.choice
	choice.clear()
	if revealed and not data.get("correct",false):
		choice.push_color(Color(config.colors.strike))
		choice.push_strikethrough()
	choice.add_text(str(data.get("selected_text","")))
	if revealed and not data.get("correct",false):
		choice.pop()
		choice.pop()
	var stamp: Label = row.stamp
	stamp.visible = not revealed or bool(data.get("correct",false))
	stamp.text = str(public_view.copy.correct_stamp if revealed else public_view.copy.pending_stamp)
	stamp.add_theme_color_override("font_color",Color(config.colors.correct if revealed else config.colors.pending))
	var ink := Color(config.colors.correct if revealed else config.colors.pending)
	var frame := StyleBoxFlat.new()
	frame.bg_color = Color(ink,0.0)
	frame.border_color = ink
	frame.set_border_width_all(int(config.layout.line_width))
	frame.content_margin_left = float(config.layout.gap)*0.5
	frame.content_margin_right = float(config.layout.gap)*0.5
	stamp.add_theme_stylebox_override("normal",frame)
	var answer: Label = row.answer
	var repeats_choice: bool = _modal_header and data.get("correct",false) and data.get("selected_text","") == data.get("answer","")
	answer.visible = revealed and not repeats_choice
	answer.text = str(public_view.copy.later_answer).format({"answer":str(data.get("answer",public_view.copy.fallback_answer))}) if revealed else ""

func _add_stats() -> void:
	_stats = HBoxContainer.new()
	_stats.name = "CaseEchoResultFooter"
	_stats.alignment = BoxContainer.ALIGNMENT_END
	_stats.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Units.constant(_stats,"separation",int(config.layout.gap))
	# Keep the lamps and saved changes visible while the judgments scroll.
	add_child(_stats)
	var lamps := Control.new()
	lamps.name = "CaseEchoLamps"
	lamps.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var layout: Dictionary = config.layout
	Units.minimum(lamps,Vector2(int(layout.lamp_count)*(float(layout.lamp_width)+float(layout.lamp_gap))-float(layout.lamp_gap),float(layout.lamp_height)))
	_stats.add_child(lamps)
	var lit := int(public_view.get("lamps",0))
	lamps.set_meta("lit_lamps",lit)
	lamps.resized.connect(lamps.queue_redraw)
	lamps.draw.connect(func():
		var extent := Units.vector(lamps,Vector2(layout.lamp_width,layout.lamp_height))
		var gap := Units.vector(lamps,Vector2(layout.lamp_gap,0)).x
		var stroke := Units.local(lamps,float(layout.line_width))
		for index: int in range(int(layout.lamp_count)):
			var left: float = index*(extent.x+gap)
			var width := extent.x
			var height := extent.y
			var color := Color(config.colors.amber if index<lit else config.colors.dark)
			var center := Vector2(left+width*0.5,height*0.72)
			lamps.draw_arc(center,width*0.35,0,PI,16,color,stroke,true)
			lamps.draw_line(Vector2(left+width*0.15,height*0.72),Vector2(left+width*0.85,height*0.72),color,stroke,true)
			lamps.draw_line(Vector2(left+width*0.32,height*0.96),Vector2(left+width*0.68,height*0.96),color,stroke,true)
			var flame := PackedVector2Array([Vector2(left+width*0.5,height*0.08),Vector2(left+width*0.68,height*0.42),Vector2(left+width*0.5,height*0.57),Vector2(left+width*0.35,height*0.43)])
			if index<lit: lamps.draw_colored_polygon(flame,color)
			else:
				flame.append(flame[0])
				lamps.draw_polyline(flame,color,stroke,true))
	var stats := _label(str(public_view.copy.stats).format({"income":_signed(int(public_view.get("income",0))),"reputation":_signed(int(public_view.get("reputation",0)))}),int(layout.small_font),Color(config.colors.muted))
	stats.name = "CaseEchoChanges"
	stats.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_stats.add_child(stats)
	_stats.move_child(lamps,_stats.get_child_count()-1)
	if not str(public_view.get("story_lights","")).is_empty():
		var lights := _label(str(public_view.story_lights),int(layout.small_font),Color(config.colors.muted))
		lights.name = "CaseEchoStoryLights"
		_stats.add_child(lights)
		_stats.move_child(lamps,_stats.get_child_count()-1)

func _signed(value: int) -> String:
	return ("+" if value>0 else "")+str(value)

func _reduced_motion() -> bool:
	if not is_inside_tree(): return false
	var wind := get_node_or_null("/root/WindField")
	return wind!=null and bool(wind.reduced_motion)

func _animate(generation: int) -> void:
	if not is_inside_tree() or not is_visible_in_tree() or generation!=_generation: return
	for index: int in range(_rows.size()):
		if not _reduced_motion():
			await get_tree().create_timer(float(config.layout.row_seconds)).timeout
		if not is_inside_tree() or not is_visible_in_tree() or generation!=_generation: return
		_show_row(index,true)
		await get_tree().process_frame
		if not is_inside_tree() or not is_visible_in_tree() or generation!=_generation: return
		_scroll.ensure_control_visible(_rows[index].box)
		var audio := get_tree().root.find_child("ShopAudio",true,false)
		if audio!=null and not _reduced_motion(): audio.play_ui("stamp")
	if is_instance_valid(_stats): _stats.show()
	await get_tree().process_frame
	if not is_inside_tree() or not is_visible_in_tree() or generation!=_generation: return
	if not _rows.is_empty(): _scroll.ensure_control_visible(_rows.back().box)
	reveal_finished.emit(str(public_view.get("visit_id","")))
