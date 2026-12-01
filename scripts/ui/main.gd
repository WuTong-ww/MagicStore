extends Control

signal scene_changed(previous: String, next: String)
const MusicContext = preload("res://scripts/audio/music_context.gd")
const ResponsiveConfig = preload("res://scripts/ui/responsive_config.gd")
const ViewportMetrics = preload("res://scripts/ui/viewport_metrics.gd")
const ResponsiveLayout = preload("res://scripts/ui/responsive_layout.gd")
const Units = preload("res://scripts/ui/ui_units.gd")
var _units_dirty := true
var _units_revision := -1
const WebWheelPointer = preload("res://scripts/ui/web_wheel_pointer.gd")
var _web_wheel_pointer := WebWheelPointer.new()
const MotionConfig = preload("res://scripts/presentation/wind_field.gd")
var motion_settings: Dictionary = {}
var _motion_seen_events: Dictionary = {}

const UI = preload("res://scripts/ui/ui_kit.gd")
const NotebookPages = preload("res://scripts/ui/notebook_pages.gd")
const ScreenDrawer = preload("res://scripts/ui/paper_drawer.gd")
const MobileTouch = preload("res://scripts/ui/mobile_touch.gd")
var _compact_config: Dictionary = ResponsiveConfig.load_config().get("compact",{})
var _compact_chrome := false
var _header_brand: Label
var _header_settings: Button
var _header_notes: Button
var _header_menu: Button
var _navigation: HBoxContainer
var _nav_buttons: Array[Button] = []
var _nav_menu: Button
var _menu_backdrop: ColorRect
var _compact_menu: PanelContainer
var _menu_kind := ""
var _save_next_name: Button
const EchoPage = preload("res://scripts/ui/case_echo_page.gd")
const PanelMaterials = preload("res://scripts/ui/panel_materials.gd")
const StatusStrip = preload("res://scripts/ui/status_strip.gd")
const Icons = preload("res://scripts/ui/icon_policy.gd")
const Shell = preload("res://scripts/ui/shell_config.gd")
var shell_config: Dictionary = {}
var energy_bar: ProgressBar
var energy_label: Label
var energy_group: VBoxContainer
var status_strip: Control
var shell_header: PanelContainer
var presentation_audio: Node
var cancel_button: Button
var _closing := false
const TitleControl = preload("res://scripts/ui/title_control.gd")
const TitleConfig = preload("res://scripts/ui/title_config.gd")
var _web_packs: Node
var title_control: Control
var title_config_path := TitleConfig.PATH
var title_error_panel: PanelContainer
var title_error_label: Label
# Read-only presentation phase: the saved opening notebook is already in-store.
var title_visible: bool:
	get:
		if is_instance_valid(title_error_panel) and title_error_panel.is_visible_in_tree():
			return true
		if not is_instance_valid(title_control) or not title_control.is_visible_in_tree():
			return false
		var artwork: Control = title_control.get("art_root") as Control
		return is_instance_valid(artwork) and artwork.is_visible_in_tree()
var _title_blocking := false
var _title_input_records: Dictionary = {}
var _focus_before_title: WeakRef
var shell_dock: Control
var _startup_resolved := false
var _entry_ui := false
var _new_game_intent: Dictionary = {}
var _load_intent: Dictionary = {}
var _title_cues: Dictionary = {}
var title_entry_cue_count := 0
var save_create_button: Button

const FRONT := preload("res://scenes/shop_front.tscn")
const CONSULTATION := preload("res://scenes/consultation.tscn")
const DivinationWorkbench := preload("res://scripts/divination/workbench.gd")
const OracleGuide := preload("res://scripts/divination/oracle_guide.gd")
const SHOP_SCREEN := preload("res://scripts/shop/shop_screen.gd")
const PEOPLE_PANEL := preload("res://scenes/people/people_panel.tscn")
const AppearanceEditorConfig = preload("res://scripts/people/appearance_editor_config.gd")
const CaseBoardConfig = preload("res://scripts/ui/case_board_config.gd")
const Readability = preload("res://scripts/ui/readability.gd")
var readability_config: Dictionary = {}
var _note_reads_pending: Dictionary = {}
var _drawer_mornings: Dictionary = {}
var echo_window: Window
var echo_page: Control
var _echo_opening := false
var _echo_follow_ending := false
var _echo_visit_id := ""
var ending_window: Window
var history_reviews: VBoxContainer
const Perf = preload("res://scripts/ui/r4_performance.gd")
var performance_probe: Node
const PerformanceConfig = preload("res://scripts/ui/performance_config.gd")
var _page_cache: Dictionary = {}
var _page_cache_empty_origin := false
var web_ui_enabled := OS.has_feature("web")
var _performance_ui: Dictionary = {}
const PAGES := {"exterior": "店外", "front": "前台", "consultation": "咨询区", "inventory": "储物柜", "workshop": "工坊", "market": "原料商店", "gathering": "采集"}
var people_window: Window
var people_panel: Control
var _people_story_only := false
var _opening_story_notes := false
var provider_badge: Label

var busy := false
var notice_paper: PanelContainer
var _notice_tween: Tween
var _notice_layout_queued := false
var _busy_feedback_buttons: Array[BaseButton] = []
var _readability_fitter: Node
var current_screen := "front"
var screen: Control
var scene_holder: Control
var _scene_holder_input_index := 0
var resources: Label
var notice: Label
var location: Label
var save_window: Window
var save_list: ItemList
var save_name: LineEdit
var save_note: Label
var save_progress: Label
var save_entries: Array = []
var backup_confirm: ConfirmationDialog
var delete_confirm: ConfirmationDialog
var delete_button: Button
var _delete_target := ""
var history_window: Window
var _material_backdrop: ColorRect
var _material_hidden_panels: Dictionary = {}
var history_text: RichTextLabel
var history_details: CheckButton
var _history_visit_id: String = ""
var _history_action_id: String = ""
var _history_save_id: String = ""
var open_button: Button
var workbench: DivinationWorkbench
var craft_window: Window
var learning_window: Window
var learning_panel: Control
var practice_room: Control
var practice_panel_window: Window
var _learning_commands: Dictionary = {}

func _process(_delta: float) -> void:
	# CSS/DPR can change while the backing canvas dimensions remain unchanged.
	# Sample before the title gate so menus and their embedded papers also reflow.
	ViewportMetrics.poll(get_tree().root)
	var revision: int = int(ViewportMetrics.measure(self).get("revision",-1))
	if revision != _units_revision:
		_units_revision = revision
		_units_dirty = true
		get_tree().root.size_changed.emit()
	if _units_dirty:
		_units_dirty = false
		Units.ensure_tree(self)
		_queue_presentation_chrome()
		if is_instance_valid(_readability_fitter): _readability_fitter.refit()
	if not _closing and not _title_blocking:
		var occupied: bool = busy or (is_instance_valid(craft_window) and craft_window.visible) or (is_instance_valid(practice_room) and practice_room.visible)
		GameState.pump_background_people(occupied)
		GameState.pump_background_cases(occupied)

func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	get_tree().root.gui_snap_controls_to_pixels = true
	get_tree().node_added.connect(_units_node_added)
	get_tree().auto_accept_quit = false
	get_tree().root.close_requested.connect(_request_close)
	shell_config = Shell.load_config()
	readability_config = Readability.load_config()
	var readable := Readability.new()
	_readability_fitter = readable
	readable.host = self
	add_child(readable)
	motion_settings = MotionConfig.load_settings()
	_performance_ui = PerformanceConfig.load_config().get("ui",{})
	_web_packs = get_node_or_null("/root/WebResourcePacks")
	if _web_packs == null:
		preload("res://scripts/shop/scene_visual.gd").warm_textures()
	else:
		_web_packs.pack_changed.connect(_on_web_pack_changed)
	var responsive: Dictionary = ResponsiveConfig.load_config()
	var native_minimum: Array = responsive.get("native_minimum",shell_config.screen_minimum)
	DisplayServer.window_set_min_size(Vector2i(native_minimum[0],native_minimum[1]))
	_prepare_responsive_windows()
	_build_shell()
	_prepare_presentation_chrome()
	if ResourceLoader.exists("res://scripts/audio/shop_audio.gd"):
		presentation_audio = load("res://scripts/audio/shop_audio.gd").new()
		presentation_audio.name = "ShopAudio"
		add_child(presentation_audio)
	if OS.has_feature("web_size_preview") and _web_packs != null:
		var probe := preload("res://scripts/ui/web_preview_probe.gd").new()
		probe.host = self
		probe.audio = presentation_audio
		probe.packs = _web_packs
		add_child(probe)
	_build_save_window()
	_build_history_window()
	workbench = DivinationWorkbench.new()
	workbench.host = self
	workbench.theme = theme
	add_child(workbench)
	GameState.state_changed.connect(_refresh)
	GameState.presentation_events_committed.connect(_on_presentation_events)
	GameState.action_failed.connect(show_notice)
	_build_people_window()
	_build_title()
	_warm_web_pages()
	show_screen("exterior" if _web_packs == null or _web_packs.is_ready("world") else "front")
	set_title_blocking(true)
	call_deferred("_open_title_if_unresolved")
	_web_wheel_pointer.attach()
	performance_probe = Perf.new()
	performance_probe.host = self
	add_child(performance_probe)

func _exit_tree() -> void:
	_web_wheel_pointer.detach()

func prepare_close_async() -> bool:
	if _closing:
		return false
	_closing = true
	GameState.cancel_dialogue()
	if busy:
		var close_config: Dictionary = load("res://scripts/audio/shop_audio.gd").load_config()
		if close_config.is_empty():
			_closing = false
			return false
		var deadline := Time.get_ticks_usec() + int(float(close_config.shutdown_timeout_seconds) * 1000000.0)
		while busy and Time.get_ticks_usec() < deadline:
			for frame: int in range(int(close_config.shutdown_poll_frames)):
				await get_tree().process_frame
		if busy:
			_closing = false
			show_notice(close_config.labels.close_failed)
			return false
	if is_instance_valid(title_control) and not await title_control.shutdown_async():
		_closing = false
		return false
	var motion := _current_motion()
	if is_instance_valid(motion) and not await motion.shutdown_async():
		_closing = false
		var motion_audio_config: Dictionary = load("res://scripts/audio/shop_audio.gd").load_config()
		if not motion_audio_config.is_empty():
			show_notice(str(motion_audio_config.labels.shutdown_failed))
		return false
	if is_instance_valid(presentation_audio) and not await presentation_audio.shutdown_async():
		_closing = false
		show_notice(presentation_audio.config.labels.shutdown_failed)
		return false
	return true

func _request_close() -> void:
	if not _closing and await prepare_close_async():
		get_tree().quit()

