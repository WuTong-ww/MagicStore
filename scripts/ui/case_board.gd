extends Control
signal input_overlay_changed
## This screen consumes only the committed public projection. It never reads
## the case definition, card order, answers, or the private world state.
const UI = preload("res://scripts/ui/ui_kit.gd")
const Units = preload("res://scripts/ui/ui_units.gd")
const Nationality = preload("res://scripts/people/nationality.gd")
const Materials = preload("res://scripts/ui/panel_materials.gd")
const Icons = preload("res://scripts/ui/icon_policy.gd")
const Config = preload("res://scripts/ui/case_board_config.gd")
const EvidenceToken = preload("res://scripts/ui/case_evidence_token.gd")
const DeductionSlot = preload("res://scripts/ui/case_deduction_slot.gd")
const StoryUI = preload("res://scripts/ui/story_ui_config.gd")
const ResponsiveConfig = preload("res://scripts/ui/responsive_config.gd")
const ViewportMetrics = preload("res://scripts/ui/viewport_metrics.gd")
const ResponsiveLayout = preload("res://scripts/ui/responsive_layout.gd")
const Flow = preload("res://scripts/ui/case_flow.gd")
const CardArt = preload("res://scripts/ui/case_card_art.gd")
const CardZoom = preload("res://scripts/ui/case_card_zoom.gd")
var flow: Control
var card_art_index: Dictionary = {}
var card_zoom: Control
signal story_choice_saved
var host
var config: Dictionary = {}
var story_config: Dictionary = {}
var responsive_config: Dictionary = {}
var drawer_backdrop: ColorRect
var drawer_toggle: Button
var drawer_open := false
var canvas: Control
var paper: Panel
var slot_area: VBoxContainer
var book_title: Label
var book_slot_scroll: ScrollContainer
var compact_tabs: HBoxContainer
var compact_selection: Label
var _materials_page := true
var book_left_vine: TextureRect
var book_right_vine: TextureRect
var speech_nameplate: Control
var speech_name: Label
var reaction_nameplate: Control
var reaction_name: Label
var heading: Label
var instruction: Label
var speech_panel: Panel
var speech_label: RichTextLabel
var cards_row: HBoxContainer
var card_nodes: Array[Button] = []
var question_buttons: GridContainer
var advice_buttons: HBoxContainer
var utility_buttons: HBoxContainer
var question_area: Control
var evidence_box: GridContainer
var evidence_scroll: ScrollContainer
var evidence_title: Label
var slot_nodes: Dictionary = {}
var reaction_panel: Panel
var reaction_label: RichTextLabel
var reaction_title: Label
var end_button: Button
var extra_button: Button
var eliminate_button: Button
var method_button: Button
var learning_copy: Dictionary = {}
var _method_open := false
var public_view: Dictionary = {}
var _pending := false
# Future LEARN public adapter; empty keeps the actual-case path.
var public_view_getter: Callable
var command_submitter: Callable
var _selected_evidence := ""
var _extra_open := false
var _elimination_open := false
var _question_signature := ""
var _advice_signature := ""
var _evidence_signature := ""
var _slot_signatures: Dictionary = {}

var staged_startup := false
var _layout_pending := false
var _table_layout_pending := false
var _layout_units_revision := -1


func _ready() -> void:
	if not staged_startup: await prepare()


func prepare() -> void:
	config = Config.load_config()
	card_art_index = CardArt.load_index()
	learning_copy = preload("res://scripts/learning/learning_rules.gd").load_config().get("ui",{}).get("copy",{})
	story_config = StoryUI.load_config()
	if config.is_empty():
		return
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	z_index = int(config.layout.z_index)
	theme = load("res://themes/paper.tres")
	canvas = Control.new()
	canvas.name = "CaseBoardCanvas"
	canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(canvas)
	canvas.size = Vector2(config.layout.base_width,config.layout.base_height)
	var heading_paper := _panel("CaseHeadingPaper",config.layout.heading_rect)
	var heading_box := VBoxContainer.new()
	heading_box.name = "CaseHeading"
	Units.constant(heading_box,"separation",0)
	_fill(heading_paper,heading_box,int(config.layout.slot_padding))
	heading = _label("",int(config.layout.title_font))
	heading_box.add_child(heading)
	instruction = _label("",int(config.layout.small_font))
	heading_box.add_child(instruction)
	speech_panel = _panel("CaseGuestReply",config.layout.speech_rect)
	speech_label = UI.rich()
	speech_label.name = "CasePublicReply"
	Units.font(speech_label,"normal_font_size",float(config.layout.body_font))
	_fill(speech_panel,speech_label,int(config.layout.padding))
	cards_row = HBoxContainer.new()
	cards_row.name = "CaseCardRow"
	cards_row.set_meta("material_fixed_layout",true)
	Units.constant(cards_row,"separation",config.layout.card_gap,0)
	cards_row.minimum_size_changed.connect(_queue_table_layout)
	canvas.add_child(cards_row)
	_place(cards_row,config.layout.cards_rect)
	for index: int in range(int(config.layout.card_count)):
		_build_card(index)
	if staged_startup: await get_tree().process_frame
	question_area = Control.new()
	question_area.name = "CaseQuestionArea"
	canvas.add_child(question_area)
	_place(question_area,config.layout.question_rect)
	question_buttons = GridContainer.new()
	question_buttons.name = "CaseQuestions"
	question_buttons.columns = int(config.layout.question_columns)
	Units.constant(question_buttons,"h_separation",config.layout.question_gap,0)
	Units.constant(question_buttons,"v_separation",config.layout.question_gap,1)
	question_area.add_child(question_buttons)
	question_buttons.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	question_buttons.offset_bottom = Units.local(self,float(config.layout.question_height))
	advice_buttons = _button_row("CaseAdvice")
	question_area.add_child(advice_buttons)
	advice_buttons.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	advice_buttons.offset_bottom = Units.local(self,float(config.layout.question_height))
	utility_buttons = _button_row("CaseUtilities")
	question_area.add_child(utility_buttons)
	utility_buttons.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	utility_buttons.offset_top = -Units.local(self,float(config.layout.card_name_height))
	extra_button = _button(config.copy.extra_question,func():
		_extra_open = not _extra_open
		refresh())
	extra_button.name = "CaseExtraQuestion"
	utility_buttons.add_child(extra_button)
	eliminate_button = _button(config.copy.eliminate,func():
		_elimination_open = not _elimination_open
		instruction.text = config.copy.choose_elimination if _elimination_open else config.copy.deduction_instruction)
	eliminate_button.name = "CaseEliminate"
	utility_buttons.add_child(eliminate_button)
	method_button = _button(str(learning_copy.get("method_tools","")),func():
		_method_open = not _method_open
		_extra_open = false
		refresh())
	method_button.name = "CaseMethodTools"
	utility_buttons.add_child(method_button)
	if staged_startup: await get_tree().process_frame
	paper = _panel("CaseBoardPaper",config.layout.board_rect)
	book_title = _label(config.copy.board_title,int(config.layout.title_font))
	paper.add_child(book_title)
	_place(book_title,config.layout.board_title_rect)
	slot_area = VBoxContainer.new()
	slot_area.mouse_filter = Control.MOUSE_FILTER_IGNORE
	Units.constant(slot_area,"separation",config.layout.slot_gap,1)
	paper.add_child(slot_area)
	_place(slot_area,config.layout.slots_rect)
	for index: int in range(int(config.layout.slot_count)):
		var slot := DeductionSlot.new()
		slot.name = "CaseSlot_"+str(index)
		slot.board = self
		Units.minimum(slot,Vector2(0,float(config.layout.slot_height)))
		slot.add_theme_stylebox_override("panel",_style("locked"))
		slot_area.add_child(slot)
		slot_nodes[str(index)] = slot
	evidence_title = _label(config.copy.evidence_title,int(config.layout.small_font))
	evidence_title.autowrap_mode = TextServer.AUTOWRAP_OFF
	paper.add_child(evidence_title)
	_place(evidence_title,config.layout.evidence_title_rect)
	evidence_scroll = ScrollContainer.new()
	evidence_scroll.name = "CaseEvidenceScroll"
	evidence_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	paper.add_child(evidence_scroll)
	_place(evidence_scroll,config.layout.evidence_rect)
	evidence_box = GridContainer.new()
	evidence_box.columns = int(config.layout.evidence_columns)
	evidence_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Units.constant(evidence_box,"h_separation",config.layout.evidence_gap,0)
	Units.constant(evidence_box,"v_separation",config.layout.evidence_gap,1)
	# Loose tags retain their small paper angle. Give their transformed edges
	# room at the first/last scroll positions rather than clipping their text.
	var evidence_margin := UI.margin(int(config.layout.padding))
	evidence_margin.name = "CaseEvidencePagePadding"
	evidence_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	evidence_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	evidence_scroll.add_child(evidence_margin)
	evidence_margin.add_child(evidence_box)
	reaction_panel = _panel("CaseReaction",config.layout.reaction_rect)
	var reaction_box := VBoxContainer.new()
	_fill(reaction_panel,reaction_box,int(config.layout.padding))
	var rating := HBoxContainer.new()
	reaction_box.add_child(rating)
	rating.add_child(_image_icon(config.copy.star,float(config.layout.seal_size),Color(config.colors.ink)))
	reaction_title = _label("",int(config.layout.title_font))
	rating.add_child(reaction_title)
	reaction_label = UI.rich()
	reaction_label.name = "CaseReactionText"
	Units.font(reaction_label,"normal_font_size",float(config.layout.body_font))
	reaction_box.add_child(reaction_label)
	end_button = _button(config.copy.end_visit,func(): await _submit("end_visit",{}))
	end_button.name = "CaseEndVisit"
	question_area.add_child(end_button)
	end_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	end_button.offset_bottom = Units.local(self,float(config.layout.question_height))
	if staged_startup: await get_tree().process_frame
	_build_short_drawer()
	_setup_materials()
	if staged_startup: await get_tree().process_frame
	flow = Flow.new()
	flow.name = "CaseFlow"
	flow.board = self
	add_child(flow)
	resized.connect(_on_client_resized)
	get_tree().root.size_changed.connect(_on_client_resized)
	if is_instance_valid(host):
		for property: String in ["shell_header","shell_dock"]:
			var chrome := host.get(property) as Control
			if is_instance_valid(chrome): chrome.item_rect_changed.connect(_on_client_resized)
	var staged := staged_startup
	staged_startup = false
	_layout()
	if not staged: refresh()

