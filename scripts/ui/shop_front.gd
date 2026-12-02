extends Control
const Units = preload("res://scripts/ui/ui_units.gd")

const UI = preload("res://scripts/ui/ui_kit.gd")
const Icons = preload("res://scripts/ui/icon_policy.gd")
const CardChoice = preload("res://scripts/ui/card_choice.gd")
const ArrivalUI = preload("res://scripts/ui/arrival_ui.gd")
const Appearance = preload("res://scripts/people/appearance.gd")
const Nationality = preload("res://scripts/people/nationality.gd")
const Portrait = preload("res://scripts/people/portrait.gd")
const JournalConfig = preload("res://scripts/ui/front_journal_config.gd")
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Layout = preload("res://scripts/ui/responsive_layout.gd")
const Materials = preload("res://scripts/ui/panel_materials.gd")

const SceneArt = preload("res://scripts/shop/scene_visual.gd")
var scene_visual: Control

var host
var guest_name: Label
var guest_status: Label
var case_label: Label
var begin_button: Button
var wait_button: Button
var rest_button: Button
var next_button: Button
var close_hint: Label
var front_action_hint: Label
var history_button: Button
var study_button: Button
var guest_picker: CardChoice
var guest_role: Label
var portrait: Control
var guests: Array = []
var arrival_source: Label
var patience_list: VBoxContainer
var quiet_suggestions: HBoxContainer
var arrival_copy: Dictionary = {}
var daily_panel: VBoxContainer
var daily_title: Label
var daily_progress: Label
var daily_letters: VBoxContainer
var daily_read_button: Button
var daily_summary: Label
var daily_monologue: Label
var legacy_title: Label
var legacy_note: Label
var guest_profile: BoxContainer
var daily_fonts: Dictionary = {}
var journal: Dictionary = {}
var drawer: Control
var primary_paper: Button
var today_queue: VBoxContainer
var today_notes: VBoxContainer
var _journal_signature := ""
var _journal_world_ready := false
var _queue_avatars: Array[Portrait] = []
var defer_opening_refresh := false
var _notification_signature := ""
var _primary_layout_pending := false

