extends RefCounted
## Reuses the same question, card, speech and notebook controls at both sizes.
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Layout = preload("res://scripts/ui/responsive_layout.gd")
const Units = preload("res://scripts/ui/ui_units.gd")

var flow: Control
var active := false
var left_view: ScrollContainer
var right_view: ScrollContainer
var portrait_frame: Control
var _left: VBoxContainer
var _right: VBoxContainer
var _portrait: Control
var _editor: Control
var _editor_parent: Node
var _portrait_parent: Node
var _portrait_placement: Dictionary = {}
var _step := -1
var _case_id := ""

func setup(owner: Control) -> void:
	flow = owner
	left_view = _scroll("CaseCompactLeft")
	right_view = _scroll("CaseCompactRight")
	_left = _column(left_view)
	_right = _column(right_view)
	portrait_frame = Control.new()
	portrait_frame.name = "CaseCompactPortrait"
	portrait_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	portrait_frame.clip_contents = true
	_left.add_child(portrait_frame)
	portrait_frame.resized.connect(_layout_portrait)

func _scroll(node_name: String) -> ScrollContainer:
	var scroll := ScrollContainer.new()
	scroll.name = node_name
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	flow.content.add_child(scroll)
	scroll.hide()
	return scroll

func _column(scroll: ScrollContainer) -> VBoxContainer:
	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Units.constant(column,"separation",flow.board.responsive_config.compact.gap,1)
	scroll.add_child(column)
	return column

func set_active(value: bool) -> void:
	if active == value: return
	active = value
	_step = -1
	var board: Control = flow.board
	left_view.visible = active
	right_view.visible = active
	flow.content.clip_contents = active
	if active:
		for band: Control in [flow.step_band,flow.content,flow.guide,flow.action_bar]:
			band.reparent(flow,false)
		_portrait = board.get_parent().get("guest_portrait") as Control
		if is_instance_valid(_portrait):
			_portrait_parent = _portrait.get_parent()
			var placements: Array = _portrait_parent.get("placed_nodes")
			for row: Dictionary in placements:
				if row.node == _portrait:
					_portrait_placement = row
					break
			if not _portrait_placement.is_empty(): placements.erase(_portrait_placement)
			_portrait.reparent(portrait_frame,false)
		board.question_buttons.reparent(_left,false)
		flow.card_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		flow.card_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		for node: Control in [board.paper,flow.page,board.speech_panel]:
			node.reparent(_right,false)
		if is_instance_valid(board.compact_tabs):
			board.compact_tabs.reparent(flow.step_band,false)
			board.compact_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			flow.steps.size_flags_stretch_ratio = float(board.responsive_config.compact.case_left_ratio)
			board.compact_tabs.size_flags_stretch_ratio = 1.0-flow.steps.size_flags_stretch_ratio
		_editor = board.get_parent().get("dialogue_panel") as Control
		if is_instance_valid(_editor):
			_editor_parent = _editor.get_parent()
			_editor.reparent(_right,false)
	else:
		for band: Control in [flow.step_band,flow.content,flow.action_bar]:
			band.reparent(flow.stack,false)
		if is_instance_valid(_portrait) and is_instance_valid(_portrait_parent):
			_portrait.reparent(_portrait_parent,false)
			if not _portrait_placement.is_empty():
				var placements: Array = _portrait_parent.get("placed_nodes")
				placements.append(_portrait_placement)
				_portrait_placement = {}
		board.question_buttons.reparent(flow.question_scroll,false)
		flow.card_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		flow.card_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		flow.guide.reparent(flow.action_bar,false)
		flow.action_bar.move_child(flow.guide,0)
		for node: Control in [board.speech_panel,board.paper,flow.page]:
			node.reparent(flow.content,false)
			node.custom_minimum_size = Vector2.ZERO
		if is_instance_valid(board.compact_tabs):
			board.compact_tabs.reparent(board.paper,false)
			flow.steps.size_flags_stretch_ratio = 1.0
		if is_instance_valid(_editor) and is_instance_valid(_editor_parent):
			_editor.reparent(_editor_parent,false)
			_editor.custom_minimum_size = Vector2.ZERO
	flow._refresh_case_regions()
	flow._refresh_steps()

