extends SceneTree
## Text and every ancestor retain unit transforms while CSS geometry changes.
const TITLE_PATH := "res://scripts/ui/title_control.gd"
const SceneArt = preload("res://scripts/shop/scene_visual.gd")
const Shelf = preload("res://scripts/shop/shelf_view.gd")
const Teardown = preload("res://tests/ui_teardown.gd")
const Units = preload("res://scripts/ui/ui_units.gd")
const ModalPanel = preload("res://scripts/ui/modal_panel.gd")
var checks := 0
var failures := 0

class TitleHost extends Control:
	func make_modal(node_name: String, heading: String, design: Vector2, role: String = "dialogue") -> ModalPanel:
		var modal := ModalPanel.new()
		modal.name = node_name
		modal.title = heading
		modal.design_size = design
		modal.paper_role = role
		modal.hide()
		add_child(modal)
		return modal

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("CRISP TITLE SHELF FAIL: "+message)

func settle() -> void:
	for frame: int in range(12): await process_frame

func unit_text_tree(host: Node, context: String) -> void:
	var broken: Array[String] = []
	for node: Node in host.find_children("*","Control",true,false):
		if not (node is Label or node is RichTextLabel or node is Button or node is LineEdit): continue
		if not node.get_global_transform_with_canvas().get_scale().is_equal_approx(Vector2.ONE): broken.append(str(node.name))
		var ancestor: Node = node
		while ancestor is CanvasItem:
			if ancestor is Control or ancestor is Node2D:
				if ancestor.scale.distance_to(Vector2.ONE) > 0.001: broken.append(str(ancestor.name))
			ancestor = ancestor.get_parent()
	check(broken.is_empty(),context+" keeps all text transforms and ancestors at one / "+str(broken.slice(0,8)))

