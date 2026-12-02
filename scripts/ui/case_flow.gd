extends Control
## Navigation is ephemeral. Only committed public projections drive progress.
const UI = preload("res://scripts/ui/ui_kit.gd")
const Units = preload("res://scripts/ui/ui_units.gd")
const Materials = preload("res://scripts/ui/panel_materials.gd")
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Layout = preload("res://scripts/ui/responsive_layout.gd")
const EchoPage = preload("res://scripts/ui/case_echo_page.gd")
const CompactCase = preload("res://scripts/ui/compact_case_flow.gd")
var board: Control
var compact_layout := CompactCase.new()
var steps: HBoxContainer
var step_band: HBoxContainer
var footer: HBoxContainer
var stack: VBoxContainer
var content: Control
var action_bar: HBoxContainer
var page_scroll: ScrollContainer
var followup_row: HBoxContainer
var question_scroll: ScrollContainer
var card_scroll: ScrollContainer
var primary: Button
var reason: Label
var reason_paper: PanelContainer
var page: PanelContainer
var body: VBoxContainer
var guide: PanelContainer
var guide_text: Label
var guide_arrow: Control
var current := -1
var reached := 0
var selected_advice := ""
var identity := ""
var reaction_seen := false
var _ready_to_close := false
var _page_signature := ""
var _layout_pending := false
var _last_progress := -1
var _guide_seen: Dictionary = {}
var _guide_step := -1
var _tarot_copy: Dictionary
var _tarot_intro_visible := false
var _tarot_intro_pending := false
var _tarot_intro_attempted := false
var _followup_pending_id := ""
var _followup_draft := ""
var _followup_retry := false
var _followup_fallback := ""
var _followup_waiting: PanelContainer
var _followup_waiting_text: Label
var _followup_answer: Label
var _followup_tween: Tween
var _followup_web_input: JavaScriptObject
var _followup_web_callback: JavaScriptObject
var _followup_editor: LineEdit

func _ready() -> void:
	set_process(false)
	_tarot_copy = preload("res://scripts/divination/tarot_reference.gd").load_config().get("copy",{})
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = int(board.config.flow.z_index)
	stack = VBoxContainer.new()
	stack.name = "CaseFlowLayout"
	stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	Units.constant(stack,"separation",board.config.flow.gap,1)
	add_child(stack)
	step_band = HBoxContainer.new()
	step_band.mouse_filter = Control.MOUSE_FILTER_IGNORE
	Units.constant(step_band,"separation",board.responsive_config.compact.gap,0)
	stack.add_child(step_band)
	steps = HBoxContainer.new()
	steps.name = "CaseFlowSteps"
	steps.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	step_band.add_child(steps)
	for index: int in range(board.config.flow.steps.size()):
		var button := UI.button(str(board.config.flow.steps[index]),func(): navigate(index))
		UI.explain_disabled(button,board.show_disabled_reason)
		button.name = "CaseFlowStep_"+str(index)
		Units.minimum(button,Vector2(0,float(board.config.flow.button_height)))
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		Units.font(button,"font_size",float(board.config.flow.font_size))
		steps.add_child(button)
	content = Control.new()
	content.name = "CaseFlowContent"
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stack.add_child(content)
	content.resized.connect(queue_layout)
	visibility_changed.connect(queue_layout)
	_followup_waiting = UI.panel("smalltag")
	_followup_waiting.name = "CaseFollowupWaiting"
	_followup_waiting.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_followup_waiting.hide()
	var waiting_margin := UI.margin(int(board.config.flow.gap))
	waiting_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_followup_waiting.add_child(waiting_margin)
	_followup_waiting_text = UI.label("",int(board.config.flow.font_size))
	_followup_waiting_text.autowrap_mode = TextServer.AUTOWRAP_OFF
	waiting_margin.add_child(_followup_waiting_text)
	add_child(_followup_waiting)
	if board.get_parent().has_method("_queue_layout"):
		content.resized.connect(Callable(board.get_parent(),"_queue_layout"))
	action_bar = HBoxContainer.new()
	action_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	Units.constant(action_bar,"separation",board.config.flow.gap,0)
	stack.add_child(action_bar)
	page = UI.panel("letter")
	page.name = "CaseFlowPage"
	content.add_child(page)
	var page_margin := UI.margin(int(board.config.flow.gap)*2)
	page.add_child(page_margin)
	var page_column := VBoxContainer.new()
	Units.constant(page_column,"separation",board.config.flow.gap,1)
	page_margin.add_child(page_column)
	page_scroll = ScrollContainer.new()
	page_scroll.name = "CaseFlowPageScroll"
	page_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	page_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page_column.add_child(page_scroll)
	body = VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Units.constant(body,"separation",board.config.flow.gap,1)
	page_scroll.add_child(body)
	followup_row = HBoxContainer.new()
	followup_row.name = "CaseFollowupComposer"
	Units.constant(followup_row,"separation",board.config.flow.gap,0)
	page_column.add_child(followup_row)
	followup_row.hide()
	footer = HBoxContainer.new()
	footer.name = "CaseFlowFooter"
	footer.size_flags_horizontal = Control.SIZE_SHRINK_END
	footer.alignment = BoxContainer.ALIGNMENT_END
	action_bar.add_child(footer)
	Units.constant(footer,"separation",board.config.flow.gap,0)
	reason = UI.label("",int(board.config.flow.font_size))
	reason.name = "CaseFlowMissing"
	Units.minimum(reason,Vector2(float(board.config.flow.reason_width),0))
	reason.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reason.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	reason_paper = UI.panel("smalltag","cream")
	reason_paper.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_child(reason_paper)
	var reason_margin := UI.margin(0)
	Units.constant(reason_margin,"margin_left",float(board.config.flow.gap),0)
	Units.constant(reason_margin,"margin_right",float(board.config.flow.gap),0)
	reason_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	reason_paper.add_child(reason_margin)
	reason_margin.add_child(reason)
	primary = UI.button("",advance,"primary")
	primary.name = "CaseFlowPrimary"
	Units.minimum(primary,Vector2(board.config.flow.primary_width,board.config.flow.primary_height))
	Units.font(primary,"font_size",float(board.config.flow.font_size))
	footer.add_child(primary)
	guide = UI.panel("smalltag")
	guide.name = "CaseFirstGuide"
	action_bar.add_child(guide)
	action_bar.move_child(guide,0)
	guide.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var guide_margin := UI.margin(int(board.config.layout.slot_padding))
	Units.constant(guide_margin,"margin_left",float(board.config.flow.gap)*2.0,0)
	Units.constant(guide_margin,"margin_right",float(board.config.flow.gap)*2.0,0)
	guide.add_child(guide_margin)
	var guide_box := HBoxContainer.new()
	guide_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Units.constant(guide_box,"separation",board.config.flow.gap,0)
	guide_margin.add_child(guide_box)
	guide_text = UI.label("",int(board.config.flow.font_size))
	guide_text.name = "CaseGuideText"
	guide_text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	guide_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	guide_box.add_child(guide_text)
	var dismiss := UI.button(board.config.flow.dismiss,func(): await dismiss_guide())
	dismiss.name = "DismissCaseGuide"
	guide_box.add_child(dismiss)
	guide_arrow = Control.new()
	guide_arrow.name = "CaseGuideArrow"
	guide_arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(guide_arrow)
	guide_arrow.draw.connect(_draw_guide_arrow)
	for node: Control in [board.paper,board.cards_row,board.speech_panel,board.reaction_panel,board.drawer_toggle]:
		node.reparent(content,false)
		if node != board.drawer_toggle: node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	board.utility_buttons.reparent(action_bar,false)
	action_bar.move_child(board.utility_buttons,1)
	card_scroll = ScrollContainer.new()
	card_scroll.name = "CaseCardsScroll"
	card_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	content.add_child(card_scroll)
	# A hidden/no-visit board may never sort its VBox. Keep its scroll viewport
	# valid until the visible middle band supplies the final CSS rectangle.
	var card_metrics := Metrics.measure(board)
	if Metrics.valid(card_metrics): card_scroll.size = card_metrics.logical_size
	board.cards_row.reparent(card_scroll,false)
	board.cards_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	question_scroll = ScrollContainer.new()
	question_scroll.name = "CaseQuestionScroll"
	question_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	content.add_child(question_scroll)
	board.question_buttons.reparent(question_scroll,false)
	board.question_buttons.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	board.question_buttons.columns = 1
	board.canvas.get_node("CaseHeadingPaper").hide()
	board.question_area.mouse_filter = Control.MOUSE_FILTER_IGNORE
	board.drawer_backdrop.hide()
	compact_layout.setup(self)
	guide.minimum_size_changed.connect(queue_layout)
	step_band.minimum_size_changed.connect(queue_layout)
	action_bar.minimum_size_changed.connect(queue_layout)
	resized.connect(layout)
	refresh()

