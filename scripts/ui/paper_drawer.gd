class_name PaperDrawer
extends Control
const Units = preload("res://scripts/ui/ui_units.gd")
signal input_overlay_changed
## Reversible presentation only. Never writes gameplay state.
const UI = preload("res://scripts/ui/ui_kit.gd")
const Shell = preload("res://scripts/ui/shell_config.gd")
const ResponsiveConfig = preload("res://scripts/ui/responsive_config.gd")
const ViewportMetrics = preload("res://scripts/ui/viewport_metrics.gd")
const ResponsiveLayout = preload("res://scripts/ui/responsive_layout.gd")
const Materials = preload("res://scripts/ui/panel_materials.gd")
const NotebookPages = preload("res://scripts/ui/notebook_pages.gd")

class ClothBookmarkStyle extends StyleBox:
	## Woven decoration only. The Button owns its text, focus and pointer target.
	var settings: Dictionary = {}
	var phase := "normal"
	var unit_scale := Vector2.ONE
	func configure(value: Dictionary, state: String) -> void:
		settings = value
		phase = state
		content_margin_left = float(settings.padding[0])
		content_margin_right = float(settings.padding[0])
		content_margin_top = float(settings.padding[1])
		content_margin_bottom = float(settings.padding[1])
	func _draw(item: RID, rect: Rect2) -> void:
		RenderingServer.canvas_item_add_set_transform(item,Transform2D(0.0,unit_scale,0.0,Vector2.ZERO))
		_draw_design(item,Rect2(rect.position/unit_scale,rect.size/unit_scale))
		RenderingServer.canvas_item_add_set_transform(item,Transform2D.IDENTITY)
	func _draw_design(item: RID, rect: Rect2) -> void:
		if settings.is_empty(): return
		var outline := PackedVector2Array()
		for point: Array in settings.outline:
			outline.append(rect.position+Vector2(point[0],point[1])*rect.size)
		if phase != "focus":
			RenderingServer.canvas_item_add_polygon(item,outline,PackedColorArray([Color(settings.fills[phase])]))
		outline.append(outline[0])
		RenderingServer.canvas_item_add_polyline(item,outline,PackedColorArray([Color(settings.seam_color if phase == "focus" else settings.edge_color)]),float(settings.edge_width),true)
		if phase == "focus": return
		var start := rect.position+Vector2(float(settings.notch_width),0)
		var cursor: float = start.x
		while cursor < rect.end.x:
			RenderingServer.canvas_item_add_line(item,Vector2(cursor,start.y),Vector2(cursor,rect.end.y),Color(settings.weave_color),float(settings.weave_width),true)
			cursor += float(settings.weave_spacing)
		cursor = start.y
		while cursor < rect.end.y:
			RenderingServer.canvas_item_add_line(item,Vector2(start.x,cursor),Vector2(rect.end.x,cursor),Color(settings.weave_color),float(settings.weave_width),true)
			cursor += float(settings.weave_spacing)
		var inset: float = float(settings.seam_inset)
		for y: float in [rect.position.y+inset,rect.end.y-inset]:
			cursor = start.x+inset
			while cursor < rect.end.x-inset:
				RenderingServer.canvas_item_add_line(item,Vector2(cursor,y),Vector2(minf(cursor+float(settings.seam_dash),rect.end.x-inset),y),Color(settings.seam_color),float(settings.seam_width),true)
				cursor += float(settings.seam_dash)+float(settings.seam_gap)

var content: VBoxContainer
var right_content: VBoxContainer
var notebook_pages: Control
var panel: PanelContainer
var compact_close: Button
var bookmark: Button
var expanded := false
var slide: Tween
var config: Dictionary
var responsive_config: Dictionary = {}
var backdrop: ColorRect
var notification_panel: PanelContainer
var notification_label: Label
var notification_dot: Panel
var notification_fade: Tween
var notification_obstacle: Control
var _content_order: Array[Node] = []

static func _number(value: Variant, low: float, high: float) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value >= low and value <= high

static func _pair(value: Variant, low: float, high: float) -> bool:
	return value is Array and value.size() == 2 and value.all(func(n: Variant) -> bool: return _number(n,low,high))

static func _color(value: Variant) -> bool:
	return value is String and value.begins_with("#") and value.length() in [7,9] and Color.html_is_valid(value)

