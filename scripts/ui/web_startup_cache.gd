extends RefCounted
## Derived checksums and title resource validation for an immutable export.
const PATH := "res://data/ui/web_startup_cache.json"

static var _loaded := false
static var _cache: Dictionary = {}


static func _digest_valid(value: Variant) -> bool:
	return value is String and value.length() == 64 and value.is_valid_hex_number(false)


static func valid(data: Variant) -> bool:
	if not data is Dictionary or data.size() != 3 or data.get("version") != 1:
		return false
	var title: Variant = data.get("title")
	if not title is Dictionary or title.size() != 2 or not _digest_valid(title.get("key")) or not title.get("missing") is Array:
		return false
	if not title.missing.all(func(value: Variant) -> bool: return value is String and not value.is_empty()):
		return false
	var portraits: Variant = data.get("portrait_digests")
	if not portraits is Dictionary or portraits.is_empty():
		return false
	for key: Variant in portraits:
		if not key is String or not key.begins_with("res://assets/portraits/") or key.contains("..") or key.contains("\\") or not _digest_valid(portraits[key]):
			return false
	return true


static func load_data() -> Dictionary:
	if not _loaded:
		_loaded = true
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
		if valid(data): _cache = data
	return _cache
