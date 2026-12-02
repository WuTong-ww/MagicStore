extends SceneTree
const UITeardown = preload("res://tests/ui_teardown.gd")
const ItemArt = preload("res://scripts/shop/item_visual.gd")
const ContentUI = preload("res://scripts/shop/content_ui.gd")
const ModalPanel = preload("res://scripts/ui/modal_panel.gd")
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
## Seven destinations and the integrated A panel. Real rendering is optional;
## headless layout results are never described as visual acceptance.

const DESTINATIONS := ["exterior", "front", "consultation", "inventory", "workshop", "market", "gathering"]
const CAPTURE_DIR := "res://.tools/c-ui-captures"
var game: Node
var main: Control
var checks := 0
var failures := 0
var captures := 0
var capture_dimensions := Vector2i.ZERO

func _initialize() -> void:
	call_deferred("run")

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error("C UI FAIL: " + label)

func settle() -> void:
	for frame in range(12):
		await process_frame

func open_scene_notebook() -> void:
	# Exercise and capture the actual book contents after explicitly opening it.
	for path: String in ["FrontDrawer","SceneControls"]:
		var drawer: Control = main.screen.get_node_or_null(path)
		if drawer != null:
			drawer.set_expanded(true,false)
			await settle()
			return

func resize_viewport(dimensions: Vector2i) -> void:
	var graphical := DisplayServer.get_name() != "headless"
	if graphical:
		root.mode = Window.MODE_WINDOWED
		root.borderless = true
		root.unresizable = false
		root.unfocusable = true
		root.mouse_passthrough = true
		root.position = Vector2i.ZERO
	root.min_size = Vector2i.ZERO
	root.max_size = Vector2i.ZERO
	capture_dimensions = dimensions
	root.size = dimensions
	root.content_scale_size = dimensions
	if graphical:
		var deadline := Time.get_ticks_msec()+3000
		var window_id := root.get_window_id()
		while (root.size != dimensions or DisplayServer.window_get_size(window_id) != dimensions) and Time.get_ticks_msec() < deadline:
			DisplayServer.window_set_size(dimensions,window_id)
			await process_frame
		# Freeze desktop resizing after Windows acknowledges the capture extent.
		root.unresizable = true
		await process_frame