func navigate(index: int) -> void:
	if board._pending or index > reached: return
	if index == 2:
		await _enter_cards()
		return
	var packs := get_node_or_null("/root/WebResourcePacks")
	if packs != null and packs.pending_pack() == "oracle":
		packs.cancel_wait()
	current = index
	refresh()


func _enter_cards() -> void:
	if not is_visible_in_tree():
		return
	var from_step := current
	var visit := identity
	if not await board.wait_for_oracle() or current != from_step or identity != visit:
		return
	current = 2
	refresh()

func _progress() -> int:
	var view: Dictionary = board.public_view
	if view.get("closed",false): return 4
	match view.get("phase",""):
		"deduction": return 3
		"cards": return 1 if view.get("followup",{}).get("available",false) else 2
	return 1 if int(view.get("round",0)) > 0 else 0

func refresh() -> void:
	if not is_inside_tree() or is_queued_for_deletion() or not is_instance_valid(primary): return
	var view: Dictionary = board.public_view
	var prelude: Dictionary = board._blocking_prelude()
	var utility_mode := "extra" if board._extra_open else ("method" if board._method_open else "")
	var id := str(view.get("visit_id",view.get("id","")))
	if identity != id:
		identity = id
		_followup_pending_id = ""
		_followup_draft = ""
		_followup_retry = false
		_followup_fallback = ""
		_followup_waiting.hide()
		current = -1
		reached = 0
		selected_advice = ""
		reaction_seen = false
		_ready_to_close = false
		_last_progress = -1
		_guide_seen.clear()
		_guide_step = -1
		_tarot_intro_visible = false
		_tarot_intro_attempted = false
	var progress := _progress()
	if current < 0:
		current = progress
		if current == 2 and not board.oracle_ready():
			current = 1
			_enter_cards.call_deferred()
		reached = current
		if current == 3: board.drawer_open = true
	elif progress == 4 and _last_progress != 4:
		current = 4
		reached = 4
	reached = maxi(reached,current)
	_last_progress = progress
	_refresh_steps()
	var pending := ""
	var key := "start_questions"
	var complete: bool = view.get("slots",[]).all(func(row: Dictionary) -> bool: return not str(row.get("selected","")).is_empty())
	match current:
		0: key = "start_questions"
		1:
			key = "go_cards"
			if view.get("phase") == "questions": pending = str(board.config.flow.questions_missing).format({"count":int(view.get("question_rounds",3))-int(view.get("round",0))})
		2:
			key = "start_deduction"
			if view.get("phase") in ["questions","cards"]: pending = str(board.config.flow.cards_missing).format({"count":maxi(0,int(view.get("base_cards",3))-view.get("cards",[]).filter(func(row: Dictionary) -> bool: return row.get("revealed",false)).size())})
		3:
			key = "close_case"
			if not complete: pending = str(board.config.flow.seals_missing).format({"count":view.get("slots",[]).filter(func(row: Dictionary) -> bool: return str(row.get("selected","")).is_empty()).size()})
		4:
			key = ("show_result" if not reaction_seen else "return_front") if view.get("closed",false) else "confirm_advice"
			if not view.get("closed",false) and selected_advice.is_empty(): pending = str(board.config.flow.select_advice)
	if not utility_mode.is_empty():
		key = "back_cards" if current == 2 else "back_deduction"
		pending = ""
	if not prelude.is_empty(): pending = str(board.config.flow.prelude_missing)
	if board._pending or (is_instance_valid(board.host) and board.host.busy): pending = str(board.config.copy.saving)
	var guest := str(view.get("guest_name",""))
	primary.text = str(board.config.flow[key]).format({"guest":guest if not guest.is_empty() else str(board.config.flow.neutral_guest)})
	var echo: Dictionary = GameState.case_echo_view(str(view.get("visit_id",""))) if view.get("closed",false) else {}
	if reaction_seen and echo.get("enabled",false): primary.text = str(echo.copy.revisit if echo.get("review_available",false) and not echo.get("revealed",false) else echo.copy.departure)
	primary.disabled = not pending.is_empty() or board._pending or (is_instance_valid(board.host) and board.host.busy)
	primary.set_meta("available",pending.is_empty())
	_apply_primary_style()
	primary.modulate = Color.WHITE
	reason.text = pending
	reason.visible = not pending.is_empty()
	reason_paper.visible = reason.visible
	board.question_buttons.visible = prelude.is_empty() and utility_mode.is_empty() and current == 1 and view.get("phase") == "questions"
	question_scroll.visible = board.question_buttons.visible
	board.cards_row.visible = current == 2 and not board._extra_open and not board._method_open
	card_scroll.visible = board.cards_row.visible
	board.utility_buttons.visible = current in [2,3] and not view.get("closed",false) and utility_mode.is_empty()
	board.advice_buttons.hide()
	board.end_button.hide()
	board.reaction_panel.hide()
	_refresh_case_regions()
	page.visible = current in [0,4] or (current == 1 and view.get("phase") != "questions") or not utility_mode.is_empty()
	var utility_rows: Array = view.get("extra_questions",[]) if utility_mode == "extra" else view.get("method_tools",[])
	var signature := JSON.stringify([identity,current,view.get("closed",false),reaction_seen,selected_advice,view.get("advice",[]),view.get("review",[]),view.get("question_history",[]),view.get("followup",{}),prelude,utility_mode,utility_rows,echo])
	if page.visible and signature != _page_signature:
		_page_signature = signature
		if compact_layout.active: page_scroll.set_deferred("scroll_vertical",0)
		_finish_followup_reply()
		_close_followup_input()
		board._clear(body)
		board._clear(followup_row)
		followup_row.hide()
		if not utility_mode.is_empty():
			body.add_child(UI.label(str(board.config.copy.extra_instruction if utility_mode == "extra" else board.learning_copy.get("method_tools","")),int(board.config.layout.title_font)))
			for row: Dictionary in utility_rows:
				var action := "case_extra_question" if utility_mode == "extra" else str(row.action)
				var values: Dictionary = {"question_id":row.id} if utility_mode == "extra" else row.params
				var button := UI.button(str(row.get("text","")),func(): await board._submit(action,values))
				UI.explain_disabled(button,board.show_disabled_reason)
				UI.set_disabled_reason(button,str(row.get("reason","")))
				button.name = ("CaseExtraChoice_" if utility_mode == "extra" else "CaseMethodChoice_")+str(body.get_child_count())
				button.set_meta("available",bool(row.get("enabled",true)))
				button.disabled = board._pending or not row.get("enabled",true)
				button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				Units.minimum(button,Vector2(0,float(board.config.layout.card_name_height)))
				Units.font(button,"font_size",float(board.config.flow.font_size))
				body.add_child(button)
		elif current == 0:
			body.add_child(UI.label(str(view.get("title","")),int(board.config.layout.title_font)))
			body.add_child(UI.label(str(view.get("opening_statement",view.get("question",""))),int(board.config.flow.font_size)))
			if not prelude.is_empty():
				body.add_child(UI.label(str(prelude.get("text","")),int(board.config.flow.font_size)))
				for row: Dictionary in prelude.get("options",[]):
					var button := UI.button(str(row.get("text","")),func(): await board._submit("story_choice",{"choice_id":row.id}))
					UI.explain_disabled(button,board.show_disabled_reason)
					UI.set_disabled_reason(button,str(row.get("reason","")))
					button.name = "CasePreludeChoice_"+str(body.get_child_count())
					button.set_meta("choice_id",str(row.id))
					button.set_meta("available",bool(row.get("enabled",true)))
					button.disabled = board._pending or not row.get("enabled",true)
					button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
					Units.minimum(button,Vector2(0,float(board.config.layout.card_name_height)))
					Units.font(button,"font_size",float(board.config.flow.font_size))
					body.add_child(button)
		elif current == 1:
			for row: Dictionary in view.get("question_history",[]):
				body.add_child(UI.label(str(row.question)+"\n"+str(row.answer),int(board.config.flow.font_size)))
			_build_ai_followup(view.get("followup",{}))
		elif current == 4:
			if view.get("closed",false):
				if not reaction_seen:
					body.add_child(UI.label(str(view.get("reaction",board.config.copy.reaction_empty)),int(board.config.flow.font_size)))
				elif echo.get("enabled",false):
					var handnote := EchoPage.new()
					handnote.name = "PendingCaseEcho"
					body.add_child(handnote)
					handnote.setup(board.host,echo,false)
					var close := handnote.find_child("CloseCaseEcho",true,false)
					if close != null: close.hide()
				else:
					body.add_child(UI.label(str(board.config.copy.close_title).format({"stars":view.get("stars",0)}),int(board.config.layout.title_font)))
					for row: Dictionary in view.get("review",[]):
						body.add_child(UI.label(str(board.config.flow.correct if row.correct else board.config.flow.incorrect).format(row),int(board.config.flow.font_size)))
					body.add_child(UI.label(str(board.config.flow.tomorrow),int(board.config.flow.font_size)))
			else:
				if not Metrics.measure(board).get("short",false): body.add_child(UI.label(str(board.config.flow.advice_heading),int(board.config.layout.title_font)))
				var advice_grid := GridContainer.new()
				advice_grid.name = "CaseAdviceChoices"
				advice_grid.columns = int(board.config.flow.advice_columns)
				advice_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				Units.constant(advice_grid,"h_separation",board.config.flow.gap,0)
				Units.constant(advice_grid,"v_separation",board.config.flow.gap,1)
				body.add_child(advice_grid)
				for row: Dictionary in view.get("advice",[]):
					var button := UI.button(str(row.text),func():
						selected_advice = str(row.id)
						refresh())
					button.name = "CaseAdvicePaper_"+str(advice_grid.get_child_count())
					UI.explain_disabled(button,board.show_disabled_reason)
					UI.set_disabled_reason(button,str(row.get("reason","")))
					button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
					button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
					Units.minimum(button,Vector2(0,float(board.config.flow.advice_height)))
					Units.font(button,"font_size",float(board.config.flow.font_size))
					button.set_meta("advice_id",row.id)
					button.set_meta("available",bool(row.get("enabled",false)))
					button.disabled = not row.get("enabled",false)
					advice_grid.add_child(button)
					Materials.apply_button(button,"wax" if selected_advice == str(row.id) else "paper_tag")
	var ready: bool = not primary.disabled
	if ready and not _ready_to_close:
		var wind := get_node_or_null("/root/WindField")
		if wind == null or not wind.reduced_motion:
			var tween := create_tween()
			tween.tween_property(primary,"rotation",float(board.config.flow.nudge_angle),float(board.config.layout.feedback_seconds))
			tween.tween_property(primary,"rotation",0.0,float(board.config.layout.feedback_seconds))
	_ready_to_close = ready
	if current != _guide_step:
		if _guide_step >= 0: _guide_seen[_guide_step] = true
		_guide_step = current
		_tarot_intro_visible = false
		_tarot_intro_attempted = false
	var tarot_step := _can_show_tarot_intro()
	if tarot_step and not _tarot_intro_attempted and not _tarot_intro_pending and not _tarot_copy.is_empty():
		_tarot_intro_attempted = true
		var receipt := GameState.pending_tarot_intro_receipt()
		if not receipt.is_empty():
			_tarot_intro_pending = true
			_save_tarot_intro.call_deferred(receipt,identity)
	var tarot_intro := tarot_step and _tarot_intro_visible
	guide.visible = tarot_intro or (not (tarot_step and _tarot_intro_pending) and bool(view.get("show_guide",false)) and not view.get("closed",false) and not bool(view.get("guide_dismissed",false)) and not _guide_seen.has(current) and current not in view.get("guide_seen",[]) and utility_mode.is_empty())
	guide_text.text = str(_tarot_copy.intro) if tarot_intro else str(board.config.flow.guides[current])
	guide_arrow.visible = guide.visible and not compact_layout.active
	if board.host.has_method("_sync_case_dock"): board.host._sync_case_dock()
	queue_layout()