func _ready() -> void:
	arrival_copy = ArrivalUI.load_config()
	journal = JournalConfig.load_config()
	var stage := SceneArt.new()
	scene_visual = stage
	add_child(stage)
	stage.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stage.setup("front")
	for key: String in stage.config.scenes[stage.scene_id].hotspots:
		_add_hotspot(stage,key)
	drawer = preload("res://scripts/ui/paper_drawer.gd").new()
	drawer.name = "FrontDrawer"
	add_child(drawer)
	drawer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var shell: Dictionary = preload("res://scripts/ui/shell_config.gd").load_config()
	drawer.offset_top = shell.layout.drawer_inset_top
	drawer.offset_bottom = -float(shell.layout.drawer_inset_bottom)
	drawer.notification_obstacle = stage.get_node_or_null("HotspotLabel_workshop")
	for overlay: Control in [drawer.panel,drawer.notification_panel]:
		stage.label_occluders.append(overlay)
		overlay.item_rect_changed.connect(stage.update_hotspot_labels)
		overlay.visibility_changed.connect(stage.update_hotspot_labels)
	var column: VBoxContainer = drawer.content
	_build_daily_journal(column)
	legacy_title = UI.label("今日来客", 16, UI.GOLD)
	column.add_child(legacy_title)
	patience_list = VBoxContainer.new()
	patience_list.name = "ArrivalPatienceList"
	column.add_child(patience_list)
	guest_picker = CardChoice.new()
	guest_picker.fit_to_longest_item = false
	guest_picker.item_selected.connect(func(_index: int): refresh())
	column.add_child(guest_picker)
	var profile := BoxContainer.new()
	guest_profile = profile
	Units.constant(profile,"separation", 12)
	column.add_child(profile)
	portrait = Portrait.new()
	portrait.custom_minimum_size = Vector2(120, 148)
	profile.add_child(portrait)
	_guest_summary(profile,portrait)
	var profile_text := VBoxContainer.new()
	Units.constant(profile_text,"separation", 4)
	profile_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	profile.add_child(profile_text)
	guest_name = UI.label("", 26)
	profile_text.add_child(guest_name)
	guest_role = UI.label("", 16, UI.Palette.INK)
	profile_text.add_child(guest_role)
	arrival_source = UI.label("", 14, UI.MUTED)
	profile_text.add_child(arrival_source)
	guest_status = UI.label("", 15, UI.GOLD)
	profile_text.add_child(guest_status)
	case_label = UI.label("", 18)
	case_label.custom_minimum_size.y = 52
	column.add_child(case_label)
	quiet_suggestions = HBoxContainer.new()
	quiet_suggestions.name = "ZeroGuestSuggestions"
	column.add_child(quiet_suggestions)
	for destination: String in arrival_copy.get("suggestions", {}):
		var suggestion := UI.button(arrival_copy.suggestions[destination], func():
			if destination == "study":
				host.open_divination("study")
			else:
				host.show_screen(destination))
		suggestion.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		quiet_suggestions.add_child(suggestion)
	begin_button = UI.button("请入咨询区", _begin,"primary")
	begin_button.custom_minimum_size.y = 52
	column.add_child(begin_button)
	wait_button = UI.button("等一会儿", _wait_for_guest)
	column.add_child(wait_button)
	var tools := HBoxContainer.new()
	column.add_child(tools)
	history_button = UI.button("来客手记", func(): host.show_history())
	history_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tools.add_child(history_button)
	study_button = UI.button("术式研习", _open_study)
	study_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tools.add_child(study_button)
	front_action_hint = UI.label("",int(daily_fonts.status_size),UI.MUTED)
	front_action_hint.name = "FrontActionHint"
	column.add_child(front_action_hint)
	front_action_hint.hide()
	rest_button = UI.button("休息", func(): await host.run_action("rest"))
	column.add_child(rest_button)
	next_button = UI.button("打烊，进入下一天", _close_or_next_day)
	next_button.name = "CloseShopAction"
	column.add_child(next_button)
	close_hint = UI.label("",int(daily_fonts.status_size),UI.MUTED)
	close_hint.name = "CloseShopHint"
	column.add_child(close_hint)
	close_hint.hide()
	legacy_note = UI.label("熟客的故事，会在下一次见面继续。", 15, UI.MUTED)
	column.add_child(legacy_note)
	today_queue = VBoxContainer.new()
	today_queue.name = "TodayGuestQueue"
	column.add_child(today_queue)
	today_notes = VBoxContainer.new()
	today_notes.name = "TodayShopNotes"
	drawer.right_content.add_child(today_notes)
	primary_paper = UI.button("",_primary_action,"primary")
	primary_paper.name = "FrontPrimaryPaper"
	primary_paper.z_index = int(journal.layout.primary_z)
	primary_paper.custom_minimum_size.y = float(journal.layout.primary_height)
	Units.font(primary_paper,"font_size",int(journal.layout.body_font))
	add_child(primary_paper)
	drawer.input_overlay_changed.connect(func():
		primary_paper.visible = not drawer.expanded
		stage.update_hotspot_labels()
		if drawer.expanded: drawer.clear_notification())
	stage.config.scenes[stage.scene_id].hotspots["ledger"] = {"rect":journal.layout.ledger_rect,"label":journal.copy.ledger_name,"target":journal.copy.ledger_target,"display":"transparent"}
	var counter_book := UI.panel("notebook")
	counter_book.name = "CounterLedgerArtwork"
	counter_book.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stage.add_child(counter_book)
	stage.place(counter_book,journal.layout.ledger_rect)
	stage.hotspot("ledger",func(): drawer.set_expanded(true))
	resized.connect(_queue_primary_layout)
	primary_paper.minimum_size_changed.connect(_queue_primary_layout)
	for chrome: Control in [host.shell_header,host.shell_dock]:
		chrome.item_rect_changed.connect(_queue_primary_layout)
	refresh()
	_queue_primary_layout()