func run() -> void:
	game = root.get_node("GameState")
	# This fixture retains the pre-loop reception and transaction contract.
	game.daily_loop_config.enabled = false
	root.get_node("SaveService").base_dir = "res://.tools/c-ui-test-saves/" + game.make_id("run")
	await resize_viewport(Vector2i(1280,720))
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)
	await settle()
	var created: Dictionary = await main.run_action("new_game", {"name": "经营场景图形验收"})
	check(created.get("success", false), "create isolated save from UI")
	await settle()
	check(not main.save_window.visible, "save picker closes after creation")
	check(not main.people_window.visible, "people window starts hidden and never masks page navigation")
	check(find_control(main, func(node: Node) -> bool: return node is Button and node.text == "设置") != null, "home header exposes Settings")
	var visuals := check_visual_manifest()
	var clock_before := int(game.state.clock_minutes)
	for dimensions: Vector2i in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		await resize_viewport(dimensions)
		await settle()
		for page: String in DESTINATIONS:
			main.show_screen(page)
			await settle()
			await open_scene_notebook()
			check(main.current_screen == page and main.screen.is_visible_in_tree(), "destination opens / " + page)
			check_layout(page + str(dimensions.x))
			if page == "consultation":
				await check_consultation_notebook_tabs(page + str(dimensions.x))
			check_public_labels(main.screen, page)
			if page in ["inventory", "workshop", "market", "gathering"]:
				check(find_control(main.screen, func(node: Node) -> bool: return node is ScrollContainer) != null, page + " supports content scrolling")
				check_shop_typography(main.screen, page)
			await capture(page + "-" + str(dimensions.x))
		main.open_people()
		await settle()
		check(main.people_window.visible and main.people_panel.queue.item_count > 0, "integrated A queue is available")
		var metrics := Metrics.measure(main)
		var canvas := Rect2(Vector2.ZERO,metrics.visible_css).grow(1)
		check(canvas.encloses(Metrics.css_rect(main.people_window,metrics)), "people modal fits target resolution")
		check_public_labels(main.people_panel, "people")
		await capture("people-" + str(dimensions.x))
		main.people_window.hide()
		main.show_screen("front")
		await settle()
		var settings_button := find_control(main, func(node: Node) -> bool: return node is Button and node.text == "设置") as Button
		check(settings_button != null and not settings_button.disabled, "home settings button is actionable")
		if settings_button != null:
			settings_button.pressed.emit()
		await settle()
		var settings: Control = main._top_modal()
		check(settings != null and settings.name == "NetworkSettings" and settings.visible, "generic API settings open at target resolution")
		if settings != null:
			check(canvas.encloses(Metrics.css_rect(settings,metrics)), "network settings fit the canvas")
			var url := find_control(settings, func(node: Node) -> bool: return node is LineEdit and node.name == "ApiUrl") as LineEdit
			var model := find_control(settings, func(node: Node) -> bool: return node is LineEdit and node.name == "ApiModel") as LineEdit
			var key := find_control(settings, func(node: Node) -> bool: return node is LineEdit and node.name == "ApiKey") as LineEdit
			var apply := find_control(settings, func(node: Node) -> bool: return node is Button and node.text == "应用") as Button
			var offline := find_control(settings, func(node: Node) -> bool: return node is Button and node.text == "使用本地对话") as Button
			check(url != null and url.editable and url.placeholder_text == "http(s)://地址[:端口]/v1", "API URL is editable with a base-version endpoint placeholder")
			check(model != null and model.editable and model.text.is_empty(), "model name is an initially empty editable field")
			check(key != null and key.editable and key.secret and key.text.is_empty(), "API key starts empty and uses masked input")
			check(apply != null and offline != null, "settings expose apply and local dialogue actions")
			await capture("network-" + str(dimensions.x))
			if url != null and model != null and key != null and apply != null and offline != null:
				var before_settings: Dictionary = game.snapshot()
				var old_connection: Dictionary = game.connection_settings()
				url.text = "ftp://example.invalid/v1/chat/completions"
				model.text = "test-model"
				key.text = "test-only-key"
				apply.pressed.emit()
				await settle()
				check(settings.visible and game.connection_settings() == old_connection and game.snapshot() == before_settings, "invalid API protocol is rejected without changing settings or game time")
				url.text = "https://example.invalid/v1/chat/completions"
				model.text = ""
				apply.pressed.emit()
				await settle()
				check(settings.visible and game.connection_settings() == old_connection and game.snapshot() == before_settings, "missing model is rejected without dispatching a request")
				offline.pressed.emit()
				await settle()
				check(game.provider_status().mode == "offline" and game.connection_settings() == {"url":"", "model":"", "key_set":false} and game.snapshot() == before_settings, "local dialogue switch clears process credentials without advancing time")
			else:
				settings.paper_close.pressed.emit()
			await settle()
		await capture_icon_gallery(visuals)
		await check_zero_guest_front(dimensions)
	check(int(game.state.clock_minutes) == clock_before, "navigation, information and rendering never advance game time")
	# Actual A signal -> shared command -> consultation -> return navigation.
	main.open_people()
	await settle()
	var selected: PackedInt32Array = main.people_panel.queue.get_selected_items()
	check(not selected.is_empty(), "can select real queued visitor")
	if not selected.is_empty():
		main.people_panel.start_button.pressed.emit()
		await settle()
		check(main.current_screen == "consultation" and not main.people_window.visible and not game.active_visit().is_empty(), "A reception signal opens B consultation and closes queue")
		var npc_id: String = game.active_visit().npc_id
		check(game.people_view().profiles.has(npc_id), "received NPC enters permitted public profile")
		main.show_screen("workshop")
		await settle()
		await open_scene_notebook()
		var register := find_control(main.screen, func(node: Node) -> bool: return node is Button and node.name == "RegisterDemand_restorative_draught") as Button
		check(register != null and not register.disabled, "workshop exposes customer-demand action")
		if register != null and not register.disabled:
			register.pressed.emit()
			await settle()
			check(not game.shop_view().shop.demands.is_empty(), "workshop demand button reaches shared transaction")
		main.show_screen("front")
		await settle()
		var result: Dictionary = await main.run_action("end_visit")
		check(result.get("success", false) and main.current_screen == "front", "finish reception returns to front")
	main.show_screen("market")
	await settle()
	await open_scene_notebook()
	var buy := find_control(main.screen, func(node: Node) -> bool: return node is Button and node.text == "购买一份") as Button
	check(buy != null and not buy.disabled, "market exposes purchasing action")
	if buy != null and not buy.disabled:
		var before_coins := int(game.state.player.coins)
		buy.pressed.emit()
		await settle()
		check(int(game.state.player.coins) < before_coins and not game.shop_view().shop.ledger.is_empty(), "market button pays and records procurement")
	var sell_tab := find_control(main.screen, func(node: Node) -> bool: return node is Button and node.text == "卖出原料") as Button
	check(sell_tab != null, "market exposes a separate sell-material tab")
	if sell_tab != null:
		sell_tab.pressed.emit()
		await settle()
		var sell_button := find_control(main.screen, func(node: Node) -> bool: return node is Button and node.text == "出售 ×1") as Button
		check(sell_button != null and not sell_button.disabled, "market sell tab enables selling available inventory")
		if sell_button != null and not sell_button.disabled:
			var before_sell := int(game.state.player.coins)
			sell_button.pressed.emit()
			await settle()
			check(int(game.state.player.coins) > before_sell, "market sell action updates shared wallet")
	await capture("market-after-trade-1920")
	main.show_screen("gathering")
	await settle()
	await open_scene_notebook()
	check_gathering_points()
	await capture("gathering-after-trade-1920")
	await check_front_reception()
	print("C UI RESULT: %d checks, %d failures, %d graphical captures; renderer=%s" % [checks, failures, captures, DisplayServer.get_name()])
	await UITeardown.release_audio(main)
	main.queue_free()
	await settle()
	await UITeardown.drain(self)
	quit(1 if failures else 0)

