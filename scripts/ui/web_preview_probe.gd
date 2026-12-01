extends Node
## Read-only browser instrumentation enabled by the preview export feature.

var host: Node
var audio: Node
var packs: Node
var _callback
var _report


func _ready() -> void:
	if not OS.has_feature("web") or not OS.has_feature("web_size_preview"):
		queue_free()
		return
	_report = JavaScriptBridge.create_object("Object")
	_callback = JavaScriptBridge.create_callback(_sample)
	_report.sample = _callback
	JavaScriptBridge.get_interface("window").magicStoreWebQA = _report


func _peak(bus_name: String) -> float:
	var index := AudioServer.get_bus_index(bus_name)
	if index < 0:
		return -200.0
	return maxf(AudioServer.get_bus_peak_volume_left_db(index, 0), AudioServer.get_bus_peak_volume_right_db(index, 0))


func _sample(args: Array) -> void:
	_report.audio_context = str(JavaScriptBridge.eval("window.magicStoreAudioState?.() || 'unavailable'", true))
	_report.music_peak_db = _peak("Music")
	_report.sfx_peak_db = _peak("UI")
	_report.music_track_id = ""
	_report.music_position = 0.0
	if is_instance_valid(audio):
		_report.music_volume = float(audio.volumes.get("music", 0.0))
		_report.sfx_volume = float(audio.volumes.get("ui", 0.0))
		if audio.active_player >= 0:
			var track = audio.music_config.get("slots", {}).get(audio.current_music, {})
			_report.music_track_id = str(track.get("track_id", ""))
			_report.music_position = audio.music_players[audio.active_player].get_playback_position()
	_report.screen = host.current_screen
	_report.world = packs.pack_state("world")
	_report.oracle = packs.pack_state("oracle")
	_report.music = packs.pack_state("music")
	_report.pending_pack = packs.pending_pack()
	var current_case: Dictionary = GameState.case_board_view()
	_report.case_phase = str(current_case.get("phase", ""))
	_report.question_round = int(current_case.get("round", 0))
	_report.revealed_count = current_case.get("cards", []).filter(func(row: Dictionary) -> bool: return row.get("revealed", false)).size()
	_report.case_materials = JSON.stringify({
		"slots": current_case.get("slots", []).map(func(row: Dictionary) -> String: return str(row.id)),
		"evidence": current_case.get("evidence", []).map(func(row: Dictionary) -> Array: return row.slot_ids)
	})
	_report.x = -1.0
	_report.y = -1.0
	_report.width = 0.0
	_report.height = 0.0
	if args.size() != 1 or not args[0] is String:
		return
	var target := str(args[0]).split("/", false, 1)
	var parent := host
	if target.size() == 2:
		parent = host.find_child(target[0], true, false)
	var control := parent.find_child(target[-1], true, false) as Control if is_instance_valid(parent) and not target.is_empty() else null
	if not is_instance_valid(control) or not control.is_visible_in_tree():
		return
	var canvas = JavaScriptBridge.get_interface("document").getElementById("canvas")
	var bounds = canvas.getBoundingClientRect()
	var root := get_tree().root
	var points := control.get_global_transform_with_canvas()
	var dimensions := root.get_visible_rect().size
	if control.get_viewport() != root:
		points = control.get_screen_transform()
	var center := points * (control.size * 0.5)
	var origin := Vector2(float(bounds.left),float(bounds.top))
	var css_scale := Vector2(float(bounds.width),float(bounds.height))/dimensions
	var start := origin+(points*Vector2.ZERO)*css_scale
	var end := origin+(points*control.size)*css_scale
	var target_box := Rect2(start,end-start).abs()
	_report.left = target_box.position.x
	_report.top = target_box.position.y
	_report.width = target_box.size.x
	_report.height = target_box.size.y
	if control is BaseButton and control.disabled:
		return
	_report.x = origin.x+center.x*css_scale.x
	_report.y = origin.y+center.y*css_scale.y