func _build_daily_journal(column: VBoxContainer) -> void:
	daily_fonts = preload("res://scripts/ui/shell_config.gd").load_config().layout
	daily_panel = VBoxContainer.new()
	daily_panel.name = "DailyLoopPanel"
	column.add_child(daily_panel)
	daily_progress = UI.label("",int(daily_fonts.status_size),UI.MUTED)
	daily_progress.name = "DailyLoopProgress"
	daily_panel.add_child(daily_progress)
	daily_title = UI.label("",int(daily_fonts.brand_size))
	daily_panel.add_child(daily_title)
	daily_letters = VBoxContainer.new()
	daily_letters.name = "DailyLoopLetters"
	daily_panel.add_child(daily_letters)
	daily_read_button = UI.button("",func(): await host.run_action("read_morning_letters"),"primary")
	daily_read_button.name = "ReadMorningLetters"
	daily_panel.add_child(daily_read_button)
	daily_summary = UI.label("",int(daily_fonts.brand_size))
	daily_summary.name = "DailyLoopSummary"
	daily_panel.add_child(daily_summary)
	daily_monologue = UI.label("",int(daily_fonts.brand_size),UI.MUTED)
	daily_monologue.name = "DailyLoopMonologue"
	daily_panel.add_child(daily_monologue)

func _add_hotspot(parent: Control, key: String) -> Button:
	var target: String = parent.config.scenes[parent.scene_id].hotspots[key].target
	var can_show := Callable()
	var bottom_limit := Callable()
	if key == "letter":
		bottom_limit = _letter_label_bottom
		can_show = func() -> bool: return not is_instance_valid(drawer) or not drawer.expanded
	return parent.hotspot(key,func():
		if target == "consultation":
			_enter_consultation()
		elif target == "people":
			host.open_people()
		else:
			host.show_screen(target),can_show,bottom_limit,not host.web_ui_enabled)

func _letter_label_bottom(label_bottom: float) -> float:
	var dock_top: float = host.shell_dock.get_global_rect().position.y-scene_visual.get_global_rect().position.y
	if dock_top <= 0.0 or label_bottom <= dock_top:
		return scene_visual.size.y
	# Leave the ledger's separate notebook entrance clear when the dock moves the label up.
	return minf(dock_top,scene_visual.projected_rect(journal.layout.ledger_rect).position.y)

func _place_node(node: Control, center: Vector2, size: Vector2) -> void:
	node.anchor_left = center.x
	node.anchor_right = center.x
	node.anchor_top = center.y
	node.anchor_bottom = center.y
	node.offset_left = -size.x * 0.5
	node.offset_right = size.x * 0.5
	node.offset_top = -size.y * 0.5
	node.offset_bottom = size.y * 0.5

func _enter_consultation() -> void:
	if not GameState.active_visit().is_empty():
		host.show_screen("consultation")
		return
	if GameState.daily_loop_view().get("enabled",false):
		await _begin()
		return
	if guest_picker.selected >= 0:
		await _begin()