func _can_show_tarot_intro() -> bool:
	return current == 2 and board.public_view.get("phase") == "cards" and not board._extra_open and not board._method_open and not board._pending and not board.host.busy and is_visible_in_tree()

func _save_tarot_intro(receipt: String, visit_id: String) -> void:
	if is_queued_for_deletion() or identity != visit_id or not _can_show_tarot_intro() or GameState.pending_tarot_intro_receipt() != receipt:
		_tarot_intro_pending = false
		return
	# The existing preference receipt is a saved no-op with a per-slot ID.
	var result := await GameState.execute_action_async({
		"type":"set_free_question", "enabled":GameState.free_question_enabled(), "action_id":receipt,
		"expected_version":GameState.player_snapshot().get("state_version",0),
	})
	_tarot_intro_pending = false
	if result.get("success",false) and identity == visit_id and _can_show_tarot_intro():
		_tarot_intro_visible = true
	refresh()

func _apply_primary_style() -> void:
	var disabled := int(primary.disabled)
	if primary.get_meta("case_primary_disabled_style",-1) == disabled: return
	primary.set_meta("case_primary_disabled_style",disabled)
	Materials.apply_button(primary,"paper_tag" if primary.disabled else "wax")
	if primary.disabled:
		var gray := StyleBoxFlat.new()
		gray.bg_color = Color(board.config.colors.disabled)
		gray.set_corner_radius_all(int(board.config.layout.slot_padding))
		gray.content_margin_left = float(board.config.flow.gap)
		gray.content_margin_right = float(board.config.flow.gap)
		primary.add_theme_stylebox_override("disabled",gray)
		primary.add_theme_color_override("font_disabled_color",Color(board.config.colors.ink))
	board.queue_units(primary)

