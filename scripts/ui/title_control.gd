extends Control
## Isolated draft: title presentation only; all writes belong to Main actions.
const UI = preload("res://scripts/ui/ui_kit.gd")
const Fonts = preload("res://scripts/ui/font_policy.gd")
const Config = preload("res://scripts/ui/title_config.gd")
const Art = preload("res://scripts/shop/scene_visual.gd")
const Motion = preload("res://scripts/presentation/scene_motion.gd")
const Wind = preload("res://scripts/presentation/wind_field.gd")
const Spring = preload("res://scripts/presentation/damped_spring.gd")
const Notes = preload("res://scripts/ui/story_notes.gd")
const Geometry = preload("res://scripts/ui/title_geometry.gd")
const GlassShader = preload("res://shaders/title_glass.gdshader")
const ResponsiveConfig = preload("res://scripts/ui/responsive_config.gd")
const ViewportMetrics = preload("res://scripts/ui/viewport_metrics.gd")
const ResponsiveLayout = preload("res://scripts/ui/responsive_layout.gd")
const CoverTypography = preload("res://scripts/ui/cover_typography.gd")
const Credits = preload("res://scripts/ui/title_credits.gd")
const ModalPanel = preload("res://scripts/ui/modal_panel.gd")
const Units = preload("res://scripts/ui/ui_units.gd")
const Readability = preload("res://scripts/ui/readability.gd")
signal new_requested(name: String)
signal continue_requested
signal settings_requested
signal entry_closed
var host: Control
var config_path := Config.PATH
var config: Dictionary = {}
var scene_id := "S01"
var current_period := "dusk"
var layer_nodes: Dictionary = {}
var motion_controller: Node
var art_root: Control
var native_art_root: Control
var sign_static_parent: Control
var window_light_image: Image
var window_mask_image: Image
var window_glow_atlas: AtlasTexture
var safe_ui_root: Control
var responsive_config: Dictionary = {}
var window_glow: TextureRect
var status: Label
var buttons: Dictionary = {}
var new_panel: ModalPanel
var new_name: LineEdit
var new_submit: Button
var new_cancel: Button
var new_next_name: Button
var credits_panel: PanelContainer
var credits_modal: ModalPanel
var notes_panel: ModalPanel
var opening_notes: Control
var _opening_notes_layout: VBoxContainer
var title_visual: Control
var title_secondary: Label
var title_subtitle: Label
var title_seal: Panel
var title_seal_text: Label
var _cover_style: Dictionary = {}
var transition: Tween
var light_tween: Tween
var request_pending := false
var entering := false
var awaiting_note := false
var _hovered: Dictionary = {}
var _focused: Dictionary = {}
var _springs: Dictionary = {}
var _leaves: CPUParticles2D
var _wind: Node
var _time := 0.0

var startup_frame: Callable


func _ready() -> void:
	if not startup_frame.is_valid(): await prepare()


func prepare() -> void:
	config = Config.load_config(config_path)
	responsive_config = ResponsiveConfig.load_config()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	if config.is_empty() or responsive_config.is_empty():
		config = {}
		hide()
		return
	z_index = int(responsive_config.title_z)
	_wind = get_node_or_null("/root/WindField")
	await _build()
	resized.connect(_layout)
	get_tree().root.size_changed.connect(_on_client_resized)
	_layout()
	if not Config.missing_resources(config).is_empty(): status.text = str(config.copy.missing_assets)
	refresh_continue()

func _texture(path: String) -> Texture2D:
	return load(path) as Texture2D if ResourceLoader.exists(path) else null

func _image(path: String, parent: Node) -> TextureRect:
	var node := TextureRect.new()
	node.texture = _texture(path)
	node.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	node.stretch_mode = TextureRect.STRETCH_SCALE
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(node)
	return node

func _place(node: Control, rect: Array) -> void:
	node.position = Vector2(rect[0],rect[1])
	node.size = Vector2(rect[2],rect[3])
	if node.get_parent() == safe_ui_root: node.set_meta("title_reference_rect",rect.duplicate())