func layout(area: Rect2, metrics: Dictionary) -> void:
	var board: Control = flow.board
	var compact: Dictionary = board.responsive_config.compact
	var units: Vector2 = metrics.css_per_local_unit
	var gap := float(compact.gap)
	var cards: bool = flow.card_scroll.visible
	var show_portrait: bool = flow.current not in [2,3]
	var ratio := (1.0-float(compact.card_reply_ratio)) if cards else (float(compact.case_left_ratio) if show_portrait else 0.0)
	var left_width := maxf(0,area.size.x-gap)*ratio
	var left := Rect2(area.position,Vector2(left_width,area.size.y))
	var right_start := left_width+gap if left_width > 0.0 else 0.0
	var right := Rect2(area.position+Vector2(right_start,0),Vector2(maxf(1,area.size.x-right_start),area.size.y))
	left_view.visible = show_portrait
	if show_portrait:
		Layout.apply(left_view,Layout.fit_minimum(left.size,left,metrics,Vector2.ZERO,true))
	right_view.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO if show_portrait else ScrollContainer.SCROLL_MODE_SHOW_NEVER
	Layout.apply(right_view,Layout.fit_minimum(right.size,right,metrics,Vector2.ZERO,true))
	var portrait_height := float(compact.portrait_height)
	if board.question_buttons.visible:
		var questions_height: float = board.question_buttons.get_combined_minimum_size().y*units.y
		portrait_height = clampf(area.size.y-questions_height-gap,float(compact.tap_target),portrait_height)
	portrait_frame.custom_minimum_size.y = portrait_height/units.y
	portrait_frame.visible = show_portrait and is_instance_valid(_portrait)
	_layout_portrait()
	if cards:
		var scrollbar := flow.card_scroll.get_h_scroll_bar() as HScrollBar
		var rail_height := maxf(1,area.size.y-(scrollbar.get_combined_minimum_size().y+1.0)*units.y)
		var row_size: Vector2 = board.layout_card_faces(left_width,rail_height,rail_height)
		board.cards_row.custom_minimum_size = row_size/units
		Layout.apply(flow.card_scroll,Layout.fit_minimum(left.size,left,metrics,Vector2.ZERO,true))
	board.speech_panel.custom_minimum_size.y = right_view.size.y
	board.paper.custom_minimum_size.y = right_view.size.y
	flow.page.custom_minimum_size.y = right_view.size.y
	var pending_page: Control = flow.body.get_node_or_null("PendingCaseEcho")
	if is_instance_valid(pending_page):
		var inner_height := maxf(float(compact.tap_target),area.size.y-Units.css(board,float(board.config.flow.gap))*4)
		pending_page.custom_minimum_size.y = inner_height/units.y
	if is_instance_valid(_editor):
		_editor.custom_minimum_size.y = right_view.size.y
	var advice := flow.body.get_node_or_null("CaseAdviceChoices") as GridContainer
	if advice != null: advice.columns = 1
	if _step != flow.current or _case_id != flow.identity:
		_step = flow.current
		_case_id = flow.identity
		left_view.scroll_vertical = 0
		right_view.scroll_vertical = 0
	board._queue_material_pages()

func _layout_portrait() -> void:
	if not active or not portrait_frame.visible or not is_instance_valid(_portrait): return
	var rect: Array = flow.board.config.layout.portrait_rect
	var ratio := float(rect[2])/float(rect[3])
	var full_height := portrait_frame.size.y/float(flow.board.responsive_config.compact.portrait_visible_ratio)
	_portrait.size = Vector2(full_height*ratio,full_height)
	_portrait.position = Vector2((portrait_frame.size.x-_portrait.size.x)*0.5,0)