func _refresh_steps() -> void:
	var compact: Dictionary = board.responsive_config.compact
	var restyled := false
	for index: int in range(steps.get_child_count()):
		var button: Button = steps.get_child(index)
		var label := str(board.config.flow.steps[index])
		button.disabled = index > reached or board._pending
		var reason_key := "step_locked" if index > reached else ""
		UI.set_disabled_reason(button,str(board.config.flow.get(reason_key,"")))
		button.set_meta("available",index <= reached)
		button.modulate = Color(board.config.colors.muted) if index > reached else Color.WHITE
		button.set_meta("current_step",index == current)
		button.set_meta("compact_step",compact_layout.active)
		if compact_layout.active:
			button.text = label if index == current else label.get_slice(" ",0)
		else:
			button.text = (str(board.config.flow.check)+" " if index < reached and not board.public_view.get("closed",false) else "")+label
		var style_key := Vector2i(int(compact_layout.active),int(index == current))
		if button.get_meta("case_step_style",Vector2i(-1,-1)) == style_key: continue
		button.set_meta("case_step_style",style_key)
		restyled = true
		button.size_flags_vertical = Control.SIZE_SHRINK_CENTER if compact_layout.active else Control.SIZE_FILL
		button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN if compact_layout.active else Control.SIZE_EXPAND_FILL
		if compact_layout.active:
			button.autowrap_mode = TextServer.AUTOWRAP_OFF
			var style := StyleBoxFlat.new()
			style.bg_color = Color(board.config.colors.seal if index == current else board.config.colors.paper)
			style.set_corner_radius_all(int(compact.step_height/2.0))
			style.set_expand_margin(SIDE_TOP,-float(compact.gap))
			style.set_expand_margin(SIDE_BOTTOM,-float(compact.gap))
			if index != current:
				style.set_expand_margin(SIDE_LEFT,-float(compact.gap))
				style.set_expand_margin(SIDE_RIGHT,-float(compact.gap))
			style.content_margin_left = float(compact.gap)
			style.content_margin_right = float(compact.gap)
			for state: String in ["normal","hover","pressed","disabled","focus"]:
				button.add_theme_stylebox_override(state,style)
			button.add_theme_color_override("font_color",Color.WHITE if index == current else Color(board.config.colors.ink))
			button.add_theme_color_override("font_hover_color",button.get_theme_color("font_color"))
			button.add_theme_color_override("font_pressed_color",button.get_theme_color("font_color"))
			Units.minimum(button,Vector2.ONE*float(compact.tap_target))
		else:
			button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			for state: String in ["font_color","font_hover_color","font_pressed_color"]:
				button.remove_theme_color_override(state)
			Units.minimum(button,Vector2(0,float(board.config.flow.button_height)))
			Materials.apply_button(button,"wax" if index == current else "paper_tag")
		board.queue_units(button)
	if restyled and compact_layout.active: Units.ensure_tree(steps)