func _build() -> void:
	var fallback := ColorRect.new()
	fallback.color = Color(config.layout.fallback_color)
	fallback.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(fallback)
	fallback.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	art_root = Control.new()
	art_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(art_root)
	safe_ui_root = Control.new()
	safe_ui_root.name = "TitleSafeUI"
	safe_ui_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(safe_ui_root)
	var geometry: Dictionary = config.geometry
	var native := Vector2(geometry.background_size[0],geometry.background_size[1])
	native_art_root = Control.new()
	native_art_root.name = "TitleNativeArt"
	native_art_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art_root.add_child(native_art_root)
	var projection := Geometry.background_projection(geometry,config.canvas)
	native_art_root.position = projection.position
	native_art_root.size = native
	native_art_root.scale = Vector2.ONE*(projection.size.x/native.x)
	var background := _image(str(config.assets.background),native_art_root)
	background.size = native
	fallback.visible = background.texture == null
	window_glow = TextureRect.new()
	native_art_root.add_child(window_glow)
	window_glow.name = "TitleWindowGlow"
	window_glow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	window_glow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	window_glow.stretch_mode = TextureRect.STRETCH_SCALE
	window_glow.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	window_glow.size = native
	window_glow.modulate.a = 0
	var raw_glow: Texture2D = _texture(str(config.assets.window_glow)) if config.version == 1 else null
	if raw_glow != null:
		var composed := Geometry.build_light(raw_glow,geometry)
		if not composed.is_empty():
			window_light_image = composed.light
			window_mask_image = composed.mask
			window_glow_atlas = composed.atlas
			window_light_image.generate_mipmaps()
			window_mask_image.generate_mipmaps()
			window_glow.texture = ImageTexture.create_from_image(window_light_image)
			var glass := ShaderMaterial.new()
			glass.shader = GlassShader
			glass.set_shader_parameter("glass_mask",ImageTexture.create_from_image(window_mask_image))
			window_glow.material = glass
	if startup_frame.is_valid(): await startup_frame.call(0.6)
	var descriptors: Dictionary = {}
	var decorative_layers: Array = ["hanging_sign","tree_canopy"] if config.version == 1 else []
	for key: String in decorative_layers:
		var parent: Control = native_art_root
		if key == "hanging_sign":
			sign_static_parent = Control.new()
			sign_static_parent.name = "TitleSignCalibration"
			sign_static_parent.mouse_filter = Control.MOUSE_FILTER_IGNORE
			native_art_root.add_child(sign_static_parent)
			var static_pose: Dictionary = geometry.hanging_sign
			sign_static_parent.position = Vector2(static_pose.translation[0],static_pose.translation[1])
			sign_static_parent.scale = Vector2.ONE*float(static_pose.scale)
			sign_static_parent.rotation_degrees = float(static_pose.rotation_degrees)
			parent = sign_static_parent
		var layer := _image(str(config.assets[key]),parent)
		var dimensions: Array = geometry.asset_sizes[key]
		layer.size = Vector2(dimensions[0],dimensions[1])
		if key != "hanging_sign": layer.scale = native/layer.size
		var pivot: Array = geometry.hanging_sign.pivot if key == "hanging_sign" else geometry.canopy_pivot
		layer.pivot_offset = Vector2(pivot[0],pivot[1])
		layer_nodes[key] = layer
		descriptors[key] = {"path":config.assets[key],"rect":[0,0,dimensions[0],dimensions[1]],"native_size":dimensions,"pivot_px":pivot,"motion":{"type":"pendulum" if key == "hanging_sign" else "sway_shader","parameters":config.motion.hanging_sign.duplicate(true) if key == "hanging_sign" else {}}}
	var motion_config: Dictionary = Wind.load_settings()
	if not motion_config.is_empty():
		# Only real declared layers are expected; the original S01 remains untouched.
		if not descriptors.is_empty():
			motion_config.expected_layers[scene_id] = descriptors.keys()
			motion_controller = Motion.new()
			add_child(motion_controller)
			motion_controller.bind(self,{"layers":descriptors},motion_config)
		for row: Dictionary in config.menu:
			var spring = Spring.new()
			var parameters: Dictionary = motion_config.spring.duplicate(true)
			parameters.merge(motion_config.layer_defaults.pendulum,true)
			spring.configure(parameters)
			_springs[row.id] = spring
	if config.version == 2:
		_build_cover_heading()
	elif ResourceLoader.exists(str(config.assets.calligraphy)):
		title_visual = _image(str(config.assets.calligraphy),safe_ui_root)
	else:
		var heading := UI.label(str(config.copy.title),int(config.layout.title_font),Color(config.layout.title_color))
		var heading_font: Font = Fonts.composite()
		if heading_font != null: heading.add_theme_font_override("font",heading_font)
		var ink := ShaderMaterial.new()
		ink.shader = preload("res://shaders/title_ink.gdshader")
		ink.set_shader_parameter("grain_strength",float(config.layout.ink_grain_strength))
		heading.material = ink
		safe_ui_root.add_child(heading)
		title_visual = heading
	_place(title_visual,config.layout.title_rect)
	if config.version == 1:
		var subtitle := UI.label(str(config.copy.subtitle),int(config.layout.subtitle_font),Color(config.layout.title_color))
		if Fonts.composite() != null: subtitle.add_theme_font_override("font",Fonts.composite())
		if title_visual is Label: subtitle.material = title_visual.material
		safe_ui_root.add_child(subtitle)
		_place(subtitle,config.layout.subtitle_rect)
	for row: Dictionary in config.menu:
		var id := str(row.id)
		var button := UI.button(str(row.text),_activate.bind(id))
		button.name = "TitleMenu_"+id
		button.tooltip_text = str(row.tooltip)
		button.add_theme_font_size_override("font_size",int(config.layout.menu_font))
		for color_key: String in ["font_color","font_hover_color","font_pressed_color","font_hover_pressed_color","font_focus_color"]:
			button.add_theme_color_override(color_key,Color(config.layout.text_color))
		button.add_theme_color_override("font_disabled_color",Color(config.layout.disabled_text_color))
		var wood := _texture(str(config.assets.wood_sign))
		if wood != null:
			for state: String in ["normal","hover","pressed","focus","disabled"]:
				var style := StyleBoxTexture.new()
				style.texture = wood
				button.add_theme_stylebox_override(state,style)
		safe_ui_root.add_child(button)
		_place(button,row.rect)
		button.pivot_offset = button.size*0.5
		button.mouse_entered.connect(_set_highlight.bind(id,true,false))
		button.mouse_exited.connect(_set_highlight.bind(id,false,false))
		button.focus_entered.connect(_set_highlight.bind(id,true,true))
		button.focus_exited.connect(_set_highlight.bind(id,false,true))
		buttons[id] = button
	status = UI.label("",int(config.layout.notice_font),Color(config.layout.text_color))
	UI.explain_disabled(buttons["continue"],func(message: String) -> void: status.text = message)
	safe_ui_root.add_child(status)
	_place(status,config.layout.notice_rect)
	if startup_frame.is_valid(): await startup_frame.call(0.7)
	_build_new_panel()
	if not startup_frame.is_valid(): _build_credits()
	var notes_rect: Array = config.layout.notes_rect
	notes_panel = host.make_modal("OpeningNotesModal","",Vector2(notes_rect[2],notes_rect[3]))
	notes_panel.close_requested.connect(_close_opening)
	opening_notes = Notes.new()
	_opening_notes_layout = VBoxContainer.new()
	notes_panel.mount(_opening_notes_layout)
	var note_scroll := ScrollContainer.new()
	note_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	note_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	note_scroll.follow_focus = true
	_opening_notes_layout.add_child(note_scroll)
	note_scroll.add_child(opening_notes)
	# Keyboard reading has a harmless focus anchor during the opening modal.
	opening_notes.body.focus_mode = Control.FOCUS_ALL
	opening_notes.close_requested.connect(_close_opening)
	notes_panel.hide()
	if config.version == 1: _build_leaves()

