extends SceneTree

var checks := 0
var failures := 0


func _initialize() -> void:
	call_deferred("run")


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("WEB RUNTIME RESOURCES FAIL: " + label)


func paths_valid(value: Variant, prefix: String, extensions: Array[String]) -> bool:
	if not value is Array or value.is_empty():
		return false
	var seen := {}
	for path: Variant in value:
		if not path is String or not path.begins_with(prefix) or path.contains("..") or path.contains("\\"):
			return false
		if not path.get_extension() in extensions or seen.has(path):
			return false
		seen[path] = true
	return true


func inventory_valid(value: Variant) -> bool:
	return (value is Dictionary and value.size() == 4 and value.get("version") == 1
		and paths_valid(value.get("scenes"), "scenes/", ["tscn"])
		and paths_valid(value.get("data"), "data/", ["json"])
		and paths_valid(value.get("textures"), "assets/", ["png", "webp", "svg", "jpg", "jpeg"]))


func run() -> void:
	var args := OS.get_cmdline_user_args()
	var inventory: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[0])) if args.size() == 1 else null
	check(inventory_valid(inventory), "valid source inventory")
	var startup := preload("res://scripts/ui/web_startup_cache.gd").load_data()
	var title = preload("res://scripts/ui/title_config.gd")
	check(not startup.is_empty(), "derived Web startup data is in the package")
	if not startup.is_empty():
		var config: Dictionary = title.load_config()
		check(startup.title.key == title.resource_key(config), "derived title data matches the exported config")
		check(startup.title.missing == title.missing_resources(config), "derived title validation matches actual exported resources")
	if failures == 0:
		for path: String in inventory.data:
			var reader := JSON.new()
			var data := FileAccess.get_file_as_string("res://" + path)
			check(not data.is_empty() and reader.parse(data) == OK, path)
		for path: String in inventory.scenes:
			var scene := ResourceLoader.load("res://" + path, "PackedScene") as PackedScene
			check(scene != null and scene.can_instantiate(), path)
		for path: String in inventory.textures:
			var texture := ResourceLoader.load("res://" + path, "Texture2D", ResourceLoader.CACHE_MODE_IGNORE) as Texture2D
			check(texture != null and texture.get_width() > 0 and texture.get_height() > 0, path)
	print("WEB RUNTIME RESOURCES: %d checks, %d failures" % [checks, failures])
	quit(0 if failures == 0 else 1)