func _refresh_case_regions() -> void:
	var utility_open: bool = board._extra_open or board._method_open
	var questions: bool = board.public_view.get("phase") == "questions"
	question_scroll.visible = board.question_buttons.visible and not compact_layout.active
	board.speech_panel.visible = (current == 2 or (current == 1 and questions)) and not utility_open and not GameState.free_question_enabled()
	board.paper.visible = current == 3 and (board.drawer_open or compact_layout.active) and not utility_open
	if is_instance_valid(board.compact_tabs): board.compact_tabs.visible = compact_layout.active and board.paper.visible and board.uses_compact_material_tabs()
	board.drawer_toggle.visible = current == 3 and not compact_layout.active and not utility_open
	board.drawer_toggle.text = str(board.responsive_config.copy.case_close if board.drawer_open else board.responsive_config.copy.case_open)
	guide_arrow.visible = guide.visible and not compact_layout.active

func _guide_target() -> Control:
	match current:
		1:
			if board.question_buttons.get_child_count() > 0: return board.question_buttons.get_child(0)
		2:
			if not board.card_nodes.is_empty(): return board.card_nodes[0].get_node("CardArt")
		3:
			if not board._selected_evidence.is_empty():
				for row: Dictionary in board.public_view.get("evidence",[]):
					if row.id == board._selected_evidence:
						for id: String in row.slot_ids:
							if board.slot_nodes.has(id): return board.slot_nodes[id]
			if board.evidence_box.get_child_count() > 0: return board.evidence_box.get_child(0)
		4:
			var choices: Array[Node] = body.find_children("CaseAdvicePaper_*","Button",true,false)
			if selected_advice.is_empty() and not choices.is_empty(): return choices[0]
	return primary

func _draw_guide_arrow() -> void:
	if not guide.visible: return
	var target := _guide_target()
	var metrics := Metrics.measure(board)
	if not is_instance_valid(target) or not Metrics.valid(metrics): return
	var origin := Metrics.css_rect(guide,metrics)
	var destination := Metrics.css_rect(target,metrics)
	var direction := (destination.get_center()-origin.get_center()).normalized()
	if direction.is_zero_approx(): return
	var offset := direction.abs().max(Vector2.ONE*0.001)
	var start := origin.get_center()+direction*minf(origin.size.x/offset.x,origin.size.y/offset.y)*0.5
	var finish := destination.get_center()-direction*minf(destination.size.x/offset.x,destination.size.y/offset.y)*0.5
	var local_start: Vector2 = guide_arrow.get_global_transform_with_canvas().affine_inverse()*(start/metrics.css_per_local_unit)
	var local_finish: Vector2 = guide_arrow.get_global_transform_with_canvas().affine_inverse()*(finish/metrics.css_per_local_unit)
	direction = (local_finish-local_start).normalized()
	var head: float = Units.local(self,float(board.config.flow.gap))
	var color := Color(board.config.colors.seal)
	var width: float = Units.local(self,float(board.config.layout.border))
	guide_arrow.draw_line(local_start,local_finish,color,width,true)
	guide_arrow.draw_line(local_finish,local_finish-direction*head+direction.orthogonal()*head*0.5,color,width,true)
	guide_arrow.draw_line(local_finish,local_finish-direction*head-direction.orthogonal()*head*0.5,color,width,true)

func advance() -> void:
	if primary.disabled: return
	if board._extra_open or board._method_open:
		board._extra_open = false
		board._method_open = false
		board.refresh()
		return
	if current == 1:
		await _enter_cards()
	elif current < 4:
		current += 1
		reached = maxi(reached,current)
		if current == 3: board.drawer_open = true
		refresh()
	elif board.public_view.get("closed",false):
		if reaction_seen:
			var echo: Dictionary = GameState.case_echo_view(str(board.public_view.get("visit_id","")))
			if echo.get("review_available",false) and not echo.get("revealed",false):
				await board.host.open_case_echo(str(echo.visit_id))
				return
			await board._submit("end_visit",{})
		else:
			reaction_seen = true
			refresh()
	else:
		await board._submit("case_close",{"advice_id":selected_advice})

func dismiss_guide() -> void:
	if _tarot_intro_visible:
		_tarot_intro_visible = false
		_guide_seen[current] = true
		refresh()
		return
	# Existing no-op preference receipt records dismissal without extending saves.
	var result: Dictionary = await board.host.run_action("set_free_question",{"enabled":GameState.free_question_enabled()},str(board.public_view.get("guide_receipt","")))
	if result.get("success",false):
		board.refresh()
		board.host.show_notice(str(board.config.flow.guide_closed))