func _build_cover_heading() -> void:
	var c := CoverTypography.load_config()
	if c.is_empty():
		push_error("Invalid cover typography")
		return
	_cover_style = c
	var font := load("res://"+str(c.runtime_font)) as Font
	var subtitle_font := load("res://"+str(c.runtime_subtitle_font)) as Font
	var colors: Array = c.palettes[c.palette]
	title_visual = CoverTypography.line(safe_ui_root,c.lines[0],c.game.rects[0],int(c.game.font_sizes[0]),Color(colors[0]),font,c,int(c.outline_px))
	title_visual.name = "CoverTitleFirst"
	title_secondary = CoverTypography.line(safe_ui_root,c.lines[1],c.game.rects[1],int(c.game.font_sizes[1]),Color(colors[1]),font,c,int(c.outline_px))
	title_secondary.name = "CoverTitleSecond"
	title_subtitle = CoverTypography.line(safe_ui_root,c.subtitle,c.game.subtitle_rect,int(c.game.subtitle_size),Color(c.palettes.A[0]),subtitle_font,c,int(c.reference.subtitle_outline))
	title_subtitle.name = "CoverSubtitle"
	title_seal = Panel.new()
	title_seal.name = "CoverSeal"
	title_seal.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(c.seal.color)
	style.border_color = Color(c.seal.paper)
	style.set_border_width_all(int(c.game.seal_border))
	# This art-reference style receives its real local border in _layout.
	# It must not enter the ordinary 720-CSS design-style conversion again.
	Units.local_style(title_seal,"panel",style)
	safe_ui_root.add_child(title_seal)
	_place(title_seal,c.game.seal_rect)
	title_seal.pivot_offset = title_seal.size*0.5
	title_seal.rotation_degrees = float(c.seal.angle)
	title_seal_text = UI.label(str(c.seal.text).substr(0,1)+"\n"+str(c.seal.text).substr(1),int(c.game.seal_font),Color(c.seal.paper))
	title_seal_text.name = "CoverSealText"
	title_seal_text.autowrap_mode = TextServer.AUTOWRAP_OFF
	title_seal_text.add_theme_font_override("font",load("res://"+str(c.seal.font)) as Font)
	title_seal_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_seal_text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title_seal_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_seal.add_child(title_seal_text)
	title_seal_text.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func _build_new_panel() -> void:
	var bounds: Array = config.layout.new_panel_rect
	new_panel = host.make_modal("NewStoreModal","",Vector2(bounds[2],bounds[3]))
	new_panel.close_requested.connect(_cancel_new_store)
	var box := new_panel.scroll_column("NewStoreScroll")
	Units.constant(box,"separation",float(config.layout.gap))
	var prompt := UI.label(str(config.copy.name_prompt),int(config.layout.body_font))
	box.add_child(prompt)
	Units.font(prompt,"font_size",float(config.layout.body_font))
	new_name = LineEdit.new()
	new_name.name = "TitleNewName"
	new_name.text = str(config.copy.default_name)
	new_name.max_length = int(config.layout.name_length)
	box.add_child(new_name)
	Units.minimum(new_name,Vector2(0,float(config.layout.button_height)))
	Units.font(new_name,"font_size",float(config.layout.body_font))
	new_name.virtual_keyboard_enabled = true
	new_next_name = UI.button(str(responsive_config.compact.copy.next_name),func():
		new_name.text = ResponsiveConfig.next_shop_name(new_name.text,responsive_config.compact))
	new_next_name.name = "TitleNextName"
	new_next_name.hide()
	box.add_child(new_next_name)
	new_submit = UI.button(str(config.copy.create),func():
		if not request_pending: new_requested.emit(new_name.text))
	new_submit.name = "TitleCreate"
	box.add_child(new_submit)
	new_cancel = UI.button(str(config.copy.cancel),_cancel_new_store)
	box.add_child(new_cancel)
	new_panel.hide()