func _build_shell() -> void:
	scene_holder = Control.new()
	scene_holder.name = "FullScreenScene"
	add_child(scene_holder)
	_scene_holder_input_index = scene_holder.get_index()
	scene_holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shell_header = PanelContainer.new()
	shell_header.theme = load("res://themes/chrome.tres") if ResourceLoader.exists("res://themes/chrome.tres") else theme
	var header_style: StyleBox = shell_header.theme.get_stylebox("panel","PanelContainer").duplicate()
	header_style.content_margin_top = 0
	header_style.content_margin_bottom = 0
	shell_header.add_theme_stylebox_override("panel",header_style)
	add_child(shell_header)
	shell_header.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	shell_header.offset_bottom = shell_config.top_height
	var header := HBoxContainer.new()
	Units.constant(header,"separation",int(shell_config.layout.gap))
	shell_header.add_child(header)
	var brand := UI.label(shell_config.brand,int(shell_config.layout.brand_size),Color("f3e9d6"))
	brand.autowrap_mode = TextServer.AUTOWRAP_OFF
	header.add_child(brand)
	_header_brand = brand
	location = UI.label("",int(shell_config.layout.status_size),Color("f3e9d6"))
	location.visible = false
	header.add_child(location)
	var strip := StatusStrip.new()
	if strip.setup(int(shell_config.layout.status_size)):
		status_strip = strip
		header.add_child(strip)
		resources = strip.resources
		energy_group = strip.energy_group
		energy_label = strip.energy_label
		energy_bar = strip.energy_bar
		var wood := StatusStrip.wood_style()
		if wood != null: shell_header.add_theme_stylebox_override("panel",wood)
	else:
		strip.queue_free()
		resources = UI.label(shell_config.no_save_status,int(shell_config.layout.status_size),Color("f3e9d6"))
		resources.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		resources.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		resources.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		header.add_child(resources)
		energy_group = VBoxContainer.new()
		Units.constant(energy_group,"separation",int(shell_config.layout.energy_gap))
		energy_group.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		header.add_child(energy_group)
		energy_label = UI.label("",int(shell_config.layout.status_size),Color("f3e9d6"))
		energy_label.name = "EnergyText"
		energy_label.autowrap_mode = TextServer.AUTOWRAP_OFF
		energy_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		energy_group.add_child(energy_label)
		energy_bar = ProgressBar.new()
		energy_bar.custom_minimum_size = Vector2(shell_config.layout.energy_width,shell_config.layout.energy_bar_height)
		energy_bar.show_percentage = false
		energy_bar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		energy_group.add_child(energy_bar)
	open_button = UI.button(shell_config.save_label,open_saves)
	open_button.name = "OpenSaves"
	open_button.set_meta("chrome_role","save")
	Units.font(open_button,"font_size",int(shell_config.layout.status_size))
	header.add_child(open_button)
	var settings_button := UI.button(shell_config.settings_label,open_network_settings)
	settings_button.name = "OpenSettings"
	settings_button.set_meta("chrome_role","settings")
	Units.font(settings_button,"font_size",int(shell_config.layout.status_size))
	header.add_child(settings_button)
	_header_settings = settings_button
	_header_menu = _compact_button(str(_compact_config.copy.menu),"CompactHeaderMenu",func(): _toggle_compact_menu("header"))
	_header_menu.tooltip_text = str(_compact_config.copy.menu_hint)
	header.add_child(_header_menu)
	var dock := PanelContainer.new()
	shell_dock = dock
	dock.theme = shell_header.theme
	add_child(dock)
	dock.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	var navigation := HBoxContainer.new()
	_navigation = navigation
	dock.add_child(navigation)
	for row: Dictionary in shell_config.navigation:
		var destination: String = row.page
		var nav := UI.button(str(row.label),_navigate_from_chrome.bind(destination))
		nav.name = "Navigate_"+destination
		nav.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		nav.icon = Icons.texture(str(row.icon))
		Units.font(nav,"font_size",int(shell_config.layout.status_size))
		navigation.add_child(nav)
		_nav_buttons.append(nav)
	_nav_menu = _compact_button(str(_compact_config.copy.shop),"CompactShopMenu",func(): _toggle_compact_menu("navigation"))
	navigation.add_child(_nav_menu)
	# Keep the material on the physical strip; its labels remain live controls.
	PanelMaterials.apply_panel(shell_header,"wood")
	shell_header.get_theme_stylebox("panel").content_margin_left = float(shell_config.feedback.header_left_padding)
	PanelMaterials.apply_panel(dock,"wood")
	for chrome_panel: Control in [shell_header,dock]:
		var material := chrome_panel.get_theme_stylebox("panel")
		material.content_margin_top = 0
		material.content_margin_bottom = 0
	var responsive: Dictionary = ResponsiveConfig.load_config()
	if not responsive.is_empty():
		shell_header.z_index = int(responsive.title_z)-1
		dock.z_index = shell_header.z_index
	shell_header.set_meta("material_fixed_layout",true)
	dock.set_meta("material_fixed_layout",true)
	_menu_backdrop = ColorRect.new()
	_menu_backdrop.color = Color(responsive.overlay_color)
	_menu_backdrop.z_index = shell_header.z_index
	_menu_backdrop.hide()
	add_child(_menu_backdrop)
	_menu_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_menu_backdrop.gui_input.connect(func(event: InputEvent):
		if event is InputEventMouseButton and not event.pressed: _close_compact_menu())
	var place_dock := func(): _queue_presentation_chrome()
	navigation.minimum_size_changed.connect(place_dock)
	place_dock.call_deferred()
	notice_paper = UI.panel("smalltag","cream")
	notice_paper.name = "OperationFeedbackPaper"
	notice_paper.mouse_filter = Control.MOUSE_FILTER_IGNORE
	notice_paper.z_index = int(responsive.title_z)-2
	add_child(notice_paper)
	var notice_margin := UI.margin(int(readability_config.horizontal_padding))
	notice_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	notice_paper.add_child(notice_margin)
	notice = UI.label("",int(readability_config.button_font))
	notice.name = "OperationFeedbackText"
	notice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	notice_margin.add_child(notice)
	notice_paper.hide()
	notice_paper.minimum_size_changed.connect(_queue_notice_layout)
	get_tree().root.size_changed.connect(_queue_notice_layout)
	cancel_button = UI.button(shell_config.cancel_label,func(): GameState.cancel_dialogue())
	cancel_button.name = "CancelDialogue"
	add_child(cancel_button)
	cancel_button.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	cancel_button.offset_right = -float(shell_config.layout.margin)
	cancel_button.offset_left = cancel_button.offset_right-cancel_button.get_combined_minimum_size().x
	cancel_button.offset_bottom = -float(shell_config.dock_height)
	cancel_button.offset_top = cancel_button.offset_bottom-cancel_button.get_combined_minimum_size().y
	cancel_button.hide()
	provider_badge = UI.label("",int(shell_config.layout.compact_status_size),Color("f3e9d6"))
	provider_badge.visible = false
	add_child(provider_badge)

func _compact_button(text: String, node_name: String, callback: Callable) -> Button:
	var button := UI.button(text,callback)
	button.name = node_name
	button.set_meta("r4_chrome",true)
	button.hide()
	return button

func _navigate_from_chrome(destination: String) -> void:
	_close_compact_menu()
	if destination == "people": open_people()
	else: show_screen(destination)

func _close_compact_menu() -> void:
	_menu_kind = ""
	if is_instance_valid(_menu_backdrop): _menu_backdrop.hide()
	if is_instance_valid(_compact_menu):
		_compact_menu.hide()
		_compact_menu.queue_free()
		_compact_menu = null

func _toggle_compact_menu(kind: String) -> void:
	var was_open := _menu_kind == kind
	_close_compact_menu()
	if was_open: return
	_menu_kind = kind
	_menu_backdrop.show()
	_compact_menu = UI.panel("letter")
	_compact_menu.name = "CompactMenuOptions"
	_compact_menu.z_index = shell_header.z_index
	add_child(_compact_menu)
	var margin := UI.margin(int(_compact_config.gap))
	_compact_menu.add_child(margin)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	margin.add_child(scroll)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(column)
	var options: Array = []
	if kind == "header":
		options = [[shell_config.save_label,open_saves],[shell_config.settings_label,open_network_settings],[_compact_config.copy.notes,open_story_notes]]
	else:
		for row: Dictionary in shell_config.navigation:
			options.append([row.label,_navigate_from_chrome.bind(str(row.page))])
	for option: Array in options:
		var callback: Callable = option[1]
		column.add_child(UI.button(str(option[0]),func():
			_close_compact_menu()
			callback.call()))
	_layout_compact_popup(presentation_metrics())

func _layout_compact_popup(metrics: Dictionary) -> void:
	if not is_instance_valid(_compact_menu) or not ViewportMetrics.valid(metrics): return
	var gap := float(_compact_config.gap)
	var header_end := ViewportMetrics.css_rect(shell_header,metrics).end
	var top := header_end.y+gap
	var bottom := ViewportMetrics.css_rect(shell_dock,metrics).position.y-gap
	var right: float = header_end.x if _menu_kind == "header" else metrics.visible_css.x
	var width := minf(float(_compact_config.menu_width),right-gap*2)
	var count := 3 if _menu_kind == "header" else _nav_buttons.size()
	var height := maxf(1,minf(float(_compact_config.tap_target)*count+gap*4,bottom-top))
	var point := Vector2(right-width-gap,top) if _menu_kind == "header" else Vector2((right-width)*0.5,bottom-height)
	var bounds := Rect2(point,Vector2(width,height))
	ResponsiveLayout.apply(_compact_menu,ResponsiveLayout.fit_minimum(bounds.size,bounds,metrics,Vector2.ZERO,true))

func _web_ui(flag: String) -> bool:
	return web_ui_enabled and bool(_performance_ui.get(flag,false))

func _after_world(action: Callable) -> void:
	_web_packs.cancel_wait()
	if await _web_packs.wait_for("world") and is_inside_tree() and not _closing:
		action.call()

func _on_web_pack_changed(id: String) -> void:
	if _web_packs.is_ready(id):
		if id == "music":
			_refresh_music.call_deferred()
		elif id in ["world", "oracle"]:
			_refresh.call_deferred()

func show_screen(which: String, silent_motion: bool = false) -> void:
	if _web_packs != null and not _web_packs.is_ready("world"):
		var guest_id := str(GameState.active_visit().get("npc_id","")) if which == "consultation" else ""
		if which not in ["front","consultation"] or not guest_id in ["","npc_lin"]:
			_after_world(show_screen.bind(which,silent_motion))
			return
	if _web_packs != null:
		_web_packs.cancel_wait()
	var perf_started := Perf.begin()
	var perf_input := Perf.input_begin()
	var previous := current_screen if is_instance_valid(screen) else ""
	current_screen = which
	if is_instance_valid(screen):
		_close_screen_drawers()
		if _web_ui("cache_pages"):
			screen.hide()
			screen.process_mode = Node.PROCESS_MODE_DISABLED
		else:
			scene_holder.remove_child(screen)
			screen.queue_free()
	if _web_ui("cache_pages") and is_instance_valid(_page_cache.get(which)):
		screen = _page_cache[which]
	else:
		screen = (CONSULTATION if which == "consultation" else FRONT).instantiate() if which in ["front","consultation"] else load("res://scenes/shop/%s.tscn" % which).instantiate()
		screen.set("host", self)
		scene_holder.add_child(screen)
		if _web_ui("cache_pages"): _page_cache[which] = screen
	screen.process_mode = Node.PROCESS_MODE_INHERIT
	screen.show()
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_close_screen_drawers()
	_bind_drawer_input_order()
	screen.modulate.a = 0.0
	create_tween().tween_property(screen, "modulate:a", 1.0, 0.18)
	_refresh()
	_open_morning_drawer_once()
	if not silent_motion and not previous.is_empty() and previous != which:
		scene_changed.emit(previous,which)
		var motion := _current_motion()
		if is_instance_valid(motion):
			motion.on_scene_changed(previous,which)
	if is_instance_valid(performance_probe): performance_probe.presented("page",which,perf_started,true,perf_input)

func _warm_web_pages() -> void:
	if not _web_ui("cache_pages"): return
	var save_id := str(GameState.player_snapshot().get("save_id",""))
	_page_cache_empty_origin = save_id.is_empty()
	for page: String in PerformanceConfig.load_config().get("pages",[]):
		# Present the visible page and warm the remaining scenes across frames.
		await get_tree().process_frame
		if _closing or str(GameState.player_snapshot().get("save_id","")) != save_id: return
		if _page_cache.has(page) or (_web_packs != null and not _web_packs.is_ready("world") and not page in ["front","consultation"]):
			continue
		var control: Control = (CONSULTATION if page == "consultation" else FRONT).instantiate() if page in ["front","consultation"] else load("res://scenes/shop/%s.tscn" % page).instantiate()
		control.set("host",self)
		control.hide()
		control.process_mode = Node.PROCESS_MODE_DISABLED
		scene_holder.add_child(control)
		control.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_page_cache[page] = control

func _discard_web_pages() -> void:
	# The opening cache contains no save data. It may serve the first committed
	# save; every later new/load operation must discard the previous save's UI.
	if _page_cache_empty_origin:
		_page_cache_empty_origin = false
		return
	if _page_cache.is_empty(): return
	for page: Control in _page_cache.values():
		if not is_instance_valid(page): continue
		if page == screen: screen = null
		scene_holder.remove_child(page)
		page.queue_free()
	_page_cache.clear()

func _prewarm_next_guest_portrait() -> void:
	if not _web_ui("warm_scene_textures") or not is_instance_valid(_page_cache.get("consultation")): return
	var started := Perf.begin()
	var guest: Dictionary = {}
	if not GameState.active_visit().is_empty():
		guest = GameState.divination_view().get("guest",{})
	else:
		guest = GameState.next_guest_portrait_view()
	if not guest.is_empty() and (_web_packs == null or _web_packs.is_ready("world") or guest.get("npc_id") == "npc_lin"):
		_page_cache.consultation.prepare_guest_portrait(guest)
	Perf.record("prepare","next_guest_portrait",started)

func _refresh() -> void:
	var perf_status := Perf.begin()
	var snapshot: Dictionary = GameState.player_snapshot()
	energy_bar.visible = not snapshot.is_empty()
	energy_label.visible = not snapshot.is_empty()
	energy_group.visible = not snapshot.is_empty()
	location.text = PAGES.get(current_screen, "店铺")
	var mode: Dictionary = GameState.provider_status()
	provider_badge.text = "在线对话" if mode.get("mode") == "online" else "离线对话 · 本地话题"
	if is_instance_valid(people_panel) and (not _web_ui("refresh_visible_only") or people_window.visible):
		if not _web_ui("refresh_visible_only") or not _people_story_only:
			people_panel.set_view(GameState.people_view(),str(snapshot.get("save_id","")))
		_sync_story_archive()
	if is_instance_valid(history_window) and history_window.visible and _history_save_id != str(snapshot.get("save_id","")):
		show_history()
	if snapshot.is_empty():
		if is_instance_valid(status_strip): status_strip.render({})
		else: resources.text = shell_config.no_save_status
	else:
		var player: Dictionary = snapshot.get("player", {})
		var people: Dictionary = GameState.people_view()
		var wind := get_node_or_null("/root/WindField")
		if is_instance_valid(wind):
			wind.set_weather(str(people.get("day",{}).get("weather","")))
		var shop: Dictionary = GameState.shop_view().get("shop",{})
		var daily: Dictionary = GameState.daily_loop_view()
		if is_instance_valid(status_strip):
			status_strip.render({"coins":int(player.get("coins",0)),"energy":int(player.get("energy",0)),"maximum_energy":int(GameState.content.rules.max_energy),"reputation":int(shop.get("reputation",0)),"time":GameState.clock_text(),"daily":bool(daily.get("enabled",false)),"completed":int(daily.get("completed",0)),"total":int(daily.get("total",0)),"queue":people.get("queue",[]).size()})
		elif daily.get("enabled",false):
			resources.text = str(daily.copy.status_format).format({"coins":int(player.get("coins",0)),"reputation":int(shop.get("reputation",0)),"time":GameState.clock_text(),"day":daily.day,"completed":daily.completed,"total":daily.total})
		else:
			resources.text = shell_config.status_format % [int(player.get("coins",0)),int(shop.get("reputation",0)),GameState.clock_text(),people.get("queue",[]).size()]
		energy_bar.max_value = int(GameState.content.rules.max_energy)
		energy_bar.value = int(player.get("energy",0))
		if not is_instance_valid(status_strip) or not _compact_chrome:
			energy_label.text = shell_config.energy_format % [int(player.get("energy",0)),int(GameState.content.rules.max_energy)]
		energy_bar.tooltip_text = energy_label.text
		_refresh_energy_presentation()

	Perf.section("main.status:"+current_screen,perf_status)
	var perf_screen := Perf.begin()
	if is_instance_valid(screen):
		screen.call("refresh")
	Perf.section("main.screen:"+current_screen,perf_screen)
	var perf_chrome := Perf.begin()
	if is_instance_valid(learning_panel): learning_panel.refresh()
	if is_instance_valid(practice_room) and practice_room.visible: practice_room.board.refresh()
	_refresh_music()
	_sync_material_backdrop()
	if not busy and _visible_drawer_notice() != null: notice_paper.hide()
	if _title_blocking: _isolate_gameplay_inputs()
	Perf.section("main.chrome:"+current_screen,perf_chrome)