func _build_ai_followup(view: Dictionary) -> void:
	if view.is_empty():
		return
	var words := GameState.modelscope_copy()
	if view.get("used",false):
		_followup_draft = ""
		_followup_retry = false
		_followup_fallback = ""
		var answer := UI.label(str(view.reply_text),int(board.config.flow.font_size))
		answer.name = "CaseFollowupAnswer"
		body.add_child(answer)
		if not _followup_pending_id.is_empty() and _followup_pending_id == str(view.get("action_id","")):
			_followup_pending_id = ""
			_followup_waiting.hide()
			_animate_followup_reply(answer,str(words.followup_skip))
		if view.get("found",false):
			body.add_child(UI.label(str(words.clue_found),int(board.config.flow.font_size),UI.GOLD))
		return
	if not view.get("available",false):
		return
	var editor := LineEdit.new()
	editor.name = "CaseFollowupInput"
	editor.placeholder_text = str(words.followup_placeholder)
	editor.max_length = int(view.limit)
	editor.text = _followup_draft
	editor.editable = _followup_pending_id.is_empty()
	editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Units.font(editor,"font_size",float(board.config.flow.font_size))
	followup_row.add_child(editor)
	var action_id := str(view.action_id)
	var submit := func() -> void:
		var text := editor.text.strip_edges()
		if text.is_empty() or board._pending or board.host.busy:
			return
		editor.editable = false
		_set_followup_retry(false)
		_followup_pending_id = action_id
		_followup_waiting_text.text = str(words.followup_waiting)
		_followup_waiting.show()
		_sync_followup_input()
		var result: Dictionary = await board._submit("set_free_question",{"text":text,"modelscope_followup":true},action_id)
		if not is_inside_tree() or _followup_pending_id != action_id:
			return
		# A committed reply clears the pending ID when its saved view is drawn.
		_followup_pending_id = ""
		_followup_waiting.hide()
		_set_followup_retry(true,str(result.get("followup_fallback","")))
		var retained := followup_row.get_node_or_null("CaseFollowupInput") as LineEdit
		if retained != null:
			retained.editable = true
		_sync_followup_input()
	var send := UI.button(str(words.followup),submit)
	UI.explain_disabled(send,board.show_disabled_reason)
	send.name = "CaseFollowupSubmit"
	Units.font(send,"font_size",float(board.config.flow.font_size))
	followup_row.add_child(send)
	followup_row.show()
	var fallback := UI.label(_followup_fallback,int(board.config.flow.font_size))
	fallback.name = "CaseFollowupFallback"
	fallback.visible = _followup_retry and not _followup_fallback.is_empty()
	body.add_child(fallback)
	var retry_hint := UI.label(str(words.followup_retry),int(board.config.flow.font_size),UI.MUTED)
	retry_hint.name = "CaseFollowupRetry"
	retry_hint.visible = _followup_retry
	body.add_child(retry_hint)
	var update_send := func(value: String) -> void:
		_followup_draft = value
		var ready := not value.strip_edges().is_empty()
		send.set_meta("available",ready)
		send.disabled = not ready or board._pending or board.host.busy
		UI.set_disabled_reason(send,"" if ready else str(words.invalid_input))
	update_send.call(editor.text)
	editor.text_changed.connect(update_send)
	editor.text_submitted.connect(func(_value: String) -> void: submit.call())
	_mount_followup_input(editor,update_send,submit)

func _set_followup_retry(value: bool, fallback_text: String = "") -> void:
	_followup_retry = value
	_followup_fallback = fallback_text
	var fallback := body.get_node_or_null("CaseFollowupFallback") as Label
	if fallback != null:
		fallback.text = fallback_text
		fallback.visible = value and not fallback_text.is_empty()
	var hint := body.get_node_or_null("CaseFollowupRetry") as Label
	if hint != null:
		hint.visible = value

func _animate_followup_reply(answer: Label, hint: String) -> void:
	var wind := get_node_or_null("/root/WindField")
	var seconds := GameState.modelscope_followup_animation_seconds(answer.text.length())
	if seconds <= 0.0 or (wind != null and wind.reduced_motion):
		return
	_followup_answer = answer
	answer.visible_characters_behavior = TextServer.VC_CHARS_AFTER_SHAPING
	answer.visible_characters = 0
	answer.mouse_filter = Control.MOUSE_FILTER_STOP
	answer.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	answer.tooltip_text = hint
	answer.gui_input.connect(_skip_followup_reply)
	_followup_tween = answer.create_tween()
	_followup_tween.tween_property(answer,"visible_characters",answer.text.length(),seconds)
	_followup_tween.finished.connect(_finish_followup_reply)

func _skip_followup_reply(event: InputEvent) -> void:
	if not is_instance_valid(_followup_answer):
		return
	if (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT) \
			or (event is InputEventScreenTouch and event.pressed):
		_followup_answer.accept_event()
		_finish_followup_reply()

func _finish_followup_reply() -> void:
	if _followup_tween != null and _followup_tween.is_valid():
		_followup_tween.kill()
	_followup_tween = null
	if is_instance_valid(_followup_answer):
		_followup_answer.visible_characters = -1
		_followup_answer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_followup_answer.mouse_default_cursor_shape = Control.CURSOR_ARROW
		_followup_answer.tooltip_text = ""
	_followup_answer = null

func _mount_followup_input(editor: LineEdit, changed: Callable, submit: Callable) -> void:
	if OS.get_name() != "Web":
		return
	var bridge := JavaScriptBridge.get_interface("MagicStoreDialogue")
	if bridge == null:
		return
	_followup_web_callback = JavaScriptBridge.create_callback(func(args: Array) -> void:
		if not is_instance_valid(editor) or not editor.is_inside_tree() or not editor.editable:
			return
		editor.text = str(args[0])
		changed.call(editor.text)
		if bool(args[1]):
			submit.call())
	_followup_web_input = bridge.createFollowupInput(editor.placeholder_text,editor.max_length,editor.text,_followup_web_callback)
	if _followup_web_input == null:
		_followup_web_callback = null
		return
	_followup_editor = editor
	editor.focus_mode = Control.FOCUS_NONE
	editor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(true)