func refresh() -> void:
	var state: Dictionary = GameState.player_snapshot()
	var no_save := state.is_empty()
	if defer_opening_refresh and no_save: return
	if is_instance_valid(scene_visual):
		scene_visual.refresh()
	if not is_instance_valid(begin_button):
		return
	front_action_hint.hide()
	var active: Dictionary = GameState.active_visit()
	var daily: Dictionary = GameState.daily_loop_view()
	daily_panel.visible = not no_save and daily.get("enabled",false)
	if daily_panel.visible:
		_refresh_daily_journal(daily,active)
		_refresh_journal(daily)
		for label: Node in find_children("*","Label",true,false): label.language = "zh_CN"
		_queue_primary_layout()
		return
	primary_paper.visible = not drawer.expanded
	primary_paper.text = begin_button.text
	primary_paper.disabled = begin_button.disabled
	_queue_primary_layout()
	legacy_title.show()
	legacy_note.show()
	guest_profile.show()
	arrival_source.show()
	patience_list.show()
	begin_button.show()
	case_label.show()
	next_button.show()
	close_hint.hide()
	_set_closing_primary(false)
	rest_button.show()
	var previous_index := maxi(guest_picker.selected, 0)
	var people: Dictionary = GameState.people_view()
	guests = []
	for arrival: Dictionary in people.get("queue", []):
		var case_id: String = arrival.case_id if not str(arrival.case_id).is_empty() else ("invitation" if arrival.npc_id == "npc_lin" else "archive")
		var level := ArrivalUI.patience(arrival)
		guests.append({"npc_id":arrival.npc_id,"arrival_id":arrival.arrival_id,"case_id":case_id,"label":str(arrival.name) + " · " + str(level.get("label", "")),"name":arrival.name,"role":arrival.role,"age":arrival.get("age",0),"nationality":arrival.get("nationality",""),"mbti":arrival.get("mbti",""),"appearance":arrival.get("appearance",{}).duplicate(true),"source":arrival.get("source", ""),"case_title":"想看看店里的商品" if arrival.intent == "shopping" else "有些事想和你谈谈"})
	_refresh_patience(people)
	var active_view: Dictionary = GameState.divination_view()
	if not active.is_empty() and not guests.any(func(row: Dictionary) -> bool: return row.npc_id == active.npc_id and row.case_id == active_view.case_id):
		var returning: Dictionary = active_view.guest.duplicate()
		returning.merge({"case_id": active_view.case_id, "label": returning.name + " · 接待中"})
		for arrival: Dictionary in people.get("in_service", []):
			if arrival.npc_id == active.npc_id:
				returning.merge({"arrival_id": arrival.arrival_id, "source": arrival.source})
		guests.append(returning)
	guest_picker.visible = not guests.is_empty()
	guest_picker.clear()
	for row: Dictionary in guests:
		guest_picker.add_item(row.label)
		if row.npc_id == active.get("npc_id") and row.case_id == active_view.get("case_id"):
			previous_index = guest_picker.item_count - 1
	guest_picker.select(clampi(previous_index, 0, guests.size() - 1) if not guests.is_empty() else -1)
	guest_picker.disabled = no_save or not active.is_empty()
	var guest: Dictionary = guests[guest_picker.selected] if guest_picker.selected >= 0 else {}
	guest_name.text = guest.get("name", "暂时没有来客")
	guest_role.text = Nationality.information(guest)
	arrival_source.text = ArrivalUI.source_text(guest) if guest.has("arrival_id") else ""
	portrait.visible = guest.get("npc_id") == "npc_lin"
	if portrait.visible:
		var appearance_config := Appearance.load_config()
		var expression := str(appearance_config.get("default_mood","neutral"))
		if active_view.get("guest",{}).get("npc_id") == guest.get("npc_id"):
			expression = str(active_view.guest.get("mood",expression))
		portrait.configure(Appearance.for_display(guest.get("appearance",{}),str(guest.npc_id),appearance_config),expression,appearance_config,OS.has_feature("web"))
	case_label.text = guest.get("case_title", "还没有来客，先翻翻档案，或者安静等一会儿。")
	var already_today: bool = guest.get("visited_today", false)
	begin_button.text = "继续原接待" if not active.is_empty() else "请入咨询区"
	begin_button.icon = Icons.texture("arrow_right")
	begin_button.disabled = no_save or (active.is_empty() and guests.is_empty()) or (already_today and active.is_empty())
	var empty_shop: bool = not no_save and active.is_empty() and guests.is_empty()
	var zero_guest_day: bool = empty_shop and ArrivalUI.zero_guest_day(people)
	quiet_suggestions.visible = zero_guest_day
	if zero_guest_day:
		guest_name.text = arrival_copy.get("empty_title", "")
		case_label.text = arrival_copy.get("empty_advice", "")
	var remaining := maxi(0,int(GameState.content.get("rules",{}).get("closing_minute",1320))-int(state.get("clock_minutes",0))%1440)
	wait_button.visible = empty_shop
	wait_button.disabled = not empty_shop or remaining <= 0
	wait_button.text = "等一会儿 · %d 分钟" % mini(30,remaining) if remaining > 0 else "今天已打烊"
	if no_save:
		guest_status.text = "打开存档后开始"
	elif not active.is_empty():
		guest_status.text = "接待进行中"
	elif empty_shop:
		guest_status.text = arrival_copy.get("empty_status", "") if zero_guest_day else ("今天的营业结束了。" if remaining <= 0 else "店里暂时安静，坐一会儿吧。")
	else:
		guest_status.text = "今日已接待 · 明日可回访" if already_today else "等待接待"
	var rules: Dictionary = GameState.content.get("rules", {})
	rest_button.text = "休息 %d 分钟 · 精力 +%d" % [int(rules.get("rest_minutes", 60)), int(rules.get("rest_energy", 30))]
	rest_button.disabled = no_save
	next_button.disabled = no_save
	history_button.disabled = no_save
	study_button.disabled = no_save
	primary_paper.text = begin_button.text
	primary_paper.disabled = begin_button.disabled
	get_node("FrontDrawer").balance_content_pages()