func run_action(action_type: String, extra: Dictionary = {}, command_id: String = "") -> Dictionary:
	var perf_started := Perf.begin()
	var perf_input := Perf.input_begin()
	if busy or _closing:
		return {"success": false, "error_code": "BUSY", "message": "正在处理，请稍候。"}
	busy = true
	if _web_packs != null and action_type in ["new_game","load_game"]:
		_web_packs.cancel_wait()
	cancel_button.visible = action_type == "talk"
	open_button.disabled = true
	var action: Dictionary = extra.duplicate(true)
	action["type"] = action_type
	# Explicit tail wins over extra; old callers retain random IDs.
	action["action_id"] = command_id if not command_id.is_empty() else GameState.make_id("ui")
	var snapshot: Dictionary = GameState.player_snapshot()
	if not snapshot.is_empty() and not action.has("expected_version"):
		action["expected_version"] = snapshot.get("state_version", 0)
	show_notice("正在等对方回应…" if action_type == "talk" else "正在保存…")
	if _web_ui("present_busy_frame"):
		if DisplayServer.get_name() == "headless": await get_tree().process_frame
		else: await RenderingServer.frame_post_draw
		Perf.record("feedback",action_type,perf_started)
		if perf_input > 0: Perf.record("input_feedback",action_type,perf_input)
		# Let the browser receive the pending frame before synchronous save work.
		await get_tree().process_frame
	var result: Dictionary = await GameState.execute_action_async(action)
	if result.get("success",false) and _web_ui("warm_scene_textures"):
		if action_type in ["new_game","load_game"]:
			_discard_web_pages()
			if _page_cache.is_empty(): _warm_web_pages()
			_prewarm_next_guest_portrait()
		elif action_type in ["end_visit","next_day","read_morning_letters"]:
			_prewarm_next_guest_portrait()
	if is_instance_valid(performance_probe): performance_probe.presented("button",action_type,perf_started,result.get("success",false),perf_input)
	busy = false
	_clear_busy_feedback()
	cancel_button.hide()
	open_button.disabled = false
	show_notice(str(result.get("message", "操作完成")))
	var refresh_after_action := true
	if result.get("success", false):
		if is_instance_valid(presentation_audio) and not action_type.begins_with("case_") and action_type != "story_choice" and not (_entry_ui and action_type in ["new_game","load_game"]):
			presentation_audio.play_ui("coin" if action_type in ["procure_item","sell_product","sell_material"] else "confirm")
		if action_type in ["new_game", "load_game"]:
			for paper: Window in [echo_window,ending_window]:
				if is_instance_valid(paper): paper.hide()
			_echo_follow_ending = false
			_echo_visit_id = ""
			if not _web_ui("warm_scene_textures"): _discard_web_pages()
			_learning_commands.clear()
			if is_instance_valid(practice_room): practice_room.hide()
			scene_holder.show()
			if is_instance_valid(learning_window): learning_window.hide()
			if is_instance_valid(practice_panel_window): practice_panel_window.hide()
			_startup_resolved = true
			save_window.hide()
			show_screen("consultation" if not GameState.active_visit().is_empty() else "front",true)
			# No animations or modal waits in the ordinary business entry point.
			if not _entry_ui:
				_dismiss_title_direct()
				cancel_ui_new_game()
				_load_intent.clear()
				set_title_blocking(false)
		elif action_type in ["start_visit", "start_arrival", "next_customer"]:
			people_window.hide()
			show_screen("consultation")
			# show_screen already refreshed this committed visit with busy=false.
			# Repeating it before the same frame rebuilds the initial board twice.
			refresh_after_action = not _web_ui("cache_pages")
		elif action_type == "end_visit":
			show_screen("front")
		elif action_type == "delete_game":
			if result.get("result",{}).get("active_deleted",false):
				workbench.hide()
				history_window.hide()
				people_window.hide()
				show_screen("front")
			_refresh_saves()
			save_note.text = str(result.message)
	else:
		if save_window.visible:
			save_note.text = str(result.get("message", "无法读取，请检查存档。"))
	if refresh_after_action: _refresh()
	if result.get("success",false) and action_type == "next_day": _open_morning_drawer_once()
	return result

func _title_available() -> bool:
	return is_instance_valid(title_control) and not title_control.config.is_empty()

func _build_title() -> void:
	# Reject real invalid data; never synthesize a valid-looking Title config.
	if TitleConfig.load_config(title_config_path).is_empty():
		_build_title_unavailable()
		return
	title_control = TitleControl.new()
	title_control.name = "TitleControl"
	title_control.host = self
	title_control.config_path = title_config_path
	add_child(title_control)
	if not _title_available():
		title_control.queue_free()
		title_control = null
		_build_title_unavailable()
		return
	title_control.visibility_changed.connect(_music_story_visibility_changed)
	var title_art: Control = title_control.get("art_root") as Control
	if is_instance_valid(title_art):
		title_art.visibility_changed.connect(_music_story_visibility_changed)
	title_control.continue_requested.connect(open_saves)
	title_control.settings_requested.connect(open_network_settings)
	title_control.new_requested.connect(_ui_create_game)
	title_control.opening_notes.page_read_requested.connect(_mark_note_read)
	var notebook := UI.button(str(title_control.config.copy.notes_entry),open_story_notes)
	Units.font(notebook,"font_size",int(shell_config.layout.status_size))
	notebook.name = "OpenStoryNotes"
	notebook.set_meta("chrome_role","notes")
	_header_notes = notebook
	_header_notes.visible = not _header_menu.visible
	shell_header.get_child(0).add_child(notebook)

func _build_title_unavailable() -> void:
	# Independently validated Shell data supplies public Chinese failure copy.
	title_error_panel = UI.panel()
	title_error_panel.name = "TitleUnavailable"
	add_child(title_error_panel)
	title_error_panel.visibility_changed.connect(_music_story_visibility_changed)
	title_error_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var margin := UI.margin(int(shell_config.layout.margin))
	title_error_panel.add_child(margin)
	var box := VBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	margin.add_child(box)
	title_error_label = UI.label(str(shell_config.title_unavailable),int(shell_config.layout.status_size))
	box.add_child(title_error_label)
	var saves := UI.button(str(shell_config.save_label),open_saves)
	saves.name = "TitleFallbackSaves"
	box.add_child(saves)
	var settings := UI.button(str(shell_config.settings_label),open_network_settings)
	settings.name = "TitleFallbackSettings"
	box.add_child(settings)
	saves.grab_focus()

func _dismiss_title_direct() -> void:
	if _title_available(): title_control.dismiss_direct()
	if is_instance_valid(title_error_panel): title_error_panel.hide()

func _open_title_if_unresolved() -> void:
	# A direct command may succeed before this deferred startup callback.
	if _startup_resolved or not GameState.player_snapshot().is_empty():
		_dismiss_title_direct()
		set_title_blocking(false)
		if not _startup_resolved:
			show_screen("consultation" if not GameState.active_visit().is_empty() else "front",true)
		return
	save_window.hide()
	people_window.hide()
	history_window.hide()
	if _title_available():
		title_control.show()
		title_control.refresh_continue()
	elif is_instance_valid(title_error_panel): title_error_panel.show()
	set_title_blocking(true)

func set_title_blocking(value: bool) -> void:
	if value and not _title_blocking:
		var focused := get_viewport().gui_get_focus_owner()
		if is_instance_valid(focused) and (scene_holder.is_ancestor_of(focused) or shell_header.is_ancestor_of(focused) or shell_dock.is_ancestor_of(focused)):
			_focus_before_title = weakref(focused)
			focused.release_focus()
		for popup: Node in [people_window,history_window,workbench]:
			if is_instance_valid(popup): popup.hide()
	_title_blocking = value
	if OS.has_feature("web"):
		var fullscreen := JavaScriptBridge.get_interface("MagicStoreFullscreen")
		if fullscreen != null: fullscreen.setTitleVisible(value and _title_available())
	for node: Control in [shell_header,shell_dock,notice,cancel_button]:
		node.visible = not value and (node != cancel_button or busy)
	if value: _isolate_gameplay_inputs()
	else: _restore_gameplay_inputs()
	var motion: Node
	if is_instance_valid(screen):
		var art: Control = screen.get("room_art") if current_screen == "consultation" else screen.get("scene_visual")
		motion = art.motion_controller if is_instance_valid(art) else null
	if is_instance_valid(motion): motion.set_active(not value)

func _isolate_gameplay_inputs() -> void:
	# Keep rendering for the fade; remove mouse, focus and global key routes.
	var nodes: Array[Node] = [scene_holder]
	while not nodes.is_empty():
		var node: Node = nodes.pop_back()
		nodes.append_array(node.get_children())
		var id := node.get_instance_id()
		if not _title_input_records.has(id):
			var row := {"node":weakref(node),"input":node.is_processing_input(),"unhandled":node.is_processing_unhandled_input(),"key":node.is_processing_unhandled_key_input(),"shortcut":node.is_processing_shortcut_input()}
			if node is Control:
				row.focus = node.focus_mode
				row.mouse = node.mouse_filter
				if node is PaperDrawer or node.has_meta("decorative_hotspot") or str(node.name).begins_with("HotspotLabel_"):
					row.visibility = node.visible
					row.overlay_modulate = node.modulate
			_title_input_records[id] = row
		node.set_process_input(false)
		node.set_process_unhandled_input(false)
		node.set_process_unhandled_key_input(false)
		node.set_process_shortcut_input(false)
		if node is Control:
			if _title_input_records[id].has("visibility"):
				node.hide()
				# SceneArtwork may relayout labels after a viewport resize.
				node.modulate.a = 0.0
			if node.has_focus(): node.release_focus()
			node.focus_mode = Control.FOCUS_NONE
			node.mouse_filter = Control.MOUSE_FILTER_IGNORE

func _restore_gameplay_inputs() -> void:
	for row: Dictionary in _title_input_records.values():
		var node: Node = row.node.get_ref()
		if not is_instance_valid(node): continue
		node.set_process_input(row.input)
		node.set_process_unhandled_input(row.unhandled)
		node.set_process_unhandled_key_input(row.key)
		node.set_process_shortcut_input(row.shortcut)
		if node is Control:
			if row.has("visibility"):
				node.visible = row.visibility
				node.modulate = row.overlay_modulate
			node.focus_mode = row.focus
			node.mouse_filter = row.mouse
	_title_input_records.clear()
	var previous: Control = _focus_before_title.get_ref() if _focus_before_title != null else null
	_focus_before_title = null
	if is_instance_valid(previous) and previous.is_inside_tree() and previous.is_visible_in_tree() and (previous.focus_mode in [Control.FOCUS_CLICK,Control.FOCUS_ALL] or (get_tree().is_accessibility_enabled() and previous.focus_mode != Control.FOCUS_NONE)):
		previous.grab_focus()
	elif is_instance_valid(screen):
		for candidate: Control in screen.find_children("*","Control",true,false):
			if candidate.is_visible_in_tree() and (candidate.focus_mode in [Control.FOCUS_CLICK,Control.FOCUS_ALL] or (get_tree().is_accessibility_enabled() and candidate.focus_mode != Control.FOCUS_NONE)) and (not candidate is BaseButton or not candidate.disabled):
				candidate.grab_focus()
				break

func ui_new_game_intent() -> Dictionary:
	return _new_game_intent.duplicate(true)

func cancel_ui_new_game() -> void:
	if busy: return
	_new_game_intent.clear()
	save_name.editable = true

func _ui_create_from_saves() -> void:
	await _ui_create_game(save_name.text)

func _ui_create_game(requested_name: String) -> void:
	if busy: return
	if not _title_available():
		show_notice(str(shell_config.title_unavailable))
		save_note.text = str(shell_config.title_unavailable)
		return
	if title_control.entering: return
	if _new_game_intent.is_empty():
		_new_game_intent = {"id":GameState.make_id("ui_new"),"name":requested_name}
	# Retain the original name and ID until committed or explicitly canceled.
	var command: Dictionary = _new_game_intent.duplicate(true)
	save_name.text = str(command.name)
	save_name.editable = false
	save_create_button.disabled = true
	title_control.set_request_pending(true)
	var was_blocking := _title_blocking
	set_title_blocking(true)
	_entry_ui = true
	var result: Dictionary = await run_action("new_game",{"name":command.name},str(command.id))
	_entry_ui = false
	save_create_button.disabled = false
	title_control.set_request_pending(false,str(result.get("message","")))
	if not result.get("success",false):
		if not was_blocking: set_title_blocking(false)
		return
	_new_game_intent.clear()
	save_name.editable = true
	await title_control.finish_entry(result,true,str(command.id))

func play_title_entry_cue(command_id: String) -> bool:
	if command_id.is_empty() or _title_cues.has(command_id): return false
	var config: Dictionary = TitleConfig.load_config()
	if config.is_empty() or not is_instance_valid(presentation_audio): return false
	var key := str(config.assets.chime_key)
	if presentation_audio.config.get("sounds",{}).get(key) != config.assets.entry_chime or not ResourceLoader.exists(str(config.assets.entry_chime)): return false
	presentation_audio.play_ui(key)
	_title_cues[command_id] = true
	title_entry_cue_count += 1
	var wind := get_node_or_null("/root/WindField")
	if is_instance_valid(wind): wind.notify_door_event("title/"+command_id)
	return true

