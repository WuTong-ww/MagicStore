extends RefCounted
## The same paper dialog serves a case card and its saved collection entry.

const Modal = preload("res://scripts/ui/modal_panel.gd")
const UI = preload("res://scripts/ui/ui_kit.gd")
const Units = preload("res://scripts/ui/ui_units.gd")
const Art = preload("res://scripts/ui/case_card_art.gd")
const Reference = preload("res://scripts/divination/tarot_reference.gd")

static func open(host: Control, row: Dictionary, art_index: Dictionary) -> Modal:
	if not is_instance_valid(host) or not host.has_method("make_modal"): return null
	var config := Reference.load_config()
	var id := str(row.get("deck_id",""))
	if config.is_empty() or not config.meanings.has(id): return null
	var title := str(row.get("name",""))
	var orientation := str(config.copy.get(row.get("face",""),""))
	if not orientation.is_empty(): title += " · " + orientation
	var size: Array = config.layout.detail_size
	var modal: Modal = host.make_modal("TarotCardDetail",title,Vector2(size[0],size[1]))
	modal.set_meta("tarot_reference_modal",true)
	modal.close_requested.connect(func():
		modal.hide()
		modal.queue_free())
	var body := HBoxContainer.new()
	Units.constant(body,"separation",float(config.layout.gap),0)
	modal.mount(body)
	var texture := Art.texture(id,art_index)
	if texture != null:
		var art := TextureRect.new()
		art.texture = texture
		art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		art.mouse_filter = Control.MOUSE_FILTER_IGNORE
		Units.minimum(art,Vector2(float(config.layout.art_width),0))
		body.add_child(art)
	var scroll := ScrollContainer.new()
	scroll.name = "TarotDetailScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(scroll)
	var copy := VBoxContainer.new()
	copy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Units.constant(copy,"separation",float(config.layout.gap))
	scroll.add_child(copy)
	var caption_size := int(config.layout.caption_size)
	var text_size := int(config.layout.text_size)
	copy.add_child(UI.label(config.copy.general,caption_size))
	var meaning := UI.label(config.meanings[id],text_size)
	meaning.name = "TarotGeneralMeaning"
	copy.add_child(meaning)
	var story := UI.label(config.copy.story,caption_size)
	story.name = "TarotStoryHeading"
	copy.add_child(story)
	var clue := UI.label(str(row.get("text","")),text_size)
	clue.name = "TarotStoryClue"
	copy.add_child(clue)
	modal.present()
	return modal