func check_front_reception() -> void:
	# The production front desk also enters the real A queue, never a fixture picker.
	game.daily_loop_config.enabled = false
	var front_created: Dictionary = await main.run_action("new_game", {"name": "前台真实候客入口"})
	check(front_created.get("success",false), "create the fresh front-reception fixture through the shared action")
	check(not game.daily_loop_view().get("enabled",false) and game.active_visit().is_empty() and not game.people_view().get("queue",[]).is_empty(), "front fixture has an unreceived real A guest in legacy reception mode")
	check(main.current_screen == "front", "new-game reception fixture opens the front desk")
	main.show_screen("front")
	await settle()
	await open_scene_notebook()
	var begin := main.screen.get("begin_button") as Button
	check(main.current_screen == "front" and begin != null and not begin.disabled, "production front offers actual queued guest")
	if begin != null and not begin.disabled: begin.pressed.emit()
	await settle()
	check(main.current_screen == "consultation" and not game.active_visit().is_empty() and game.active_visit().has("arrival_id"), "front button starts actual A arrival and B consultation")
	var front_ended: Dictionary = await main.run_action("end_visit")
	check(front_ended.get("success",false) and main.current_screen == "front", "front reception finishes its real shared transaction")
	main.show_screen("front")
	await settle()
	await open_scene_notebook()
	var without_queue: Dictionary = game.snapshot()
	begin = main.screen.get("begin_button") as Button
	check(begin != null and begin.disabled, "front reception disables when no customer is queued")
	if main.screen.has_method("_begin"): await main.screen._begin()
	await settle()
	check(game.snapshot() == without_queue, "empty front cannot bypass A admission")

func check_gathering_points() -> void:
	var sites: Dictionary = game.shop_view().catalog.gather_sites
	var copy: Dictionary = ContentUI.load_config().copy
	for site_id: String in ["riverside","woodland_glade"]:
		var expected: String = String(copy.gather_action).format({"site":sites[site_id].name})
		var gather := find_control(main.screen,func(node: Node) -> bool:
			return node is Button and node.get_meta("action_kind","") == "gather_material" and node.get_meta("action_params",{}).get("site_id","") == site_id) as Button
		check(gather != null and gather.text == expected, "gathering page exposes " + site_id + " point with its actual shared-action target")

