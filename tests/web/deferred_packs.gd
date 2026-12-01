extends SceneTree

var checks := 0
var failures := 0


func _initialize() -> void:
	call_deferred("run")


func check(passed: bool, label: String) -> void:
	checks += 1
	if not passed:
		failures += 1
		printerr("DEFERRED WEB PACKS FAIL: " + label)


func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		quit(1)
		return
	var folder := args[0]
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[1]))
	var loader := preload("res://scripts/ui/web_resource_packs.gd")
	check(loader.manifest_valid(manifest), "strict manifest validation")
	check(loader.config_valid(JSON.parse_string(FileAccess.get_file_as_string(loader.COPY_PATH))), "localized pack settings")
	check(ResourceLoader.exists("res://scenes/main.tscn") and ResourceLoader.exists("res://scenes/shop_front.tscn") and ResourceLoader.exists("res://scenes/consultation.tscn"), "core scenes")
	check(ResourceLoader.exists("res://assets/oracle/rws/lovers.webp"), "first case illustration available at startup")
	check(not ResourceLoader.exists("res://scenes/shop/workshop.tscn"), "world absent at startup")
	check(not ResourceLoader.exists("res://assets/oracle/rws/fool.webp"), "other tarot illustrations absent at startup")
	check(not ResourceLoader.exists("res://assets/audio/music/sheep.ogg"), "music absent at startup")
	for group: String in ["world", "oracle", "music"]:
		if not manifest.has(group):
			continue
		var path := folder.path_join(str(manifest[group].file))
		check(FileAccess.get_sha256(path) == manifest[group].sha256, group + " digest")
		check(ProjectSettings.load_resource_pack(path, false), group + " mounts")
	check(ResourceLoader.load("res://scenes/shop/workshop.tscn") is PackedScene, "world scene loads after mounting")
	check(ResourceLoader.load("res://assets/oracle/rws/fool.webp") is Texture2D, "tarot image loads after mounting")
	if manifest.has("music"):
		var stream := ResourceLoader.load("res://assets/audio/music/sheep.ogg") as AudioStream
		check(stream != null and stream.get_length() > 0, "music decodes after mounting")
	print("DEFERRED WEB PACKS: %d checks, %d failures" % [checks, failures])
	quit(0 if failures == 0 else 1)
