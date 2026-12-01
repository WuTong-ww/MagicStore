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
	check(not ResourceLoader.exists("res://assets/oracle/rws/lovers.webp"), "first case illustration waits for oracle")
	check(not ResourceLoader.exists("res://scenes/shop/workshop.tscn"), "world absent at startup")
	check(ResourceLoader.exists("res://assets/generated_scenes/runtime/v3_final/S03/day/v3r3_subset/B_all.png"), "first reception keeps its daytime background")
	check(not ResourceLoader.exists("res://assets/generated_scenes/runtime/v3_final/S03/night/v3r3_subset/B_all.png"), "night consultation artwork waits for world")
	check(not ResourceLoader.exists("res://assets/oracle/rws/fool.webp"), "other tarot illustrations absent at startup")
	check(not ResourceLoader.exists("res://assets/audio/music/sheep.ogg"), "music absent at startup")
	var pack_loader := root.get_node("WebResourcePacks")
	# Native pack validation skips the browser download; keep the actual
	# loader notification and mount real textures below.
	pack_loader._states["world"] = "loading"
	var game := root.get_node("GameState")
	root.get_node("SaveService").base_dir = "user://deferred-pack-tests/" + game.make_id("run")
	var main := (load("res://scenes/main.tscn") as PackedScene).instantiate() as Control
	root.add_child(main)
	var opened: Dictionary = await main.run_action("new_game", {"name": "候客头像验收"}, "deferred_pack_guest_portrait")
	var queue: Array = game.daily_loop_view().get("queue", [])
	check(opened.get("success", false) and main.current_screen == "front" and queue.size() >= 2,
		"actual save opens the front queue while world assets are loading")
	var queued_name := ""
	if queue.size() >= 2:
		queued_name = str(queue[1].name)
		main.screen.drawer.set_expanded(true, false)
		await process_frame
		check_front_portrait(main.screen, queued_name, false)
		var debug_portrait := load("res://scripts/people/portrait.gd").new() as Control
		main.add_child(debug_portrait)
		debug_portrait.configure(queue[1].appearance)
		var diagnostic := debug_portrait.get_node_or_null("PortraitArtStatus") as Label
		check(diagnostic != null and diagnostic.visible and not diagnostic.text.is_empty(),
			"developer portrait view retains diagnostics for incomplete artwork")
		debug_portrait.queue_free()
	var before: Dictionary = game.snapshot()
	for group: String in ["world", "oracle", "music"]:
		if not manifest.has(group):
			continue
		var path := folder.path_join(str(manifest[group].file))
		check(FileAccess.get_sha256(path) == manifest[group].sha256, group + " digest")
		check(ProjectSettings.load_resource_pack(path, false), group + " mounts")
		if group == "world":
			pack_loader._states["world"] = "ready"
			pack_loader.pack_changed.emit("world")
			await process_frame
			await process_frame
			if not queued_name.is_empty():
				check(main.screen.drawer.expanded, "the open journal stays open during world mount")
				check_front_portrait(main.screen, queued_name, true)
			check(game.snapshot() == before, "the ready notification only refreshes presentation")
	check(ResourceLoader.load("res://scenes/shop/workshop.tscn") is PackedScene, "world scene loads after mounting")
	check(ResourceLoader.load("res://assets/oracle/rws/fool.webp") is Texture2D, "tarot image loads after mounting")
	check(ResourceLoader.load("res://assets/oracle/rws/lovers.webp") is Texture2D, "first case tarot face loads after mounting")
	check(ResourceLoader.load("res://assets/generated_scenes/runtime/v3_final/S03/night/v3r3_subset/B_all.png") is Texture2D, "deferred consultation artwork loads after mounting")
	if manifest.has("music"):
		var stream := ResourceLoader.load("res://assets/audio/music/sheep.ogg") as AudioStream
		check(stream != null and stream.get_length() > 0, "music decodes after mounting")
	if is_instance_valid(main.presentation_audio):
		check(await main.presentation_audio.shutdown_async(), "the fixture releases audio before teardown")
	main.queue_free()
	await process_frame
	print("DEFERRED WEB PACKS: %d checks, %d failures" % [checks, failures])
	quit(0 if failures == 0 else 1)


func check_front_portrait(front: Control, expected_name: String, ready: bool) -> void:
	var row := front.find_child("TodayGuest_2", true, false)
	var layers := row.find_child("PortraitLayers", true, false) as Control if row != null else null
	check(layers != null, "the deferred guest is rendered in the actual front journal")
	if layers == null:
		return
	var missing := layers.get_children().any(func(layer: Node) -> bool:
		return layer is TextureRect and layer.has_meta("art_status") and layer.get_meta("art_status") != "not_required" and layer.texture == null)
	check(missing != ready, "actual texture readiness follows world mount")
	var silhouette := layers.get_parent().get_node_or_null("PortraitSilhouette") as Control
	if ready:
		check(layers.is_visible_in_tree() and (silhouette == null or not silhouette.is_visible_in_tree()),
			"the ready portrait replaces the silhouette without a gameplay action")
	else:
		check(not layers.is_visible_in_tree() and silhouette != null and silhouette.is_visible_in_tree(),
			"the pending public portrait shows a visible neutral silhouette")
	var labels := row.find_children("*", "Label", true, false).filter(func(label: Label) -> bool: return label.is_visible_in_tree())
	check(labels.size() == 1 and labels[0].text.begins_with(expected_name + " · "),
		"only the unchanged public name and guest summary are visible")
