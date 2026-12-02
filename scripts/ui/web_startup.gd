extends Node
## Export entry scene. Keep Main and its dependencies out of the engine entry task.

const MAIN_SCENE := "res://scenes/main.tscn"


func _ready() -> void:
	var web := OS.has_feature("web")
	if web:
		JavaScriptBridge.eval("performance.mark('magicstore:bootstrap-ready'); window.MagicStoreBoot?.initializationProgress?.(0.1)",true)
	await GameState.wait_for_startup()
	var tree := get_tree()
	await tree.process_frame
	if web: JavaScriptBridge.eval("performance.mark('magicstore:main-scene-load-start')",true)
	var main_scene := load(MAIN_SCENE) as PackedScene
	if web: JavaScriptBridge.eval("performance.mark('magicstore:main-scene-load-end')",true)
	if main_scene == null or tree.change_scene_to_packed(main_scene) != OK:
		push_error("Could not load the main shop scene")
		if web: JavaScriptBridge.eval("window.MagicStoreBoot?.startupFailed?.('Could not load the main shop scene')",true)
