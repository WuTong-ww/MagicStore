extends CanvasLayer
## Public Web packaging state is transient and kept outside save storage.

signal pack_changed(id: String)

const COPY_PATH := "res://data/ui/web_packs.json"
const PACK_IDS: Array[String] = ["world", "oracle", "music"]
const PACK_CHUNK_BYTES := 1024 * 1024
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
var _requests: Dictionary[String, HTTPRequest] = {}
var _retry_count: int
var _timeout: float
var _mounting := false
var _first_frame_presented := false
var _front_is_interactive := false
var _oracle_prefetch_offered := false
var _oracle_prefetch: Dictionary = {}
var _waiting := ""
var _wait_generation := 0
var _paper: PanelContainer
var _status: Label
var _progress: ProgressBar
var _retry_button: Button
var _return_button: Button
var _prompt_width := 0.0
var _prompt_revision := -1


static func from(node: Node) -> CanvasLayer:
	return node.get_node_or_null("/root/WebResourcePacks") as CanvasLayer


static func config_valid(value: Variant) -> bool:
	if not value is Dictionary or value.get("version") != 1 or value.size() != 6:
		return false
	if not value.get("retry_count") is float or value.retry_count != 2:
		return false
	if not value.get("timeout_seconds") is float or not value.timeout_seconds >= 10 or not value.timeout_seconds <= 600:
		return false
	var prefetch: Variant = value.get("oracle_prefetch")
	if not prefetch is Dictionary or prefetch.size() != 2 or not prefetch.get("retry_count") is float or prefetch.retry_count != 1:
		return false
	var chunk: Variant = prefetch.get("chunk_bytes")
	if not chunk is float or chunk != floor(chunk) or chunk < 65536 or chunk > PACK_CHUNK_BYTES:
		return false
	var paper_width: Variant = value.get("paper_width")
	if not paper_width is float or not is_finite(paper_width) or paper_width < 240 or paper_width > 640:
		return false
	var copy: Variant = value.get("copy")
	if not copy is Dictionary or copy.size() != 7:
		return false
	for key: String in ["loading", "installing", "oracle_loading", "failed", "music_failed", "retry", "return"]:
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
	_oracle_prefetch = config.oracle_prefetch
	_base_url = str(JavaScriptBridge.eval("new URL('.', window.location.href).href", true))
	_timeout = float(config.timeout_seconds)
	for id in PACK_IDS:
		if _packs.has(id):
			_states[id] = "queued"
	await get_tree().process_frame
	_build_prompt(float(config.paper_width))
	_start.call_deferred("world")


func first_frame_presented() -> void:
	_first_frame_presented = true
	_start_music_if_possible()
	_prefetch_oracle_if_possible()


func front_is_interactive() -> void:
	_front_is_interactive = true
	_prefetch_oracle_if_possible()


func _prefetch_oracle_if_possible() -> void:
	if _oracle_prefetch_offered or not _first_frame_presented or not _front_is_interactive:
		return
	if _states.get("world") != "ready" or _states.get("oracle") != "queued":
		return
	_oracle_prefetch_offered = true
	# Let the interactive shop draw before queuing background work.
	await get_tree().process_frame
	_start("oracle", true)


func _start_music_if_possible() -> void:
	if _first_frame_presented and _states.get("world") in ["ready", "failed"]:
		_start("music")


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
	_start(id)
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
	_paper.grow_horizontal = Control.GROW_DIRECTION_BOTH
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
	_return_button = UI.button(_copy["return"], _dismiss)
	box.add_child(_return_button)
	_update_prompt()


func _dismiss() -> void:
	var previous := _waiting
	_waiting = ""
	_wait_generation += 1
	_update_prompt()
	pack_changed.emit(previous)


func _prompt_pack() -> String:
	if not _waiting.is_empty():
		return _waiting
	return "world" if _states.get("world") in ["loading", "verifying", "installing"] else ""


func _update_prompt() -> void:
	if not is_instance_valid(_paper):
		return
	var id := _prompt_pack()
	_paper.visible = not id.is_empty()
	if not _paper.visible:
		return
	var active_wait := not _waiting.is_empty()
	var mouse_behavior := Control.MOUSE_BEHAVIOR_ENABLED if active_wait else Control.MOUSE_BEHAVIOR_DISABLED
	if _paper.mouse_behavior_recursive != mouse_behavior:
		_paper.mouse_behavior_recursive = mouse_behavior
		_paper.grow_vertical = Control.GROW_DIRECTION_BOTH if active_wait else Control.GROW_DIRECTION_BEGIN
		_paper.set_anchors_and_offsets_preset(Control.PRESET_CENTER if active_wait else Control.PRESET_CENTER_BOTTOM)
		_prompt_revision = -1
	var failed: bool = _states.get(id) == "failed"
	if failed:
		_status.text = _copy.failed
	_progress.visible = not failed
	_retry_button.visible = failed
	_return_button.visible = active_wait
	_process(0.0)