static func config_valid(data: Dictionary) -> bool:
	if not Shell.config_valid(data) or not _number(data.drawer_seconds,0.01,0.2): return false
	if not _number(data.feedback.get("reserved_height"),0,256): return false
	var bookmark_settings: Variant = data.get("drawer_bookmark")
	if not bookmark_settings is Dictionary: return false
	for key: String in ["label","tooltip"]:
		if not bookmark_settings.get(key) is String or bookmark_settings[key].strip_edges().is_empty(): return false
	if not _pair(bookmark_settings.get("size"),1,512) or not _pair(bookmark_settings.get("padding"),0,128): return false
	if not _number(bookmark_settings.get("top"),data.top_height,4096) or not _number(bookmark_settings.get("font_size"),16,64): return false
	for key: String in ["edge_width","weave_spacing","weave_width","seam_inset","seam_dash","seam_gap","seam_width","notch_width"]:
		if not _number(bookmark_settings.get(key),0.1,128): return false
	for key: String in ["ink_color","edge_color","weave_color","seam_color"]:
		if not _color(bookmark_settings.get(key)): return false
	var fills: Variant = bookmark_settings.get("fills")
	if not fills is Dictionary or fills.size() != 4: return false
	for key: String in ["normal","hover","pressed","disabled"]:
		if not _color(fills.get(key)): return false
	var outline: Variant = bookmark_settings.get("outline")
	if not outline is Array or outline.size() < 3 or not outline.all(func(point: Variant) -> bool: return _pair(point,0,1)): return false
	var notification: Variant = data.get("drawer_notification")
	if not notification is Dictionary: return false
	for key: String in ["seconds","fade_seconds","width","gap","dot_size"]:
		if not _number(notification.get(key),0.01,4096): return false
	if notification.fade_seconds > notification.seconds: return false
	if not _number(notification.get("font_size"),16,64) or not _pair(notification.get("padding"),0,128) or not _pair(notification.get("dot_offset"),0,128) or not _color(notification.get("dot_color")): return false
	for key: String in ["new_letter","day_complete"]:
		if not notification.get(key) is String or notification[key].strip_edges().is_empty(): return false
	return true

func _ready() -> void:
	config = Shell.load_config()
	if not config_valid(config):
		push_error("Invalid paper drawer presentation settings")
		return
	responsive_config = ResponsiveConfig.load_config()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	backdrop = ColorRect.new()
	backdrop.name = "DrawerBackdrop"
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	backdrop.color = Materials.backdrop_color()
	backdrop.set_meta("material_drawer_backdrop",true)
	backdrop.gui_input.connect(func(event: InputEvent):
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			set_expanded(false,false)
			accept_event())
	add_child(backdrop)
	backdrop.hide()
	panel = UI.panel("notebook")
	panel.name = "PaperPanel"
	add_child(panel)
	var pages := NotebookPages.new()
	pages.name = "DrawerNotebookPages"
	panel.add_child(pages)
	notebook_pages = pages
	# Keep this exact VBox instance usable by the existing front/shop builders.
	content = pages.left
	right_content = pages.right
	bookmark = UI.button(str(config.drawer_bookmark.label), func(): set_expanded(not expanded))
	bookmark.name = "DrawerBookmark"
	bookmark.tooltip_text = str(config.drawer_bookmark.tooltip)
	bookmark.custom_minimum_size = Vector2(config.drawer_bookmark.size[0],config.drawer_bookmark.size[1])
	Units.font(bookmark,"font_size",int(config.drawer_bookmark.font_size))
	bookmark.set_meta("material_fixed_layout",true)
	bookmark.set_meta("material_role","cloth_bookmark")
	for state: String in ["normal","hover","pressed","disabled","focus"]:
		var cloth := ClothBookmarkStyle.new()
		cloth.configure(config.drawer_bookmark,state)
		bookmark.add_theme_stylebox_override(state,cloth)
	for slot: String in ["font_color","font_hover_color","font_pressed_color","font_focus_color","font_disabled_color"]:
		bookmark.add_theme_color_override(slot,Color(config.drawer_bookmark.ink_color))
	add_child(bookmark)
	compact_close = UI.button(str(responsive_config.compact.copy.close),func(): set_expanded(false,false))
	compact_close.name = "CompactDrawerClose"
	compact_close.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	compact_close.hide()
	add_child(compact_close)
	_build_notification()
	resized.connect(_layout)
	get_tree().root.size_changed.connect(_on_client_resized)
	_layout()