func _refresh_daily_journal(daily: Dictionary, active: Dictionary) -> void:
	var copy: Dictionary = daily.copy
	var phase := str(daily.phase)
	var pending: bool = is_instance_valid(host) and bool(host.busy)
	var completed := int(daily.completed)
	var total := int(daily.total)
	var ready_to_close := phase == "reception" and active.is_empty() and completed >= total
	legacy_title.hide()
	legacy_note.hide()
	guest_picker.hide()
	patience_list.hide()
	quiet_suggestions.hide()
	wait_button.hide()
	rest_button.hide()
	arrival_source.hide()
	portrait.hide()
	guests.clear()
	daily_progress.text = str(copy.day_progress).format({"day":daily.day,"completed":completed,"total":total})
	daily_title.text = str(copy.morning_title) if phase == "morning" else (str(copy.closing_title) if phase == "closing" else "")
	daily_title.visible = not daily_title.text.is_empty()
	for child: Node in daily_letters.get_children():
		daily_letters.remove_child(child)
		child.queue_free()
	for letter: Dictionary in daily.letters:
		var sender := UI.label(str(letter.name),int(daily_fonts.status_size),UI.GOLD)
		daily_letters.add_child(sender)
		daily_letters.add_child(UI.label(str(letter.text),int(daily_fonts.brand_size)))
		var review_id := str(letter.get("visit_id",""))
		var echo: Dictionary = GameState.case_echo_view(review_id) if not review_id.is_empty() else {}
		if echo.get("enabled",false):
			var hint := UI.label(str(journal.copy.review_unavailable),int(daily_fonts.status_size),UI.MUTED)
			hint.hide()
			var review := UI.button(str(journal.copy.review),_open_review.bind(review_id,hint))
			review.name = "LetterReview_"+str(daily_letters.get_child_count())
			review.set_meta("visit_id",review_id)
			review.disabled = pending
			daily_letters.add_child(review)
			daily_letters.add_child(hint)
	if phase == "morning" and daily.letters.is_empty():
		daily_letters.add_child(UI.label(str(copy.letters_empty),int(daily_fonts.brand_size),UI.MUTED))
	daily_letters.visible = phase != "closing" and daily_letters.get_child_count() > 0
	daily_read_button.text = str(copy.read_letters)
	daily_read_button.visible = phase == "morning"
	daily_read_button.disabled = pending
	var next_guest: Dictionary = daily.next_guest
	if not active.is_empty():
		next_guest = GameState.divination_view().get("guest",{})
	guest_profile.visible = phase == "reception" and not next_guest.is_empty()
	guest_name.text = str(next_guest.get("name",""))
	guest_role.text = Nationality.information(next_guest)
	guest_status.text = str(copy.guest_active) if not active.is_empty() else str(copy.guest_waiting)
	case_label.visible = phase == "reception" and completed >= total
	case_label.text = str(copy.all_served)
	begin_button.visible = phase == "reception" and not ready_to_close
	begin_button.text = str(copy.resume_visit) if not active.is_empty() else str(copy.next_customer)
	begin_button.disabled = not begin_button.visible or pending
	next_button.visible = phase != "morning"
	next_button.text = str(copy.next_day) if phase == "closing" else str(copy.close_shop)
	next_button.disabled = pending
	if close_hint.visible and close_hint.text != _closing_blocked_copy(daily,active):
		close_hint.hide()
	_set_closing_primary(ready_to_close)
	history_button.disabled = pending
	study_button.disabled = pending
	daily_summary.visible = phase == "closing"
	daily_monologue.visible = phase == "closing"
	if phase == "closing":
		var summary: Dictionary = daily.summary
		var fields := summary.duplicate(true)
		fields["notes"] = str(copy.notes_empty) if summary.get("notes",[]).is_empty() else "\n".join(PackedStringArray(summary.notes))
		fields["served"] = summary.get("visits",completed)
		fields["income"] = summary.get("coins",0)
		fields["reputation_delta"] = summary.get("reputation",0)
		daily_summary.text = str(journal.copy.summary_pending if not summary.has("stars") else copy.summary_format).format(fields)
		daily_monologue.text = str(copy.monologue_title)+"\n"+str(summary.monologue)
	primary_paper.visible = not drawer.expanded
	var main_action: Button = daily_read_button if phase == "morning" else (next_button if phase == "closing" or ready_to_close else begin_button)
	primary_paper.text = main_action.text
	primary_paper.disabled = main_action.disabled
	# Sequential mode uses two intentional pages, never a height-based split
	# which can strand today's guest list beside the wrong page's controls.
	for node: Control in [daily_panel,case_label,today_queue]:
		if node.get_parent() != drawer.content: node.reparent(drawer.content,false)
	for node: Control in [guest_profile,begin_button,next_button,close_hint,history_button.get_parent(),front_action_hint,today_notes]:
		if node.get_parent() != drawer.right_content: node.reparent(drawer.right_content,false)
	guest_profile.hide()
	var notification := str(journal.copy.new_letter) if not daily.letters.is_empty() and daily.letters.any(func(row: Dictionary) -> bool: return not row.get("revealed",true)) else (str(journal.copy.all_served) if phase == "reception" and completed >= total else "")
	var notification_id := str(daily.day)+"/"+notification
	if not notification.is_empty() and notification_id != _notification_signature:
		_notification_signature = notification_id
		drawer.set_notification(notification)

