extends SceneTree
const Fonts = preload("res://scripts/ui/font_policy.gd")
var checks := 0
var failures := 0
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("CRISP FONT FAIL: "+message)
func _initialize() -> void:
	var config := Fonts.load_config()
	for role: String in ["regular","ascii_mono"]:
		var face := load(str(config[role])) as FontFile
		check(face != null,"load body face / "+role)
		if face == null: continue
		check(face.multichannel_signed_distance_field,"runtime MSDF / "+role)
		check(face.msdf_pixel_range == 8 and face.msdf_size == 48,"runtime range and size / "+role)
		check(not face.generate_mipmaps,"font atlas has no mipmaps / "+role)
	var mixed := Fonts.composite() as FontVariation
	check(mixed != null,"composite font loads")
	if mixed != null:
		check(mixed.base_font is FontFile and mixed.base_font.multichannel_signed_distance_field,"numeric composite preserves MSDF")
		check(mixed.fallbacks.size() == 1 and mixed.fallbacks[0].multichannel_signed_distance_field,"Chinese fallback preserves MSDF")
	print("CRISP FONTS: %d checks, %d failures" % [checks,failures])
	quit(1 if failures else 0)