func _build_people_window() -> void:
	people_window = Window.new()
	people_window.visible = false
	people_window.title = AppearanceEditorConfig.load_config().copy.window_title
	people_window.size = Vector2i(shell_config.dialogs.people[0],shell_config.dialogs.people[1])
	people_window.transient = true
	people_window.theme = theme
	people_window.close_requested.connect(people_window.hide)
	people_window.visibility_changed.connect(_music_story_visibility_changed)
	add_child(people_window)
	UI.paper_window(people_window)
	var people_scroll := ScrollContainer.new()
	people_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	people_window.add_child(people_scroll)
	people_scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	people_panel = PEOPLE_PANEL.instantiate()
	people_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	people_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	people_scroll.add_child(people_panel)
	people_panel.start_requested.connect(func(id: String): await run_action("start_arrival", {"arrival_id": id}))
	people_panel.wait_requested.connect(func(minutes: int): await run_action("wait", {"minutes": minutes}))
	people_panel.appearance_requested.connect(_save_player_appearance)
	people_panel.book_requested.connect(_confirm_booking)
	people_panel.evidence_requested.connect(func(visit_id: String, action_id: String): show_history(visit_id,action_id))
	if people_panel.has_signal("story_notes_closed"):
		people_panel.connect("story_notes_closed",people_window.hide)

func _save_player_appearance(appearance: Dictionary) -> Dictionary:
	var result: Dictionary = await run_action("save_appearance",{"appearance":appearance.duplicate(true)})
	if is_instance_valid(people_panel):
		people_panel.appearance_save_finished(result)
	return result