func _set_closing_primary(primary: bool) -> void:
	var variation := &"WaxButton" if primary else &"PaperButton"
	if next_button.theme_type_variation == variation: return
	next_button.theme_type_variation = variation
	Materials.apply_button(next_button,"wax" if primary else "paper_tag")
	Units.ensure_tree(next_button)

func _refresh_journal(daily: Dictionary) -> void:
	var staged := OS.has_feature("web")
	var world_ready := Portrait.world_art_ready(self)
	var world_mounted := world_ready and not _journal_world_ready
	_journal_world_ready = world_ready
	var queue: Array = daily.get("queue",[])
	var signature := JSON.stringify([queue,daily.get("today",{})])
	if signature == _journal_signature:
		if world_mounted:
			# The ready pack can supply missing art without a change to the queue.
			for index: int in queue.size():
				_queue_avatars[index].configure(queue[index].get("appearance",{}),"neutral",{},staged)
		return
	_journal_signature = signature
	_queue_avatars.clear()
	for box: VBoxContainer in [today_queue,today_notes]:
		for child: Node in box.get_children():
			box.remove_child(child)
			child.queue_free()
	today_queue.add_child(UI.label(str(journal.copy.queue_heading),int(journal.layout.title_font)))
	for row: Dictionary in queue:
		var panel := UI.panel("plain")
		panel.name = "TodayGuest_"+str(today_queue.get_child_count())
		panel.set_meta("current",bool(row.get("current",false)))
		if row.get("current",false): panel.modulate = Color(journal.colors.current)
		today_queue.add_child(panel)
		var line := HBoxContainer.new()
		panel.add_child(line)
		var avatar := Portrait.new()
		avatar.custom_minimum_size = Vector2(journal.layout.avatar[0],journal.layout.avatar[1])
		var silhouette := Control.new()
		silhouette.name = "PortraitSilhouette"
		silhouette.mouse_filter = Control.MOUSE_FILTER_IGNORE
		avatar.add_child(silhouette)
		silhouette.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		silhouette.draw.connect(_draw_queue_silhouette.bind(silhouette))
		silhouette.resized.connect(silhouette.queue_redraw)
		avatar.art_fallback = silhouette
		line.add_child(avatar)
		avatar.configure(row.get("appearance",{}),"neutral",{},staged)
		_queue_avatars.append(avatar)
		var state_text := str(journal.copy.current if row.get("current",false) else (journal.copy.served if row.get("completed",false) else journal.copy.waiting))
		var label := UI.label(str(row.get("name",""))+" · "+state_text+"\n"+str(row.get("opening",row.get("intent",""))),int(journal.layout.body_font))
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		line.add_child(label)
	today_notes.add_child(UI.label(str(journal.copy.notes_heading),int(journal.layout.title_font)))
	var today: Dictionary = daily.get("today",{"served":daily.completed,"income":0,"pending_letters":0})
	today_notes.add_child(UI.label(str(journal.copy.today_format).format(today),int(journal.layout.body_font)))
	for message: Variant in today.get("messages",[]):
		today_notes.add_child(UI.label(str(message),int(journal.layout.body_font),Color(journal.colors.muted)))