func _build_notification() -> void:
	var settings: Dictionary = config.drawer_notification
	notification_panel = UI.panel("smalltag")
	notification_panel.name = "DrawerNotification"
	notification_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	notification_panel.set_meta("material_fixed_layout",true)
	var paper: StyleBox = notification_panel.get_theme_stylebox("panel").duplicate()
	paper.content_margin_left = float(settings.padding[0])
	paper.content_margin_right = float(settings.padding[0])
	paper.content_margin_top = float(settings.padding[1])
	paper.content_margin_bottom = float(settings.padding[1])
	notification_panel.add_theme_stylebox_override("panel",paper)
	add_child(notification_panel)
	notification_label = UI.label("",int(settings.font_size))
	notification_label.name = "DrawerNotificationText"
	notification_panel.add_child(notification_label)
	notification_panel.hide()
	notification_dot = Panel.new()
	notification_dot.name = "DrawerNotificationDot"
	notification_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var dot := StyleBoxFlat.new()
	dot.bg_color = Color(settings.dot_color)
	dot.set_corner_radius_all(ceili(float(settings.dot_size)*0.5))
	notification_dot.add_theme_stylebox_override("panel",dot)
	add_child(notification_dot)
	notification_dot.hide()

func set_notification(text: String) -> void:
	if text.strip_edges().is_empty():
		clear_notification()
		return
	if not is_instance_valid(notification_panel): return
	if notification_fade != null and notification_fade.is_valid(): notification_fade.kill()
	notification_label.text = text
	notification_panel.modulate.a = 1.0
	notification_panel.show()
	notification_dot.show()
	_layout()
	var fade := float(config.drawer_notification.fade_seconds)
	notification_fade = create_tween().set_ignore_time_scale(true)
	notification_fade.tween_interval(float(config.drawer_notification.seconds)-fade)
	notification_fade.tween_property(notification_panel,"modulate:a",0.0,fade)
	notification_fade.tween_callback(notification_panel.hide)

func clear_notification() -> void:
	if notification_fade != null and notification_fade.is_valid(): notification_fade.kill()
	notification_fade = null
	if is_instance_valid(notification_panel): notification_panel.hide()
	if is_instance_valid(notification_dot): notification_dot.hide()

func begin_content_update() -> void:
	# Return both pages to the original receiver before a legacy builder clears
	# its children. References, signals, action callbacks and group nodes survive.
	if not is_instance_valid(content) or not is_instance_valid(right_content): return
	var current: Array[Node] = []
	current.append_array(content.get_children())
	current.append_array(right_content.get_children())
	var ordered: Array[Node] = []
	for child: Node in _content_order:
		if is_instance_valid(child) and child in current: ordered.append(child)
	for child: Node in current:
		if child not in ordered: ordered.append(child)
	for index: int in range(ordered.size()):
		var child: Node = ordered[index]
		if child.get_parent() != content: child.reparent(content,false)
		content.move_child(child,index)
	_content_order = ordered

func balance_content_pages() -> void:
	if not is_instance_valid(content) or not is_instance_valid(right_content): return
	begin_content_update()
	var rows: Array[Node] = content.get_children()
	_content_order = rows.duplicate()
	var material: Dictionary = Materials.load_config()
	if material.is_empty(): return
	# Preserve reading order and complete logical groups. Split at the nearest
	# visible half-height boundary; no child or title spans the notebook spine.
	var gap: float = float(content.get_theme_constant("separation"))
	var total := 0.0
	var visible_count := 0
	for child: Node in rows:
		if child is Control and child.visible:
			total += child.get_combined_minimum_size().y+gap
			visible_count += 1
	var split := rows.size()
	var used := 0.0
	var passed := 0
	var best_distance := INF
	for index: int in range(rows.size()):
		var child: Node = rows[index]
		if child is Control and child.visible:
			used += child.get_combined_minimum_size().y+gap
			passed += 1
			var distance: float = absf(used-total*0.5)
			if passed < visible_count and distance < best_distance:
				best_distance = distance
				split = index+1
	for index: int in range(split,rows.size()): rows[index].reparent(right_content,false)
	if content.has_theme_constant_override("separation"):
		var source: Dictionary = content.get_meta(Units.CONSTANT_SOURCES,{}).get("separation",{})
		if not source.is_empty(): Units.constant(right_content,"separation",float(source.value),int(source.axis))
	panel.set_meta("material_content_order",rows.map(func(child: Node) -> String: return str(child.name)))
	panel.set_meta("material_content_split",split)
	_layout.call_deferred()

