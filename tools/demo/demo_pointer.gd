extends Control
## A screen-space hand and a brief ring, independent of game input and time scale.
var fps := 30
var ring_seconds := 0.3
var ring_start := -10000

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	hide()

func ripple() -> void:
	ring_start = Engine.get_process_frames()

func _process(_delta: float) -> void:
	if visible: queue_redraw()

func _draw() -> void:
	var pale := Color("#f6ead0")
	var ink := Color("#634538")
	var outline := PackedVector2Array([
		Vector2(0,0),Vector2(3,-2),Vector2(6,0),Vector2(6,10),
		Vector2(9,7),Vector2(12,8),Vector2(13,10),Vector2(16,9),
		Vector2(18,11),Vector2(20,11),Vector2(21,14),Vector2(20,23),
		Vector2(16,28),Vector2(8,28),Vector2(0,18),Vector2(-4,14),
		Vector2(-3,11),Vector2(0,11),Vector2(2,13),Vector2(0,0),
	])
	draw_colored_polygon(outline,pale)
	draw_polyline(outline,ink,1.4,true)
	var progress := float(Engine.get_process_frames()-ring_start)/maxf(1.0,ring_seconds*fps)
	if progress >= 0.0 and progress < 1.0:
		draw_arc(Vector2.ZERO,lerpf(5.0,28.0,progress),0.0,TAU,32,Color(pale,0.72*(1.0-progress)),1.4,true)