func _draw_queue_silhouette(silhouette: Control) -> void:
	var extent := minf(silhouette.size.x,silhouette.size.y)
	if extent <= 0.0: return
	var origin := (silhouette.size-Vector2.ONE*extent)*0.5
	var shape: Dictionary = journal.layout.avatar_silhouette
	var head: Array = shape.head
	var shoulders: Array = shape.shoulders
	var ink := Color(journal.colors.muted)
	silhouette.draw_circle(origin+Vector2(head[0],head[1])*extent,float(head[2])*extent,ink,true,-1.0,true)
	var coat := StyleBoxFlat.new()
	coat.bg_color = ink
	coat.corner_radius_top_left = roundi(float(shoulders[3])*extent)
	coat.corner_radius_top_right = coat.corner_radius_top_left
	var bounds := Rect2(origin+Vector2(shoulders[0],shoulders[1])*extent,Vector2(shoulders[2],shoulders[3])*extent)
	silhouette.draw_style_box(coat,bounds)

func _queue_primary_layout() -> void:
	if _primary_layout_pending or not is_inside_tree(): return
	_primary_layout_pending = true
	_layout_primary.call_deferred()

func _layout_primary() -> void:
	_primary_layout_pending = false
	if not is_inside_tree() or is_queued_for_deletion(): return
	if not is_instance_valid(primary_paper): return
	var metrics := Metrics.measure(self)
	if not Metrics.valid(metrics): return
	var client: Vector2 = metrics.visible_css
	var padding := Units.css(self,float(journal.layout.primary_padding))
	var extent := Units.css_vector(self,Vector2(journal.layout.primary_width,journal.layout.primary_height))
	extent = extent.max(primary_paper.get_combined_minimum_size()*metrics.css_per_local_unit)
	extent.x = minf(extent.x,client.x-padding*2)
	var center := Vector2(client.x*float(journal.layout.primary_center[0]),client.y*float(journal.layout.primary_center[1]))
	var top := Metrics.css_rect(host.shell_header,metrics).end.y+padding
	var bottom := Metrics.css_rect(host.shell_dock,metrics).position.y-padding
	var position := Vector2(clampf(center.x-extent.x/2,padding,client.x-extent.x-padding),clampf(center.y-extent.y/2,top,maxf(top,bottom-extent.y)))
	Layout.apply(primary_paper,Layout.fit_minimum(extent,Rect2(position,extent),metrics))
	scene_visual.layout_hotspot_labels()

func _primary_action() -> void:
	var daily := GameState.daily_loop_view()
	if daily.get("enabled",false):
		if daily.phase == "morning": await host.run_action("read_morning_letters")
		elif daily.phase == "closing" or (GameState.active_visit().is_empty() and int(daily.completed) >= int(daily.total)): await _close_or_next_day()
		else: await _begin()
	else: await _begin()

func _closing_blocked_copy(daily: Dictionary, active: Dictionary) -> String:
	if daily.phase != "reception":
		return ""
	if not active.is_empty():
		return str(daily.copy.active_visit)
	var remaining := int(daily.total)-int(daily.completed)
	return str(daily.copy.close_waiting).format({"remaining":remaining}) if remaining > 0 else ""

func _close_or_next_day() -> void:
	var daily: Dictionary = GameState.daily_loop_view()
	if daily.get("enabled",false) and daily.phase == "reception":
		var reason := _closing_blocked_copy(daily,GameState.active_visit())
		if not reason.is_empty():
			close_hint.text = reason
			close_hint.show()
			return
		await host.run_action("close_shop")
	else:
		await host.run_action("next_day")

func _show_front_action_hint(message: String) -> void:
	if drawer.expanded:
		front_action_hint.text = message
		front_action_hint.show()
	else:
		drawer.set_notification(message)

func _open_study() -> void:
	if not GameState.active_visit().is_empty():
		_show_front_action_hint(str(journal.copy.study_during_visit))
		return
	host.open_divination("study")

func _open_review(visit_id: String, hint: Label) -> void:
	var opened: bool = await host.open_case_echo(visit_id)
	if not opened and is_instance_valid(hint) and not GameState.case_echo_view(visit_id).get("review_available",false):
		hint.show()

