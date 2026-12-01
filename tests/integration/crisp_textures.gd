extends SceneTree
## Read real Texture2D image data; a filter setting alone cannot supply mipmaps.
const Portrait = preload("res://scripts/people/portrait.gd")
const Appearance = preload("res://scripts/people/appearance.gd")
const ItemArt = preload("res://scripts/shop/item_visual.gd")
const Motion = preload("res://scripts/presentation/scene_motion.gd")
const Wind = preload("res://scripts/presentation/wind_field.gd")
const SceneArt = preload("res://scripts/shop/scene_visual.gd")
const Teardown = preload("res://tests/ui_teardown.gd")
var checks := 0
var failures := 0

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("CRISP TEXTURES FAIL: "+label)

func has_mipmaps(texture: Texture2D) -> bool:
	if texture == null:
		return false
	var image := texture.get_image()
	return image != null and image.has_mipmaps() and image.get_mipmap_count() > 0

func run() -> void:
	if not "--runtime-only" in OS.get_cmdline_user_args():
		for path: String in [
			"res://assets/ui/cover.webp",
			"res://assets/generated_scenes/runtime/title/S01_hanging_sign.png",
			"res://assets/items/v3/v3r1/lavender.png",
			"res://assets/portraits/v3/v3r1/parts/face_shape/face_01.png",
			"res://assets/oracle/rws/chariot.webp",
			"res://assets/past_lives/v3/era1.png"]:
			check(ResourceLoader.exists(path),"imported fixture exists / "+path)
			if ResourceLoader.exists(path):
				check(has_mipmaps(load(path) as Texture2D),"imported texture has real mip levels / "+path)

	var fixture := Image.create(8,8,false,Image.FORMAT_RGBA8)
	fixture.fill(Color.WHITE)
	var path := "user://crisp-texture-fixture.png"
	check(fixture.save_png(path) == OK,"raw PNG fixture is available without editor import")
	check(has_mipmaps(ItemArt._texture(path)),"raw item fallback builds mipmaps")
	check(has_mipmaps(Portrait._texture(path)),"raw portrait layer builds mipmaps")
	var record := {"path":path,"available":true,"operations":[{"mode":"slice","start_y":0,"end_y":4}]}
	var prepared := Portrait._prepared_texture(record,{},"crisp-slice")
	check(has_mipmaps(prepared),"transformed portrait layer builds mipmaps")
	if prepared != null:
		var image := prepared.get_image()
		check(image.get_pixel(0,7).a == 0.0,"portrait slice preserves the transparent base layer")
		if image.has_mipmaps():
			check(absi(int(image.get_data()[-1])-128) <= 1,"portrait mip levels are generated after the alpha slice")
	var item := ItemArt.icon_control({"items":{"fixture":{"version":3,"path":path,"icon_path":path}}},"fixture")
	check(item.get_node("ItemIcon").texture_filter == CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS,"item image selects mipmapped linear filtering")
	item.free()

	var config := Appearance.load_config()
	check(not config.is_empty(),"portrait catalog loads")
	if not config.is_empty():
		var value := Appearance.generate(config,"crisp-textures","fixture",[],{"age":32,"gender_group":"female"})
		value.face_details.blush = "medium"
		var records := Appearance.layer_records(value,"neutral",config)
		var face: Dictionary = records.filter(func(row: Dictionary) -> bool: return row.layer == "face_shape")[0]
		check(has_mipmaps(Portrait._overlay_texture("makeup",face,value,config)),"procedural portrait paint builds mipmaps")
		var composite := Portrait.composite_texture(value,"neutral",config,Vector2i(32,32))
		check(has_mipmaps(composite),"composited portrait builds mipmaps after all painting")
		check(composite != null and composite.get_size() == Vector2(32,32),"mipmaps preserve portrait output dimensions")
		var portrait := Portrait.new()
		root.add_child(portrait)
		portrait.configure(value,"neutral",config)
		check(portrait.layer_canvas.texture_filter == CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS,"portrait layers select mipmapped linear filtering")
		portrait.queue_free()

	var settings := Wind.load_settings()
	settings.particles.regions.S02 = [{"native_size":[100,100],"source_crop":[0,0,100,100],
		"rect":[10,10,80,80],"amount":1,"lifetime_seconds":3,"gravity_px_s2":[0,8],
		"drift_px_s":[3,1],"color":"#897A5A","size_px":8,"opacity":0.25}]
	var scene := SceneArt.new()
	scene.config = {"scene_settings":{"canvas":[2560,1440]}}
	scene.scene_id = "S02"
	scene.size = Vector2(1280,720)
	root.add_child(scene)
	var motion := Motion.new()
	scene.add_child(motion)
	motion.set_process(false)
	motion.bind(scene,{"layers":{}},settings)
	var particles: Array = motion.get("_particles")
	check(not particles.is_empty(),"approved fixture region creates decorative particles")
	for emitter: CPUParticles2D in particles:
		check(has_mipmaps(emitter.texture),"runtime particle texture has real mip levels")
		check(emitter.texture_filter == CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS,"particle selects mipmapped linear filtering")
		var image := emitter.texture.get_image()
		check(image != null and image.get_pixel(image.get_width()/2,image.get_height()/2).a > image.get_pixel(0,0).a,"particle retains its radial alpha shape")
	scene.queue_free()
	Portrait.clear_cache()
	DirAccess.remove_absolute(path)
	await Teardown.drain(self)
	print("CRISP TEXTURES: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