func _cancel_new_store() -> void:
	if request_pending: return
	host.cancel_ui_new_game()
	new_panel.hide()
	refresh_continue()

func _build_credits() -> void:
	var credits_rect: Array = config.layout.credits_rect
	credits_modal = host.make_modal("CreditsModal","",Vector2(credits_rect[2],credits_rect[3]),"paper")
	credits_panel = Credits.new()
	credits_panel.configure(config)
	credits_modal.mount(credits_panel)
	credits_panel.close_requested.connect(_close_credits)
	credits_modal.close_requested.connect(_close_credits)
	credits_panel.hide()

func _credits_visible() -> bool:
	return is_instance_valid(credits_panel) and credits_panel.visible

func _activate(id: String) -> void:
	if request_pending or entering or new_panel.visible or _credits_visible(): return
	match id:
		"continue": continue_requested.emit()
		"new":
			var pending: Dictionary = host.ui_new_game_intent()
			new_name.text = str(pending.get("name",config.copy.default_name))
			new_name.editable = pending.is_empty()
			new_submit.text = str(config.copy.create if pending.is_empty() else config.copy.retry)
			new_panel.present()
			refresh_continue()
			new_next_name.disabled = not pending.is_empty()
			if not pending.is_empty() or ViewportMetrics.measure(self).get("compact",false): new_submit.grab_focus()
			else: new_name.grab_focus()
		"settings": settings_requested.emit()
		"credits":
			if not is_instance_valid(credits_panel): _build_credits()
			credits_modal.present()
			credits_panel.open()
			refresh_continue()