func run() -> void:
	root.get_node("GameState").configure_api("","","")
	root.get_node("GameState").set_people_generation_options(false)
	root.get_node("SaveService").base_dir = "res://.tools/crisp-title-shelf/saves"
	var before: Dictionary = root.get_node("GameState").snapshot()
	root.size = Vector2i(1280,720)
	root.content_scale_size = root.size
	var host := TitleHost.new()
	root.add_child(host)
	host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var title = load(TITLE_PATH).new()
	title.host = host
	host.add_child(title)
	var stage := SceneArt.new()
	host.add_child(stage)
	stage.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stage.setup("inventory")
	var shelf := Shelf.new()
	stage.add_child(shelf)
	shelf.setup(stage,stage.config)
	var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/shop/catalog.json"))
	shelf.update_inventory({"items":{"restorative_draught":7},"catalog":catalog,"shop":{"batches":[]}}, {"save_id":"crisp-render-only","state_version":1,"clock_minutes":600},true)
	for dimensions: Vector2i in [Vector2i(1024,528),Vector2i(1280,720),Vector2i(1920,1080)]:
		root.size = dimensions
		root.content_scale_size = dimensions
		await settle()
		unit_text_tree(title,"title / "+str(dimensions))
		unit_text_tree(shelf,"shelf / "+str(dimensions))
		var heading: Rect2 = title.title_visual.get_global_rect()
		var second: Rect2 = title.title_secondary.get_global_rect()
		var caption: Rect2 = title.title_subtitle.get_global_rect()
		var bounds := Rect2(Vector2.ZERO,Vector2(dimensions))
		check(bounds.encloses(heading) and bounds.encloses(second) and bounds.encloses(caption),"two title lines and caption remain in viewport / "+str(dimensions))
		check(second.position.x > heading.position.x and second.position.y > heading.position.y and second.position.y < heading.end.y,"two title lines retain the staggered composition / "+str(dimensions))
		for button: Button in title.buttons.values():
			check(not heading.intersects(button.get_global_rect()) and not second.intersects(button.get_global_rect()) and not caption.intersects(button.get_global_rect()),"live heading avoids menu / "+button.text+" / "+str(dimensions))
		title.buttons["credits"].pressed.emit()
		await settle()
		var credits = title.credits_panel
		check(title.credits_modal.is_visible_in_tree() and bounds.encloses(title.credits_modal.get_global_rect()) and bounds.encloses(credits.back_button.get_global_rect()),"credits paper and fixed return fit / "+str(dimensions))
		check(not credits.scroll.get_global_rect().intersects(credits.back_button.get_global_rect()),"credits return stays outside internal scroll / "+str(dimensions))
		check(credits.scroll.get_v_scroll_bar().max_value > credits.scroll.get_v_scroll_bar().page,"credits overflow uses the internal scroll / "+str(dimensions))
		credits.back_button.pressed.emit()
	# Recreate at 1.5 UI scale: already-converted style sources would multiply twice.
	var fresh_shelf := Shelf.new()
	stage.add_child(fresh_shelf)
	fresh_shelf.setup(stage,stage.config)
	fresh_shelf.update_inventory({"items":{"restorative_draught":7},"catalog":catalog,"shop":{"batches":[]}}, {"save_id":"crisp-render-only-fresh","state_version":1,"clock_minutes":600},true)
	await settle()
	var fresh_tag := fresh_shelf.get_node("ShelfTextOverlay/QuantityTag_restorative_draught") as PanelContainer
	var fresh_style := fresh_tag.get_theme_stylebox("panel")
	check(is_equal_approx(fresh_style.get_content_margin(SIDE_LEFT),7.5) and is_equal_approx(fresh_style.get_content_margin(SIDE_TOP),3.0),"fresh 1920 quantity padding converts design 5x2 exactly once")
	Units.ensure_tree(fresh_shelf)
	Units.ensure_tree(fresh_shelf)
	fresh_style = fresh_tag.get_theme_stylebox("panel")
	check(is_equal_approx(fresh_style.get_content_margin(SIDE_LEFT),7.5) and is_equal_approx(fresh_style.get_content_margin(SIDE_TOP),3.0),"quantity style replay stays stable at 1.5 UI scale")
	var hotspot_stage := SceneArt.new()
	host.add_child(hotspot_stage)
	hotspot_stage.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hotspot_stage.setup("front")
	var hotspot_key: String = hotspot_stage.config.scenes.S02.hotspots.keys()[0]
	hotspot_stage.hotspot(hotspot_key,func(): pass)
	await settle()
	var hotspot_label := hotspot_stage.find_child("HotspotLabel_*",true,false) as Label
	check(hotspot_label != null,"real scene creates live hotspot paper")
	if hotspot_label != null:
		var hotspot_style := hotspot_label.get_theme_stylebox("normal")
		check(is_equal_approx(hotspot_style.get_content_margin(SIDE_LEFT),18.0) and is_equal_approx(hotspot_style.get_content_margin(SIDE_TOP),9.0),"fresh 1920 hotspot padding converts design 12x6 exactly once")
		Units.ensure_tree(hotspot_stage)
		Units.ensure_tree(hotspot_stage)
		hotspot_style = hotspot_label.get_theme_stylebox("normal")
		check(is_equal_approx(hotspot_style.get_content_margin(SIDE_LEFT),18.0) and is_equal_approx(hotspot_style.get_content_margin(SIDE_TOP),9.0),"hotspot style replay stays stable at 1.5 UI scale")
	# Main captures new controls before its next Units replay. A first launch at
	# 1080 CSS height must keep the art seal's projected border at two pixels.
	var capture_new := func(node: Node):
		if node is Control: Units.capture(node)
	node_added.connect(capture_new)
	var fresh_title = load(TITLE_PATH).new()
	fresh_title.host = host
	host.add_child(fresh_title)
	node_added.disconnect(capture_new)
	await settle()
	Units.ensure_tree(fresh_title)
	var seal_style := fresh_title.title_seal.get_theme_stylebox("panel") as StyleBoxFlat
	check(seal_style != null and seal_style.get_border_width(SIDE_LEFT) == 2,"first 1920 launch keeps the seal's two projected border pixels after automatic capture")
	await fresh_title.shutdown_async()
	fresh_title.queue_free()
	check(shelf.find_child("QuantityText",true,false) != null,"quantity uses live overlay text")
	var shadow := shelf.find_child("ItemShadow_restorative_draught",true,false) as Sprite2D
	check(shadow != null and shadow.texture != null and shadow.texture.get_image().has_mipmaps(),"generated shelf shadow carries real mipmaps")
	check(root.get_node("GameState").snapshot() == before,"layout and render fixtures preserve committed game state")
	check(await title.shutdown_async(),"title presentation shuts down")
	host.queue_free()
	await settle()
	await Teardown.drain(self)
	print("CRISP TITLE SHELF: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