func set_expanded(value: bool, animate: bool = true) -> void:
	expanded = value
	if not is_instance_valid(panel) or config.is_empty(): return
	if expanded:
		clear_notification()
		panel.show()
	if slide != null and slide.is_valid():
		slide.kill()
	var metrics: Dictionary = ViewportMetrics.measure(self)
	if not ViewportMetrics.valid(metrics): return
	var previous_panel: Vector2 = panel.position
	_layout()
	if not animate or metrics.get("compact",false): return
	var target_panel: Vector2 = panel.position
	panel.show()
	panel.position = previous_panel
	slide = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	slide.tween_property(panel,"position",target_panel,config.drawer_seconds)
	slide.finished.connect(func(): panel.visible = expanded)

func _layout() -> void:
	if not is_instance_valid(panel) or config.is_empty(): return
	var metrics := ViewportMetrics.measure(self)
	if responsive_config.is_empty() or not ViewportMetrics.valid(metrics): return
	if slide != null and slide.is_running(): slide.kill()
	Units.ensure_tree(self)
	var material := Materials.load_config()
	var client: Vector2 = metrics.visible_css
	var margin := Units.css(self,float(responsive_config.safe_margin))
	var preferred := Units.css_vector(self,NotebookPages.preferred_book_size())
	var header := Units.css(self,float(config.top_height))
	var dock := Units.css(self,float(config.dock_height))
	var main := get_tree().root.get_node_or_null("Main")
	if is_instance_valid(main):
		if is_instance_valid(main.shell_header): header = ViewportMetrics.css_rect(main.shell_header,metrics).end.y
		if is_instance_valid(main.shell_dock): dock = client.y-ViewportMetrics.css_rect(main.shell_dock,metrics).position.y
	if material.is_empty():
		preferred = Vector2(Units.css(self,float(config.drawer_width)),client.y)
		begin_content_update()
		notebook_pages.right_scroll.hide()
	else: notebook_pages.right_scroll.show()
	Units.minimum(notebook_pages,Vector2.ZERO)
	var width := minf(preferred.x,client.x-margin*2.0)
	var safe_height := maxf(1,client.y-header-dock-margin*2.0)
	var height := minf(preferred.y,safe_height)
	var top := header+margin
	var left := client.x-width-(0.0 if metrics.short else margin) if expanded else client.x
	var compact: bool = bool(metrics.compact)
	var available := Rect2(Vector2(left,top),Vector2(width,height))
	if compact and expanded: available = Rect2(Vector2.ZERO,client)
	var compact_config: Dictionary = responsive_config.compact
	notebook_pages.top_inset = (float(compact_config.tap_target)+float(compact_config.gap)*2)/metrics.css_per_local_unit.y if compact else 0.0
	notebook_pages.call_deferred("_layout_pages")
	ResponsiveLayout.apply(panel,ResponsiveLayout.fit_minimum(available.size,available,metrics,Vector2(0.5,0.5),true))
	if material.is_empty():
		notebook_pages.left_scroll.position = Vector2.ZERO
		notebook_pages.left_scroll.size = panel.size
	panel.set_meta("material_fixed_layout",true)
	panel.set_meta("material_content_rects",Materials.content_rects(panel.size,"notebook",Units.vector(self,Vector2.ONE)))
	panel.set_meta("material_effective_css_scale",panel.get_global_transform_with_canvas().get_scale()*metrics.css_per_local_unit)
	panel.z_index = int(responsive_config.title_z)-1 if compact else int(responsive_config.overlay_z)+1
	panel.visible = expanded
	var backdrop_box := Rect2(Vector2.ZERO,client) if compact else Rect2(Vector2(0,header),Vector2(client.x,maxf(1,client.y-header-dock)))
	ResponsiveLayout.apply(backdrop,ResponsiveLayout.fit_minimum(backdrop_box.size,backdrop_box,metrics))
	backdrop.z_index = int(responsive_config.overlay_z)
	backdrop.visible = expanded
	var toggle_size := Units.css_vector(self,Vector2(config.drawer_bookmark.size[0],config.drawer_bookmark.size[1])).max(bookmark.get_combined_minimum_size()*metrics.css_per_local_unit)
	var toggle_top := clampf(Units.css(self,float(config.drawer_bookmark.top)),header,maxf(header,client.y-dock-toggle_size.y))
	var edge_inset := Units.css(self,float(config.drawer_bookmark.edge_width))
	var toggle_box := Rect2(Vector2(maxf(0,client.x-toggle_size.x-edge_inset),toggle_top),toggle_size)
	ResponsiveLayout.apply(bookmark,ResponsiveLayout.fit_minimum(toggle_size,toggle_box,metrics))
	bookmark.z_index = int(responsive_config.overlay_z)+2
	bookmark.visible = not (compact and expanded)
	compact_close.visible = compact and expanded
	if compact_close.visible:
		var gap := float(compact_config.gap)
		var close_size: Vector2 = (compact_close.get_combined_minimum_size()*metrics.css_per_local_unit).max(Vector2.ONE*float(compact_config.tap_target))
		var reserved: Vector2 = metrics.top_right_control
		var left_edge := client.x-close_size.x-float(responsive_config.safe_margin)
		var origin := Vector2(left_edge-reserved.x,gap) if left_edge-reserved.x >= gap else Vector2(left_edge,gap+reserved.y)
		var close_box := Rect2(origin,close_size)
		ResponsiveLayout.apply(compact_close,ResponsiveLayout.fit_minimum(close_size,close_box,metrics))
		compact_close.z_index = int(responsive_config.title_z)
	_layout_notification(metrics,toggle_box,header,client.y-dock)
	input_overlay_changed.emit()