func _place(node: Control, values: Array) -> void:
	node.position = Units.vector(self,Vector2(values[0],values[1]))
	node.size = Units.vector(self,Vector2(values[2],values[3]))

func _fill(parent: Control, child: Control, padding: int) -> void:
	var margin := UI.margin(padding)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(margin)
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_child(child)

func _label(text: String, font_size: int) -> Label:
	var label := UI.label(text,font_size,Color(config.colors.ink))
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label

func _panel(node_name: String, rect: Array) -> Panel:
	var node := Panel.new()
	node.name = node_name
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	node.add_theme_stylebox_override("panel",_style("paper"))
	canvas.add_child(node)
	_place(node,rect)
	return node

func _style(color_key: String) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(config.colors[color_key])
	style.border_color = Color(config.colors.gold)
	style.set_border_width_all(int(config.layout.border))
	style.set_corner_radius_all(int(config.layout.slot_padding))
	style.content_margin_left = float(config.layout.slot_padding)
	style.content_margin_right = float(config.layout.slot_padding)
	style.content_margin_top = float(config.layout.slot_padding)
	style.content_margin_bottom = float(config.layout.slot_padding)
	return style

func _image_icon(id: String, side: float, tint: Color) -> TextureRect:
	var symbol := TextureRect.new()
	symbol.texture = Icons.texture(id)
	symbol.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	symbol.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	Units.minimum(symbol,Vector2.ONE*side)
	symbol.modulate = tint
	symbol.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return symbol

func _button(text: String, callback: Callable) -> Button:
	var button := UI.button(text,callback)
	UI.explain_disabled(button,show_disabled_reason)
	Units.minimum(button,Vector2(0,float(config.layout.card_name_height)))
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	Units.font(button,"font_size",float(config.layout.button_font))
	return button