func _sync_followup_input() -> void:
	if _followup_web_input == null:
		return
	if not is_instance_valid(_followup_editor) or not _followup_editor.is_visible_in_tree() \
			or board.host._title_blocking or board.host._top_modal() != null:
		_followup_web_input.hide()
		return
	var metrics := Metrics.measure(self)
	if not Metrics.valid(metrics):
		_followup_web_input.hide()
		return
	var visible: Vector2 = metrics.visible_css
	var field := Metrics.css_rect(_followup_editor,metrics)
	var clip := field.intersection(Rect2(Vector2.ZERO,visible))
	var ancestor := _followup_editor.get_parent()
	while ancestor is Control and ancestor != self:
		if ancestor is ScrollContainer or ancestor.clip_contents:
			clip = clip.intersection(Metrics.css_rect(ancestor,metrics))
		ancestor = ancestor.get_parent()
	var font: float = _followup_editor.get_theme_font_size("font_size")*metrics.css_per_local_unit.y
	_followup_web_input.update(field.position.x/visible.x,field.position.y/visible.y,field.size.x/visible.x,
		field.size.y/visible.y,clip.position.x/visible.x,clip.position.y/visible.y,clip.size.x/visible.x,
		clip.size.y/visible.y,font,_followup_editor.editable and not board._pending and not board.host.busy)

func _close_followup_input() -> void:
	if _followup_web_input != null:
		_followup_web_input.close()
	_followup_web_input = null
	_followup_web_callback = null
	_followup_editor = null
	set_process(false)

func _process(_delta: float) -> void:
	_sync_followup_input()

func _exit_tree() -> void:
	_close_followup_input()
	_finish_followup_reply()
	_followup_pending_id = ""
	_page_signature = ""

func _layout_followup_waiting(metrics: Dictionary, area: Rect2) -> void:
	if not _followup_waiting.visible:
		return
	var portrait: Control = compact_layout.portrait_frame if compact_layout.active else board.get_parent().get("guest_portrait")
	var portrait_rect := Metrics.css_rect(portrait,metrics)
	if not portrait_rect.has_area():
		return
	var size_css: Vector2 = _followup_waiting.get_combined_minimum_size()*metrics.css_per_local_unit
	var gap := Units.css(board,float(board.config.flow.gap))
	var position_css := Vector2(minf(portrait_rect.end.x-size_css.x*0.5,area.end.x-size_css.x),
		portrait_rect.position.y+gap)
	Layout.apply(_followup_waiting,Layout.fit_minimum(size_css,Rect2(position_css,size_css),metrics))

func queue_layout() -> void:
	if _layout_pending or not is_inside_tree() or not is_visible_in_tree(): return
	_layout_pending = true
	_apply_queued_layout.call_deferred()

func _apply_queued_layout() -> void:
	if _layout_pending: layout()