func _confirm_booking(arrival_id: String, minutes: int) -> void:
	var dialog := ConfirmationDialog.new()
	dialog.dialog_text = "与来客协商预约到明日同一时间？确认后将保留预约记录。"
	dialog.ok_button_text = "确认预约"
	dialog.get_cancel_button().text = "再想想"
	dialog.confirmed.connect(func():
		await run_action("book_arrival", {"arrival_id": arrival_id, "at": int(GameState.player_snapshot().get("clock_minutes", 0)) + minutes, "guest_agreed": true})
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	people_window.add_child(dialog)
	dialog.popup_centered()

func open_people() -> void:
	if _web_packs != null and not _web_packs.is_ready("world"):
		_after_world(open_people)
		return
	if GameState.player_snapshot().is_empty():
		show_notice("请先打开存档。")
		return
	_close_screen_drawers()
	_people_story_only = false
	people_panel.set_view(GameState.people_view(),str(GameState.player_snapshot().get("save_id","")))
	_sync_story_archive()
	if not people_window.visible:
		_fit_window(people_window,Vector2i(shell_config.dialogs.people[0],shell_config.dialogs.people[1]))
		people_window.popup_centered()

func _sync_story_archive() -> void:
	if not is_instance_valid(people_panel) or not people_panel.has_method("set_story_view"):
		return
	var public: Variant = GameState.call("story_view") if GameState.has_method("story_view") else {"enabled":false}
	people_panel.call("set_story_view",public if public is Dictionary else {"enabled":false},str(GameState.player_snapshot().get("save_id","")))
	var notes: Control = people_panel.get("story_notes") as Control
	if is_instance_valid(notes) and not notes.visibility_changed.is_connected(_music_story_visibility_changed):
		notes.visibility_changed.connect(_music_story_visibility_changed)
	if is_instance_valid(notes) and not notes.page_read_requested.is_connected(_mark_note_read):
		notes.page_read_requested.connect(_mark_note_read)
	if is_instance_valid(notes):
		var pages := notes.get_parent() as TabContainer
		if is_instance_valid(pages) and not pages.tab_changed.is_connected(_people_page_changed):
			pages.tab_changed.connect(_people_page_changed)

func _people_page_changed(_index: int) -> void:
	if not _people_story_only or not people_window.visible: return
	var notes: Control = people_panel.get("story_notes") as Control
	if not is_instance_valid(notes): return
	var pages := notes.get_parent() as TabContainer
	if not is_instance_valid(pages) or pages.current_tab == notes.get_index(): return
	# A notes-only entry leaves the other pages unbuilt until they are selected.
	_people_story_only = false
	people_panel.set_view(GameState.people_view(),str(GameState.player_snapshot().get("save_id","")))
	_sync_story_archive()

func _mark_note_read(id: String) -> void:
	if busy or not GameState.story_view().get("notes",[]).any(func(row: Dictionary) -> bool: return row.id == id and row.unlocked and not row.get("read",false)): return
	var receipt := "r4_note_"+str(GameState.player_snapshot().get("save_id",""))+"_"+id
	if _note_reads_pending.has(receipt): return
	_note_reads_pending[receipt] = true
	var result: Dictionary = await run_action("set_free_question",{"enabled":GameState.free_question_enabled()},receipt)
	_note_reads_pending.erase(receipt)
	if result.get("success",false):
		if is_instance_valid(title_control) and is_instance_valid(title_control.opening_notes) and title_control.opening_notes.is_visible_in_tree():
			title_control.opening_notes.set_view(GameState.story_view(),str(GameState.player_snapshot().get("save_id","")))
		show_notice(str(preload("res://scripts/ui/note_tabs_config.gd").load_config().read_saved))

func open_story_notes() -> bool:
	# Reusable read-only entry. The formal TITLE entry can call this later.
	if _web_ui("refresh_visible_only"):
		if GameState.player_snapshot().is_empty():
			open_people()
			return false
		if not GameState.story_view().get("enabled",false):
			open_people()
			return false
		if _opening_story_notes: return true
		_opening_story_notes = true
		var started := Perf.begin()
		var input_started := Perf.input_begin()
		show_notice(str(PerformanceConfig.load_config().copy.opening_notes))
		_open_web_story_notes(started,input_started,str(GameState.player_snapshot().save_id))
		return true
	open_people()
	return bool(people_panel.call("open_story_notes")) if is_instance_valid(people_panel) and people_panel.has_method("open_story_notes") else false

func _open_web_story_notes(started: int, input_started: int, save_id: String) -> void:
	if DisplayServer.get_name() == "headless": await get_tree().process_frame
	else: await RenderingServer.frame_post_draw
	Perf.record("feedback","open_story_notes",started)
	if input_started > 0: Perf.record("input_feedback","open_story_notes",input_started)
	await get_tree().process_frame
	if _closing or str(GameState.player_snapshot().get("save_id","")) != save_id:
		_opening_story_notes = false
		return
	_people_story_only = true
	var prepared := Perf.begin()
	_sync_story_archive()
	Perf.section("notes.data",prepared)
	if is_instance_valid(people_panel) and people_panel.has_method("open_story_notes") and people_panel.open_story_notes():
		if not people_window.visible:
			_fit_window(people_window,Vector2i(shell_config.dialogs.people[0],shell_config.dialogs.people[1]))
			people_window.popup_centered()
		if is_instance_valid(performance_probe): performance_probe.presented("panel","story_notes",started,true,input_started)
	_opening_story_notes = false

func _fit_window(window: Window, desired: Vector2i) -> void:
	if not is_instance_valid(window) or not window.is_inside_tree(): return
	var metrics: Dictionary = presentation_metrics()
	var parent_window: Window = window.get_parent().get_window()
	var compact: bool = metrics.get("compact",false) and parent_window.gui_embed_subwindows and not window.force_native
	if parent_window != get_tree().root:
		if not compact and not window.has_meta("responsive_borderless"): return
		metrics = ViewportMetrics.measure(parent_window)
	var close := _compact_window_close(window,compact)
	var responsive: Dictionary = ResponsiveConfig.load_config()
	var design: Vector2i = desired
	if design == Vector2i.ZERO:
		design = window.get_meta("responsive_design_size",window.size)
	var preferred := Units.css_vector(self,Vector2(design))
	var content: Dictionary = window.get_meta("responsive_content",{})
	var content_sized := not content.is_empty()
	if content_sized:
		var surface := ViewportMetrics.measure(window)
		if ViewportMetrics.valid(surface):
			# The scroll's minimum omits its body. Measure that body at its laid-out
			# width, then add the surrounding margins and fixed actions.
			var height: float = content.body.get_combined_minimum_size().y+content.paper.get_combined_minimum_size().y-content.scroll.get_combined_minimum_size().y
			height *= float(surface.css_per_local_unit.y)
			if compact: height += float(_compact_config.tap_target)+2.0*float(_compact_config.gap)
			var minimum_height := Units.css(self,float(shell_config.dialogs.content_min_height))
			preferred.y = clampf(ceilf(height),minf(minimum_height,preferred.y),preferred.y)
	var top := ViewportMetrics.css_rect(shell_header,metrics).end.y+Units.css(self,float(shell_config.layout.gap)) if window in [people_window,ending_window] and is_instance_valid(shell_header) else 0.0
	if window == save_window and not compact:
		top = Units.css(self,float(responsive.safe_margin)+float(window.get_theme_constant("title_height")))
	if not responsive.is_empty() and ResponsiveLayout.fit_window(window,preferred,metrics,Units.css(self,float(responsive.safe_margin)),top,compact and not content_sized,content_sized):
		window.set_meta("responsive_design_size",design)
		window.set_meta("responsive_last_size",window.size)
		Units.ensure_tree(window)
		if compact and close != null:
			close.reset_size()
			var gap := Units.vector(close,Vector2.ONE*float(_compact_config.gap))
			var reserved: Vector2 = metrics.top_right_control
			var units: Vector2 = ViewportMetrics.measure(close).css_per_local_unit
			var right := float(window.content_scale_size.x)-gap.x
			var left := right-close.size.x-reserved.x/units.x
			close.position = Vector2(left,gap.y) if left >= gap.x else Vector2(right-close.size.x,gap.y+reserved.y/units.y)
		return
	var inset := int(shell_config.layout.margin)*2
	window.size = Vector2i(preferred.round()).min(Vector2i(size)-Vector2i(inset,inset)) if content_sized else design.min(Vector2i(size)-Vector2i(inset,inset))

func _content_window_margin(minimum_horizontal: int = 0) -> MarginContainer:
	var margin := UI.margin(int(readability_config.window_padding))
	var padding := maxi(minimum_horizontal,int(shell_config.dialogs.content_side_padding))
	Units.constant(margin,"margin_left",padding,0)
	Units.constant(margin,"margin_right",padding,0)
	return margin

func _track_content_window(window: Window, paper: MarginContainer, scroll: ScrollContainer, body: VBoxContainer) -> void:
	# Keep the wrapping width stable when the vertical scrollbar appears.
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE
	window.set_meta("responsive_content",{"paper":paper,"scroll":scroll,"body":body})
	var refit := _queue_content_window_fit.bind(window)
	if not paper.minimum_size_changed.is_connected(refit): paper.minimum_size_changed.connect(refit)
	body.minimum_size_changed.connect(refit)

func _queue_content_window_fit(window: Window) -> void:
	if not window.visible or window.get_meta("content_fit_queued",false): return
	window.set_meta("content_fit_queued",true)
	_refit_content_window.call_deferred(window)

func _refit_content_window(window: Window) -> void:
	if not is_instance_valid(window): return
	window.set_meta("content_fit_queued",false)
	if window.visible: _fit_window(window,Vector2i.ZERO)

func _compact_window_close(window: Window, compact: bool) -> Button:
	var close := window.get_node_or_null("CompactWindowClose") as Button
	if compact and close == null:
		close = UI.button(str(_compact_config.copy.close),func():
			if window is AcceptDialog:
				window.hide()
				window.canceled.emit()
			else:
				window.close_requested.emit())
		close.name = "CompactWindowClose"
		close.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		close.set_meta("compact_window_close",true)
		close.set_as_top_level(true)
		window.add_child(close)
	if close != null: close.visible = compact
	return close

func confirm_return_visit() -> void:
	var at := GameState.next_return_time()
	if at <= 0:
		show_notice("先聊一会儿，再商量下次见面的时间。")
		return
	var dialog := ConfirmationDialog.new()
	dialog.dialog_text = "和来客约在第 %d 天 %02d:%02d 再聊？\n对方同意后，记下时间并结束这次接待。" % [floori(float(at)/1440.0)+1,(at%1440)/60,at%60]
	dialog.ok_button_text = "对方同意，记下来"
	dialog.get_cancel_button().text = "再聊一会儿"
	dialog.confirmed.connect(func():
		await run_action("end_visit",{"return_at":at,"guest_agreed":true})
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered(Vector2i(620,200))

func confirm_contact_invitation() -> void:
	var invitation := GameState.contact_invitation()
	if invitation.is_empty():
		return
	var dialog := ConfirmationDialog.new()
	dialog.dialog_text = "请来客帮忙问问，%s是否愿意找个合适的时间来坐坐？" % invitation.name
	dialog.ok_button_text = "来客同意帮忙介绍"
	dialog.get_cancel_button().text = "暂时不打扰"
	dialog.confirmed.connect(func():
		await run_action("invite_contact",{"target_npc_id":invitation.npc_id,"guest_agreed":true})
		dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	add_child(dialog)
	dialog.popup_centered(Vector2i(620,200))

func open_network_settings() -> void:
	if preload("res://scripts/core/public_web.gd").active():
		_open_public_settings()
		return
	var dialog := ConfirmationDialog.new()
	dialog.title = "设置"
	dialog.dialog_hide_on_ok = false
	var dimensions: Array = shell_config.dialogs.settings
	dialog.size = Vector2i(dimensions[0],dimensions[1])
	dialog.ok_button_text = "应用"
	dialog.get_cancel_button().text = "取消"
	var settings_root := _content_window_margin()
	settings_root.name = "SettingsLetterContents"
	settings_root.set_meta("material_window_content",true)
	settings_root.set_as_top_level(true)
	dialog.add_child(settings_root)
	var settings_box := VBoxContainer.new()
	settings_root.add_child(settings_box)
	var settings_scroll := ScrollContainer.new()
	settings_scroll.name = "SettingsLetterScroll"
	settings_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	settings_scroll.follow_focus = true
	settings_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	settings_box.add_child(settings_scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	settings_scroll.add_child(box)
	box.add_child(UI.paper_heading(dialog.title))
	var description := UI.label(str(motion_settings.get("labels",{}).get("settings_description","填写 AI 接口信息。设置只在本次游戏中有效。")),18)
	description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(description)
	var address_label := UI.label("URL",18)
	address_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	box.add_child(address_label)
	var url := LineEdit.new()
	url.name = "ApiUrl"
	url.placeholder_text = "http(s)://地址[:端口]/v1"
	var settings: Dictionary = GameState.connection_settings()
	url.text = settings.url
	box.add_child(url)
	var url_note := UI.label("离开输入框时会自动检查并补全接口地址。",14,UI.MUTED)
	url_note.name = "ApiUrlNote"
	box.add_child(url_note)
	var check_url := func() -> bool:
		var checked: Dictionary = GameState.preview_api_url(url.text)
		if not checked.success:
			url_note.text = checked.message
			return false
		var changed: bool = url.text != checked.url
		url.text = checked.url
		url_note.text = "留空可使用本地对话。" if checked.url.is_empty() else ("已补全接口地址。" if changed else "接口地址格式正确。")
		return true
	url.text_changed.connect(func(_text: String): url_note.text = "离开输入框时会自动检查并补全接口地址。")
	url.focus_exited.connect(check_url)
	var model_label := UI.label("模型名称",18)
	model_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	box.add_child(model_label)
	var model := LineEdit.new()
	model.name = "ApiModel"
	model.text = settings.model
	box.add_child(model)
	var token_label := UI.label("API Key",18)
	token_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	box.add_child(token_label)
	var token := LineEdit.new()
	token.name = "ApiKey"
	token.secret = true
	token.placeholder_text = "已设置，留空可保留" if settings.key_set else ""
	box.add_child(token)
	if is_instance_valid(presentation_audio):
		presentation_audio.add_settings_controls(box)
	_add_motion_settings(box)
	_add_iphone_audio_note(box)
	_add_free_question_setting(box)
	dialog.confirmed.connect(func():
		if not check_url.call():
			return
		var result: Dictionary = GameState.configure_api(url.text,model.text,token.text)
		show_notice(result.message)
		if result.success:
			token.text = ""
			dialog.queue_free()
		else:
			url_note.text = result.message)
	dialog.add_button("使用本地对话",true,"offline")
	dialog.custom_action.connect(func(action: StringName):
		if action == "offline":
			GameState.configure_api("","","")
			dialog.queue_free())
	dialog.canceled.connect(dialog.queue_free)
	# Keep the dialog's confirmation API/signals for existing callers, while its
	# paper layout uses the design viewport instead of the native window size.
	dialog.get_label().hide()
	dialog.get_ok_button().get_parent().hide()
	var settings_actions := HBoxContainer.new()
	settings_box.add_child(settings_actions)
	for definition: Array in [[dialog.ok_button_text,"apply"],[dialog.get_cancel_button().text,"cancel"],["使用本地对话","offline"]]:
		var key: String = definition[1]
		var action := UI.button(str(definition[0]),func():
			if key == "apply": dialog.confirmed.emit()
			elif key == "cancel": dialog.canceled.emit()
			else: dialog.custom_action.emit("offline"))
		action.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		settings_actions.add_child(action)
	add_child(dialog)
	UI.paper_window(dialog)
	_track_content_window(dialog,settings_root,settings_scroll,box)
	_fit_window(dialog,dialog.size)
	dialog.popup_centered(dialog.size)

func _open_public_settings() -> void:
	var config := preload("res://scripts/core/public_web.gd").load_config()
	if config.is_empty(): return
	var dialog := Window.new()
	dialog.name = "PublicSettings"
	dialog.visible = false
	dialog.title = config.copy.title
	dialog.transient = true
	dialog.exclusive = true
	add_child(dialog)
	UI.paper_window(dialog,"dialogue")
	dialog.close_requested.connect(dialog.queue_free)
	var margin := _content_window_margin()
	dialog.add_child(margin)
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var settings_box := VBoxContainer.new()
	margin.add_child(settings_box)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	settings_box.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	box.add_child(UI.paper_heading(config.copy.title))
	if is_instance_valid(presentation_audio): presentation_audio.add_settings_controls(box)
	if _web_packs != null: _web_packs.add_music_status(box)
	_add_motion_settings(box)
	_add_iphone_audio_note(box)
	var close := UI.button(config.copy.close,dialog.queue_free)
	close.name = "ClosePublicSettings"
	settings_box.add_child(close)
	_track_content_window(dialog,margin,scroll,box)
	_fit_window(dialog,Vector2i(config.window_size[0],config.window_size[1]))
	dialog.popup_centered(dialog.size)

func _add_iphone_audio_note(box: VBoxContainer) -> void:
	var hint := UI.label(str(_compact_config.copy.ios_mute),int(ResponsiveConfig.load_config().ui_scale.minimum_text_css),UI.MUTED)
	hint.name = "IPhoneMuteHint"
	box.add_child(hint)

func _add_free_question_setting(box: VBoxContainer) -> void:
	var config: Dictionary = CaseBoardConfig.load_config()
	if config.is_empty():
		return
	var toggle := CheckButton.new()
	toggle.name = "FreeQuestionCheck"
	toggle.text = config.copy.free_question
	toggle.tooltip_text = config.copy.free_question_note
	toggle.custom_minimum_size.y = float(config.layout.settings_minimum_height)
	toggle.button_pressed = GameState.free_question_enabled()
	toggle.disabled = GameState.player_snapshot().is_empty()
	box.add_child(toggle)
	toggle.toggled.connect(func(value: bool):
		toggle.set_pressed_no_signal(GameState.free_question_enabled())
		toggle.disabled = true
		var result: Dictionary = await run_action("set_free_question",{"enabled":value})
		if not is_instance_valid(toggle):
			return
		toggle.set_pressed_no_signal(GameState.free_question_enabled())
		toggle.disabled = false
		show_notice(config.copy.free_question_saved if result.get("success",false) else config.copy.free_question_failed))

func show_notice(message: String) -> void:
	if not is_instance_valid(notice_paper) or message.is_empty(): return
	var drawer_notice := _visible_drawer_notice()
	if drawer_notice != null:
		if busy: drawer_notice.hide()
		else:
			notice_paper.hide()
			return
	if is_instance_valid(_notice_tween): _notice_tween.kill()
	notice.text = message
	notice_paper.modulate.a = 1
	notice_paper.show()
	_reflow_notice()
	var fade := float(shell_config.feedback.fade_seconds)
	_notice_tween = create_tween().set_ignore_time_scale(true)
	_notice_tween.tween_interval(float(shell_config.feedback.seconds)-fade)
	_notice_tween.tween_property(notice_paper,"modulate:a",0.0,fade)
	_notice_tween.tween_callback(notice_paper.hide)

func _queue_notice_layout() -> void:
	if _notice_layout_queued or not is_instance_valid(notice_paper) or not notice_paper.visible: return
	_notice_layout_queued = true
	_reflow_notice.call_deferred()

func _reflow_notice() -> void:
	_notice_layout_queued = false
	if not is_instance_valid(notice_paper) or not notice_paper.visible: return
	var metrics := presentation_metrics()
	if not ViewportMetrics.valid(metrics): return
	Units.ensure_tree(notice_paper)
	var gap := Units.css(self,float(shell_config.layout.gap))
	var width := minf(Units.css(self,float(shell_config.feedback.width)),metrics.visible_css.x-gap*2)
	var top := ViewportMetrics.css_rect(shell_header,metrics).end.y+gap
	var left := Rect2()
	var flow := _notice_case_flow()
	if flow != null:
		top = maxf(top,ViewportMetrics.css_rect(flow.step_band,metrics).end.y+gap)
		if flow.compact_layout.active:
			left = ViewportMetrics.css_rect(flow.compact_layout.left_view,metrics)
		else:
			left = ViewportMetrics.css_rect(flow.content,metrics)
			left.size.x = minf(left.size.x,Units.css(self,float(flow.board.config.flow.portrait_width)))
	elif _compact_chrome and current_screen == "consultation" and is_instance_valid(screen):
		var commission: Control = screen.get("commission_panel")
		if is_instance_valid(commission) and commission.is_visible_in_tree():
			var paper := ViewportMetrics.css_rect(commission.paper,metrics)
			left = Rect2(Vector2(gap,paper.position.y-gap),Vector2(maxf(0.0,paper.position.x-gap*2),paper.size.y))
	if left.has_area(): width = minf(width,left.size.x)
	var margin := notice.get_parent() as MarginContainer
	var inset := notice_paper.get_theme_stylebox("panel").get_minimum_size()+Vector2(margin.get_theme_constant("margin_left")+margin.get_theme_constant("margin_right"),margin.get_theme_constant("margin_top")+margin.get_theme_constant("margin_bottom"))
	notice.custom_minimum_size = Vector2.ZERO
	var text_width: float = maxf(1,width/metrics.css_per_local_unit.x-inset.x)
	# Establish the new width before Label computes its wrapped minimum height.
	notice.size.x = text_width
	var text_size := notice.get_theme_font("font").get_multiline_string_size(notice.text,HORIZONTAL_ALIGNMENT_LEFT,text_width,notice.get_theme_font_size("font_size"))
	var extent := Vector2(width,(text_size.y+inset.y)*metrics.css_per_local_unit.y)
	var position := Vector2((metrics.visible_css.x-extent.x)/2.0,top)
	if left.has_area(): position = Vector2(left.position.x,maxf(top,left.position.y+gap))
	ResponsiveLayout.apply(notice_paper,ResponsiveLayout.fit_minimum(extent,Rect2(position,extent),metrics))

func _visible_drawer_notice() -> Control:
	if not is_instance_valid(screen): return null
	for node: Node in screen.find_children("*","Control",true,false):
		if node is ScreenDrawer and is_instance_valid(node.notification_panel) and node.notification_panel.is_visible_in_tree(): return node.notification_panel
	return null

func _show_busy_feedback(event: InputEvent) -> void:
	if not event is InputEventMouseButton or not event.pressed or event.button_index != MOUSE_BUTTON_LEFT: return
	var pending := busy
	if is_instance_valid(screen):
		var case_ui: Control = screen.get("case_board")
		if is_instance_valid(case_ui): pending = pending or case_ui._pending
	if not pending: return
	var target := get_viewport().gui_get_hovered_control()
	while target != null and not target is BaseButton: target = target.get_parent_control()
	if not target is BaseButton: return
	if target not in _busy_feedback_buttons:
		_busy_feedback_buttons.append(target)
		target.set_meta("hotfix_disabled_style",target.get_theme_stylebox("disabled"))
		target.add_theme_stylebox_override("disabled",target.get_theme_stylebox("pressed"))
		target.modulate = Color(shell_config.feedback.pressed_color)
	show_notice(str(shell_config.feedback.saving))

func _clear_busy_feedback() -> void:
	for button: BaseButton in _busy_feedback_buttons:
		if not is_instance_valid(button): continue
		button.add_theme_stylebox_override("disabled",button.get_meta("hotfix_disabled_style"))
		button.modulate = Color.WHITE
	_busy_feedback_buttons.clear()

func open_craft(target_id: String = "") -> bool:
	if _web_packs != null and not _web_packs.is_ready("world"):
		_after_world(open_craft.bind(target_id))
		return false
	if is_instance_valid(craft_window) and craft_window.visible: return false
	var config := preload("res://scripts/shop/craft_config.gd").load_config(GameState.shop_view().get("catalog",{}))
	if config.is_empty() or not GameState.active_visit().is_empty(): return false
	if not is_instance_valid(craft_window):
		craft_window = Window.new()
		craft_window.name = "CraftWindow"
		craft_window.title = config.ui.copy.title
		craft_window.transient = true
		craft_window.exclusive = true
		add_child(craft_window)
		craft_window.close_requested.connect(func():
			var control := craft_window.get_node_or_null("CraftControl")
			if control != null: control.close())
		preload("res://scripts/ui/ui_kit.gd").paper_window(craft_window,"dialogue")
	var old := craft_window.get_node_or_null("CraftControl")
	if old != null: craft_window.remove_child(old); old.queue_free()
	var control := preload("res://scripts/shop/craft_control.gd").new()
	control.name = "CraftControl"
	craft_window.add_child(control)
	control.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if not control.begin(self,target_id): control.queue_free(); return false
	_fit_window(craft_window,Vector2i(config.ui.layout.design_width,config.ui.layout.design_height))
	craft_window.popup_centered(craft_window.size)
	return true

func open_divination(which: String) -> void:
	if not busy:
		if which == "study" and not _divination_debug_learning(): open_learning()
		else: workbench.open(which)

func _divination_debug_learning() -> bool:
	return GameState.learning_debug_enabled()

func open_learning() -> bool:
	if _web_packs != null and not _web_packs.is_ready("world"):
		_after_world(open_learning)
		return false
	var view: Dictionary = GameState.learning_view()
	if busy or view.is_empty(): return false
	if not is_instance_valid(learning_window):
		learning_window = Window.new()
		learning_window.visible = false
		learning_window.name = "LearningWindow"
		learning_window.transient = true
		learning_window.exclusive = true
		add_child(learning_window)
		UI.paper_window(learning_window,"dialogue")
		learning_window.close_requested.connect(learning_window.hide)
		learning_panel = preload("res://scripts/learning/learning_panel.gd").new()
		learning_panel.name = "LearningList"
		learning_window.add_child(learning_panel)
		learning_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		if not learning_panel.setup(self): return false
	learning_window.title = view.copy.title
	learning_panel.refresh()
	if not learning_window.visible:
		_fit_window(learning_window,Vector2i(view.config.layout.width,view.config.layout.height))
		learning_window.popup_centered(learning_window.size)
	return true

func run_learning_action(kind: String, values: Dictionary) -> Dictionary:
	var signature := JSON.stringify([kind,values])
	if not _learning_commands.has(signature):
		var command: Dictionary = values.duplicate(true)
		command["expected_version"] = GameState.player_snapshot().get("state_version",0)
		_learning_commands[signature] = {"id":GameState.make_id("learning"),"values":command}
	var intent: Dictionary = _learning_commands[signature]
	var reply: Dictionary = await run_action(kind,intent.values,intent.id)
	if reply.get("success",false) or reply.get("error_code") != "SAVE_WRITE_FAILED": _learning_commands.erase(signature)
	return reply

func open_practice() -> bool:
	if _web_packs != null and not _web_packs.is_ready("world"):
		_after_world(open_practice)
		return false
	if not GameState.learning_view().get("practice",{}).get("enabled",false): return false
	if is_instance_valid(learning_window): learning_window.hide()
	if not is_instance_valid(practice_room):
		practice_room = preload("res://scripts/learning/practice_room.gd").new()
		practice_room.name = "PracticeRoom"
		practice_room.z_index = int(ResponsiveConfig.load_config().overlay_z)+1
		add_child(practice_room)
		practice_room.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		practice_room.setup(self)
	practice_room.show()
	scene_holder.hide()
	practice_room.board.refresh()
	return true

func close_practice() -> void:
	if busy: return
	if is_instance_valid(practice_room): practice_room.hide()
	scene_holder.show()
	if is_instance_valid(practice_panel_window): practice_panel_window.hide()
	open_learning()

func submit_practice_operation(kind: String, values: Dictionary) -> Dictionary:
	if kind == "end_visit":
		close_practice()
		return {"success":true}
	if kind == "case_inspect_panel" and not GameState.learning_view().get("practice",{}).get("panel_result",{}).is_empty():
		open_practice_panel()
		return {"success":true}
	var operation := values.duplicate(true)
	operation["type"] = kind
	var reply := await run_learning_action("practice_step",{"run_id":GameState.learning_view().get("active_run_id",""),"operation":operation})
	if reply.get("success",false) and kind == "case_inspect_panel": open_practice_panel()
	return reply

func open_practice_panel() -> bool:
	var view: Dictionary = GameState.learning_view()
	var result: Dictionary = view.get("practice",{}).get("panel_result",{})
	if result.is_empty(): return false
	if not is_instance_valid(practice_panel_window):
		practice_panel_window = Window.new()
		practice_panel_window.visible = false
		practice_panel_window.name = "PracticePanelWindow"
		practice_panel_window.transient = true
		practice_panel_window.exclusive = true
		add_child(practice_panel_window)
		UI.paper_window(practice_panel_window,"dialogue")
		practice_panel_window.close_requested.connect(practice_panel_window.hide)
	for child: Node in practice_panel_window.get_children(): practice_panel_window.remove_child(child); child.queue_free()
	var margin := UI.margin(int(view.config.layout.padding))
	practice_panel_window.add_child(margin); margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var scroll := ScrollContainer.new(); margin.add_child(scroll)
	var box := VBoxContainer.new(); box.size_flags_horizontal = Control.SIZE_EXPAND_FILL; scroll.add_child(box)
	box.add_child(UI.paper_heading(view.copy.fiction_notice))
	preload("res://scripts/divination/oracle_panels.gd").show_medium(box,result.get("medium",{}))
	box.add_child(UI.label(str(result.get("text","")),int(view.config.layout.font)))
	box.add_child(UI.button(view.copy.panel_close,practice_panel_window.hide))
	if not practice_panel_window.visible:
		_fit_window(practice_panel_window,Vector2i(view.config.layout.width,view.config.layout.height))
		practice_panel_window.popup_centered(practice_panel_window.size)
	return true

func _build_save_window() -> void:
	save_window = Window.new()
	save_window.visible = false
	save_window.title = "存档簿 · 每家店都有自己的故事"
	save_window.set_meta("responsive_parent_units",true)
	save_window.size = Vector2i(NotebookPages.preferred_book_size())
	save_window.min_size = Vector2i(NotebookPages.minimum_book_size())
	save_window.transient = true
	save_window.exclusive = true
	save_window.theme = theme
	save_window.close_requested.connect(func():
		if busy: return
		cancel_ui_new_game()
		_load_intent.clear()
		save_window.hide())
	add_child(save_window)
	UI.paper_window(save_window,"notebook")
	var pages := NotebookPages.new()
	pages.name = "SaveNotebookPages"
	Units.minimum(pages,Vector2.ZERO)
	save_window.add_child(pages)
	pages.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var layout: VBoxContainer = pages.left
	var details: VBoxContainer = pages.right
	layout.add_child(UI.paper_heading("打开你的零点"))
	layout.add_child(UI.label("新建会创建独立存档。每次成功行动自动保存，关闭游戏后可以继续。", 16, UI.MUTED))
	save_list = ItemList.new()
	save_list.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	save_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	save_list.custom_minimum_size.y = 180
	save_list.item_selected.connect(_select_save)
	layout.add_child(save_list)
	save_progress = UI.label("",18)
	save_progress.name = "SaveProgress"
	save_progress.hide()
	details.add_child(save_progress)
	save_note = UI.label("", 15, UI.GOLD)
	save_note.custom_minimum_size.y = 45
	details.add_child(save_note)
	var buttons := VBoxContainer.new()
	details.add_child(buttons)
	var load_button := UI.button("继续所选存档", _load_selected)
	load_button.name = "LoadSelectedSave"
	buttons.add_child(load_button)
	buttons.add_child(UI.button("从备份恢复…", _confirm_backup))
	buttons.add_child(UI.button("刷新", _refresh_saves))
	delete_button = UI.button("删除所选存档…", _confirm_delete_save)
	buttons.add_child(delete_button)
	var create_row := VBoxContainer.new()
	details.add_child(create_row)
	save_name = LineEdit.new()
	var title_data: Dictionary = TitleConfig.load_config(title_config_path)
	if not title_data.is_empty():
		save_name.placeholder_text = str(title_data.copy.name_prompt)
		save_name.text = str(title_data.copy.default_name)
		save_name.max_length = int(title_data.layout.name_length)
	else:
		save_name.placeholder_text = str(shell_config.title_unavailable)
		save_name.editable = false
	save_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	create_row.add_child(save_name)
	save_name.virtual_keyboard_enabled = true
	_save_next_name = _compact_button(str(_compact_config.copy.next_name),"SaveNextName",func():
		if save_name.editable: save_name.text = ResponsiveConfig.next_shop_name(save_name.text,_compact_config))
	create_row.add_child(_save_next_name)
	save_create_button = UI.button("新建独立存档", _ui_create_from_saves)
	save_create_button.name = "SaveCreate"
	save_create_button.disabled = title_data.is_empty()
	create_row.add_child(save_create_button)
	backup_confirm = ConfirmationDialog.new()
	backup_confirm.title = "确认恢复较早的备份"
	backup_confirm.dialog_text = "备份可能比主档早一个或多个动作。\n恢复后资源、对话和牌面会回到备份时刻；最近行动可能丢失。\n确认恢复所选存档？"
	backup_confirm.ok_button_text = "恢复备份"
	backup_confirm.cancel_button_text = "取消"
	backup_confirm.confirmed.connect(func(): await _load_selected(true))
	save_window.add_child(backup_confirm)
	UI.paper_window(backup_confirm)
	delete_confirm = ConfirmationDialog.new()
	delete_confirm.visible = false
	delete_confirm.title = "删除存档"
	delete_confirm.ok_button_text = "删除存档"
	delete_confirm.cancel_button_text = "取消"
	delete_confirm.confirmed.connect(_delete_selected)
	delete_confirm.canceled.connect(func(): _delete_target = "")
	save_window.add_child(delete_confirm)
	UI.paper_window(delete_confirm)

func open_saves() -> void:
	if busy:
		return
	for other: Node in get_children():
		if other is Window and other != save_window and other.visible:
			other.hide()
	_refresh_saves()
	_fit_window(save_window,Vector2i.ZERO)
	save_window.popup_centered()

func _refresh_saves() -> void:
	save_entries = SaveService.list_saves()
	save_list.clear()
	delete_button.disabled = save_entries.is_empty()
	for entry: Dictionary in save_entries:
		save_list.add_item("%s · %s" % [entry.name,_save_summary(entry)])
	if not save_entries.is_empty():
		save_list.select(0)
		_select_save(0)
	else:
		save_progress.hide()
		save_note.text = "还没有存档。填写店名并新建；现有存档不会被覆盖。"

func _save_summary(entry: Dictionary) -> String:
	var copy: Dictionary = shell_config.save_summary
	var parts := PackedStringArray()
	if entry.reputation != null:
		var day := floori(float(entry.clock_minutes)/1440.0)+1
		parts.append(str(copy.progress) % [day,int(entry.reputation)])
	var saved_at := int(entry.saved_at)
	if saved_at > 0:
		var time := Time.get_datetime_dict_from_unix_time(saved_at+int(Time.get_time_zone_from_system().bias)*60)
		parts.append(str(copy.saved_at) % ("%02d:%02d" % [int(time.hour),int(time.minute)]))
	if not entry.valid: parts.append(str(copy.needs_check))
	return " · ".join(parts)

func _select_save(index: int) -> void:
	if index < 0 or index >= save_entries.size():
		return
	var entry: Dictionary = save_entries[index]
	save_progress.text = _save_summary(entry)
	save_progress.show()
	save_note.text = str(entry.get("message", ""))
	if save_note.text.is_empty():
		save_note.text = "可继续原进度。" if entry.get("valid", false) else "主档缺失或损坏，请选择可用备份恢复。"
	if entry.get("backup_available", false):
		save_note.text += "  有备份可供恢复。"

func _load_selected(recover: bool = false) -> void:
	var selected := save_list.get_selected_items()
	if selected.is_empty():
		save_note.text = "请先选择存档，或新建独立存档。"
		return
	var entry: Dictionary = save_entries[selected[0]]
	var entering_from_title := _title_available() and title_control.visible
	var target := str(entry.get("save_id",""))
	if _load_intent.get("save_id") != target or _load_intent.get("recover") != recover:
		_load_intent = {"id":GameState.make_id("ui_load"),"save_id":target,"recover":recover}
	_entry_ui = entering_from_title
	var command_id := str(_load_intent.id)
	var result: Dictionary = await run_action("load_game", {"save_id":target,"recover_backup":recover},command_id)
	_entry_ui = false
	if result.get("success",false):
		_load_intent.clear()
		if entering_from_title: await title_control.finish_entry(result,false,command_id)

func _confirm_backup() -> void:
	var selected := save_list.get_selected_items()
	if selected.is_empty():
		save_note.text = "请先选择要恢复的存档。"
		return
	if not save_entries[selected[0]].get("backup_available", false):
		save_note.text = "此存档没有可用备份，可新建独立存档继续。"
		return
	backup_confirm.popup_centered()

func _confirm_delete_save() -> void:
	var selected := save_list.get_selected_items()
	if busy or selected.is_empty():
		save_note.text = "请先选择要删除的存档。"
		return
	var entry: Dictionary = save_entries[selected[0]]
	_delete_target = entry.save_id
	delete_confirm.dialog_text = "删除“%s”？\n这家店的进度、备份和损坏副本都会删除，无法恢复。%s" % [str(entry.get("name","所选存档")).left(32),"\n当前正在使用这个存档。删除后将返回存档簿。" if GameState.player_snapshot().get("save_id","") == _delete_target else ""]
	delete_confirm.popup_centered(Vector2i(600,220))
	delete_confirm.get_cancel_button().grab_focus()

func _delete_selected() -> void:
	var save_id := _delete_target
	_delete_target = ""
	if not save_id.is_empty():
		await run_action("delete_game", {"save_id":save_id})

func _build_history_window() -> void:
	history_window = Window.new()
	history_window.visible = false
	history_window.title = "来客手记"
	history_window.size = Vector2i(shell_config.dialogs.history[0],shell_config.dialogs.history[1])
	history_window.theme = theme
	history_window.transient = true
	history_window.exclusive = true
	history_window.close_requested.connect(func(): history_window.hide())
	add_child(history_window)
	UI.paper_window(history_window,"notebook")
	var pages := NotebookPages.new()
	pages.name = "HistoryNotebookPages"
	history_window.add_child(pages)
	pages.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var box: VBoxContainer = pages.left
	box.add_child(UI.paper_heading("来客手记 / 接待经历"))
	var lights := UI.label("",int(preload("res://scripts/story/ending_summary.gd").load_config().layout.small_font),UI.MUTED)
	lights.name = "HistoryStoryLights"
	box.add_child(lights)
	history_text = UI.rich()
	history_text.scroll_following = false
	history_text.fit_content = true
	history_text.scroll_active = false
	pages.right.add_child(history_text)
	history_details = CheckButton.new()
	history_details.text = "显示术式的原始记录"
	history_details.toggled.connect(_refresh_history)
	box.add_child(history_details)
	history_reviews = VBoxContainer.new()
	history_reviews.name = "HistoryCaseReviews"
	box.add_child(history_reviews)
	box.add_child(UI.button("合上手记", func(): history_window.hide()))

func show_history(visit_id: String = "", action_id: String = "") -> bool:
	if (not visit_id.is_empty() or not action_id.is_empty()) and _history_basis(visit_id,action_id).is_empty():
		return false
	_history_visit_id = visit_id
	_history_action_id = action_id
	_history_save_id = str(GameState.player_snapshot().get("save_id",""))
	history_details.set_pressed_no_signal(false)
	_refresh_history(false)
	_fit_window(history_window,Vector2i(shell_config.dialogs.history[0],shell_config.dialogs.history[1]))
	history_window.popup_centered()
	return true

func _history_basis(visit_id: String, action_id: String) -> Dictionary:
	if visit_id.is_empty() or action_id.is_empty():
		return {}
	var visits: Array = GameState.player_snapshot().get("visits",[])
	if not visits.any(func(visit: Dictionary) -> bool: return visit.get("visit_id") == visit_id):
		return {}
	var public: Dictionary = GameState.people_view()
	for row: Dictionary in public.get("style_report",{}).get("evidence",{}).values():
		if row.get("action_id") == action_id and (row.get("visit_id") == visit_id or visit_id in row.get("related_visit_ids",[])):
			return row.duplicate(true)
	for row: Dictionary in public.get("report",{}).get("evidence",[]):
		if row.get("visit_id") == visit_id and row.get("action_id") == action_id:
			return row.duplicate(true)
	return {}

func _refresh_history(show_details: bool) -> void:
	var lines: PackedStringArray = []
	var lights := history_window.find_child("HistoryStoryLights",true,false) as Label
	if is_instance_valid(lights): lights.text = str(GameState.story_view().get("lights",{}).get("text",""))
	if is_instance_valid(history_reviews):
		for child: Node in history_reviews.get_children():
			history_reviews.remove_child(child)
			child.queue_free()
	var visits: Array = GameState.player_snapshot().get("visits", [])
	if not _history_visit_id.is_empty():
		var basis: Dictionary = _history_basis(_history_visit_id,_history_action_id)
		if basis.is_empty():
			_history_visit_id = ""
			_history_action_id = ""
		else:
			visits = visits.filter(func(visit: Dictionary) -> bool: return visit.get("visit_id") == _history_visit_id)
			if basis.get("label") is String:
				lines.append(basis.label)
			if basis.get("text") is String:
				lines.append(basis.text)
	for visit: Dictionary in visits:
		var view: Dictionary = GameState.divination_view(visit.visit_id)
		var echo := GameState.case_echo_view(str(visit.visit_id))
		if echo.get("enabled",false) and is_instance_valid(history_reviews):
			var label := str(echo.get("guest_name",""))+" · "+str(echo.get("title",""))+"\n"+str(echo.copy.revisit if echo.get("review_available",false) else echo.copy.pending_stamp)
			var review := UI.button(label,func(): await open_case_echo(str(visit.visit_id)))
			review.name = "HistoryCaseReview_"+str(history_reviews.get_child_count())
			review.set_meta("visit_id",str(visit.visit_id))
			review.disabled = not echo.get("review_available",false)
			history_reviews.add_child(review)
		var guest: Dictionary = view.get("guest", {})
		lines.append("第 %d 天 · %s · %s" % [int(visit.day) + 1, guest.get("name", "顾客"), guest.get("case_title", "")])
		var reading: Dictionary = visit.get("reading", {})
		if view.get("services", []).is_empty() and not reading.is_empty():
			lines.append("旧档牌面  /  %s\n%s" % [reading.title, reading.text])
		for service: Dictionary in view.get("services", []):
			if show_details:
				lines.append("%s  /  %s\n%s" % [service.method_title, service.result.title, service.result.text])
			else:
				lines.append("%s · %s\n%s" % [service.method_title, service.option_label, OracleGuide.summary(service)])
		for entry: Dictionary in view.get("ledger", []):
			lines.append(DivinationWorkbench.ledger_text(entry))
		for note: Dictionary in view.get("hypotheses", []):
			lines.append("假设 · 待验证  /  " + note.text)
		var event: Dictionary = view.get("event", {})
		var prediction: Dictionary = view.get("prediction", {})
		if not prediction.is_empty():
			lines.append(DivinationWorkbench.prediction_text(prediction, event))
		for advice: Dictionary in view.get("advice", []):
			lines.append("建议  /  %s\n%s" % [advice.text, advice.reply])
		if not event.is_empty():
			lines.append(DivinationWorkbench.event_status(event))
		var past: Dictionary = view.get("past", {})
		for link: Dictionary in past.get("confirmed_links", []):
			lines.append("前世关联  /  %s · %s" % [link.label, link.relation])
		for story: Dictionary in past.get("stories", []):
			lines.append("后续故事  /  " + story.text)
		for turn: Dictionary in visit.get("dialogue", []):
			var speaker: String = str(turn.get("speaker", ""))
			if speaker in ["player", "shopkeeper"]:
				speaker = "你"
			elif speaker == "npc":
				speaker = guest.get("name", "顾客")
			lines.append("%s：%s" % [speaker, str(turn.get("text", ""))])
		lines.append("")
	history_text.text = "\n".join(lines) if not lines.is_empty() else "手记还是空白的。完成一次接待后，故事会留在这里。"
	history_text.scroll_to_line(0)

func _current_motion() -> Node:
	if is_instance_valid(title_control) and title_control.visible:
		return title_control.motion_controller
	if not is_instance_valid(screen):
		return null
	var artwork: Control = screen.get("room_art") if current_screen == "consultation" else screen.get("scene_visual")
	return artwork.motion_controller if is_instance_valid(artwork) else null

func _on_presentation_events(events: Array) -> void:
	if motion_settings.is_empty():
		return
	var accepted: Array = []
	var wind := get_node_or_null("/root/WindField")
	for event: Variant in events:
		if not event is Dictionary or not event.get("kind") in motion_settings.events.guest_kinds:
			continue
		var identity := str([event.get("save_id"),event.get("state_version"),event.get("sequence"),event.get("arrival_id"),event.get("kind")])
		if _motion_seen_events.has(identity):
			continue
		_motion_seen_events[identity] = true
		while _motion_seen_events.size() > int(motion_settings.wind.gust_cache_size):
			_motion_seen_events.erase(_motion_seen_events.keys()[0])
		if is_instance_valid(wind):
			wind.notify_door_event(identity)
		accepted.append(event.duplicate(true))
	var motion := _current_motion()
	if is_instance_valid(motion) and not accepted.is_empty():
		motion.on_presentation_events(accepted)

func _add_motion_settings(box: VBoxContainer) -> void:
	var wind := get_node_or_null("/root/WindField")
	if not is_instance_valid(wind) or motion_settings.is_empty():
		return
	var toggle := CheckButton.new()
	toggle.name = "ReducedMotionCheck"
	toggle.text = str(motion_settings.labels.reduced_motion)
	toggle.button_pressed = bool(wind.reduced_motion)
	box.add_child(toggle)
	wind.reduced_motion_changed.connect(toggle.set_pressed_no_signal)
	toggle.toggled.connect(func(value: bool):
		if not wind.set_reduced_motion(value):
			toggle.set_pressed_no_signal(bool(wind.reduced_motion))
			show_notice(str(motion_settings.labels.save_failed)))

func _music_title_visible() -> bool:
	return title_visible

func _music_story_visibility_changed() -> void:
	# Visibility signals can fire mid-layout; inspect the rendered result after it settles.
	call_deferred("_refresh_music")

func _music_ending_visible() -> bool:
	if is_instance_valid(ending_window) and ending_window.visible: return true
	if not is_instance_valid(people_window) or not people_window.visible or not is_instance_valid(people_panel):
		return false
	var notes := people_panel.get("story_notes") as Control
	if not is_instance_valid(notes) or not notes.is_visible_in_tree():
		return false
	var label := notes.get("ending_label") as RichTextLabel
	return is_instance_valid(label) and label.is_visible_in_tree() and not label.text.is_empty()

func _refresh_music() -> void:
	if _closing or not is_instance_valid(presentation_audio):
		return
	var player_public: Dictionary = GameState.player_snapshot()
	var case_public: Dictionary = GameState.case_board_view()
	var story_public: Dictionary = GameState.story_view()
	var routed := MusicContext.project(current_screen,int(player_public.get("clock_minutes",0)),case_public,story_public,{
		"title_visible":_music_title_visible(),
		"ending_visible":_music_ending_visible()
	})
	presentation_audio.transition(routed.page,int(routed.clock_minutes),routed.context)

func presentation_metrics() -> Dictionary:
	return ViewportMetrics.measure(self)

func _refresh_energy_presentation() -> void:
	var energy_fill := energy_bar.get_theme_stylebox("fill").duplicate() as StyleBoxFlat
	if energy_fill == null: return
	energy_fill.bg_color = UI.Palette.ROSE if energy_bar.ratio < float(shell_config.layout.low_energy_ratio) else UI.Palette.MOSS
	# This copy already has surface units; keep its current public status colour.
	Units.local_style(energy_bar,"fill",energy_fill)

func _units_node_added(node: Node) -> void:
	if node is Control and is_ancestor_of(node):
		Units.capture(node)
		_units_dirty = true

func _input(event: InputEvent) -> void:
	_show_busy_feedback(event)
	if _title_blocking or busy or not is_instance_valid(screen): return
	for child: Node in get_children():
		if child is Window and child.visible: return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE and not _menu_kind.is_empty():
			_close_compact_menu()
			get_viewport().set_input_as_handled()
			return
		var focused := get_viewport().gui_get_focus_owner()
		if focused is TextEdit or focused is LineEdit: return
		if event.keycode in [KEY_TAB,KEY_N,KEY_ESCAPE]:
			for node: Node in screen.find_children("*","Control",true,false):
				if node is ScreenDrawer:
					node.set_expanded(false if event.keycode == KEY_ESCAPE else not node.expanded)
					get_viewport().set_input_as_handled()
					return
	if not event is InputEventMouseButton or not event.pressed: return
	var point: Vector2 = event.position*ViewportMetrics.measure(self).css_per_local_unit
	if ViewportMetrics.css_rect(shell_dock,ViewportMetrics.measure(self)).has_point(point) or ViewportMetrics.css_rect(shell_header,ViewportMetrics.measure(self)).has_point(point): return
	var controls: Array[Node] = [screen]
	controls.append_array(screen.find_children("*","Control",true,false))
	for node: Node in controls:
		if node.has_method("consume_drawer_event") and node.call("consume_drawer_event",event):
			get_viewport().set_input_as_handled()
			return

func _prepare_responsive_windows() -> void:
	add_child(MobileTouch.new())
	var layer := CanvasLayer.new()
	layer.name = "PanelMaterialBackdropLayer"
	add_child(layer)
	_material_backdrop = ColorRect.new()
	_material_backdrop.name = "PanelMaterialBackdrop"
	_material_backdrop.set_meta("material_modal_backdrop",true)
	_material_backdrop.color = PanelMaterials.backdrop_color()
	_material_backdrop.visible = false
	_material_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	layer.add_child(_material_backdrop)
	_material_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	child_entered_tree.connect(_responsive_child_entered)
	get_tree().root.size_changed.connect(_responsive_client_resized)
	for child: Node in get_children(): _responsive_child_entered(child)

func _responsive_child_entered(child: Node) -> void:
	if not child is Window: return
	_attach_window_touch.call_deferred(child)
	child.child_entered_tree.connect(_responsive_child_entered)
	for nested: Node in child.get_children(): _responsive_child_entered(nested)
	var callback: Callable = _responsive_window_shown.bind(child)
	if not child.visibility_changed.is_connected(callback): child.visibility_changed.connect(callback)
	if not child.tree_exited.is_connected(_sync_material_backdrop): child.tree_exited.connect(_sync_material_backdrop,CONNECT_DEFERRED)
	_responsive_window_shown.call_deferred(child)

func _attach_window_touch(window: Window) -> void:
	if is_instance_valid(window): window.add_child(MobileTouch.new())

func _responsive_window_shown(window: Window) -> void:
	_sync_material_backdrop()
	if not is_instance_valid(window) or not window.visible: return
	var design: Vector2i = window.get_meta("responsive_design_size",window.size)
	_fit_window(window,design)
	# popup_centered sets its position after visibility_changed. Fit synchronously
	# for valid child transforms, then restore the reserved header space afterward.
	_fit_window.call_deferred(window,design)

func _responsive_client_resized() -> void:
	_responsive_fit_visible.call_deferred()

func _responsive_fit_visible() -> void:
	_fit_visible_children(self)

func _fit_visible_children(parent: Node) -> void:
	for child: Node in parent.get_children():
		if child is Window and child.visible:
			_fit_window(child,child.get_meta("responsive_design_size",child.size))
			_fit_visible_children(child)

func _prepare_presentation_chrome() -> void:
	get_tree().root.size_changed.connect(_queue_presentation_chrome)
	shell_header.minimum_size_changed.connect(_queue_presentation_chrome)
	shell_dock.minimum_size_changed.connect(_queue_presentation_chrome)
	_queue_presentation_chrome()

func _queue_presentation_chrome() -> void:
	_layout_presentation_chrome.call_deferred()

func _header_width(metrics: Dictionary) -> float:
	var reserved: Vector2 = metrics.top_right_control
	return metrics.visible_css.x-(reserved.x+float(_compact_config.gap) if reserved.x > 0.0 else 0.0)

func _header_box(metrics: Dictionary, height: float) -> Rect2:
	var width := _header_width(metrics)
	var reserved: Vector2 = metrics.top_right_control
	if reserved.x > 0.0 and shell_header.get_combined_minimum_size().x*metrics.css_per_local_unit.x > width:
		return Rect2(0.0,reserved.y+float(_compact_config.gap),metrics.visible_css.x,height)
	return Rect2(0.0,0.0,width,height)

func _layout_presentation_chrome() -> void:
	if _closing or not is_instance_valid(shell_header) or not is_instance_valid(shell_dock): return
	var metrics := presentation_metrics()
	if not ViewportMetrics.valid(metrics): return
	var client: Vector2 = metrics.visible_css
	var compact_chrome := bool(metrics.compact)
	_set_compact_header(compact_chrome or client.x < float(_compact_config.header_width))
	_set_compact_chrome(compact_chrome)
	Units.ensure_tree(shell_header)
	Units.ensure_tree(shell_dock)
	if _compact_chrome:
		_layout_compact_chrome(metrics)
		return
	var pad := Units.local(self,float(readability_config.horizontal_padding))
	var actions: Array[Button] = []
	var needed := 0.0
	var header_row := shell_header.get_child(0) as HBoxContainer
	for child: Control in header_row.get_children():
		if child is Button and child != _header_menu and child.visible:
			child.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			actions.append(child)
			if not child.has_meta("chrome_full_text"): child.set_meta("chrome_full_text",child.text)
			needed += child.get_theme_font("font").get_string_size(str(child.get_meta("chrome_full_text")),HORIZONTAL_ALIGNMENT_LEFT,-1,child.get_theme_font_size("font_size")).x+pad*2
		elif child.visible or child == _header_brand: needed += child.get_combined_minimum_size().x
	needed += Units.local(self,float(shell_config.layout.gap))*(header_row.get_child_count()-1)
	var header_width := _header_width(metrics)
	var compact: bool = needed*metrics.css_per_local_unit.x > header_width
	for button: Button in actions:
		var full := str(button.get_meta("chrome_full_text"))
		var target_text := "" if compact else full
		if button.text != target_text: button.text = target_text
		button.tooltip_text = full
		button.set_meta("r4_chrome",true)
		button.autowrap_mode = TextServer.AUTOWRAP_OFF
		button.icon = Icons.texture(str(readability_config.header_icons.get(button.get_meta("chrome_role",""),"nav_archive"))) if compact else null
		button.custom_minimum_size.x = Units.local(self,float(readability_config.header_icon_size))+pad*2+button.get_theme_constant("h_separation") if compact else button.get_theme_font("font").get_string_size(full,HORIZONTAL_ALIGNMENT_LEFT,-1,button.get_theme_font_size("font_size")).x+pad*2
		button.custom_minimum_size.y = maxf(button.custom_minimum_size.y,Units.local(self,float(readability_config.button_height)))
	# Keep the numeric status and existing hit targets usable at the minimum desktop width.
	var width_with_brand := shell_header.get_theme_stylebox("panel").get_minimum_size().x
	var visible_children := 0
	for child: Control in header_row.get_children():
		if child.visible or child == _header_brand:
			width_with_brand += child.get_combined_minimum_size().x
			visible_children += 1
	width_with_brand += maxi(0,visible_children-1)*header_row.get_theme_constant("separation")
	_header_brand.visible = width_with_brand*metrics.css_per_local_unit.x <= header_width
	var header_minimum: Vector2 = shell_header.get_combined_minimum_size()*metrics.css_per_local_unit
	var header_height := maxf(Units.css(self,float(shell_config.top_height)),header_minimum.y)
	var header_box := _header_box(metrics,header_height)
	shell_header.set_anchors_preset(Control.PRESET_TOP_LEFT,true)
	ResponsiveLayout.apply(shell_header,ResponsiveLayout.fit_minimum(header_box.size,header_box,metrics,Vector2(0.5,0),true))
	var dock_minimum: Vector2 = shell_dock.get_combined_minimum_size()*metrics.css_per_local_unit
	var dock_height := maxf(Units.css(self,float(shell_config.dock_height)),dock_minimum.y)
	var margin := Units.css(self,float(shell_config.layout.margin))
	var dock_box := Rect2(Vector2(margin,client.y-dock_height),Vector2(client.x-margin*2.0,dock_height))
	shell_dock.set_anchors_preset(Control.PRESET_TOP_LEFT,true)
	ResponsiveLayout.apply(shell_dock,ResponsiveLayout.fit_minimum(dock_box.size,dock_box,metrics,Vector2(0.5,1),true))
	_layout_compact_popup(metrics)

func _set_compact_header(in_menu: bool) -> void:
	if in_menu == _header_menu.visible: return
	_header_menu.visible = in_menu
	_header_settings.visible = not in_menu
	open_button.visible = not in_menu
	if is_instance_valid(_header_notes): _header_notes.visible = not in_menu
	if not in_menu and _menu_kind == "header": _close_compact_menu()

func _set_compact_chrome(compact: bool) -> void:
	if compact == _compact_chrome: return
	_compact_chrome = compact
	if not compact and _menu_kind == "navigation": _close_compact_menu()
	_header_brand.visible = not compact
	if is_instance_valid(_save_next_name): _save_next_name.visible = compact
	_nav_menu.hide()
	if is_instance_valid(status_strip): status_strip.set_compact(compact)
	for nav: Button in _nav_buttons:
		nav.show()
		nav.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP if compact else VERTICAL_ALIGNMENT_CENTER
		nav.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER if compact else HORIZONTAL_ALIGNMENT_LEFT
		nav.set_meta("r4_chrome",compact)
		if compact:
			Units.constant(nav,"icon_max_width",float(_compact_config.icon_size),0)
			nav.autowrap_mode = TextServer.AUTOWRAP_OFF
		else:
			var constants: Dictionary = nav.get_meta(Units.CONSTANT_SOURCES,{})
			constants.erase("icon_max_width")
			nav.remove_theme_constant_override("icon_max_width")
			if is_instance_valid(_readability_fitter): _readability_fitter.fit(nav)
	_sync_drawer_input_order.call_deferred()

func _layout_compact_chrome(metrics: Dictionary) -> void:
	var client: Vector2 = metrics.visible_css
	var gap := float(_compact_config.gap)
	var header_height := maxf(float(_compact_config.tap_target),shell_header.get_combined_minimum_size().y*metrics.css_per_local_unit.y)
	var header_box := _header_box(metrics,header_height)
	shell_header.set_anchors_preset(Control.PRESET_TOP_LEFT,true)
	ResponsiveLayout.apply(shell_header,ResponsiveLayout.fit_minimum(header_box.size,header_box,metrics,Vector2.ZERO,true))
	var width := 0.0
	for button: Button in _nav_buttons:
		width += button.get_combined_minimum_size().x
	width += _navigation.get_theme_constant("separation")*(_nav_buttons.size()-1)+shell_dock.get_theme_stylebox("panel").get_minimum_size().x
	var use_drawer: bool = width*metrics.css_per_local_unit.x > client.x-gap*2
	for button: Button in _nav_buttons: button.visible = not use_drawer
	_nav_menu.visible = use_drawer
	if not use_drawer and _menu_kind == "navigation": _close_compact_menu()
	var dock_minimum: Vector2 = shell_dock.get_combined_minimum_size()*metrics.css_per_local_unit
	var dock_box := Rect2(Vector2((client.x-dock_minimum.x)*0.5,client.y-dock_minimum.y),dock_minimum)
	shell_dock.set_anchors_preset(Control.PRESET_TOP_LEFT,true)
	ResponsiveLayout.apply(shell_dock,ResponsiveLayout.fit_minimum(dock_box.size,dock_box,metrics,Vector2(0.5,1),true))
	_layout_compact_popup(metrics)

func _sync_material_backdrop() -> void:
	if not is_instance_valid(_material_backdrop): return
	_material_backdrop.visible = get_children().any(func(node: Node) -> bool: return node is Window and node.visible)
	if _material_backdrop.visible:
		_material_backdrop.color = Color(ResponsiveConfig.load_config().overlay_color) if is_instance_valid(echo_window) and echo_window.visible else PanelMaterials.backdrop_color()
	if _web_ui("pause_modal_motion"):
		var motion := _current_motion()
		if is_instance_valid(motion): motion.set_active(not _material_backdrop.visible and not _title_blocking)
	# Preserve the scene artwork under the dimmer, but hide competing paper UI.
	if _material_backdrop.visible and is_instance_valid(screen):
		for panel_name: String in ["FrontDrawer","FrontPrimaryPaper","SceneControls","CaseBoard","CommissionPanel","PaperConversation","ConsultationDrawer","ConsultationBookmark"]:
			var panel := screen.find_child(panel_name,true,false) as Control
			if panel == null: continue
			var id := panel.get_instance_id()
			if not _material_hidden_panels.has(id):
				_material_hidden_panels[id] = {"node":weakref(panel),"visible":panel.visible}
			panel.hide()
	elif not _material_hidden_panels.is_empty():
		for record: Dictionary in _material_hidden_panels.values():
			var panel: Control = record.node.get_ref()
			if is_instance_valid(panel): panel.visible = bool(record.visible)
		_material_hidden_panels.clear()
		# Settings may commit a new editor mode while the scene is covered.
		# Rebuild presentation from that saved public state after the last modal closes.
		if is_instance_valid(screen) and screen.has_method("refresh"): screen.refresh()
	_sync_drawer_input_order()

func _bind_drawer_input_order() -> void:
	if not is_instance_valid(screen): return
	var controls: Array[Node] = [screen]
	controls.append_array(screen.find_children("*","Control",true,false))
	for node: Node in controls:
		if not node.has_method("input_overlay_open"): continue
		if not node.is_connected("input_overlay_changed",_sync_drawer_input_order):
			node.connect("input_overlay_changed",_sync_drawer_input_order,CONNECT_DEFERRED)
		if not node.is_connected("visibility_changed",_sync_drawer_input_order):
			node.connect("visibility_changed",_sync_drawer_input_order,CONNECT_DEFERRED)

func _sync_drawer_input_order() -> void:
	if not is_instance_valid(screen) or not is_instance_valid(scene_holder): return
	var controls: Array[Node] = [screen]
	controls.append_array(screen.find_children("*","Control",true,false))
	var drawer_visible := _compact_chrome and controls.any(func(node: Node) -> bool: return node is ScreenDrawer and node.input_overlay_open())
	if drawer_visible and scene_holder.get_index() < shell_dock.get_index():
		_close_compact_menu()
		move_child(scene_holder,shell_dock.get_index())
	elif not drawer_visible and scene_holder.get_index() != _scene_holder_input_index:
		move_child(scene_holder,_scene_holder_input_index)

func _notice_case_flow() -> Control:
	if current_screen != "consultation" or not is_instance_valid(screen): return null
	var case_board := screen.get("case_board") as Control
	if not is_instance_valid(case_board) or not case_board.is_visible_in_tree(): return null
	var flow: Control = case_board.flow
	return flow if is_instance_valid(flow) and is_instance_valid(flow.step_band) and flow.step_band.is_visible_in_tree() else null

func notice_band_height() -> float:
	if _notice_case_flow() != null: return 0.0
	if not is_instance_valid(notice_paper) or not notice_paper.is_visible_in_tree(): return 0.0
	var metrics := presentation_metrics()
	return ViewportMetrics.css_rect(notice_paper,metrics).size.y+Units.css(self,float(shell_config.layout.gap)) if ViewportMetrics.valid(metrics) else 0.0

func _close_screen_drawers() -> void:
	if not is_instance_valid(screen): return
	for node: Node in screen.find_children("*","Control",true,false):
		if node is ScreenDrawer: node.set_expanded(false,false)
	if screen.has_method("set_drawer_expanded"): screen.set_drawer_expanded(false,false)

func _open_morning_drawer_once() -> void:
	if current_screen != "front": return
	var daily := GameState.daily_loop_view()
	if not daily.get("enabled",false) or daily.get("phase") != "morning": return
	var key := str(GameState.player_snapshot().get("save_id",""))+"/"+str(daily.day)
	if _drawer_mornings.has(key): return
	_drawer_mornings[key] = true
	var drawer := screen.get_node_or_null("FrontDrawer")
	if drawer != null: drawer.set_expanded(true)

func open_case_echo(visit_id: String) -> bool:
	if busy or _echo_opening: return false
	var view := GameState.case_echo_view(visit_id)
	if not view.get("enabled",false) or not view.get("review_available",false): return false
	_echo_opening = true
	_echo_visit_id = visit_id
	var ending: Dictionary = GameState.story_view().get("ending",{})
	_echo_follow_ending = visit_id in [str(ending.get("review_visit_id","")),str(ending.get("source_visit_id",""))]
	var animate := not bool(view.get("revealed",false))
	if animate:
		var result := await run_action("set_free_question",{"enabled":GameState.free_question_enabled(),"review_visit_id":visit_id},str(view.receipt_id))
		if not result.get("success",false):
			_echo_opening = false
			return false
		animate = not bool(result.get("replayed",false))
		view = GameState.case_echo_view(visit_id)
	if not is_instance_valid(echo_window):
		echo_window = Window.new()
		echo_window.name = "CaseEchoWindow"
		echo_window.visible = false
		echo_window.transient = true
		echo_window.theme = theme
		echo_window.close_requested.connect(_close_case_echo)
		add_child(echo_window)
		UI.paper_window(echo_window,"notebook")
		var margin := _content_window_margin(int(preload("res://scripts/divination/case_echo.gd").load_config().layout.title_font))
		echo_window.add_child(margin)
		margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		echo_page = EchoPage.new()
		margin.add_child(echo_page)
		echo_page.close_requested.connect(_close_case_echo)
		echo_page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		echo_page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	echo_window.title = str(view.get("title",""))
	view["story_lights"] = str(GameState.story_view().get("lights",{}).get("text",""))
	echo_page.setup(self,view,animate)
	_track_content_window(echo_window,echo_page.get_parent(),echo_page.get_node("CaseEchoScroll"),echo_page.get_node("CaseEchoScroll/CaseEchoContent"))
	var dimensions: Array = shell_config.dialogs.case_echo
	_fit_window(echo_window,Vector2i(dimensions[0],dimensions[1]))
	echo_window.popup_centered(echo_window.size)
	_echo_opening = false
	return true

func _close_case_echo() -> void:
	echo_window.hide()
	if not _echo_follow_ending: return
	_echo_follow_ending = false
	_present_revealed_ending(_echo_visit_id)

func _present_revealed_ending(visit_id: String) -> void:
	var ending: Dictionary = GameState.story_view().get("ending",{})
	if ending.get("status") != "complete" or not ending.get("has_ending",false): return
	if is_instance_valid(ending_window):
		remove_child(ending_window)
		ending_window.queue_free()
	ending_window = Window.new()
	ending_window.name = "RevealedEndingWindow"
	ending_window.transient = true
	ending_window.theme = theme
	ending_window.title = str(ending.get("title",""))
	ending_window.close_requested.connect(ending_window.hide)
	ending_window.visibility_changed.connect(_music_story_visibility_changed)
	add_child(ending_window)
	UI.paper_window(ending_window,"letter")
	var page := preload("res://scripts/ui/ending_page.gd").new()
	ending_window.add_child(page)
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	page.setup(ending)
	page.new_game_requested.connect(_ending_to_title.bind(true))
	page.return_title_requested.connect(_ending_to_title.bind(false))
	var layout: Dictionary = page.config.layout
	_fit_window(ending_window,Vector2i(layout.window_width,layout.window_height))
	ending_window.popup_centered()

func _ending_to_title(create_new: bool) -> void:
	if busy or not _title_available(): return
	if is_instance_valid(ending_window): ending_window.hide()
	# Reuse the title's name form; its submit path retains the action ID on retry.
	title_control.dismiss_direct()
	title_control.new_panel.hide()
	title_control.notes_panel.hide()
	title_control.credits_panel.hide()
	title_control.art_root.modulate = Color.WHITE
	title_control.art_root.pivot_offset = Vector2.ZERO
	title_control.art_root.show()
	title_control.safe_ui_root.show()
	title_control.show()
	title_control._layout()
	if is_instance_valid(title_control.motion_controller): title_control.motion_controller.set_active(true)
	title_control.refresh_continue()
	set_title_blocking(true)
	if create_new: title_control._activate("new")