func check_zero_guest_front(dimensions: Vector2i) -> void:
	# A render-only fixture leaves the real saved state untouched.
	var original: Dictionary = game.snapshot()
	var day := floori(float(game.state.clock_minutes) / 1440.0) + 1
	game.state.clock_minutes = day * 1440 + 540
	game.state.people.clock = game.state.clock_minutes
	game.state.people.days[str(day)] = {"day": day, "natural_count": 0, "arrival_ids": [], "expected": 0.0, "weather": "rain"}
	for row: Dictionary in game.state.people.arrivals.values():
		if row.state in ["queued", "outside", "appointment_requested"]:
			row.state = "left"
	main.show_screen("front")
	await settle()
	await open_scene_notebook()
	check(main.screen.guest_name.text == "今日零客日", "zero-customer day has a dedicated title")
	check(main.screen.case_label.text.contains("采集") and main.screen.case_label.text.contains("研习") and main.screen.case_label.text.contains("制作"), "zero-customer day gives useful suggestions")
	check(main.screen.quiet_suggestions.visible and main.screen.quiet_suggestions.get_child_count() == 3, "zero-customer suggestions have three destinations")
	check(not main.screen.guest_picker.visible, "zero-customer day hides empty guest dropdown")
	check_layout("zero-guest-front" + str(dimensions.x))
	await capture("zero-guest-front-" + str(dimensions.x))
	game.state = original
	main.show_screen("front")
	await settle()

func check_layout(label: String) -> void:
	check(main.scene_holder.get_global_rect().is_equal_approx(Rect2(Vector2.ZERO,main.size)), label + " scene fills window behind floating chrome")
	check(main.screen.get_combined_minimum_size().y <= main.scene_holder.size.y + 1, label + " destination fits vertical area")
	check(main.screen.get_global_rect().is_equal_approx(main.scene_holder.get_global_rect()), label + " destination covers scene holder")
	check(Rect2(Vector2.ZERO,main.size).encloses(main.resources.get_global_rect()), label + " floating resource text stays inside window")
	check_controls(main.screen, label)

func check_consultation_notebook_tabs(label: String) -> void:
	var tabs: TabContainer = main.screen._material_tabs
	var initial := tabs.current_tab
	main.screen.set_drawer_expanded(true,false)
	for index: int in range(tabs.get_tab_count()):
		tabs.current_tab = index
		await settle()
		var page := tabs.get_tab_control(index)
		check(page.is_visible_in_tree(),label + " notebook tab is visible / " + str(page.name))
		check_controls(page,label)
	tabs.current_tab = initial
	main.screen.set_drawer_expanded(false,false)
	await settle()

func check_controls(node: Node, label: String, scroll_parent: ScrollContainer = null) -> void:
	if node is ScrollContainer:
		scroll_parent = node
		for content: Node in node.get_children():
			# TabContainer assigns a viewport to inactive pages on selection.
			if content is Container and not content is ScrollBar and (node.is_visible_in_tree() or node.size.y > 0):
				check(content.get_combined_minimum_size().x <= node.size.x + 1, label + " scroll content fits width / " + str(node.get_path()) + " content=" + str(content.get_path()) + " minimum=" + str(content.get_combined_minimum_size()) + " viewport=" + str(node.size) + " visible=" + str(node.is_visible_in_tree()))
	if node is BaseButton and node.is_visible_in_tree():
		var rect: Rect2 = node.get_global_rect()
		if scroll_parent == null:
			check(Rect2(Vector2.ZERO, main.size).grow(1).encloses(rect), label + " button fits window / " + node.text)
		else:
			check(rect.position.x >= scroll_parent.get_global_rect().position.x - 1 and rect.end.x <= scroll_parent.get_global_rect().end.x + 1, label + " button fits scroll width / " + node.text)
	for child: Node in node.get_children():
		check_controls(child, label, scroll_parent)

func check_shop_typography(node: Node, page: String) -> void:
	if node is Button and node.is_visible_in_tree():
		check(node.get_theme_font_size("font_size") >= 18, page + " actionable text at least 18px")
	if node is Label and node.is_visible_in_tree():
		check(node.get_theme_font_size("font_size") >= 14, page + " secondary text remains readable")
	for child: Node in node.get_children():
		check_shop_typography(child, page)

func check_public_labels(node: Node, page: String) -> void:
	if (node is Label or node is Button) and node.is_visible_in_tree():
		var visible_text: String = node.text
		check(not visible_text.contains("ledger_") and not visible_text.contains("visit_") and not visible_text.contains("action_") and not visible_text.contains("demand_"), page + " technical identifiers hidden by default")
	for child: Node in node.get_children():
		check_public_labels(child, page)

func find_control(scope: Node, matches: Callable) -> Node:
	if matches.call(scope):
		return scope
	for child: Node in scope.get_children():
		var result := find_control(child, matches)
		if result != null:
			return result
	return null

