extends Control
## Decoration only. Case names and the total are regular text controls.
var brightness := 0.0
var colors: Dictionary = {}

func _draw() -> void:
	if colors.is_empty(): return
	var amber := Color(colors.amber)
	var ink := Color(colors.dark).lerp(amber,brightness)
	var center := Vector2(size.x*0.5,size.y*0.72)
	var width := maxf(1,size.x*0.045)
	draw_arc(center,size.x*0.35,0,PI,24,ink,width,true)
	draw_line(Vector2(size.x*0.15,size.y*0.72),Vector2(size.x*0.85,size.y*0.72),ink,width,true)
	draw_line(Vector2(size.x*0.32,size.y*0.96),Vector2(size.x*0.68,size.y*0.96),ink,width,true)
	var flame := PackedVector2Array([Vector2(size.x*0.5,size.y*0.08),Vector2(size.x*0.68,size.y*0.42),Vector2(size.x*0.5,size.y*0.57),Vector2(size.x*0.35,size.y*0.43)])
	if brightness>0:
		amber.a = brightness
		draw_colored_polygon(flame,amber)
	else:
		flame.append(flame[0])
		draw_polyline(flame,ink,width,true)