func _button_row(node_name: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = node_name
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	Units.constant(row,"separation",config.layout.question_gap,0)
	return row

func oracle_ready() -> bool:
	var packs := get_node_or_null("/root/WebResourcePacks")
	return packs == null or packs.is_ready("oracle")


func wait_for_oracle() -> bool:
	if oracle_ready():
		return true
	var packs := get_node("/root/WebResourcePacks")
	var visit := str(public_view.get("visit_id", ""))
	return await packs.wait_for("oracle") and is_visible_in_tree() and visit == str(public_view.get("visit_id", ""))


func _build_card(index: int) -> void:
	var button := _button("",func():
		if not await wait_for_oracle():
			return
		if button_card_revealed(index): show_card_zoom(index)
		else: await _submit("case_flip_card",{"card_index":index}))
	button.name = "CaseCard_"+str(index)
	button.set_meta("material_fixed_layout",true)
	Units.minimum(button,Vector2(config.layout.card_width,config.layout.card_height))
	button.tooltip_text = config.copy.card_tooltip
	cards_row.add_child(button)
	var art := TextureRect.new()
	art.name = "CardArt"
	art.set_meta("case_card_ratio",true)
	art.texture = load(config.assets.card_back)
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(art)
	art.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	art.offset_bottom = Units.local(self,float(config.layout.card_art_height))
	var blank := Panel.new()
	blank.name = "CardBlankFace"
	blank.mouse_filter = Control.MOUSE_FILTER_IGNORE
	button.add_child(blank)
	blank.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Materials.apply_panel(blank,"paper","cream")
	blank.hide()
	var ornament := CenterContainer.new()
	ornament.name = "CardOrnament"
	ornament.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ornament.add_child(_image_icon(config.copy.ornament,float(config.layout.ornament_font),Color(config.colors.ink)))
	button.add_child(ornament)
	ornament.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ornament.offset_bottom = -Units.local(self,float(config.layout.card_name_height))
	ornament.hide()
	var name_label := _label("",int(config.layout.body_font))
	name_label.name = "CardName"
	name_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	var name_paper := _style("paper")
	name_label.add_theme_stylebox_override("normal",name_paper)
	name_label.hide()
	name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	button.add_child(name_label)
	name_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	name_label.offset_top = -Units.local(self,float(config.layout.card_name_height))
	name_label.offset_bottom = -Units.local(self,float(config.layout.slot_padding))
	var rank := _label("",int(config.layout.title_font))
	rank.name = "CardRank"
	rank.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.add_child(rank)
	var strip := _label("",int(config.flow.font_size))
	strip.name = "CardClueStrip"
	strip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	strip.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	var clue_paper := _style("paper")
	var padding: Array = config.card_view.strip_padding
	for side: int in [SIDE_LEFT,SIDE_RIGHT]: clue_paper.set_content_margin(side,float(padding[0]))
	for side: int in [SIDE_TOP,SIDE_BOTTOM]: clue_paper.set_content_margin(side,float(padding[1]))
	strip.add_theme_stylebox_override("normal",clue_paper)
	button.add_child(strip)
	strip.hide()
	card_nodes.append(button)
	Materials.apply_tarot_card(button,art,"case_card_"+str(index))

func _layout() -> void:
	_layout_pending = false
	if not is_inside_tree() or is_queued_for_deletion() or canvas == null or config.is_empty():
		return
	var revision := int(ViewportMetrics.measure(self).get("revision",-1))
	if _layout_units_revision != revision:
		_layout_units_revision = revision
		Units.ensure_tree(self)
	canvas.position = Vector2.ZERO
	canvas.size = size
	_refresh_material_name()
	_layout_short_drawer()
	_queue_table_layout()

func _queue_table_layout() -> void:
	if staged_startup: return
	if is_instance_valid(flow):
		flow.queue_layout()
	elif not _table_layout_pending:
		_table_layout_pending = true
		_layout_cards_on_table.call_deferred()

func _layout_cards_on_table() -> void:
	_table_layout_pending = false
	if not is_inside_tree() or not is_instance_valid(cards_row): return
	if is_instance_valid(flow):
		flow.layout()
		return
	var metrics := ViewportMetrics.measure(self)
	if not ViewportMetrics.valid(metrics): return
	var height: float = maxf(Units.css(self,float(config.card_view.minimum_height)),metrics.visible_css.y*float(config.card_view.height_ratio))
	var gap := Units.css(self,float(config.flow.gap))
	var row_size := layout_card_faces(metrics.visible_css.x-gap*2,height)
	var bottom: float = metrics.visible_css.y-Units.css(self,float(config.flow.bottom))
	if is_instance_valid(host) and host.shell_dock != null: bottom = ViewportMetrics.css_rect(host.shell_dock,metrics).position.y-gap
	ResponsiveLayout.apply(cards_row,ResponsiveLayout.fit_minimum(row_size,Rect2(Vector2(gap,bottom-row_size.y),row_size),metrics))
	var tools_minimum: Vector2 = utility_buttons.get_combined_minimum_size()*metrics.css_per_local_unit
	var tools_size := Vector2(maxf(row_size.x,tools_minimum.x),maxf(Units.css(self,float(config.flow.button_height)),tools_minimum.y))
	ResponsiveLayout.apply(utility_buttons,ResponsiveLayout.fit_minimum(tools_size,Rect2(Vector2(gap,bottom-row_size.y-tools_size.y-gap),tools_size),metrics))
	_layout_material_speech()

func layout_card_faces(available_width: float, preferred_height: float, maximum_row_height: float = 0.0) -> Vector2:
	var metrics := ViewportMetrics.measure(self)
	if not ViewportMetrics.valid(metrics) or card_nodes.is_empty(): return Vector2.ZERO
	var policy: Dictionary = config.card_view
	var css_per_unit: Vector2 = metrics.css_per_local_unit
	var count := card_nodes.size()
	var sample: Label = card_nodes[0].get_node("CardClueStrip")
	var font := sample.get_theme_font("font")
	var font_size := roundi(Units.local(self,float(config.flow.font_size)))
	var floor_size := ceili(float(responsive_config.ui_scale.minimum_text_css)/css_per_unit.y)
	var padding := sample.get_theme_stylebox("normal").get_minimum_size()
	var measure_text := "国".repeat(int(policy.strip_min_han))
	# Label wraps at an integer local width, so leave room for that rounding.
	var readable_width := ceilf((ceilf(font.get_string_size(measure_text,HORIZONTAL_ALIGNMENT_LEFT,-1,floor_size).x)+padding.x)*css_per_unit.x)
	var preferred_width := maxf(preferred_height*float(policy.ratio),readable_width)
	var floor_width := float(policy.minimum_height)*float(policy.ratio)
	var viewport: Array = policy.full_size_viewport
	var keep_floor: bool = metrics.visible_css.x >= viewport[0] and metrics.visible_css.y >= viewport[1]
	var minimum_gap := roundi(Units.css(self,float(policy.minimum_card_gap))/css_per_unit.x)
	var default_gap := roundi(Units.css(self,float(config.layout.card_gap))/css_per_unit.x)
	var wanted_width := minf(preferred_width,(font.get_string_size(measure_text,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x+padding.x)*css_per_unit.x)
	if keep_floor: wanted_width = maxf(wanted_width,floor_width)
	var gap := default_gap
	if count > 1:
		gap = clampi(floori((available_width-wanted_width*count)/((count-1)*css_per_unit.x)),minimum_gap,default_gap)
	Units.constant(cards_row,"separation",gap*css_per_unit.x/float(metrics.ui_scale),0)
	var row_gaps := gap*(count-1)*css_per_unit.x
	var width := minf(preferred_width,maxf(css_per_unit.x,(available_width-row_gaps)/count))
	if keep_floor: width = maxf(floor_width,width)
	var local_card := Vector2(width,width/float(policy.ratio))/css_per_unit
	var name_height := Units.local(self,float(policy.name_height))
	var tile_width := local_card.x
	if maximum_row_height > 0.0:
		# A short rail uses horizontal space for legible captions and gives the
		# face only the vertical space left after the name and clue lines.
		font_size = floor_size
		tile_width = readable_width/css_per_unit.x
		for index: int in range(count):
			var heading: Label = card_nodes[index].get_node("CardName")
			tile_width = maxf(tile_width,ceilf(heading.get_theme_font("font").get_string_size(heading.text,HORIZONTAL_ALIGNMENT_LEFT,-1,heading.get_theme_font_size("font_size")).x))
			if button_card_revealed(index):
				var clue := str(public_view.cards[index].get("text",""))
				var clue_width := font.get_string_size(clue,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x
				tile_width = maxf(tile_width,ceilf(clue_width/maxf(1.0,float(policy.strip_lines)-1.0))+padding.x)
		var clue_height := 0.0
		for index: int in range(count):
			if not button_card_revealed(index): continue
			var strip: Label = card_nodes[index].get_node("CardClueStrip")
			var clue := str(public_view.cards[index].get("text",""))
			Units.font_css(strip,"font_size",font_size*css_per_unit.y)
			strip.size.x = tile_width
			strip.text = _card_clue_excerpt(clue,font,font_size,floorf(tile_width-padding.x),int(policy.strip_lines))
			clue_height = maxf(clue_height,ceilf(strip.get_minimum_size().y))
		if not public_view.get("cards",[]).any(func(row: Dictionary) -> bool: return row.get("revealed",false)):
			name_height = 0.0
		var face_css := maxf(css_per_unit.y,maximum_row_height-(name_height+clue_height)*css_per_unit.y)
		local_card = Vector2(face_css*float(policy.ratio),face_css)/css_per_unit
		tile_width = maxf(tile_width,local_card.x)
	var text_width := floorf(tile_width-padding.x)
	var fits := false
	while font_size >= floor_size:
		fits = font.get_string_size(measure_text,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x <= text_width
		if fits or font_size == floor_size: break
		font_size -= 1
	var row_height := local_card.y+name_height
	for index: int in range(count):
		var button := card_nodes[index]
		if button.has_meta(Units.MINIMUM_SOURCE): button.remove_meta(Units.MINIMUM_SOURCE)
		button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		var art: TextureRect = button.get_node("CardArt")
		art.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
		art.position = Vector2((tile_width-local_card.x)*0.5,0)
		art.size = local_card
		var blank: Control = button.get_node("CardBlankFace")
		blank.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
		blank.position = art.position
		blank.size = art.size
		var name_text: Label = button.get_node("CardName")
		name_text.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
		name_text.position = Vector2(0,local_card.y)
		name_text.size = Vector2(tile_width,name_height)
		var rank: Label = button.get_node("CardRank")
		rank.position = Vector2(art.position.x,local_card.y*0.35)
		rank.size = Vector2(local_card.x,local_card.y*0.3)
		var strip: Label = button.get_node("CardClueStrip")
		var clue := str(public_view.cards[index].get("text","")) if button_card_revealed(index) else ""
		strip.visible = fits and not clue.is_empty()
		strip.position = Vector2(0,name_text.position.y+name_text.size.y)
		var strip_height := 0.0
		if strip.visible:
			Units.font_css(strip,"font_size",font_size*css_per_unit.y)
			strip.size.x = tile_width
			strip.text = _card_clue_excerpt(clue,font,font_size,text_width,int(policy.strip_lines))
			strip_height = ceilf(strip.get_minimum_size().y)
		strip.size = Vector2(tile_width,strip_height)
		button.custom_minimum_size = Vector2(tile_width,strip.position.y+strip_height)
		row_height = maxf(row_height,button.custom_minimum_size.y)
	return Vector2(tile_width*css_per_unit.x*count+row_gaps,row_height*css_per_unit.y)

func _card_clue_lines(text: String, font: Font, font_size: int, width: float) -> TextParagraph:
	var paragraph := TextParagraph.new()
	paragraph.width = width
	paragraph.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE | TextServer.BREAK_TRIM_START_EDGE_SPACES | TextServer.BREAK_TRIM_END_EDGE_SPACES
	paragraph.add_string(text,font,font_size)
	return paragraph

func _card_clue_excerpt(text: String, font: Font, font_size: int, width: float, line_limit: int) -> String:
	var paragraph := _card_clue_lines(text,font,font_size,width)
	if paragraph.get_line_count() <= line_limit: return text
	var lines := PackedStringArray()
	for index: int in range(line_limit):
		var bounds := paragraph.get_line_range(index)
		var line := text.substr(bounds.x,bounds.y-bounds.x).strip_edges()
		if index == line_limit-1:
			while not line.is_empty() and font.get_string_size(line+"…",HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x > width:
				line = line.left(-1).strip_edges(false,true)
			line += "…"
		lines.append(line)
	return "\n".join(lines)


func refresh(refresh_flow: bool = true) -> void:
	if config.is_empty() or _pending:
		return
	public_view = public_view_getter.call() if public_view_getter.is_valid() else GameState.case_board_view()
	visible = bool(public_view.get("enabled",false))
	if not visible:
		return
	var closed := bool(public_view.get("closed",false))
	var phase := str(public_view.get("phase","questions"))
	var prelude: Dictionary = _blocking_prelude()
	# Free conversation can change energy while the optional choices are open.
	# Keep the basic card path accessible when that saved eligibility changes.
	if not public_view.get("can_extra_question",false) or not prelude.is_empty():
		_extra_open = false
	if public_view.get("method_tools",[]).is_empty() or closed: _method_open = false
	heading.text = str(public_view.get("title",config.copy.heading))
	instruction.text = config.copy.closed_instruction if closed else (config.copy.question_round.format({"round":int(public_view.get("round",0))+1}) if phase == "questions" else (config.copy.cards_instruction if phase == "cards" else config.copy.deduction_instruction))
	if _extra_open:
		instruction.text = config.copy.extra_instruction
	if not prelude.is_empty() and not story_config.is_empty():
		instruction.text = str(story_config.copy.prelude_instruction)
	var reply := str(public_view.get("last_answer",""))
	speech_label.text = reply if not reply.is_empty() else str(public_view.get("question",config.copy.empty_speech))
	if reply.is_empty() and public_view.has("mentor_intro"): speech_label.text = str(public_view.mentor_intro)
	var story_lines: Array[String] = StoryUI.public_lines(public_view.get("story_lines",[]))
	var separator := str(story_config.get("copy",{}).get("separator","\n\n"))
	if not prelude.is_empty():
		var text := str(prelude.get("text",""))
		if not text.is_empty() and text not in story_lines:
			story_lines.append(text)
	if not story_lines.is_empty() and (reply.is_empty() or not prelude.is_empty()):
		speech_label.text = separator.join(story_lines)
	var guest_info := str(public_view.get("guest_information",""))
	if not public_view.has("guest_information"):
		var guest: Dictionary = public_view.get("guest",{})
		if not public_view.has("guest"): guest = GameState.divination_view().get("guest",{})
		guest_info = Nationality.information(guest)
	if not guest_info.is_empty(): speech_label.text = guest_info+"\n\n"+speech_label.text
	cards_row.visible = not _extra_open and not _method_open
	_refresh_cards()
	# The question/card pages do not display the deduction book. Populate
	# its rows when they become relevant, including a resumed deduction.
	if not OS.has_feature("web") or phase == "deduction" or closed:
		_refresh_slots()
	# Keep newly earned material available for the question feedback flight.
	if not OS.has_feature("web") or phase != "questions" or int(public_view.get("round",0)) > 0:
		_refresh_evidence()
	_refresh_questions()
	_refresh_advice()
	extra_button.visible = bool(public_view.get("can_extra_question",false)) and not closed
	eliminate_button.visible = bool(public_view.get("can_eliminate",false)) and not closed
	method_button.visible = not public_view.get("method_tools",[]).is_empty() and not closed
	utility_buttons.visible = not closed and prelude.is_empty() and (phase != "questions" or method_button.visible)
	end_button.visible = closed
	reaction_panel.visible = closed
	speech_panel.visible = not closed
	if closed:
		reaction_title.text = str(public_view.get("title",config.copy.heading))
		reaction_label.text = str(public_view.get("reaction",config.copy.reaction_empty))
		if not story_lines.is_empty():
			reaction_label.text += separator+separator.join(story_lines)
	_set_busy(bool(host.busy) if is_instance_valid(host) else false)
	_refresh_material_name()
	if refresh_flow and is_instance_valid(flow): flow.refresh()

func _blocking_prelude() -> Dictionary:
	var value: Variant = public_view.get("prelude",{})
	return value if value is Dictionary and value.get("blocks_progress",false) else {}

func _refresh_cards() -> void:
	var cards: Array = public_view.get("cards",[])
	for index: int in range(card_nodes.size()):
		var button := card_nodes[index]
		var row: Dictionary = cards[index] if index < cards.size() else {"index":index,"revealed":false}
		var revealed := bool(row.get("revealed",false))
		button.set_meta("revealed",revealed)
		button.set_meta("available",revealed or (bool(row.get("enabled",false)) and not public_view.get("closed",false) and _blocking_prelude().is_empty()))
		var art: TextureRect = button.get_node("CardArt")
		art.texture = CardArt.texture(str(row.get("deck_id","")),card_art_index) if revealed else load(str(config.assets.card_back))
		button.get_node("CardBlankFace").visible = revealed and art.texture == null
		button.get_node("CardOrnament").hide()
		button.get_node("CardRank").text = str(row.get("mark",row.get("suit",""))) if revealed and art.texture == null else ""
		var display_name := str(row.get("name",""))
		if display_name.is_empty(): display_name = str(config.card_view.fallback)
		button.get_node("CardName").text = display_name if revealed else ""
		button.get_node("CardName").visible = revealed
		var reason := str(row.get("reason",""))
		UI.set_disabled_reason(button,reason)
		if reason.is_empty():
			button.tooltip_text = display_name if revealed else config.copy.card_tooltip
	_queue_table_layout()

func button_card_revealed(index: int) -> bool:
	return index >= 0 and index < public_view.get("cards",[]).size() and public_view.cards[index].get("revealed",false)

func show_card_zoom(index: int) -> void:
	if not button_card_revealed(index): return
	if is_instance_valid(card_zoom): card_zoom.close_requested.emit()
	card_zoom = CardZoom.open(host,public_view.cards[index],card_art_index)

func _refresh_questions() -> void:
	if _method_open:
		var tools: Array = public_view.get("method_tools",[])
		question_buttons.visible = true
		question_buttons.offset_top = -Units.local(self,float(config.layout.card_height)+float(config.layout.question_gap))
		question_buttons.offset_bottom = -Units.local(self,float(config.layout.question_gap))
		var tool_signature := JSON.stringify(tools)+"methods"
		if tool_signature == _question_signature: return
		_question_signature = tool_signature
		_clear(question_buttons)
		for tool: Dictionary in tools:
			var button := _button(str(tool.text),func(): await _submit(tool.action,tool.params))
			button.name = "CaseMethod_"+str(question_buttons.get_child_count())
			button.set_meta("available",true)
			Units.minimum(button,Vector2(0,float(config.layout.question_height)))
			question_buttons.add_child(button)
		return
	var prelude := _blocking_prelude()
	var blocked := not prelude.is_empty()
	var rows: Array = prelude.get("options",[]) if blocked else (public_view.get("extra_questions",[]) if _extra_open else public_view.get("questions",[]))
	question_buttons.visible = (blocked or public_view.get("phase") == "questions" or _extra_open) and not public_view.get("closed",false)
	question_buttons.offset_top = -Units.local(self,float(config.layout.card_height)+float(config.layout.question_gap)) if _extra_open else 0.0
	question_buttons.offset_bottom = -Units.local(self,float(config.layout.question_gap)) if _extra_open else Units.local(self,float(config.layout.question_height))
	var signature := JSON.stringify([rows,_extra_open,prelude.get("id","")])
	if signature == _question_signature:
		return
	_question_signature = signature
	_clear(question_buttons)
	for row: Dictionary in rows:
		var action := "story_choice" if blocked else ("case_extra_question" if _extra_open else "case_question")
		var payload := {"choice_id":row.id} if blocked else {"question_id":row.id}
		var button := _button(str(row.get("text","")),func(): await _submit(action,payload))
		button.name = ("StoryChoice_" if blocked else "CaseQuestion_")+str(question_buttons.get_child_count())
		if blocked:
			button.set_meta("choice_id",str(row.id))
		button.set_meta("available",bool(row.get("enabled",true)))
		Units.minimum(button,Vector2(0,float(config.layout.question_height)))
		UI.set_disabled_reason(button,str(row.get("reason","")))
		question_buttons.add_child(button)

func _refresh_advice() -> void:
	var rows: Array = public_view.get("advice",[])
	advice_buttons.visible = public_view.get("phase") == "deduction" and not _extra_open and not _method_open and not public_view.get("closed",false) and _blocking_prelude().is_empty()
	var signature := JSON.stringify(rows)
	if signature == _advice_signature:
		return
	_advice_signature = signature
	_clear(advice_buttons)
	for row: Dictionary in rows:
		var text: String = str(row.text)
		var button := _button(text,func(): await _submit("case_close",{"advice_id":row.id}))
		button.name = "CaseAdvice_"+str(advice_buttons.get_child_count())
		button.set_meta("available",bool(row.get("enabled",false)))
		UI.set_disabled_reason(button,str(row.get("reason","")))
		advice_buttons.add_child(button)
		button.theme_type_variation = "WaxButton"
		Materials.apply_button(button,"wax","case_advice_"+str(row.id))

func _refresh_slots() -> void:
	var rows: Array = public_view.get("slots",[])
	for index: int in range(rows.size()):
		var row: Dictionary = rows[index]
		var slot: Control = slot_nodes.get(str(row.id),slot_nodes.get(str(index)))
		if slot == null: continue
		slot.slot_id = row.id
		slot_nodes[row.id] = slot
		var signature := JSON.stringify(row)+str(public_view.get("closed",false))+str(_blocking_prelude().is_empty())
		if _slot_signatures.get(row.id) == signature: continue
		_slot_signatures[row.id] = signature
		_clear(slot)
		Materials.apply_panel(slot,"plain")
		queue_units(slot)
		var column := VBoxContainer.new()
		column.name = "CaseSlotContent"
		column.mouse_filter = Control.MOUSE_FILTER_IGNORE
		Units.constant(column,"separation",config.layout.slot_gap,1)
		slot.add_child(column)
		var header := HBoxContainer.new()
		header.mouse_filter = Control.MOUSE_FILTER_IGNORE
		column.add_child(header)
		var title_text: String = String(learning_copy.get("key_label","{title}")).format({"title":row.title}) if row.get("critical_hint",false) else str(row.title)
		var title := _label(title_text,int(config.layout.body_font))
		title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		header.add_child(title)
		var status_key := "slot_sealed" if not str(row.get("selected","")).is_empty() else ("slot_attached" if not row.get("attached_ids",[]).is_empty() else "slot_empty")
		var status := _label(str(config.flow[status_key]),int(config.layout.small_font))
		status.name = "CaseSlotStatus"
		status.autowrap_mode = TextServer.AUTOWRAP_OFF
		status.add_theme_color_override("font_color",Color(config.colors.muted))
		header.add_child(status)
		if not row.get("unlocked",false):
			var locked := _label(config.copy.locked,int(config.layout.small_font))
			locked.size_flags_vertical = Control.SIZE_EXPAND_FILL
			column.add_child(locked)
		else:
			var answers := GridContainer.new()
			answers.name = "CaseAnswerRow"
			answers.columns = 1
			answers.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			Units.constant(answers,"h_separation",config.layout.question_gap,0)
			Units.constant(answers,"v_separation",config.layout.question_gap,1)
			answers.size_flags_vertical = Control.SIZE_EXPAND_FILL
			column.add_child(answers)
			for answer: Dictionary in row.get("candidates",[]):
				var button := _button(str(answer.text),func(): await _activate_candidate(str(row.id),str(answer.id)))
				button.name = "CaseAnswer_"+str(answers.get_child_count())
				Units.font(button,"font_size",float(config.layout.answer_font))
				button.mouse_filter = Control.MOUSE_FILTER_PASS
				button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				button.set_meta("available",bool(answer.get("enabled",true)) and not public_view.get("closed",false) and _blocking_prelude().is_empty())
				UI.set_disabled_reason(button,str(answer.get("reason","")))
				answers.add_child(button)
				var selected: bool = str(row.get("selected","")) == str(answer.id)
				Materials.apply_candidate(button,str(row.id)+":"+str(answer.id),selected)
				# The page width is the strict boundary. Small rotations used on
				# loose paper elsewhere would push this candidate across the spine.
				button.rotation = 0.0
				button.set_meta("material_static_angle",0.0)
				button.clip_contents = true
				var stamp: Control = button.get_node_or_null("MaterialSelectionStamp")
				if not selected and stamp != null:
					button.remove_child(stamp)
					stamp.queue_free()
				elif stamp != null:
					# Adopt the single material-owned stamp; keep the historical lookup API.
					stamp.name = "CaseWaxSeal"
					stamp.tooltip_text = config.copy.sealed
					var stamp_margin_design: float = stamp.size.x/Units.vector(self,Vector2.ONE).x+float(config.flow.gap)
					for state: String in ["normal","hover","pressed","disabled"]:
						var safe_style := button.get_theme_stylebox(state)
						if safe_style != null: safe_style.content_margin_right = maxf(safe_style.content_margin_right,stamp_margin_design)
		if row.get("attached_ids",[]).is_empty(): _make_empty_drop_outline(slot)
	_queue_material_pages()

func _refresh_evidence() -> void:
	var rows: Array = public_view.get("evidence",[])
	var signature := JSON.stringify([rows,public_view.get("phase"),public_view.get("closed",false)])
	_refresh_evidence_selection()
	if signature == _evidence_signature: return
	_evidence_signature = signature
	_clear(evidence_box)
	if rows.is_empty():
		var guidance := _label(config.copy.evidence_empty,int(config.layout.small_font))
		guidance.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		evidence_box.add_child(guidance)
	for row: Dictionary in rows:
		var token := EvidenceToken.new()
		token.name = "CaseEvidence_"+str(evidence_box.get_child_count())
		token.evidence_id = row.id
		token.drag_label = str(row.text)
		var kind := str(row.get("kind",""))
		var source: String = str(row.get("source",config.copy.get(kind,config.copy.testimony)))
		token.text = source+" · "+str(row.text)
		token.tooltip_text = token.text
		token.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		Units.font(token,"font_size",float(config.layout.small_font))
		Units.minimum(token,Vector2(0,float(config.layout.evidence_height)))
		token.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		token.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
		var attachable: bool = not row.get("bonus",false) and public_view.get("phase") == "deduction" and not public_view.get("closed",false)
		token.set_meta("available",attachable)
		if row.get("bonus",false):
			token.disabled = true
			UI.explain_disabled(token,show_disabled_reason)
			UI.set_disabled_reason(token,str(config.copy.bonus_evidence))
		Materials.apply_evidence(token,kind,str(row.id))
		token.toggle_mode = true
		token.set_pressed_no_signal(str(row.id) == _selected_evidence)
		token.drag_preview_factory = func() -> Control: return Materials.make_drag_preview(token.drag_label,kind,str(row.id))
		# EvidenceToken is constructed directly, so it has no UIkit sound callback.
		token.button_down.connect(_play_material_paper_sound.bind(token))
		token.pressed.connect(func():
			_selected_evidence = str(row.id)
			_refresh_evidence_selection()
			# Refreshing the whole flow can briefly resize the notebook and clamp its scroll.
			if is_instance_valid(flow): flow.guide_arrow.queue_redraw()
			if uses_compact_material_tabs():
				_show_materials(false)
				_scroll_to_eligible_slot.call_deferred())
		evidence_box.add_child(token)
	_queue_material_pages()

func _refresh_evidence_selection() -> void:
	evidence_title.text = config.copy.selected_material if not _selected_evidence.is_empty() else config.copy.evidence_title
	for token: Node in evidence_box.get_children():
		if token is EvidenceToken:
			token.set_pressed_no_signal(token.evidence_id == _selected_evidence)


func queue_units(control: Control) -> void:
	if is_instance_valid(host) and host.has_method("queue_case_units"):
		host.queue_case_units(control)


func _clear(node: Node) -> void:
	for child: Node in node.get_children():
		node.remove_child(child)
		child.queue_free()

func _set_busy(value: bool) -> void:
	for button: Node in find_children("*","Button",true,false):
		button.disabled = value or not bool(button.get_meta("available",true))

func show_disabled_reason(message: String) -> void:
	if is_instance_valid(host) and not _pending and not host.busy:
		host.show_notice(message)

func can_drop_material(slot_id: String, payload: Variant) -> bool:
	return not _pending and not bool(host.busy) and _blocking_prelude().is_empty() and public_view.get("phase") == "deduction" and not public_view.get("closed",false) and payload is Dictionary and payload.get("kind") == "case_evidence" and payload.get("evidence_id") is String and slot_nodes.has(slot_id) and public_view.get("evidence",[]).any(func(row: Dictionary) -> bool: return row.id == payload.evidence_id and not row.get("bonus",false))

func activate_slot(slot_id: String) -> void:
	if _elimination_open:
		_elimination_open = false
		await _submit("case_eliminate",{"slot_id":slot_id})
	elif not _selected_evidence.is_empty():
		await attach_material(slot_id,_selected_evidence)

func _activate_candidate(slot_id: String, answer_id: String) -> void:
	if _elimination_open or not _selected_evidence.is_empty():
		await activate_slot(slot_id)
	else:
		await _submit("case_choose_answer",{"slot_id":slot_id,"answer_id":answer_id})

func attach_material(slot_id: String, evidence_id: String) -> void:
	var payload := {"kind":"case_evidence","evidence_id":evidence_id}
	if not can_drop_material(slot_id,payload):
		return
	# Relevance is public routing, never correctness. Incorrect material receives
	# an immediate nudge and still leaves the saved state completely untouched.
	var related: bool = public_view.evidence.any(func(row: Dictionary) -> bool: return row.id == evidence_id and slot_id in row.slot_ids)
	if not related:
		host.show_notice(config.copy.not_related)
		_feedback("cancel",slot_nodes[slot_id],false)
		return
	await _submit("case_attach_evidence",{"slot_id":slot_id,"evidence_id":evidence_id})

func _submit(action: String, values: Dictionary, command_id: String = "") -> Dictionary:
	if _pending or not is_instance_valid(host) or host.busy:
		return {}
	_pending = true
	_set_busy(true)
	if is_instance_valid(flow): flow.refresh()
	var target: Control = card_nodes[int(values.card_index)] if action == "case_flip_card" else slot_nodes.get(str(values.get("slot_id","")),question_area)
	var source_position := Vector2.ZERO
	var flying_text := ""
	var before_evidence: Array = public_view.get("evidence",[]).map(func(row: Dictionary) -> String: return str(row.id))
	if action == "case_attach_evidence":
		for token: Node in evidence_box.get_children():
			if token.get("evidence_id") == values.get("evidence_id"):
				source_position = canvas.get_global_transform().affine_inverse()*token.get_global_rect().get_center()
				flying_text = token.text
	var result: Dictionary
	if command_submitter.is_valid():
		result = await command_submitter.call(action,values)
	else:
		result = await host.run_action(action,values) if command_id.is_empty() else await host.run_action(action,values,command_id)
	if not is_instance_valid(self) or not is_inside_tree():
		return result
	_pending = false
	if result.get("success",false):
		_method_open = false
		if action == "case_extra_question":
			_extra_open = false
		var previous_scroll := 0
		if action == "case_attach_evidence":
			_selected_evidence = ""
			if is_instance_valid(book_slot_scroll): previous_scroll = book_slot_scroll.scroll_vertical
		if action == "case_flip_card":
			_feedback(config.committed_sounds.case_flip_card,target,true)
			await _animate_saved_flip(target)
		else: refresh()
		if action == "story_choice":
			story_choice_saved.emit()
		if action == "case_attach_evidence":
			if uses_compact_material_tabs():
				_fly_material(source_position,target,flying_text)
				var more := _filled_slot_count() < int(public_view.get("slots",[]).size())
				_show_materials(more)
				if not more: book_slot_scroll.scroll_vertical = 0
			else:
				_present_attached_material(source_position,target,flying_text,previous_scroll)
		elif action in ["case_question","case_extra_question"]:
			var reply_origin: Vector2 = canvas.get_global_transform().affine_inverse()*speech_panel.get_global_rect().get_center()
			for token: Node in evidence_box.get_children():
				if token.get("evidence_id") is String and token.evidence_id not in before_evidence:
					_fly_material(reply_origin,token,token.text)
		if action != "case_flip_card":
			_feedback(config.committed_sounds.get(action,config.committed_sounds.default),target,true,action)
	else:
		refresh()
		_feedback("cancel",target,false)
	return result

func _animate_saved_flip(target: Control) -> void:
	var wind := get_node_or_null("/root/WindField")
	if wind != null and wind.reduced_motion:
		refresh()
		return
	_pending = true
	_set_busy(true)
	if is_instance_valid(flow): flow.refresh()
	var art: Control = target.get_node_or_null("CardArt")
	if art == null:
		_pending = false
		refresh()
		return
	art.pivot_offset = art.size/2.0
	var half: float = float(config.layout.flip_seconds)*0.5
	var shrink := create_tween()
	shrink.tween_property(art,"scale:x",0.0,half)
	await shrink.finished
	if not is_inside_tree(): return
	_pending = false
	refresh()
	for child_name: String in ["CardName","CardRank","CardClueStrip"]:
		target.get_node(child_name).modulate.a = 0.0
	_pending = true
	_set_busy(true)
	if is_instance_valid(flow): flow.refresh()
	var expand := create_tween().set_parallel(true)
	expand.tween_property(art,"scale:x",1.0,half)
	for child_name: String in ["CardName","CardRank","CardClueStrip"]:
		expand.tween_property(target.get_node(child_name),"modulate:a",1.0,half)
	await expand.finished
	_pending = false
	refresh()
	if ViewportMetrics.measure(self).get("compact",false): return
	var strip: Control = target.get_node("CardClueStrip")
	var origin := strip.position
	strip.position.y -= Units.local(self,float(config.card_view.strip_slide))
	create_tween().tween_property(strip,"position",origin,float(config.card_view.strip_seconds))

func _present_attached_material(origin: Vector2, slot: Control, text: String, previous_scroll: int) -> void:
	if is_instance_valid(book_slot_scroll):
		# The saved answer grid and the scroll range settle after refresh().
		await get_tree().process_frame
		if not is_instance_valid(slot) or not slot.is_visible_in_tree(): return
		var scroll := book_slot_scroll
		var local_top := (scroll.get_global_transform().affine_inverse()*slot.global_position).y
		var top := local_top+scroll.scroll_vertical
		var bottom := top+slot.size.y
		var height := scroll.size.y
		var offset := float(previous_scroll)
		if slot.size.y <= height:
			offset = clampf(offset,bottom-height,top)
		elif offset+height <= top:
			offset = top
		elif offset >= bottom:
			offset = bottom-height
		var desired := roundi(offset)
		if desired != scroll.scroll_vertical:
			scroll.scroll_vertical = desired
			await get_tree().process_frame
			if not is_instance_valid(slot) or not slot.is_visible_in_tree(): return
	_fly_material(origin,slot,text)

func _fly_material(origin: Vector2, target: Control, text: String) -> void:
	var reduced := get_node_or_null("/root/WindField")
	if reduced != null and reduced.reduced_motion:
		return
	var paper_token := PanelContainer.new()
	paper_token.name = "CaseSavedMaterialFlight"
	paper_token.mouse_filter = Control.MOUSE_FILTER_IGNORE
	Materials.apply_panel(paper_token,"smalltag","neutral")
	paper_token.set_meta("material_fixed_layout",true)
	canvas.add_child(paper_token)
	paper_token.size = Units.vector(self,Vector2(config.layout.fly_width,config.layout.fly_height))
	paper_token.position = origin-paper_token.size/2.0
	var label := _label(text,int(config.layout.small_font))
	label.clip_text = false
	paper_token.add_child(label)
	Units.minimum(label,Vector2(float(config.layout.fly_width),0))
	Units.ensure_tree(paper_token)
	var destination: Vector2 = canvas.get_global_transform().affine_inverse()*target.get_global_rect().get_center()-paper_token.size/2.0
	var tween := create_tween()
	tween.tween_property(paper_token,"position",destination,float(config.layout.feedback_seconds)).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tween.tween_callback(paper_token.queue_free)

func _feedback(sound: String, target: Control, success: bool, action: String = "") -> void:
	var audio := get_tree().root.find_child("ShopAudio",true,false)
	if audio != null: audio.play_ui(sound)
	if not is_instance_valid(target): return
	var reduced := get_node_or_null("/root/WindField")
	if reduced != null and reduced.reduced_motion: return
	if success and action not in ["case_flip_card","case_attach_evidence","case_choose_answer"]: return
	var duration := float(config.layout.feedback_seconds)
	if success and action == "case_flip_card":
		var art: Control = target.get_node_or_null("CardArt")
		if art != null:
			art.pivot_offset = art.size/2.0
			art.scale.x = 0.0
			create_tween().tween_property(art,"scale:x",1.0,float(config.layout.flip_seconds)).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	elif success and action == "case_choose_answer":
		var seal: Control = target.find_child("CaseWaxSeal",true,false)
		if seal != null:
			var running: Variant = seal.get_meta("material_stamp_tween") if seal.has_meta("material_stamp_tween") else null
			if not (running is Tween and running.is_valid() and running.is_running()): Materials.animate_stamp(seal)
	elif not success:
		var origin := target.position
		var tween := create_tween()
		tween.tween_property(target,"position:x",origin.x+Units.local(self,float(config.layout.reject_offset)),duration/3.0)
		tween.tween_property(target,"position:x",origin.x-Units.local(self,float(config.layout.reject_offset)),duration/3.0)
		tween.tween_property(target,"position",origin,duration/3.0)

func _build_short_drawer() -> void:
	responsive_config = ResponsiveConfig.load_config()
	if responsive_config.is_empty(): return
	drawer_backdrop = ColorRect.new()
	drawer_backdrop.name = "CaseToolsBackdrop"
	drawer_backdrop.color = Color(responsive_config.overlay_color)
	drawer_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	drawer_backdrop.gui_input.connect(func(event: InputEvent):
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			set_drawer_expanded(false,false)
			accept_event())
	canvas.add_child(drawer_backdrop)
	canvas.move_child(drawer_backdrop,0)
	drawer_toggle = _button(str(responsive_config.copy.case_open),func(): set_drawer_expanded(not drawer_open,false))
	drawer_toggle.name = "CaseToolsBookmark"
	canvas.add_child(drawer_toggle)
	drawer_backdrop.hide()
	drawer_toggle.hide()

func _layout_short_drawer() -> void:
	if not is_inside_tree() or is_queued_for_deletion() or responsive_config.is_empty() or not is_instance_valid(drawer_toggle): return
	if is_instance_valid(flow):
		drawer_toggle.text = str(responsive_config.copy.case_close if drawer_open else responsive_config.copy.case_open)
		flow.refresh()
		input_overlay_changed.emit()
		return
	var metrics: Dictionary = ViewportMetrics.measure(self)
	if not ViewportMetrics.valid(metrics): return
	var material: Dictionary = Materials.load_config()
	if material.is_empty():
		_layout_legacy_paper(metrics)
		return
	var margin: float = Units.css(self,float(responsive_config.safe_margin))
	var width: float = minf(Units.css(self,float(material.layout.book_preferred_width)),float(metrics.visible_css.x)-margin*2.0)
	var height: float = float(metrics.visible_css.y) if metrics.short else minf(Units.css(self,float(material.layout.book_preferred_height)),float(metrics.visible_css.y)-margin*2.0)
	var top: float = 0.0 if metrics.short else (float(metrics.visible_css.y)-height)*0.5
	var available := Rect2(Vector2(float(metrics.visible_css.x)-width-(0.0 if metrics.short else margin),top),Vector2(width,height))
	var minimum := Units.css_vector(self,Vector2(material.layout.book_minimum_size[0],material.layout.book_minimum_size[1]))
	ResponsiveLayout.apply(paper,ResponsiveLayout.fit_minimum(minimum,available,metrics,Vector2(0.5,0.5),true))
	paper.set_meta("material_fixed_layout",bool(metrics.short))
	paper.z_index = int(responsive_config.overlay_z)+1
	paper.visible = drawer_open
	ResponsiveLayout.apply(drawer_backdrop,ResponsiveLayout.fit_minimum(metrics.visible_css,Rect2(Vector2.ZERO,metrics.visible_css),metrics))
	drawer_backdrop.z_index = int(responsive_config.overlay_z)
	drawer_backdrop.visible = drawer_open
	drawer_toggle.text = str(responsive_config.copy.case_close if drawer_open else responsive_config.copy.case_open)
	var toggle_size := Units.css_vector(self,Vector2(responsive_config.toggle_size[0],responsive_config.toggle_size[1])).max(drawer_toggle.get_combined_minimum_size()*metrics.css_per_local_unit)
	var left: float = available.position.x-toggle_size.x if drawer_open else float(metrics.visible_css.x)-toggle_size.x
	var toggle_top: float = maxf(Units.css(self,float(responsive_config.toggle_top)),top) if drawer_open else Units.css(self,float(responsive_config.toggle_top))
	ResponsiveLayout.apply(drawer_toggle,ResponsiveLayout.fit_minimum(toggle_size,Rect2(Vector2(maxf(0,left),toggle_top),toggle_size),metrics))
	drawer_toggle.z_index = int(responsive_config.overlay_z)+2
	drawer_toggle.show()
	_queue_material_pages()
	_layout_material_speech()
	_notify_material_dimming()
	input_overlay_changed.emit()

func input_overlay_open() -> bool:
	return is_visible_in_tree() and drawer_open and is_instance_valid(paper) and paper.visible

func set_drawer_expanded(value: bool, _animate: bool = false) -> void:
	drawer_open = value
	_layout_short_drawer()
	if value and is_instance_valid(drawer_toggle): drawer_toggle.grab_focus()

func consume_drawer_event(event: InputEventMouseButton) -> bool:
	# The case notebook is an inline content panel, never a modal shield.
	if is_instance_valid(flow): return false
	var metrics: Dictionary = ViewportMetrics.measure(self)
	if not is_visible_in_tree() or not drawer_open or not ViewportMetrics.valid(metrics) or (not metrics.short and Materials.load_config().is_empty()) or not event.pressed: return false
	var point: Vector2 = event.position*metrics.css_per_local_unit
	if ViewportMetrics.css_rect(paper,metrics).has_point(point) or ViewportMetrics.css_rect(drawer_toggle,metrics).has_point(point): return false
	if event.button_index == MOUSE_BUTTON_LEFT: set_drawer_expanded(false,false)
	return true

func _on_client_resized() -> void:
	if _layout_pending: return
	_layout_pending = true
	_layout.call_deferred()

func _layout_legacy_paper(metrics: Dictionary) -> void:
	if responsive_config.is_empty() or not is_instance_valid(drawer_toggle): return
	if not ViewportMetrics.valid(metrics): return
	if not metrics.short:
		drawer_backdrop.hide()
		drawer_toggle.hide()
		paper.scale = Vector2.ONE
		paper.rotation = 0
		paper.z_index = 0
		paper.visible = true
		_place(paper,config.layout.board_rect)
		return
	var available: Rect2 = ResponsiveLayout.drawer_box(metrics,Units.css(self,float(responsive_config.case_drawer_width)))
	var minimum := Units.css_vector(self,Vector2(config.layout.board_rect[2],config.layout.board_rect[3])).max(paper.get_combined_minimum_size()*metrics.css_per_local_unit)
	ResponsiveLayout.apply(paper,ResponsiveLayout.fit_minimum(minimum,available,metrics,Vector2(0.5,0.5),true))
	paper.z_index = int(responsive_config.overlay_z)+1
	paper.visible = drawer_open
	ResponsiveLayout.apply(drawer_backdrop,ResponsiveLayout.fit_minimum(metrics.visible_css,Rect2(Vector2.ZERO,metrics.visible_css),metrics))
	drawer_backdrop.z_index = int(responsive_config.overlay_z)
	drawer_backdrop.visible = drawer_open
	drawer_toggle.text = str(responsive_config.copy.case_close if drawer_open else responsive_config.copy.case_open)
	var toggle_size := Units.css_vector(self,Vector2(responsive_config.toggle_size[0],responsive_config.toggle_size[1])).max(drawer_toggle.get_combined_minimum_size()*metrics.css_per_local_unit)
	var left: float = available.position.x-toggle_size.x if drawer_open else float(metrics.visible_css.x)-toggle_size.x
	ResponsiveLayout.apply(drawer_toggle,ResponsiveLayout.fit_minimum(toggle_size,Rect2(Vector2(maxf(0,left),Units.css(self,float(responsive_config.toggle_top))),toggle_size),metrics))
	drawer_toggle.z_index = int(responsive_config.overlay_z)+2
	drawer_toggle.show()

func _setup_materials() -> void:
	var material: Dictionary = Materials.load_config()
	if material.is_empty(): return
	Materials.apply_panel(paper,"notebook")
	Materials.apply_panel(speech_panel,"letter")
	Materials.apply_panel(reaction_panel,"letter")
	var heading_paper: Control = canvas.get_node("CaseHeadingPaper")
	Materials.apply_panel(heading_paper,"plain")
	var heading_vine: TextureRect = Materials.make_divider()
	heading_vine.name = "CaseHeadingVine"
	heading_paper.add_child(heading_vine)
	heading_vine.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	if not material.is_empty(): heading_vine.offset_top = -Units.local(self,float(material.layout.divider_height))
	var old_parent: Node = slot_area.get_parent()
	old_parent.remove_child(slot_area)
	book_slot_scroll = ScrollContainer.new()
	book_slot_scroll.name = "CaseNotebookSlotsScroll"
	book_slot_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	paper.add_child(book_slot_scroll)
	var slots_page := MarginContainer.new()
	slots_page.name = "CaseNotebookSlotPage"
	slots_page.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slots_page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slots_page.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	book_slot_scroll.add_child(slots_page)
	slots_page.add_child(slot_area)
	var last_slot := slot_area.get_child(-1) as Control
	var update_slot_tail := func():
		var height := ceili(last_slot.get_combined_minimum_size().y)
		if slots_page.get_theme_constant("margin_bottom") != height:
			slots_page.add_theme_constant_override("margin_bottom",height)
	last_slot.minimum_size_changed.connect(update_slot_tail)
	update_slot_tail.call()
	book_left_vine = Materials.make_divider()
	book_left_vine.name = "CaseNotebookLeftVine"
	paper.add_child(book_left_vine)
	book_right_vine = Materials.make_divider()
	book_right_vine.name = "CaseNotebookRightVine"
	paper.add_child(book_right_vine)
	compact_tabs = HBoxContainer.new()
	compact_tabs.name = "CaseCompactTabs"
	compact_tabs.hide()
	paper.add_child(compact_tabs)
	for tab: String in ["slots","materials"]:
		var button := UI.button("",_show_materials.bind(tab == "materials"))
		button.name = "CaseTab_"+tab
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.toggle_mode = true
		compact_tabs.add_child(button)
	compact_selection = _label("",int(config.layout.body_font))
	compact_selection.name = "CaseCompactSelection"
	compact_selection.hide()
	paper.add_child(compact_selection)
	compact_selection.minimum_size_changed.connect(_queue_material_pages)
	evidence_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	speech_nameplate = Panel.new()
	speech_nameplate.name = "CaseGuestNameplate"
	speech_nameplate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	speech_panel.add_child(speech_nameplate)
	Materials.apply_panel(speech_nameplate,"smalltag","cream")
	speech_name = _label("",int(config.layout.body_font))
	speech_name.name = "CaseGuestNameText"
	speech_name.autowrap_mode = TextServer.AUTOWRAP_OFF
	speech_nameplate.add_child(speech_name)
	reaction_nameplate = Panel.new()
	reaction_nameplate.name = "CaseReactionGuestNameplate"
	reaction_nameplate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	reaction_panel.add_child(reaction_nameplate)
	Materials.apply_panel(reaction_nameplate,"smalltag","cream")
	reaction_name = _label("",int(config.layout.body_font))
	reaction_name.name = "CaseGuestNameText"
	reaction_name.autowrap_mode = TextServer.AUTOWRAP_OFF
	reaction_nameplate.add_child(reaction_name)
	paper.resized.connect(_queue_material_pages)
	book_slot_scroll.resized.connect(_queue_material_pages)
	Materials.apply_button(extra_button,"paper_tag","case_extra_question")
	Materials.apply_button(eliminate_button,"paper_tag","case_eliminate")
	Materials.apply_button(end_button,"paper_tag","case_end")
	Materials.apply_button(drawer_toggle,"paper_tag","case_drawer")
	# This transparent input shield remains a blocker; dim only the scene below,
	# not the header/cards/nameplate a second time.
	drawer_backdrop.color = Color.TRANSPARENT
	_refresh_material_name()
	_queue_material_pages()

func _refresh_material_name() -> void:
	if not is_instance_valid(speech_nameplate): return
	var guest: Dictionary = public_view.get("guest",GameState.divination_view().get("guest",{}))
	var padding: float = Units.local(self,float(config.layout.padding))
	var compact: bool = ViewportMetrics.measure(self).get("compact",false)
	for pair: Array in [[speech_nameplate,speech_name,speech_panel],[reaction_nameplate,reaction_name,reaction_panel]]:
		var nameplate: Control = pair[0]
		var label: Label = pair[1]
		var parent: Control = pair[2]
		label.text = str(guest.get("name",""))
		Units.font(label,"font_size",float(config.layout.body_font))
		label.position = Vector2(padding,padding*0.5)
		label.size = label.get_combined_minimum_size()
		nameplate.size = label.size+Vector2(padding*2.0,padding)
		nameplate.position = Vector2(padding,padding if compact else -nameplate.size.y*0.5)
		var bottom := nameplate.position.y+nameplate.size.y+padding
		for child: Node in parent.get_children():
			if child is MarginContainer: Units.constant(child,"margin_top",bottom/Units.local(self,1.0))
	if is_instance_valid(flow): flow.queue_layout()
	else: _layout_material_speech.call_deferred()

func _layout_material_speech() -> void:
	if not is_inside_tree() or not is_instance_valid(speech_panel) or Materials.load_config().is_empty(): return
	if is_instance_valid(flow):
		flow.layout()
		return
	var metrics: Dictionary = ViewportMetrics.measure(self)
	if not ViewportMetrics.valid(metrics): return
	var client: Vector2 = metrics.visible_css
	var margin: float = Units.css(self,float(responsive_config.safe_margin))
	var minimum := Units.css_vector(self,Vector2(config.layout.speech_rect[2],config.layout.speech_rect[3]))
	var parent: Node = get_parent()
	if parent != null:
		var conversation: Variant = parent.get("dialogue_panel")
		if conversation is Control: minimum = minimum.max(conversation.get_combined_minimum_size()*metrics.css_per_local_unit)
	var cards: Rect2 = ViewportMetrics.css_rect(cards_row,metrics)
	var right_space: float = client.x-margin-maxf(margin,cards.end.x+margin)
	var width: float = minf(minimum.x,right_space)
	var header_bottom := margin
	var bottom: float = client.y-margin
	if is_instance_valid(host):
		var header: Variant = host.get("shell_header")
		var dock: Variant = host.get("shell_dock")
		if header is Control: header_bottom = ViewportMetrics.css_rect(header,metrics).end.y
		if dock is Control: bottom = minf(bottom,ViewportMetrics.css_rect(dock,metrics).position.y-margin)
	var toggle_bottom: float = header_bottom
	if is_instance_valid(drawer_toggle) and drawer_toggle.is_visible_in_tree() and not drawer_open:
		toggle_bottom = maxf(toggle_bottom,ViewportMetrics.css_rect(drawer_toggle,metrics).end.y)
	var nameplate_half: float = speech_nameplate.size.y*metrics.css_per_local_unit.y*0.5 if is_instance_valid(speech_nameplate) else 0.0
	var top: float = maxf(header_bottom,toggle_bottom)+margin+nameplate_half
	var height: float = minf(minf(minimum.y,client.y*float(responsive_config.dialogue_max_ratio)),bottom-top)
	if width <= 0 or height <= 0: return
	var available := Rect2(Vector2(client.x-margin-width,top),Vector2(width,height))
	var layout: Dictionary = ResponsiveLayout.fit_minimum(minimum,available,metrics,Vector2(0.5,0),true)
	ResponsiveLayout.apply(speech_panel,layout)
	ResponsiveLayout.apply(reaction_panel,layout)
	var effective: Vector2 = speech_panel.get_global_transform_with_canvas().get_scale()*metrics.css_per_local_unit
	speech_panel.set_meta("material_effective_css_scale",effective)
	speech_panel.set_meta("material_effective_font_sizes",{"body":speech_label.get_theme_font_size("normal_font_size")*effective.y,"name":speech_name.get_theme_font_size("font_size")*effective.y})

func _queue_material_pages() -> void:
	_layout_material_pages.call_deferred()

func uses_compact_material_tabs() -> bool:
	var metrics := ViewportMetrics.measure(self)
	return metrics.get("compact",false) and not metrics.get("rotated",false)

func _layout_material_pages() -> void:
	if not is_instance_valid(paper) or not is_instance_valid(book_slot_scroll): return
	var metrics := ViewportMetrics.measure(self)
	var compact: bool = metrics.get("compact",false)
	var rotated: bool = metrics.get("rotated",false)
	for token: Control in evidence_box.get_children():
		if token is EvidenceToken: token.set_meta("touch_gesture_surface",rotated)
	for slot: Control in slot_area.get_children():
		var answers := slot.get_node_or_null("CaseSlotContent/CaseAnswerRow") as GridContainer
		if answers != null: answers.columns = 2 if metrics.get("short",false) and not compact else 1
	for decoration: Control in [book_title,book_left_vine,book_right_vine,evidence_title]:
		decoration.visible = not compact
	if compact and not rotated:
		_layout_compact_book()
		return
	compact_selection.hide()
	book_slot_scroll.show()
	evidence_scroll.show()
	_highlight_eligible_slots([])
	var material: Dictionary = Materials.load_config()
	var guides: Array = Materials.content_rects(paper.size,"notebook",Units.vector(self,Vector2.ONE))
	if material.is_empty() or guides.size() != 2: return
	var left: Rect2 = guides[0]
	var right: Rect2 = guides[1]
	var divider_height: float = Units.local(self,float(material.layout.divider_height))
	var gap: float = Units.local(self,float(material.layout.divider_gap))
	var title_height: float = Units.local(self,float(config.layout.board_title_rect[3]))
	book_title.position = left.position
	book_title.size = Vector2(left.size.x,title_height)
	book_left_vine.position = left.position+Vector2(0,title_height)
	book_left_vine.size = Vector2(left.size.x,divider_height)
	var left_heading := 0.0 if compact else title_height+divider_height+gap
	book_slot_scroll.position = left.position+Vector2(0,left_heading)
	book_slot_scroll.size = Vector2(left.size.x,maxf(1,left.size.y-left_heading))
	book_slot_scroll.clip_contents = true
	var evidence_heading_height: float = Units.local(self,float(config.layout.evidence_title_rect[3]))*2.0
	evidence_title.position = right.position
	evidence_title.size = Vector2(right.size.x,evidence_heading_height)
	book_right_vine.position = right.position+Vector2(0,evidence_heading_height)
	book_right_vine.size = Vector2(right.size.x,divider_height)
	var right_heading := 0.0 if compact else evidence_heading_height+divider_height+gap
	evidence_scroll.position = right.position+Vector2(0,right_heading)
	evidence_scroll.size = Vector2(right.size.x,maxf(1,right.size.y-right_heading))
	evidence_box.columns = 1 if compact else maxi(1,int(floor(float(config.layout.evidence_columns)/float(guides.size()))))
	if ViewportMetrics.valid(metrics):
		var effective: Vector2 = paper.get_global_transform_with_canvas().get_scale()*metrics.css_per_local_unit
		paper.set_meta("material_effective_css_scale",effective)
		paper.set_meta("material_effective_font_sizes",{"body":roundi(Units.local(self,float(config.layout.body_font)))*effective.y,"answer":roundi(Units.local(self,float(config.layout.answer_font)))*effective.y,"small":roundi(Units.local(self,float(config.layout.small_font)))*effective.y})
		paper.set_meta("material_content_rects",guides)

func _show_materials(value: bool) -> void:
	_materials_page = value
	if is_instance_valid(flow) and flow.compact_layout.active:
		flow.compact_layout.right_view.scroll_vertical = 0
	_layout_material_pages()

func _selected_material() -> Dictionary:
	if _selected_evidence.is_empty(): return {}
	for row: Dictionary in public_view.get("evidence",[]):
		if str(row.id) == _selected_evidence: return row
	return {}

func _filled_slot_count() -> int:
	return public_view.get("slots",[]).filter(func(row: Dictionary) -> bool: return not row.get("attached_ids",[]).is_empty()).size()

func _scroll_to_eligible_slot() -> void:
	# The newly visible page needs a frame before aligning the slot heading.
	await get_tree().process_frame
	if not is_inside_tree() or not book_slot_scroll.is_visible_in_tree() or not uses_compact_material_tabs(): return
	var targets: Array = _selected_material().get("slot_ids",[])
	if targets.is_empty(): return
	var first: String = targets[0]
	for row: Dictionary in public_view.get("slots",[]):
		if row.id in targets and row.get("attached_ids",[]).is_empty():
			first = row.id
			break
	var target: Control = slot_nodes.get(first)
	if is_instance_valid(target): book_slot_scroll.scroll_vertical = roundi(slot_area.position.y+target.position.y)

func _highlight_eligible_slots(eligible: Array) -> void:
	for slot: Control in slot_area.get_children():
		var active: bool = slot.slot_id in eligible
		var frame := slot.get_node_or_null("CaseEligibleTarget") as Panel
		if active and frame == null:
			frame = Panel.new()
			frame.name = "CaseEligibleTarget"
			frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
			frame.set_as_top_level(false)
			slot.add_child(frame)
			frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			var outline := StyleBoxFlat.new()
			outline.bg_color = Color.TRANSPARENT
			outline.border_color = Color(config.colors.seal)
			outline.set_border_width_all(int(config.layout.border)*2)
			frame.add_theme_stylebox_override("panel",outline)
		if frame != null: frame.visible = active

func _layout_compact_book() -> void:
	var gap := Units.vector(self,Vector2.ONE*float(responsive_config.compact.gap))
	var width := maxf(1,paper.size.x-gap.x*2)
	var slot_inset := gap+Units.vector(self,Vector2.ONE*float(config.layout.padding))
	var slot_width := maxf(1,paper.size.x-slot_inset.x*2)
	var copy: Dictionary = responsive_config.compact.copy
	var slots_tab := compact_tabs.get_child(0) as Button
	var materials_tab := compact_tabs.get_child(1) as Button
	slots_tab.text = str(copy.slots).format({"filled":_filled_slot_count(),"total":public_view.get("slots",[]).size()})
	materials_tab.text = str(copy.materials).format({"count":public_view.get("evidence",[]).size()})
	slots_tab.set_pressed_no_signal(not _materials_page)
	materials_tab.set_pressed_no_signal(_materials_page)
	var selected := _selected_material()
	compact_selection.visible = not _materials_page and not selected.is_empty()
	var slots_top := slot_inset.y
	if compact_selection.visible:
		compact_selection.position = slot_inset
		compact_selection.size.x = slot_width
		var material_text := " ".join(str(selected.text).split("\n",false)).strip_edges().trim_suffix("。")
		var preview := _card_clue_excerpt(material_text,compact_selection.get_theme_font("font"),compact_selection.get_theme_font_size("font_size"),slot_width,1)
		compact_selection.text = str(copy.selected_material).format({"material":preview})
		compact_selection.size.y = compact_selection.get_combined_minimum_size().y
		slots_top += compact_selection.size.y+gap.y
	book_slot_scroll.position = Vector2(slot_inset.x,slots_top)
	book_slot_scroll.size = Vector2(slot_width,maxf(1,paper.size.y-slots_top-gap.y))
	evidence_scroll.position = gap
	evidence_scroll.size = Vector2(width,maxf(1,paper.size.y-gap.y*2))
	book_slot_scroll.visible = not _materials_page
	evidence_scroll.visible = _materials_page
	evidence_box.columns = 1
	_highlight_eligible_slots(selected.get("slot_ids",[]))

func _make_empty_drop_outline(slot: Control) -> void:
	var material: Dictionary = Materials.load_config()
	if material.is_empty(): return
	var outline := Control.new()
	outline.name = "CaseDropOutline"
	outline.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slot.add_child(outline)
	outline.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	outline.draw.connect(func():
		var line: Dictionary = material.empty_slot
		var color := Color(line.color)
		var width: float = Units.local(self,float(line.width))
		var dash: float = Units.local(self,float(line.dash))
		var gap: float = Units.local(self,float(line.gap))
		var size: Vector2 = outline.size-Vector2.ONE*width
		var origin := Vector2.ONE*width*0.5
		var corners: Array[Vector2] = [origin,origin+Vector2(size.x,0),origin+size,origin+Vector2(0,size.y)]
		for index: int in range(corners.size()):
			var start: Vector2 = corners[index]
			var finish: Vector2 = corners[(index+1)%corners.size()]
			var direction: Vector2 = (finish-start).normalized()
			var length: float = start.distance_to(finish)
			var at := 0.0
			while at < length:
				outline.draw_line(start+direction*at,start+direction*minf(at+dash,length),color,width,true)
				at += dash+gap)
	outline.resized.connect(outline.queue_redraw)

func _play_material_paper_sound(button: BaseButton) -> void:
	var audio: Node = get_tree().root.find_child("ShopAudio",true,false)
	if audio != null: audio.play_ui(str(button.get_meta("material_audio_key","click")))

func _notify_material_dimming() -> void:
	var parent: Node = get_parent()
	if parent != null and parent.has_method("_update_material_scene_dimming"): parent.call("_update_material_scene_dimming")
	if parent != null and parent.has_method("_queue_layout"): parent.call("_queue_layout")