func _close_credits() -> void:
	credits_panel.hide()
	credits_modal.hide()
	refresh_continue()
	buttons["credits"].grab_focus()

func refresh_continue() -> void:
	if config.is_empty() or not buttons.has("continue"): return
	var entries: Array = SaveService.list_saves()
	var blocked: bool = request_pending or entering or new_panel.visible or _credits_visible()
	for button: Button in buttons.values(): button.disabled = blocked
	var has_save := entries.any(func(row: Dictionary) -> bool: return row.get("valid",false) or row.get("backup_available",false))
	var continue_button: Button = buttons["continue"]
	continue_button.disabled = blocked or not has_save
	var reason := str(config.copy.no_saves) if not blocked and not has_save else ""
	UI.set_disabled_reason(continue_button,reason)
	if reason.is_empty():
		continue_button.tooltip_text = str(config.menu[0].tooltip)

func set_request_pending(value: bool, message: String = "") -> void:
	request_pending = value
	new_name.editable = false if value or not host.ui_new_game_intent().is_empty() else true
	new_submit.disabled = value
	new_cancel.disabled = value
	new_next_name.disabled = value or not host.ui_new_game_intent().is_empty()
	for button: Button in buttons.values(): button.disabled = value
	status.text = str(config.copy.saving) if value else message
	if not value:
		new_submit.text = str(config.copy.retry) if not host.ui_new_game_intent().is_empty() else str(config.copy.create)
		refresh_continue()

func _set_highlight(id: String, enabled: bool, focus: bool) -> void:
	if focus: _focused[id] = enabled
	else: _hovered[id] = enabled
	if config.version == 2: return
	if light_tween != null and light_tween.is_running(): light_tween.kill()
	var lit := ["continue","new"].any(func(key: String) -> bool: return not buttons[key].disabled and (_hovered.get(key,false) or _focused.get(key,false)))
	light_tween = create_tween()
	light_tween.tween_property(window_glow,"modulate:a",float(config.geometry.window_light.strength) if lit else 0.0,float(config.motion.light_seconds))

func _build_leaves() -> void:
	var texture := _texture(str(config.assets.leaf))
	if texture == null: return
	var leaves: Dictionary = config.motion.leaves
	_leaves = CPUParticles2D.new()
	_leaves.name = "TitleActualLeafSprites"
	_leaves.texture = texture
	_leaves.amount = int(leaves.amount)
	_leaves.lifetime = float(leaves.lifetime)
	_leaves.local_coords = true
	_leaves.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
	_leaves.emission_rect_extents = Vector2(leaves.rect[2],leaves.rect[3])*0.5
	_leaves.position = Vector2(leaves.rect[0],leaves.rect[1])+_leaves.emission_rect_extents
	_leaves.gravity = Vector2(leaves.gravity[0],leaves.gravity[1])
	_leaves.scale_amount_min = float(leaves.scale)
	_leaves.scale_amount_max = float(leaves.scale)
	art_root.add_child(_leaves)

