extends RefCounted

const Decks = preload("res://scripts/divination/oracle_cards.gd")
const Schema = preload("res://scripts/divination/case_schema.gd")
const PATH := "res://data/tarot/meanings.json"
const COPY_KEYS := ["intro", "collection", "unrevealed", "general", "story", "upright", "reversed"]
const DIMENSIONS := ["detail_size", "collection_size", "card_size"]
const SIZES := ["art_width", "text_size", "caption_size", "gap"]

static func load_config() -> Dictionary:
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	return value if valid(value, Decks.load_decks().get("tarot",[])) else {}

static func valid(value: Variant, deck: Array) -> bool:
	if not value is Dictionary or value.get("version") != 1 or value.get("version") is bool:
		return false
	var copy: Variant = value.get("copy")
	var layout: Variant = value.get("layout")
	var meanings: Variant = value.get("meanings")
	if not copy is Dictionary or not layout is Dictionary or not meanings is Dictionary:
		return false
	if copy.size() != COPY_KEYS.size() or layout.size() != DIMENSIONS.size()+SIZES.size():
		return false
	for key: String in COPY_KEYS:
		var label: Variant = copy.get(key)
		if not label is String or label.strip_edges().is_empty() or "\n" in label:
			return false
	for key: String in DIMENSIONS:
		var dimension: Variant = layout.get(key)
		if not dimension is Array or dimension.size() != 2 or not dimension.all(_size):
			return false
	for key: String in SIZES:
		if not _size(layout.get(key)): return false
	if deck.is_empty() or meanings.size() != deck.size(): return false
	for card: Dictionary in deck:
		var keywords: Variant = meanings.get(card.id)
		if not keywords is String or keywords.length() < 6 or keywords.length() > 12 or "\n" in keywords or "\r" in keywords:
			return false
	return true

static func _size(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value == floorf(float(value)) and value > 0

static func has_reveals(state: Dictionary) -> bool:
	for visit: Dictionary in state.get("visits",[]):
		if not visit.get("reading",{}).is_empty(): return true
	for visit_case: Dictionary in state.get("divination",{}).get("cases",{}).values():
		if not visit_case.get("board",{}).get("flipped_indices",[]).is_empty(): return true
		for service: Dictionary in visit_case.get("services",{}).values():
			if service.get("method_id") == "tarot" and service.get("status") == "paid": return true
	for run: Dictionary in _practice_runs(state).values():
		if not run.fiction.case.get("board",{}).get("flipped_indices",[]).is_empty(): return true
	return false

static func _practice_runs(state: Dictionary) -> Dictionary:
	return state.get("learning",{}).get("progress",{}).get("fiction",{}).get("runs",{})

## Study exposes only cards already present in committed public readings and flips.
## A case clue takes precedence when the same card also appeared in a lesson.
static func collection(state: Dictionary, definitions: Dictionary, lessons: Dictionary, deck: Array) -> Array[Dictionary]:
	var seen := {}
	for run: Dictionary in _practice_runs(state).values():
		_record_board(seen,run.fiction.case.get("board",{}),lessons)
	for visit: Dictionary in state.get("visits",[]):
		var old_reading: Dictionary = visit.get("reading",{})
		_record_reading(seen,old_reading,old_reading.get("cards",[]))
		var visit_case: Dictionary = state.get("divination",{}).get("cases",{}).get(visit.visit_id,{})
		for service: Dictionary in visit_case.get("services",{}).values():
			if service.get("method_id") == "tarot" and service.get("status") == "paid":
				var result: Dictionary = service.result
				_record_reading(seen,result,result.get("medium",{}).get("cards",[]))
		_record_board(seen,visit_case.get("board",{}),definitions)
	var rows: Array[Dictionary] = []
	for card: Dictionary in deck:
		if not seen.has(card.id): continue
		var row: Dictionary = seen[card.id]
		row.merge({"deck_id":card.id,"name":card.name,"mark":card.mark})
		rows.append(row)
	while rows.size() < deck.size(): rows.append({})
	return rows

static func _record_board(seen: Dictionary, board: Dictionary, definitions: Dictionary) -> void:
	if board.is_empty(): return
	var definition := Schema.definition_for_board(board,definitions)
	if definition.is_empty(): return
	for index: int in board.get("flipped_indices",[]):
		var card: Dictionary = definition.cards[int(board.card_order[index])]
		seen[card.deck_id] = {"face":"reversed" if card.get("is_reversed",false) else "upright", "text":card.text}

static func _record_reading(seen: Dictionary, reading: Dictionary, cards: Array) -> void:
	var text := str(reading.get("text",""))
	if cards.is_empty():
		var id := str(reading.get("card_id",""))
		if not id.is_empty():
			var title := str(reading.get("title",""))
			var face_label := title.get_slice("·",title.count("·")).strip_edges()
			seen[id] = {"face":_reading_face(face_label),"text":text}
		return
	for card: Dictionary in cards:
		seen[card.card_id] = {"face":_reading_face(str(card.get("face",""))),"text":text}

static func _reading_face(label: String) -> String:
	return str({"正位":"upright","逆位":"reversed"}.get(label,""))