func _process(_delta: float) -> void:
	var id := _prompt_pack()
	if id.is_empty():
		return
	_layout_prompt()
	if _states.get(id) == "failed":
		return
	var maximum := float(_packs[id].bytes)
	var installing: bool = _states.get(id) in ["verifying", "installing"]
	var request: HTTPRequest = _requests.get(id)
	var received := float(request.get_downloaded_bytes()) if request != null else 0.0
	_progress.max_value = maximum
	_progress.value = maximum if installing else received
	_progress.indeterminate = installing or received <= 0.0
	var message: String = _copy.oracle_loading if id == "oracle" else (_copy.installing if installing else _copy.loading)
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
	if _states.get(id) == "failed":
		_states[id] = "queued"
		_start(id)


func _start(id: String, background: bool = false) -> void:
	var state := pack_state(id)
	var path := "/tmp/" + str(_packs[id].file) if _packs.has(id) else ""
	if state == "cached" and not background:
		if await _install_downloaded(id, path):
			_finish(id, "ready")
		else:
			_resume_after_prefetch_failure(id)
		return
	if state != "queued":
		return
	_states[id] = "loading"
	var request := HTTPRequest.new()
	# Fetch has already decoded the response before Godot reads it on Web.
	request.accept_gzip = false
	request.download_chunk_size = int(_oracle_prefetch.chunk_bytes) if background else PACK_CHUNK_BYTES
	request.timeout = _timeout
	request.max_redirects = 0
	add_child(request)
	_requests[id] = request
	var attempts: int = (int(_oracle_prefetch.retry_count) if background else _retry_count) + 1
	var final_state := "queued" if background else "failed"
	for attempt in range(attempts):
		if not await _download(id, path, request, background):
			continue
		if background and _waiting != id:
			final_state = "cached"
			break
		if await _install_downloaded(id, path):
			final_state = "ready"
			break
	_requests.erase(id)
	request.queue_free()
	if background and final_state == "queued":
		_resume_after_prefetch_failure(id)
	else:
		_finish(id, final_state)


func _resume_after_prefetch_failure(id: String) -> void:
	if _waiting == id:
		_states[id] = "queued"
		_start(id)
	else:
		_finish(id, "queued")


func _finish(id: String, state: String) -> void:
	_states[id] = state
	_update_prompt()
	pack_changed.emit(id)
	if id == "world":
		_start_music_if_possible()
		_prefetch_oracle_if_possible()


func _download(id: String, path: String, request: HTTPRequest, background: bool) -> bool:
	var pack: Dictionary = _packs[id]
	_states[id] = "loading"
	request.download_file = path
	request.body_size_limit = int(pack.bytes)
	if background:
		JavaScriptBridge.eval("window.MagicStoreBoot?.oraclePrefetchPriority?.(true)", true)
	var sent := request.request(_base_url + str(pack.file))
	_update_prompt()
	var result: Array = []
	if sent == OK:
		result = await request.request_completed
	if background:
		JavaScriptBridge.eval("window.MagicStoreBoot?.oraclePrefetchPriority?.(false)", true)
	if not result.is_empty() and result[0] == HTTPRequest.RESULT_SUCCESS and result[1] == 200:
		_states[id] = "verifying"
		_update_prompt()
		await get_tree().process_frame
		if await _verify_pack(path, pack, request.download_chunk_size):
			return true
	_discard_download(path)
	return false


func _install_downloaded(id: String, path: String) -> bool:
	_states[id] = "installing"
	_update_prompt()
	if await _mount(path):
		return true
	_discard_download(path)
	return false


func _discard_download(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


func _mount(path: String) -> bool:
	# Downloads can overlap. Each mount gets its own frame on single-threaded Web.
	while _mounting:
		await get_tree().process_frame
	_mounting = true
	await get_tree().process_frame
	var mounted := ProjectSettings.load_resource_pack(path, false)
	_mounting = false
	return mounted


func _verify_pack(path: String, pack: Dictionary, chunk_bytes: int) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() != int(pack.bytes):
		return false
	var hash := HashingContext.new()
	if hash.start(HashingContext.HASH_SHA256) != OK:
		return false
	var remaining := file.get_length()
	var yield_at := Time.get_ticks_usec() + HASH_FRAME_BUDGET_USEC
	while remaining > 0:
		var length := mini(remaining, chunk_bytes)
		var chunk := file.get_buffer(length)
		if chunk.size() != length or hash.update(chunk) != OK:
			return false
		remaining -= length
		if remaining > 0 and Time.get_ticks_usec() >= yield_at:
			await get_tree().process_frame
			yield_at = Time.get_ticks_usec() + HASH_FRAME_BUDGET_USEC
	return hash.finish().hex_encode() == pack.sha256