func _process(delta: float) -> void:
	if config.is_empty() or not visible: return
	safe_ui_root.visible = art_root.visible and not entering
	_time += delta
	var reduced: bool = is_instance_valid(_wind) and _wind.reduced_motion == true
	for id: String in _springs:
		var hovered: bool = _hovered.get(id,false) or _focused.get(id,false)
		var factor := float(config.motion.reduced_hover_factor) if reduced else 1.0
		var wind: float = _wind.get_wind(buttons[id].position.x/float(config.canvas[0]),false) if is_instance_valid(_wind) else 0.0
		var angle: float = _springs[id].step(delta,wind*float(config.motion.wind_torque))
		if hovered: angle += sin(_time*float(config.motion.hover_frequency))*float(config.motion.hover_degrees)*factor
		buttons[id].rotation_degrees = clampf(angle,-float(config.motion.hover_degrees),float(config.motion.hover_degrees))
	if is_instance_valid(_leaves):
		_leaves.emitting = not reduced and not entering
		_leaves.visible = not reduced
		var wind: float = _wind.get_wind(0.5,false) if is_instance_valid(_wind) else 0.0
		_leaves.initial_velocity_min = absf(wind)*float(config.motion.leaves.speed)
		_leaves.initial_velocity_max = _leaves.initial_velocity_min

func _layout() -> void:
	if config.is_empty() or size.x <= 0 or size.y <= 0: return
	var native := Vector2(config.canvas[0],config.canvas[1])
	var fitted: Rect2 = Art.cover_rect(size,native)
	art_root.position = fitted.position
	art_root.size = native
	art_root.scale = Vector2.ONE*(fitted.size.x/native.x)
	var metrics: Dictionary = ViewportMetrics.measure(self)
	if not ViewportMetrics.valid(metrics): return
	for button: Button in buttons.values():
		Units.ensure_tree(button)
	var available: Rect2 = ResponsiveLayout.safe_box(metrics,Units.css(self,float(responsive_config.safe_margin)))
	# The title's 1920x1080 canvas describes composition in the supplied art.
	# Reproject each live control into a real local rectangle; no text root scales.
	var reference_scale := minf(available.size.x/native.x,available.size.y/native.y)
	var projected := native*reference_scale
	safe_ui_root.position = (available.position+(available.size-projected)*0.5)/metrics.css_per_local_unit
	safe_ui_root.size = projected/metrics.css_per_local_unit
	safe_ui_root.scale = Vector2.ONE
	for child: Node in safe_ui_root.get_children():
		if not child is Control or not child.has_meta("title_reference_rect"): continue
		var rect: Array = child.get_meta("title_reference_rect")
		child.position = Vector2(rect[0],rect[1])*reference_scale/metrics.css_per_local_unit
		child.size = Vector2(rect[2],rect[3])*reference_scale/metrics.css_per_local_unit
	CoverTypography.project(safe_ui_root,reference_scale,metrics.css_per_local_unit)
	if config.version == 1:
		if title_visual is Label: Units.font_css(title_visual,"font_size",float(config.layout.title_font)*reference_scale)
		for child: Node in safe_ui_root.get_children():
			if child is Label and child != title_visual and child != status: Units.font_css(child,"font_size",float(config.layout.subtitle_font)*reference_scale)
	elif is_instance_valid(title_seal_text):
		Units.font_css(title_seal_text,"font_size",float(_cover_style.game.seal_font)*reference_scale)
		title_seal_text.add_theme_constant_override("line_spacing",roundi(float(_cover_style.game.seal_line_spacing)*reference_scale/metrics.css_per_local_unit.y))
		(title_seal.get_theme_stylebox("panel") as StyleBoxFlat).set_border_width_all(roundi(float(_cover_style.game.seal_border)*reference_scale/metrics.css_per_local_unit.y))
		# At short heights the CSS font floor can exceed the projected stamp box.
		# Size the paper to both lines and keep the stamp centered at its anchor.
		var seal_font := title_seal_text.get_theme_font("font")
		var seal_pixels := title_seal_text.get_theme_font_size("font_size")
		var glyphs := seal_font.get_multiline_string_size(title_seal_text.text,HORIZONTAL_ALIGNMENT_CENTER,-1,seal_pixels)
		var seal_center := title_seal.position+title_seal.size*0.5
		title_seal.size = title_seal.size.max(glyphs)
		title_seal.position = seal_center-title_seal.size*0.5
	var readability: Dictionary = Readability.load_config()
	# Pick the next whole local font pixel above the CSS floor. A rotating
	# unit transform can otherwise report 17.999999 CSS for an exact 18px.
	var minimum_menu_pixels := floori(Units.css(self,float(readability.button_font))/metrics.css_per_local_unit.y)+1
	var minimum_menu_css: float = float(minimum_menu_pixels)*metrics.css_per_local_unit.y
	for button: Button in buttons.values():
		Units.font_css(button,"font_size",maxf(float(config.layout.menu_font)*reference_scale,minimum_menu_css))
		button.pivot_offset = button.size*0.5
	Units.font_css(status,"font_size",float(config.layout.notice_font)*reference_scale)
	if is_instance_valid(title_seal): title_seal.pivot_offset = title_seal.size*0.5
	var compact: bool = bool(metrics.compact)
	if is_instance_valid(opening_notes) and is_instance_valid(opening_notes.close_button):
		var close_parent: Control = _opening_notes_layout if compact else opening_notes
		if opening_notes.close_button.get_parent() != close_parent:
			opening_notes.close_button.reparent(close_parent,false)
	new_next_name.visible = compact
	if is_instance_valid(title_seal): title_seal.visible = not compact
	if compact: _layout_compact_menu(available,metrics)
	_avoid_fullscreen_button(metrics)

