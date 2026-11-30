extends SceneTree
## Both real processes write the SAME user:// filename under different OS parents.
func _initialize() -> void:
	var scope := OS.get_environment("MAGIC_TEST_SCOPE")
	var file := FileAccess.open("user://runner-isolation-probe.txt", FileAccess.WRITE)
	if file == null:
		quit(1)
		return
	file.store_string(scope)
	file.close()
	print(JSON.stringify({"user_dir": OS.get_user_data_dir(), "saved": FileAccess.get_file_as_string("user://runner-isolation-probe.txt")}))
	quit(0)
