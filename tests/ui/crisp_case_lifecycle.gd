extends SceneTree
## Retired case controls must ignore queued chrome/layout work after teardown.
var checks := 0
var failures := 0

class Host extends Control:
	var busy := true
	var shell_header: Control
	var shell_dock: Control
	func show_notice(_text: String) -> void: pass

func _initialize() -> void: call_deferred("run")

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("CRISP CASE LIFECYCLE FAIL: "+message)

func run() -> void:
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root.content_scale_size = Vector2i(1920,1080)
	root.size = Vector2i(1280,720)
	var host := Host.new()
	root.add_child(host)
	var board: Control = load("res://scripts/ui/case_board.gd").new()
	board.host = host
	board.public_view_getter = func() -> Dictionary: return root.get_node("GameState").case_board_view()
	host.add_child(board)
	for frame: int in range(8): await process_frame
	check(board.flow.primary.disabled,"the real case UI reflects its busy action boundary")
	board._layout.call_deferred()
	host.remove_child(board)
	host.busy = false
	for frame: int in range(8): await process_frame
	check(not board.is_inside_tree(),"the old case tree is detached before queued layout runs")
	check(board.flow.primary.disabled,"queued layout does not reactivate retired case controls")
	board._layout_short_drawer()
	board.flow.refresh()
	check(board.flow.primary.disabled,"direct stale refreshes preserve retired presentation")
	board.queue_free()
	host.queue_free()
	await process_frame
	await process_frame
	print("CRISP CASE LIFECYCLE: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