func _avoid_fullscreen_button(metrics: Dictionary) -> void:
	var reserved: Vector2 = metrics.top_right_control
	if reserved == Vector2.ZERO: return
	var obstacle := Rect2(Vector2(metrics.visible_css.x-reserved.x,0),reserved)
	var shift := 0.0
	for button: Button in buttons.values():
		var bounds := ViewportMetrics.css_rect(button,metrics)
		if bounds.intersects(obstacle):
			shift = maxf(shift,obstacle.end.y-bounds.position.y+float(responsive_config.compact.gap))
	for button: Button in buttons.values():
		button.position.y += shift/metrics.css_per_local_unit.y

func _layout_compact_menu(available: Rect2, metrics: Dictionary) -> void:
	var compact: Dictionary = responsive_config.compact
	var units: Vector2 = metrics.css_per_local_unit
	var gap := float(compact.gap)
	var menu_width := minf(float(compact.menu_width),available.size.x*float(compact.case_left_ratio))
	var title_width := minf(float(compact.title_width),available.size.x-menu_width-gap)
	safe_ui_root.position = available.position/units
	safe_ui_root.size = available.size/units
	var top := 0.0
	for line: Control in [title_visual,title_secondary,title_subtitle]:
		if not is_instance_valid(line): continue
		var font := float(compact.title_font) if line != title_subtitle else float(config.layout.body_font)
		if line is Label:
			Units.font_css(line,"font_size",font)
		var height := maxf(font,line.get_combined_minimum_size().y*units.y)
		line.position = Vector2(0,top)/units
		line.size = Vector2(title_width,height)/units
		if line is Label: CoverTypography.project_line_layers(safe_ui_root,line,font,units)
		top += height+gap
	top = 0.0
	for button: Button in buttons.values():
		var height := maxf(float(compact.tap_target),button.get_combined_minimum_size().y*units.y)
		button.position = Vector2(available.size.x-menu_width,top)/units
		button.size = Vector2(menu_width,height)/units
		button.pivot_offset = button.size*0.5
		top += height+gap
	var notice_height: float = status.get_combined_minimum_size().y
	status.position = Vector2(0,safe_ui_root.size.y-notice_height)
	status.size = Vector2(safe_ui_root.size.x,notice_height)

func _on_client_resized() -> void:
	_layout.call_deferred()

