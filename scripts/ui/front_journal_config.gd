extends RefCounted
const PATH := "res://data/ui/front_journal.json"

static func load_config() -> Dictionary:
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	return value if config_valid(value) else {}

static func config_valid(value: Variant) -> bool:
	if not value is Dictionary or value.get("version") != 1: return false
	for key: String in ["layout","colors","copy"]:
		if not value.get(key) is Dictionary: return false
	for key: String in ["body_font","title_font","gap","primary_width","primary_height","primary_z","primary_padding"]:
		var number: Variant = value.layout.get(key)
		if not (number is int or number is float) or not is_finite(float(number)) or number <= 0: return false
	for key: String in ["avatar","primary_center","ledger_rect"]:
		var row: Variant = value.layout.get(key)
		if not row is Array or row.size() != (4 if key == "ledger_rect" else 2) or not row.all(func(n: Variant) -> bool: return (n is int or n is float) and is_finite(float(n)) and n > 0): return false
	for n: Variant in value.layout.primary_center:
		if n >= 1: return false
	var silhouette: Variant = value.layout.get("avatar_silhouette")
	if not silhouette is Dictionary: return false
	for key: String in ["head","shoulders"]:
		var shape: Variant = silhouette.get(key)
		if not shape is Array or shape.size() != (3 if key == "head" else 4) or not shape.all(func(n: Variant) -> bool: return (n is int or n is float) and n > 0 and n < 1): return false
	var head: Array = silhouette.head
	var shoulders: Array = silhouette.shoulders
	if head[0]-head[2] < 0 or head[0]+head[2] > 1 or head[1]-head[2] < 0 or head[1]+head[2] > shoulders[1]: return false
	if shoulders[0]+shoulders[2] > 1 or shoulders[1]+shoulders[3] > 1: return false
	for key: String in ["current","ink","muted"]:
		if not value.colors.get(key) is String or not Color.html_is_valid(value.colors[key]): return false
	for key: String in ["queue_heading","notes_heading","today_format","summary_pending","ledger_name","ledger_target","review","review_unavailable","study_during_visit","next_unavailable","new_letter","all_served","waiting","current","served"]:
		if not value.copy.get(key) is String or value.copy[key].strip_edges().is_empty(): return false
	return true
