extends CanvasLayer
## Public Web packaging state is transient and kept outside save storage.

signal pack_changed(id: String)

const COPY_PATH := "res://data/ui/web_packs.json"
const ORDER: Array[String] = ["world", "oracle", "music"]
const HASH_CHUNK_BYTES := 1024 * 1024
const HASH_FRAME_BUDGET_USEC := 4000
const PanelMaterials = preload("res://scripts/ui/panel_materials.gd")
const UI = preload("res://scripts/ui/ui_kit.gd")
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Responsive = preload("res://scripts/ui/responsive_config.gd")
const Units = preload("res://scripts/ui/ui_units.gd")

var _packs: Dictionary = {}
var _states: Dictionary = {}
var _copy: Dictionary = {}
var _base_url := ""
var _request: HTTPRequest
var _working := false
var _retry_count: int
var _waiting := ""
var _running := ""
var _wait_generation := 0
var _paper: PanelContainer
var _status: Label
var _progress: ProgressBar
var _retry_button: Button
var _prompt_width := 0.0
var _prompt_revision := -1


static func from(node: Node) -> CanvasLayer:
	return node.get_node_or_null("/root/WebResourcePacks") as CanvasLayer


static func config_valid(value: Variant) -> bool:
	if not value is Dictionary or value.get("version") != 1 or value.size() != 5:
		return false
	if not value.get("retry_count") is float or value.retry_count != 2:
		return false
	if not value.get("timeout_seconds") is float or not value.timeout_seconds >= 10 or not value.timeout_seconds <= 600:
		return false
	var paper_width: Variant = value.get("paper_width")
	if not paper_width is float or not is_finite(paper_width) or paper_width < 240 or paper_width > 640:
		return false
	var copy: Variant = value.get("copy")
	if not copy is Dictionary or copy.size() != 6:
		return false
	for key: String in ["loading", "installing", "failed", "music_failed", "retry", "return"]:
		if not copy.get(key) is String or copy[key].strip_edges().is_empty():
			return false
	return true


static func manifest_valid(manifest: Variant) -> bool:
	if not manifest is Dictionary or not manifest.has_all(["core", "world", "oracle"]):
		return false
	for id: Variant in manifest:
		if not id in ["core", "world", "oracle", "music"]:
			return false
		var pack: Variant = manifest[id]
		if not pack is Dictionary or pack.size() != 3:
			return false
		if not pack.get("bytes") is float or pack.bytes < 104 or pack.bytes > 250_000_000 or pack.bytes != floor(pack.bytes):
			return false
		if not pack.get("sha256") is String or pack.sha256.length() != 64 or not pack.sha256.is_valid_hex_number(false):
			return false
		if pack.get("file") != "%s-%s.pck" % [id, pack.sha256.left(20)]:
			return false
	return true


func _ready() -> void:
	if not OS.has_feature("web"):
		return
	var manifest: Variant = JSON.parse_string(str(JavaScriptBridge.eval("JSON.stringify(window.magicStorePackManifest || {})", true)))
	var config: Variant = JSON.parse_string(FileAccess.get_file_as_string(COPY_PATH))
	if not manifest_valid(manifest) or not config_valid(config):
		return
	_packs = manifest
	_copy = config.copy
	_retry_count = int(config.retry_count)
	_base_url = str(JavaScriptBridge.eval("new URL('.', window.location.href).href", true))
	for id in ORDER:
		if _packs.has(id):
			_states[id] = "queued"
	_request = HTTPRequest.new()
	# Fetch has already decoded the response before Godot reads it on Web.
	_request.accept_gzip = false
	_request.timeout = config.timeout_seconds
	_request.max_redirects = 0
	add_child(_request)
	_build_prompt(float(config.paper_width))
	_pump.call_deferred()


func is_ready(id: String) -> bool:
	return not _states.has(id) or _states[id] == "ready"


func cancel_wait() -> void:
	if not _waiting.is_empty():
		_dismiss()


func pending_pack() -> String:
	return _waiting


func pack_state(id: String) -> String:
	return str(_states.get(id, "unavailable"))


func wait_for(id: String) -> bool:
	if is_ready(id):
		return true
	if not _waiting.is_empty():
		return false
	_waiting = id
	_wait_generation += 1
	var generation := _wait_generation
	_update_prompt()
	while _waiting == id and not is_ready(id):
		await pack_changed
	if generation != _wait_generation:
		return false
	_waiting = ""
	_update_prompt()
	return is_ready(id)


func add_music_status(box: VBoxContainer) -> void:
	if not _states.has("music"):
		return
	var row := VBoxContainer.new()
	var status := UI.label(_copy.music_failed)
	status.name = "WebMusicLoadStatus"
	var retry := UI.button(_copy.retry, _retry.bind("music"))
	retry.name = "WebMusicRetry"
	box.add_child(row)
	row.add_child(status)
	row.add_child(retry)
	var update := func(_id: String):
		row.visible = _states.get("music") == "failed"
	update.call("music")
	pack_changed.connect(update)
	row.tree_exiting.connect(func(): pack_changed.disconnect(update), CONNECT_ONE_SHOT)