func _fit_guest_summary(entry: BoxContainer, leading: Control) -> void:
	if not is_inside_tree() or not is_instance_valid(entry) or not is_instance_valid(leading): return
	var metrics := preload("res://scripts/ui/viewport_metrics.gd").measure(self)
	var reserve := leading.get_combined_minimum_size().x+entry.get_theme_constant("separation") if leading.visible else 0.0
	entry.vertical = bool(metrics.get("short",false)) or entry.size.x-reserve < Units.local(self,float(arrival_copy.summary_minimum_width))

func _guest_summary(entry: BoxContainer, leading: Control) -> void:
	Units.minimum(entry,Vector2(float(arrival_copy.summary_minimum_width),0))
	entry.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	entry.resized.connect(_fit_guest_summary.bind(entry,leading))
	leading.visibility_changed.connect(_fit_guest_summary.bind(entry,leading))
	_fit_guest_summary(entry,leading)

func _refresh_patience(people: Dictionary) -> void:
	for child: Node in patience_list.get_children():
		patience_list.remove_child(child)
		child.queue_free()
	var waiting: Array = people.get("queue", []).duplicate()
	waiting.append_array(people.get("outside_queue", []))
	for row: Dictionary in waiting:
		var level := ArrivalUI.patience(row)
		var entry := BoxContainer.new()
		entry.name = "GuestPatienceSummary"
		var icons := HBoxContainer.new()
		entry.add_child(icons)
		patience_list.add_child(entry)
		for index: int in range(int(level.get("icon_count",0))):
			var symbol := TextureRect.new()
			symbol.texture = Icons.texture(str(level.icon))
			symbol.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			symbol.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			symbol.custom_minimum_size = Vector2.ONE*float(UI.Style.load_config().metrics.icon_size)
			symbol.modulate = Color(str(level.color))
			symbol.mouse_filter = Control.MOUSE_FILTER_IGNORE
			icons.add_child(symbol)
		var phrases := HFlowContainer.new()
		phrases.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var words := PackedStringArray([str(row.get("name",""))])
		words.append_array(ArrivalUI.patience_text(row).split(str(arrival_copy.summary_separator),false))
		for word: String in words:
			var phrase := UI.label(word,int(arrival_copy.summary_font_size),Color(str(level.color)))
			phrase.autowrap_mode = TextServer.AUTOWRAP_OFF
			phrases.add_child(phrase)
		entry.add_child(phrases)
		_guest_summary(entry,icons)
	for key: String in ["outside_queue", "appointment_requests"]:
		var count: int = people.get(key, []).size()
		if count > 0:
			patience_list.add_child(UI.label(str(arrival_copy.get("outside_format" if key == "outside_queue" else "requests_format", "")) % count, 14, UI.GOLD))

func _wait_for_guest() -> void:
	if GameState.daily_loop_view().get("enabled",false):
		return
	var state: Dictionary = GameState.player_snapshot()
	if state.is_empty() or not GameState.active_visit().is_empty() or not GameState.people_view().get("queue",[]).is_empty():
		return
	var remaining := maxi(0,int(GameState.content.get("rules",{}).get("closing_minute",1320))-int(state.clock_minutes)%1440)
	if remaining > 0:
		await host.run_action("wait",{"minutes":mini(30,remaining)})

func _begin() -> void:
	var daily: Dictionary = GameState.daily_loop_view()
	if daily.get("enabled",false):
		if daily.phase != "reception":
			_show_front_action_hint(str(daily.copy.morning_required if daily.phase == "morning" else daily.copy.already_closed))
			return
		if not GameState.active_visit().is_empty():
			host.show_screen("consultation")
		elif daily.next_guest.is_empty():
			_show_front_action_hint(str(daily.copy.all_done if int(daily.completed) >= int(daily.total) else journal.copy.next_unavailable))
		else:
			await host.run_action("next_customer")
		return
	if not GameState.active_visit().is_empty():
		await host.run_action("start_visit")
		return
	if guest_picker.selected < 0:
		return
	var row: Dictionary = guests[guest_picker.selected]
	if row.has("arrival_id"):
		await host.run_action("start_arrival", {"arrival_id":row.arrival_id})
