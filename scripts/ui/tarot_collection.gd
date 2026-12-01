extends RefCounted

const UI = preload("res://scripts/ui/ui_kit.gd")
const Units = preload("res://scripts/ui/ui_units.gd")
const CardArt = preload("res://scripts/ui/case_card_art.gd")
const CardDetail = preload("res://scripts/ui/case_card_zoom.gd")
const Reference = preload("res://scripts/divination/tarot_reference.gd")
const Modal = preload("res://scripts/ui/modal_panel.gd")
const Config = preload("res://scripts/ui/case_board_config.gd")

static func open(host: Control, rows: Array[Dictionary]) -> void:
	var config := Reference.load_config()
	if rows.is_empty() or config.is_empty(): return
	var size: Array = config.layout.collection_size
	var modal: Modal = host.make_modal("TarotCollectionWindow",config.copy.collection,Vector2(size[0],size[1]))
	modal.set_meta("tarot_reference_modal",true)
	modal.close_requested.connect(func():
		modal.hide()
		modal.queue_free())
	var layout := VBoxContainer.new()
	modal.mount(layout)
	var availability := UI.label("",int(config.layout.caption_size),UI.MUTED)
	availability.name = "TarotCollectionAvailability"
	availability.hide()
	layout.add_child(availability)
	var column := modal.scroll_column("TarotCollectionScroll",layout)
	var grid := HFlowContainer.new()
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Units.constant(grid,"h_separation",float(config.layout.gap),0)
	Units.constant(grid,"v_separation",float(config.layout.gap),1)
	column.add_child(grid)
	var art_index := CardArt.load_index()
	var back := load(str(Config.load_config().assets.card_back)) as Texture2D
	for index: int in range(rows.size()):
		var row: Dictionary = rows[index]
		var revealed := not row.is_empty()
		var button := UI.button("",func(): CardDetail.open(host,row,art_index))
		button.name = ("TarotCollectionFace_" if revealed else "TarotCollectionBack_") + str(index)
		button.disabled = not revealed
		if revealed:
			button.tooltip_text = str(row.name)
		else:
			UI.explain_disabled(button,func(message: String):
				availability.text = message
				availability.show())
			UI.set_disabled_reason(button,str(config.copy.unrevealed))
		var bounds: Array = config.layout.card_size
		Units.minimum(button,Vector2(bounds[0],bounds[1]))
		grid.add_child(button)
		var inside := VBoxContainer.new()
		inside.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(inside)
		inside.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		var art := TextureRect.new()
		art.texture = CardArt.texture(row.deck_id,art_index) if revealed else back
		art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		art.size_flags_vertical = Control.SIZE_EXPAND_FILL
		art.mouse_filter = Control.MOUSE_FILTER_IGNORE
		inside.add_child(art)
		if revealed:
			var caption := UI.label(row.name,int(config.layout.caption_size))
			caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			inside.add_child(caption)
	modal.present()
