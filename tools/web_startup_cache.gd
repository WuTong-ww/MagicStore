extends SceneTree

const Cache = preload("res://scripts/ui/web_startup_cache.gd")
const Title = preload("res://scripts/ui/title_config.gd")


func _initialize() -> void:
	var title := Title.load_config()
	var digests := {}
	_collect_digests("res://assets/portraits", digests)
	var data := {
		"version": 1,
		"title": {"key": Title.resource_key(title), "missing": Title.missing_resources(title)},
		"portrait_digests": digests
	}
	if title.is_empty() or not Cache.valid(data):
		printerr("Invalid derived Web startup data.")
		quit(1)
		return
	var file := FileAccess.open(Cache.PATH, FileAccess.WRITE)
	if file == null or not file.store_string(JSON.stringify(data) + "\n"):
		printerr("Cannot write derived Web startup data.")
		quit(1)
		return
	print("WEB STARTUP DATA: %d portrait source checksums" % digests.size())
	quit()


func _collect_digests(directory: String, digests: Dictionary) -> void:
	for filename: String in DirAccess.get_files_at(directory):
		if filename.get_extension() in ["png", "webp", "jpg", "jpeg"]:
			var path := directory.path_join(filename)
			digests[path] = FileAccess.get_sha256(path)
	for folder: String in DirAccess.get_directories_at(directory):
		_collect_digests(directory.path_join(folder), digests)