func _layout_notification(metrics: Dictionary, toggle_box: Rect2, header_bottom: float, dock_top: float) -> void:
	if not is_instance_valid(notification_panel): return
	var settings: Dictionary = config.drawer_notification
	var margin := Units.css(self,float(responsive_config.safe_margin))
	var gap := Units.css(self,float(settings.gap))
	var width := minf(Units.css(self,float(settings.width)),maxf(1,toggle_box.position.x-margin-gap))
	var padding := Units.css_vector(self,Vector2(settings.padding[0],settings.padding[1]))
	var text_width := maxf(1,(width-padding.x*2.0)/metrics.css_per_local_unit.x)
	var font: Font = notification_label.get_theme_font("font")
	var height: float = font.get_multiline_string_size(notification_label.text,HORIZONTAL_ALIGNMENT_LEFT,text_width,notification_label.get_theme_font_size("font_size")).y*metrics.css_per_local_unit.y+padding.y*2.0
	var top := header_bottom+gap
	var bottom := maxf(top,dock_top-gap-height)
	var note_box := Rect2(Vector2(toggle_box.position.x-gap-width,clampf(toggle_box.position.y,top,bottom)),Vector2(width,maxf(1,height)))
	if is_instance_valid(notification_obstacle):
		var obstacle := ViewportMetrics.css_rect(notification_obstacle,metrics).grow(gap)
		if note_box.intersects(obstacle):
			var above := obstacle.position.y-note_box.size.y
			var below := obstacle.end.y
			if above >= top and (below > bottom or note_box.position.y-above <= below-note_box.position.y):
				note_box.position.y = above
			elif below <= bottom:
				note_box.position.y = below
			elif obstacle.position.x-note_box.size.x >= margin:
				note_box.position.x = obstacle.position.x-note_box.size.x
	ResponsiveLayout.apply(notification_panel,ResponsiveLayout.fit_minimum(note_box.size,note_box,metrics))
	notification_panel.z_index = bookmark.z_index
	var dot_size := Vector2.ONE*Units.css(self,float(settings.dot_size))
	var dot_box := Rect2(toggle_box.position+Units.css_vector(self,Vector2(settings.dot_offset[0],settings.dot_offset[1])),dot_size)
	ResponsiveLayout.apply(notification_dot,ResponsiveLayout.fit_minimum(dot_size,dot_box,metrics))
	notification_dot.z_index = bookmark.z_index+1

func input_overlay_open() -> bool:
	return is_visible_in_tree() and expanded and is_instance_valid(panel) and panel.visible

func _on_client_resized() -> void:
	_layout.call_deferred()

func consume_drawer_event(event: InputEventMouseButton) -> bool:
	var metrics: Dictionary = ViewportMetrics.measure(self)
	if not is_visible_in_tree() or not expanded or not ViewportMetrics.valid(metrics) or not event.pressed: return false
	var point: Vector2 = event.position*metrics.css_per_local_unit
	if point.y < Units.css(self,float(config.top_height)) or point.y >= float(metrics.visible_css.y)-Units.css(self,float(config.dock_height)): return false
	if ViewportMetrics.css_rect(panel,metrics).has_point(point) or ViewportMetrics.css_rect(bookmark,metrics).has_point(point): return false
	if event.button_index == MOUSE_BUTTON_LEFT: set_expanded(false,false)
	return true