func native_point(point: Vector2, native_size: Array, source_crop: Array) -> Vector2:
	var crop: Array = source_crop if not source_crop.is_empty() else [0,0,native_size[0],native_size[1]]
	var background := (point-Vector2(crop[0],crop[1]))/Vector2(crop[2]-crop[0],crop[3]-crop[1])*Vector2(config.geometry.background_size[0],config.geometry.background_size[1])
	var logical := Geometry.logical_point(background,config.geometry,config.canvas)
	return art_root.position+logical*art_root.scale

func native_scale(native_size: Array, source_crop: Array) -> float:
	return native_point(Vector2.RIGHT,native_size,source_crop).x-native_point(Vector2.ZERO,native_size,source_crop).x

func finish_entry(result: Dictionary, is_new: bool, command_id: String) -> void:
	if not result.get("success",false) or entering: return
	entering = true
	safe_ui_root.hide()
	new_panel.hide()
	if is_instance_valid(credits_panel): credits_panel.hide()
	if is_instance_valid(credits_modal): credits_modal.hide()
	for button: Button in buttons.values(): button.disabled = true
	var had_title := visible and art_root.visible
	show()
	host.set_title_blocking(true)
	if had_title:
		var reduced: bool = is_instance_valid(_wind) and _wind.reduced_motion == true
		var seconds := float(config.motion.reduced_fade_seconds if reduced else config.motion.zoom_seconds)
		var factor := float(config.motion.reduced_zoom_scale if reduced else config.motion.zoom_scale)
		var door: Array = config.geometry.door_center
		var center := Geometry.logical_point(Vector2(door[0],door[1]),config.geometry,config.canvas)
		art_root.pivot_offset = center
		transition = create_tween()
		transition.tween_property(art_root,"scale",art_root.scale*factor,seconds)
		transition.parallel().tween_property(art_root,"modulate:a",0.0,float(config.motion.reduced_fade_seconds if reduced else config.motion.fade_seconds))
		await transition.finished
	if not result.get("replayed",false):
		if not host.play_title_entry_cue(command_id): status.text = str(config.copy.entry_audio_missing)
	art_root.hide()
	safe_ui_root.hide()
	if is_instance_valid(motion_controller): motion_controller.set_active(false)
	if is_instance_valid(_leaves): _leaves.emitting = false
	if is_new:
		# This getter is read only after Main's successful awaited save result.
		var public: Dictionary = GameState.story_view() if GameState.has_method("story_view") else {}
		var first: Array = public.get("notes",[]).filter(func(row: Dictionary) -> bool: return row.get("page_number") == 1 and row.get("unlocked",false) and row.get("text") is String)
		if not first.is_empty():
			opening_notes.set_view(public,str(GameState.player_snapshot().get("save_id","")))
			opening_notes.select_page(str(first[0].id))
			awaiting_note = true
			notes_panel.present()
			opening_notes.body.grab_focus()
			return
		host.show_notice(str(config.copy.notes_unavailable))
	_close_opening()

func _close_opening() -> void:
	if not entering: return
	awaiting_note = false
	notes_panel.hide()
	entering = false
	hide()
	host.set_title_blocking(false)
	entry_closed.emit()

func dismiss_direct() -> void:
	if transition != null and transition.is_running(): transition.kill()
	for modal: ModalPanel in [new_panel,credits_modal,notes_panel]:
		if is_instance_valid(modal): modal.hide()
	if is_instance_valid(credits_panel): credits_panel.hide()
	entering = false
	awaiting_note = false
	if is_instance_valid(motion_controller): motion_controller.set_active(false)
	if is_instance_valid(_leaves): _leaves.emitting = false
	hide()

func shutdown_async() -> bool:
	set_process(false)
	if transition != null and transition.is_running(): transition.kill()
	if light_tween != null and light_tween.is_running(): light_tween.kill()
	if is_instance_valid(_leaves): _leaves.emitting = false
	if is_instance_valid(motion_controller): return await motion_controller.shutdown_async()
	return true

func _exit_tree() -> void:
	if transition != null and transition.is_running(): transition.kill()
	if light_tween != null and light_tween.is_running(): light_tween.kill()
	for modal: ModalPanel in [new_panel,credits_modal,notes_panel]:
		if is_instance_valid(modal): modal.queue_free()