func find_controls(scope: Node, matches: Callable) -> Array:
	var result: Array = []
	if matches.call(scope):
		result.append(scope)
	for child: Node in scope.get_children():
		result.append_array(find_controls(child, matches))
	return result

func capture(label: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await create_timer(0.25).timeout
	RenderingServer.force_draw()
	DirAccess.make_dir_recursive_absolute(CAPTURE_DIR)
	var picture: Image = root.get_texture().get_image()
	var expected := root.size == capture_dimensions and picture.get_size() == capture_dimensions
	check(expected,"capture uses the requested physical viewport / "+label+" requested="+str(capture_dimensions)+" root="+str(root.size)+" actual="+str(picture.get_size()))
	if not expected: return
	check(picture.save_png(CAPTURE_DIR + "/" + label + ".png") == OK, "save capture " + label)
	captures += 1

func check_visual_manifest() -> Dictionary:
	var parser := JSON.new()
	check(parser.parse(FileAccess.get_file_as_string("res://data/shop/visuals.json")) == OK and parser.data is Dictionary, "C7 material manifest parses")
	if not parser.data is Dictionary:
		return {}
	var manifest: Dictionary = parser.data
	var valid := ItemArt.config_valid(manifest,true)
	check(valid,"C7 selected item configuration validates actual files, alpha support and provenance")
	if not valid:
		return {}
	var independent: bool = manifest.selected_version == 3
	check(independent or manifest.get("grid") == 3 and manifest.get("selected_version") == 2,"C7 artwork uses supported independent PNG or legacy 3x3 format")
	var view: Dictionary = game.shop_view()
	var cells := {}
	for item_id: String in view.catalog.items:
		var item: Dictionary = view.catalog.items[item_id]
		check(manifest.get("items", {}).has(item.get("visual_key")), "C7 catalog visual key maps material / " + item_id)
	for recipe: Dictionary in view.catalog.recipes.values():
		check(manifest.get("items", {}).has(recipe.output), "C7 recipe output maps inventory image")
	for item_id: String in ["bookmark", "silver_leaf"]:
		check(manifest.get("items", {}).has(item_id), "C7 existing payment and gift keep images / " + item_id)
	check(manifest.get("items", {}).size() == view.catalog.items.size() + ItemArt.load_settings().legacy_names.size(), "C7 all current catalog and retained legacy IDs mapped exactly once")
	for item_id: String in manifest.get("items", {}):
		var visual: Dictionary = manifest.items[item_id]
		check(visual.get("item_id") == item_id and visual.get("version") == manifest.selected_version and not str(visual.get("source", "")).is_empty(), "C7 image records item identity, source and version")
		check(FileAccess.file_exists(visual.get("reference", "")), "C7 original reference is retained")
		if independent:
			var icon_path: String = visual.get("icon_path",visual.get("icon_64",""))
			check(ResourceLoader.exists(visual.path) and ResourceLoader.exists(icon_path),"C7 independent large and small PNGs are imported resources / "+item_id)
			var large: Texture2D = ItemArt.texture_for(manifest,item_id,false)
			var small: Texture2D = ItemArt.texture_for(manifest,item_id,true)
			var settings := ItemArt.load_settings()
			check(large != null and not large is AtlasTexture and large.get_size() == Vector2(settings.large_size[0],settings.large_size[1]),"C7 cabinet uses a complete independent 256px file / "+item_id)
			check(small != null and not small is AtlasTexture and small.get_size() == Vector2(settings.small_size[0],settings.small_size[1]),"C7 lists use the derived independent 64px file / "+item_id)
			check(FileAccess.get_sha256(visual.path).to_lower() == visual.sha256.to_lower() and FileAccess.get_sha256(icon_path).to_lower() == visual.icon_sha256.to_lower(),"C7 both independent images match recorded SHA256 / "+item_id)
			continue
		check(ResourceLoader.exists(visual.get("asset", "")), "C7 atlas loads as imported resource")
		if not ResourceLoader.exists(visual.get("asset", "")):
			continue
		var texture := load(visual.asset) as Texture2D
		check(texture != null and texture.get_width() > 0 and texture.get_height() > 0, "C7 atlas has valid dimensions")
		var index := int(visual.get("cell", -1))
		check(index >= 0 and index < 9 and not cells.has(index), "C7 atlas cells are unique and within bounds")
		cells[index] = true
		if texture != null:
			var cell_size := texture.get_size() / 3.0
			var region := Rect2(Vector2(index % 3, index / 3) * cell_size, cell_size)
			check(Rect2(Vector2.ZERO, texture.get_size()).encloses(region), "C7 texture region stays inside atlas")
	if not independent and manifest.items.size() > 0:
		var first: Dictionary = manifest.items.values()[0]
		check(FileAccess.get_sha256(first.asset).to_upper() == str(manifest.get("sha256", "")).to_upper(), "C7 selected atlas matches recorded SHA256")
	return manifest

func capture_icon_gallery(manifest: Dictionary) -> void:
	if manifest.is_empty():
		return
	var gallery: Dictionary = ItemArt.load_settings().gallery
	var ids: Array = manifest.items.keys()
	var page_size := int(gallery.comparison_page_items["64"])
	var pages := ceili(float(ids.size())/float(page_size))
	var covered: Array = []
	for index: int in range(pages):
		var selected: Array = ids.slice(index*page_size,(index+1)*page_size)
		covered.append_array(selected)
		await capture_icon_gallery_page(manifest,selected,index+1,pages)
	check(covered == ids,"C7 every inventory image is shown exactly once across gallery pages")

func capture_icon_gallery_page(manifest: Dictionary, ids: Array, page_number: int, pages: int) -> void:
	var panel := ModalPanel.new()
	var presentation := ItemArt.load_settings()
	var gallery: Dictionary = presentation.gallery
	panel.title = gallery.title + " · " + (gallery.comparison_page_title % [page_number,pages])
	panel.theme = load("res://themes/paper.tres")
	root.add_child(panel)
	# Keep the art fixture in unscaled root units so every 64px texture is
	# compared at its native size. Reserve header space outside the gallery.
	var available_size := Vector2(gallery.size[0],gallery.size[1])
	panel.size = available_size
	await process_frame
	await process_frame
	panel.size += available_size-panel.content_root.size
	panel.position = (root.get_visible_rect().size-panel.size)*0.5
	var margin := MidnightUI.margin(int(gallery.padding))
	panel.mount(margin)
	var grid := GridContainer.new()
	grid.columns = int(gallery.columns)
	grid.add_theme_constant_override("h_separation",int(gallery.column_gap))
	grid.add_theme_constant_override("v_separation",int(gallery.row_gap))
	margin.add_child(grid)
	var catalog: Dictionary = game.shop_view().catalog.items
	for item_id: String in ids:
		var row := HBoxContainer.new()
		row.custom_minimum_size.x = gallery.cell_width
		grid.add_child(row)
		var icon := ItemArt.icon_control(manifest,item_id,catalog.get(item_id,{}).get("purposes",[]))
		row.add_child(icon)
		var label := MidnightUI.label(ItemArt.name_for(manifest,item_id,catalog))
		label.autowrap_mode = TextServer.AUTOWRAP_OFF
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(label)
	await settle()
	check(panel.get_viewport() == root, "C7 gallery renders on the captured root canvas")
	check(panel.content_root.size.is_equal_approx(available_size), "C7 artwork fixture retains its exact pixel viewport / actual="+str(panel.content_root.size)+" expected="+str(available_size))
	check(grid.get_combined_minimum_size().y <= available_size.y - float(gallery.padding)*2 and grid.get_combined_minimum_size().x <= available_size.x - float(gallery.padding)*2, "C7 each gallery page shows every 64px icon without cropping")
	var icon_size := Vector2(presentation.small_size[0],presentation.small_size[1])
	for row: Node in grid.get_children():
		var picture := find_control(row,func(node: Node) -> bool: return node is TextureRect and node.name == "ItemIcon") as TextureRect
		check(picture != null and picture.texture != null and picture.texture.get_size().is_equal_approx(icon_size), "C7 gallery displays the complete original 64px texture")
		if picture != null:
			check(picture.get_global_rect().size.is_equal_approx(icon_size) and picture.get_global_transform_with_canvas().get_scale().is_equal_approx(Vector2.ONE), "C7 gallery draws every icon at exactly 64px")
			check(panel.content_root.get_global_rect().encloses(picture.get_global_rect()), "C7 complete icon stays inside its gallery viewport")
	await capture("catalog-icons-64px-page-%d-%d" % [page_number,root.size.x])
	panel.queue_free()
	await settle()
