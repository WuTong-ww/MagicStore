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
	_report.daily_phase = str(GameState.daily_loop_view().get("phase",""))
	var player := GameState.player_snapshot()
	_report.state_version = int(player.get("state_version",0))
	_report.clock_minutes = int(player.get("clock_minutes",0))
	_report.energy = int(player.get("player",{}).get("energy",0))
	_report.dragging = get_tree().root.gui_is_dragging()
	_report.save_id = str(GameState.state.get("save_id", ""))
	_report.save_version = int(GameState.state.get("state_version", 0))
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
		"evidence": current_case.get("evidence", []).map(func(row: Dictionary) -> Array: return row.slot_ids),
		"attached": current_case.get("slots", []).map(func(row: Dictionary) -> int: return row.get("attached_ids",[]).size())
	})
	_report.x = -1.0
	_report.y = -1.0
	_report.width = 0.0
	_report.height = 0.0
	_report.visible_box = "[]"
	_report.scroll_y = 0.0
	_report.control_text = ""
	_report.control_disabled = false
	if args.size() != 1 or not args[0] is String:
		return
	var target := str(args[0]).split("/", false, 1)
	if target.is_empty():
		return
	var parent: Node = _visible_control(host,target[0]) if target.size() == 2 else host
	var control := _visible_control(parent,target[-1])
	if control == null:
		return
	if control is Label or control is Button:
		_report.control_text = control.text
	if control is BaseButton:
		_report.control_disabled = control.disabled
	var canvas = JavaScriptBridge.get_interface("document").getElementById("canvas")
	var bounds = canvas.getBoundingClientRect()
	var root := get_tree().root
	var dimensions := root.get_visible_rect().size
	var origin := Vector2(float(bounds.left),float(bounds.top))
	var size := Vector2(float(bounds.width),float(bounds.height))
	if dimensions.x <= 0.0 or dimensions.y <= 0.0 or size.x <= 0.0 or size.y <= 0.0:
		return
	var projection := Transform2D(Vector2(size.x/dimensions.x,0),Vector2(0,size.y/dimensions.y),origin)
	if canvas.parentElement.hasAttribute("data-rotated"):
		projection = Transform2D(Vector2(0,size.y/dimensions.x),Vector2(-size.x/dimensions.y,0),origin+Vector2(size.x,0))
	var points := projection*_viewport_transform(control,root)
	var target_box := points*Rect2(Vector2.ZERO,control.size)
	_report.left = target_box.position.x
	_report.top = target_box.position.y
	_report.width = target_box.size.x
	_report.height = target_box.size.y
	var visible := target_box.intersection(Rect2(origin,size))
	var ancestor := control.get_parent_control()
	while ancestor != null:
		if ancestor.clip_contents:
			var clip := projection*_viewport_transform(ancestor,root)*Rect2(Vector2.ZERO,ancestor.size)
			visible = visible.intersection(clip)
		ancestor = ancestor.get_parent_control()
	_report.visible_box = JSON.stringify([visible.position.x,visible.position.y,visible.size.x,visible.size.y])
	if control is ScrollContainer:
		_report.scroll_y = control.get_v_scroll_bar().value
	if control is BaseButton and control.disabled:
		return
	var center := points*(control.size*0.5)
	_report.x = center.x
	_report.y = center.y


func _viewport_transform(control: Control, root: Window) -> Transform2D:
	return control.get_global_transform_with_canvas() if control.get_viewport() == root else control.get_screen_transform()

func _visible_control(parent: Node, pattern: String) -> Control:
	if is_instance_valid(parent):
		for child: Control in parent.find_children(pattern,"Control",true,false):
			if child.is_visible_in_tree():
				return child
	return null