func _build_prompt(paper_width: float) -> void:
	layer = 110
	_prompt_width = paper_width
	_paper = UI.panel("dialogue", "cream")
	_paper.name = "WebPackPrompt"
	add_child(_paper)
	Units.minimum(_paper, Vector2(paper_width, 0))
	_paper.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_paper.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_paper.grow_vertical = Control.GROW_DIRECTION_BOTH
	var margin := UI.margin(int(PanelMaterials.load_config().layout.content_margins[0]))
	_paper.add_child(margin)
	var box := VBoxContainer.new()
	margin.add_child(box)
	_status = UI.label(_copy.loading)
	box.add_child(_status)
	_progress = ProgressBar.new()
	_progress.show_percentage = false
	box.add_child(_progress)
	_retry_button = UI.button(_copy.retry, func(): _retry(_waiting))
	box.add_child(_retry_button)
	box.add_child(UI.button(_copy["return"], _dismiss))
	_update_prompt()


func _dismiss() -> void:
	var previous := _waiting
	_waiting = ""
	_wait_generation += 1
	_update_prompt()
	pack_changed.emit(previous)


func _update_prompt() -> void:
	if not is_instance_valid(_paper):
		return
	_paper.visible = not _waiting.is_empty()
	if not _paper.visible:
		return
	var failed: bool = _states.get(_waiting) == "failed"
	_status.text = _copy.failed if failed else _copy.loading
	_progress.visible = not failed
	_retry_button.visible = failed
	_process(0.0)


func _process(_delta: float) -> void:
	if _waiting.is_empty():
		return
	_layout_prompt()
	if _states.get(_waiting) == "failed":
		return
	var maximum := float(_packs[_waiting].bytes)
	var installing: bool = _states.get(_waiting) == "installing"
	var received := float(_request.get_downloaded_bytes()) if _running == _waiting else maximum if is_ready(_waiting) else 0.0
	_progress.max_value = maximum
	_progress.value = maximum if installing else received
	_progress.indeterminate = installing or received <= 0.0
	var message: String = _copy.installing if installing else _copy.loading
	var displayed := maximum if installing else received
	_status.text = message + "\n%.1f / %.1f MB" % [displayed / 1_000_000.0, maximum / 1_000_000.0]


func _layout_prompt() -> void:
	var metrics := Metrics.measure(_paper)
	if not Metrics.valid(metrics) or int(metrics.revision) == _prompt_revision:
		return
	_prompt_revision = int(metrics.revision)
	var safe_margin := Units.css(_paper, float(Responsive.load_config().safe_margin))
	var available := maxf(0, (float(metrics.visible_css.x) - 2 * safe_margin) / float(metrics.ui_scale))
	Units.minimum(_paper, Vector2(minf(_prompt_width, available), 0))
	Units.ensure_tree(_paper)
	_paper.reset_size()


func _retry(id: String) -> void:
	if _states.get(id) != "failed":
		return
	_states[id] = "queued"
	_update_prompt()
	if not _working:
		_pump.call_deferred()


func _pump() -> void:
	if _working:
		return
	_working = true
	while _states.values().has("queued"):
		for id in ORDER:
			if _states.get(id) != "queued":
				continue
			_running = id
			var mounted := false
			for attempt in range(_retry_count + 1):
				mounted = await _download(id)
				if mounted:
					break
			_running = ""
			_states[id] = "ready" if mounted else "failed"
			_update_prompt()
			pack_changed.emit(id)
	_working = false


func _download(id: String) -> bool:
	var pack: Dictionary = _packs[id]
	var path := "/tmp/" + str(pack.file)
	_states[id] = "loading"
	_request.download_file = path
	_request.body_size_limit = int(pack.bytes)
	if _request.request(_base_url + str(pack.file)) != OK:
		return false
	var result: Array = await _request.request_completed
	if result[0] == HTTPRequest.RESULT_SUCCESS and result[1] == 200:
		_states[id] = "installing"
		_update_prompt()
		await get_tree().process_frame
		if await _verify_pack(path, pack):
			await get_tree().process_frame
			if ProjectSettings.load_resource_pack(path, false):
				return true
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
	return false


func _verify_pack(path: String, pack: Dictionary) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() != int(pack.bytes):
		return false
	var hash := HashingContext.new()
	if hash.start(HashingContext.HASH_SHA256) != OK:
		return false
	var remaining := file.get_length()
	var yield_at := Time.get_ticks_usec() + HASH_FRAME_BUDGET_USEC
	while remaining > 0:
		var length := mini(remaining, HASH_CHUNK_BYTES)
		var chunk := file.get_buffer(length)
		if chunk.size() != length or hash.update(chunk) != OK:
			return false
		remaining -= length
		if remaining > 0 and Time.get_ticks_usec() >= yield_at:
			await get_tree().process_frame
			yield_at = Time.get_ticks_usec() + HASH_FRAME_BUDGET_USEC
	return hash.finish().hex_encode() == pack.sha256