func layout() -> void:
	_layout_pending = false
	if not is_inside_tree() or not is_visible_in_tree() or is_queued_for_deletion(): return
	if not is_instance_valid(board) or not is_instance_valid(content): return
	var metrics := Metrics.measure(board)
	if not Metrics.valid(metrics): return
	var f: Dictionary = board.config.flow
	var mobile: bool = bool(metrics.compact)
	if compact_layout.active != mobile:
		compact_layout.set_active(mobile)
		Units.minimum(primary,Vector2(float(board.responsive_config.compact.primary_width if mobile else f.primary_width),float(f.primary_height)))
		footer.size_flags_horizontal = Control.SIZE_EXPAND_FILL if mobile else Control.SIZE_SHRINK_END
		Units.ensure_tree(steps)
	var reason_width := 0.0 if mobile else float(f.reason_width)
	if not mobile and guide.visible and reason.visible:
		var natural := reason.get_theme_font("font").get_string_size(reason.text,HORIZONTAL_ALIGNMENT_LEFT,-1,reason.get_theme_font_size("font_size")).x
		reason_width = minf(reason_width,ceilf(natural/Units.vector(reason,Vector2.ONE).x)+1.0)
	Units.minimum(reason,Vector2(reason_width,0))
	var client: Vector2 = metrics.visible_css
	var margin := Units.css(board,float(f.gap))
	var top := Units.css(board,float(f.top))
	if is_instance_valid(board.host) and board.host.shell_header != null: top = Metrics.css_rect(board.host.shell_header,metrics).end.y+margin
	var bottom := client.y-(margin if mobile else Units.css(board,float(f.bottom)))
	if is_instance_valid(board.host) and is_instance_valid(board.host.shell_dock) and board.host.shell_dock.visible:
		bottom = Metrics.css_rect(board.host.shell_dock,metrics).position.y-margin
	var bounds := Rect2(margin,top,client.x-margin*2,maxf(1,bottom-top))
	if is_instance_valid(board.host) and board.host.has_method("_queue_notice_layout"):
		board.host._queue_notice_layout()
	if mobile:
		var compact_area := _layout_compact_bands(bounds,metrics,margin)
		compact_layout.layout(compact_area,metrics)
		_layout_followup_waiting(metrics,compact_area)
		return
	Layout.apply(stack,Layout.fit_minimum(bounds.size,bounds,metrics))
	# VBox owns the three bands. Every case surface uses only the middle band.
	var area := Metrics.css_rect(content,metrics)
	if area.size.y <= 0: return
	var lane := Units.css(board,float(f.portrait_width))
	var work := Rect2(area.position+Vector2(lane+margin,0),Vector2(maxf(1,area.size.x-lane-margin),area.size.y))
	var card_gap := Units.css(board,float(board.config.layout.card_gap))
	var minimum_card_height := Units.css(board,float(board.config.card_view.minimum_height))
	var minimum_cards_width: float = minimum_card_height*float(board.config.card_view.ratio)*board.card_nodes.size()+card_gap*(board.card_nodes.size()-1)
	var speech_width := minf(Units.css(board,float(f.speech_width)),work.size.x*float(f.speech_ratio))
	if current == 2: speech_width = minf(speech_width,maxf(1,work.size.x-minimum_cards_width-margin))
	var questions := Rect2(work.position,Vector2(maxf(1,work.size.x-speech_width-margin),work.size.y))
	var editor: Control = board.get_parent().get("dialogue_panel")
	var reading_area := questions if is_instance_valid(editor) and editor.visible else work
	Layout.apply(page,Layout.fit_minimum(reading_area.size,reading_area,metrics))
	var advice_choices := body.get_node_or_null("CaseAdviceChoices") as GridContainer
	if advice_choices != null:
		advice_choices.columns = clampi(int(floor((reading_area.size.x-margin*4+margin)/(Units.css(board,float(f.advice_minimum_width))+margin))),1,int(f.advice_columns))
	var pending_page := body.get_node_or_null("PendingCaseEcho")
	if pending_page != null:
		pending_page.set_meta("material_fixed_layout",true)
		pending_page.custom_minimum_size.y = maxf(1,page.size.y-margin*4/metrics.css_per_local_unit.y)
	Layout.apply(board.paper,Layout.fit_minimum(reading_area.size,reading_area,metrics))
	board.paper.set_meta("material_fixed_layout",true)
	board.drawer_backdrop.hide()
	var toggle_size := Vector2(lane,Units.css(board,float(board.config.layout.card_name_height)))
	var toggle_box := Rect2(Vector2(area.position.x,area.end.y-toggle_size.y),toggle_size)
	Layout.apply(board.drawer_toggle,Layout.fit_minimum(toggle_size,toggle_box,metrics))
	board.utility_buttons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var nameplate_height: float = board.speech_nameplate.size.y*float(metrics.css_per_local_unit.y)
	if is_instance_valid(editor) and editor.visible:
		var editor_nameplate := board.get_parent().get("_material_nameplate") as Control
		if is_instance_valid(editor_nameplate): nameplate_height = maxf(nameplate_height,editor_nameplate.size.y*float(metrics.css_per_local_unit.y))
	var speech_top_inset := margin+nameplate_height*0.5
	var speech := Rect2(Vector2(work.end.x-speech_width,work.position.y+speech_top_inset),Vector2(speech_width,maxf(1,work.size.y-speech_top_inset)))
	speech.size.y = minf(speech.size.y,client.y*float(board.responsive_config.dialogue_max_ratio))
	var card_area := questions
	if current == 2 and speech_width < Units.css(board,float(f.speech_width))*float(f.speech_ratio):
		# Short/narrow windows scroll the card page, keeping the faces and public
		# clue text at their real CSS size instead of flattening the whole row.
		speech = Rect2(work.position+Vector2(0,speech_top_inset),Vector2(work.size.x,minf(Units.css(board,float(board.config.layout.speech_rect[3])),work.size.y*float(f.speech_ratio))))
		if is_instance_valid(editor) and editor.visible:
			speech.size.y = maxf(speech.size.y,editor.get_combined_minimum_size().y*float(metrics.css_per_local_unit.y))
		card_area = Rect2(Vector2(work.position.x,speech.end.y+margin),Vector2(work.size.x,maxf(1,work.end.y-speech.end.y-margin)))
	Layout.apply(board.speech_panel,Layout.fit_minimum(speech.size,speech,metrics))
	Layout.apply(board.reaction_panel,Layout.fit_minimum(speech.size,speech,metrics))
	var effective: Vector2 = board.speech_panel.get_global_transform_with_canvas().get_scale()*metrics.css_per_local_unit
	board.speech_panel.set_meta("material_effective_css_scale",effective)
	board.speech_panel.set_meta("material_effective_font_sizes",{"body":board.speech_label.get_theme_font_size("normal_font_size")*effective.y,"name":board.speech_name.get_theme_font_size("font_size")*effective.y})
	Layout.apply(question_scroll,Layout.fit_minimum(questions.size,questions,metrics))
	Layout.apply(card_scroll,Layout.fit_minimum(card_area.size,card_area,metrics,Vector2.ZERO,true))
	var scrollbar_width: float = card_scroll.get_v_scroll_bar().get_combined_minimum_size().x
	var available_width: float = (card_scroll.size.x-scrollbar_width)*metrics.css_per_local_unit.x
	_size_card_row(available_width,metrics)
	board._queue_material_pages()
	var portrait: Control = board.get_parent().get("guest_portrait")
	if is_instance_valid(portrait):
		var portrait_area := Rect2(area.position,Vector2(lane,maxf(1,area.size.y-(toggle_size.y+margin if board.drawer_toggle.visible else 0.0))))
		var source: Array = board.config.layout.portrait_rect
		var source_size := Units.css_vector(board,Vector2(source[2],source[3]))
		var fit := minf(portrait_area.size.x/source_size.x,portrait_area.size.y/source_size.y)
		Layout.apply(portrait,Layout.fit_minimum(source_size*fit,portrait_area,metrics,Vector2(0.5,0)))
	_layout_followup_waiting(metrics,area)
	Layout.apply(guide_arrow,Layout.fit_minimum(client,Rect2(Vector2.ZERO,client),metrics))
	guide_arrow.queue_redraw()

func _size_card_row(available_width: float, metrics: Dictionary) -> void:
	var height := Units.css(board,float(board.config.card_view.minimum_height))
	var row_size: Vector2 = board.layout_card_faces(available_width,height)
	board.cards_row.custom_minimum_size = row_size/metrics.css_per_local_unit

func _layout_compact_bands(bounds: Rect2, metrics: Dictionary, gap: float) -> Rect2:
	var units: Vector2 = metrics.css_per_local_unit
	for band: Control in [step_band,action_bar,guide]:
		band.size.x = bounds.size.x/units.x
	var step_height := step_band.get_combined_minimum_size().y*units.y
	var steps_box := Rect2(bounds.position,Vector2(bounds.size.x,step_height))
	Layout.apply(step_band,Layout.fit_minimum(steps_box.size,steps_box,metrics,Vector2.ZERO,true))
	var action_height := action_bar.get_combined_minimum_size().y*units.y
	var actions_box := Rect2(bounds.position.x,bounds.end.y-action_height,bounds.size.x,action_height)
	Layout.apply(action_bar,Layout.fit_minimum(actions_box.size,actions_box,metrics,Vector2.ZERO,true))
	var end := actions_box.position.y-gap
	if guide.visible:
		var guide_height := guide.get_combined_minimum_size().y*units.y
		var guide_box := Rect2(bounds.position.x,end-guide_height,bounds.size.x,guide_height)
		Layout.apply(guide,Layout.fit_minimum(guide_box.size,guide_box,metrics,Vector2.ZERO,true))
		end = guide_box.position.y-gap
	var start := steps_box.end.y+gap
	var area := Rect2(bounds.position.x,start,bounds.size.x,maxf(1,end-start))
	Layout.apply(content,Layout.fit_minimum(area.size,area,metrics,Vector2.ZERO,true))
	return Metrics.css_rect(content,metrics)
