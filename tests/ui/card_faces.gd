extends SceneTree
const Art = preload("res://scripts/ui/case_card_art.gd")
const Metrics = preload("res://scripts/ui/viewport_metrics.gd")
const Modal = preload("res://scripts/ui/modal_panel.gd")
var checks := 0
var failures := 0
var board: Control
var view: Dictionary
const LONG_CLUE := "这一张牌指向眼下还没有说出口的想法，先给对方一点时间，再约个方便的时候把事情说清楚。"
class Host extends Control:
	var busy := false
	var shell_header: Control
	var shell_dock: Control
	func show_notice(_text: String) -> void: pass
	func make_modal(node_name: String, title: String, design: Vector2) -> Control:
		var modal := Modal.new()
		modal.name = node_name
		modal.title = title
		modal.design_size = design
		modal.hide()
		add_child(modal)
		return modal
func _initialize() -> void: call_deferred("run")
func check(ok: bool, text: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("R4 CARD FAIL: "+text)
func settle() -> void:
	for frame: int in range(16): await process_frame
func run() -> void:
	DirAccess.make_dir_recursive_absolute("res://.tools/r4-cards")
	var path := "res://.tools/r4-cards/card_art.json"
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_string(JSON.stringify({"version":1,"tarot":{"star":"res://assets/ui/tarot_star.png"}}))
	file.close()
	check(Art.load_index("res://.tools/r4-cards/absent.json").is_empty(),"missing interface file uses fallback")
	var index := Art.load_index(path)
	check(index.has("star") and Art.texture("star",index) != null,"existing interface file resolves real image")
	check(Art.texture("hermit",index) == null,"missing key uses fallback")
	check(Art.texture("star",{"star":"res://assets/absent.webp"}) == null,"missing image uses fallback")
	check(not Art.valid({"version":1,"tarot":{"star":"res://../secret.png"}}),"invalid art paths fail validation")
	var host := Host.new()
	root.add_child(host)
	view = {"enabled":true,"id":"test","visit_id":"test","phase":"cards","round":3,"cards":[],"slots":[],"advice":[],"questions":[],"evidence":[]}
	for i: int in range(5): view.cards.append({"index":i,"revealed":false,"enabled":true})
	board = load("res://scripts/ui/case_board.gd").new()
	board.host = host
	board.public_view_getter = func() -> Dictionary: return view.duplicate(true)
	board.command_submitter = func(_action: String, values: Dictionary) -> Dictionary:
		view.cards[int(values.card_index)].merge({"revealed":true,"enabled":false,"deck_id":"star","name":"星星","mark":"XVII","text":LONG_CLUE+" "+str(values.card_index),"face":"upright"},true)
		return {"success":true}
	host.add_child(board)
	board.card_art_index = {}
	for dimensions: Vector2i in [Vector2i(1280,529),Vector2i(1024,528),Vector2i(1280,538),Vector2i(1280,720),Vector2i(1920,1080)]:
		root.size = dimensions
		await process_frame
		host.size = root.get_visible_rect().size
		board.size = host.size
		await settle()
		board._layout_cards_on_table()
		await settle()
		var metrics := Metrics.measure(board)
		# The existing short-window scroll keeps all five faces at 150 CSS px
		# at 1024×528 too, even when the paper below them needs scrolling.
		for card: Button in board.card_nodes:
			var art := Metrics.css_rect(card.get_node("CardArt"),metrics)
			check(Metrics.snap_css_rect(art,metrics).size.y >= 150.0,"%s: each table face is at least 150 CSS px" % dimensions)
			check(absf(art.size.x/art.size.y-7.0/12.0) < 0.01,"each table face keeps 7:12 ratio")
			for portion: float in [0.15,0.5,0.85]:
				var point := art.position+art.size*Vector2(0.5,portion)
				if board.flow.card_scroll.visible:
					board.flow.card_scroll.scroll_vertical += roundi((point.y-Metrics.css_rect(board.flow.card_scroll,metrics).get_center().y)/metrics.css_per_local_unit.y)
					await settle()
					art = Metrics.css_rect(card.get_node("CardArt"),metrics)
					point = art.position+art.size*Vector2(0.5,portion)
				var motion := InputEventMouseMotion.new()
				motion.position = point/metrics.css_per_local_unit
				motion.global_position = motion.position
				root.push_input(motion,true)
				await process_frame
				check(root.gui_get_hovered_control() == card,"%s: card %s receives real pointer at %.2f" % [dimensions,card.name,portion])
		if not view.cards[0].revealed:
			for card_index: int in range(3):
				board.card_nodes[card_index].pressed.emit()
				while board._pending: await process_frame
			await settle()
		var papers: Array[Rect2] = []
		for card_index: int in range(3):
			var card: Button = board.card_nodes[card_index]
			var strip: Control = card.get_node("CardClueStrip")
			var paper := Metrics.css_rect(strip,metrics)
			var art := Metrics.css_rect(card.get_node("CardArt"),metrics)
			check(strip.visible and strip.text.begins_with(LONG_CLUE.left(6)),"saved clue appears below its card name")
			check(absf(paper.size.x-art.size.x) < 0.01 and strip.mouse_filter == Control.MOUSE_FILTER_IGNORE,"paper matches card width and passes clicks")
			var name_label: Label = card.get_node("CardName")
			var name_end: float = name_label.position.y+name_label.size.y
			check(strip.position.y > name_end or is_equal_approx(strip.position.y,name_end),"paper sits below the name")
			check(strip is Label,"clue uses a plain wrapped label")
			if strip is Label:
				var label := strip as Label
				var font := label.get_theme_font("font")
				var pixels := label.get_theme_font_size("font_size")
				var padding := label.get_theme_stylebox("normal").get_minimum_size().x
				var six := font.get_string_size("国国国国国国",HORIZONTAL_ALIGNMENT_LEFT,-1,pixels).x
				check(label.autowrap_mode != TextServer.AUTOWRAP_OFF and six <= label.size.x-padding,"each line fits at least six Chinese glyphs")
				check(pixels*metrics.css_per_local_unit.y >= 14,"clue uses at least 14 CSS px")
				check(label.get_line_count() == 3 and label.get_visible_line_count() == 3 and label.text.ends_with("…"),"a long clue visibly ends in an ellipsis within three lines")
			for other: Rect2 in papers:
				check(not paper.intersects(other),"adjacent clue papers do not overlap")
			papers.append(paper)
	check(board.card_nodes[0].get_node("CardBlankFace").visible,"missing art shows paper")
	check(board.card_nodes[0].get_node("CardName").text == "星星" and board.card_nodes[0].get_node("CardRank").text == "XVII","fallback includes card name and Roman numeral")
	board.show_card_zoom(0)
	await settle()
	check(is_instance_valid(board.card_zoom) and root.get_visible_rect().encloses(board.card_zoom.get_global_rect()),"revealed card opens a detail paper within the canvas")
	var detail_clue: Label = board.card_zoom.find_child("TarotStoryClue",true,false)
	check(is_instance_valid(detail_clue) and detail_clue.text == view.cards[0].text,"detail shows the entire unabridged clue")
	board.card_zoom.paper_close.pressed.emit()
	await settle()
	check(not is_instance_valid(board.card_zoom),"click closes zoom")
	for card_index: int in range(5):
		var card: Button = board.card_nodes[card_index]
		var was_revealed: bool = view.cards[card_index].revealed
		var click := InputEventMouseButton.new()
		click.position = card.get_node("CardArt").get_global_rect().get_center()
		click.global_position = click.position
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = true
		root.push_input(click,true)
		click = click.duplicate()
		click.pressed = false
		root.push_input(click,true)
		while board._pending: await process_frame
		await settle()
		if was_revealed:
			var clue: Label = board.card_zoom.find_child("TarotStoryClue",true,false) if is_instance_valid(board.card_zoom) else null
			check(is_instance_valid(clue) and clue.text == view.cards[card_index].text,"a real click opens the detail for the correct card")
			if is_instance_valid(board.card_zoom): board.card_zoom.queue_free()
			await settle()
		else:
			check(view.cards[card_index].revealed,"a real click saves the selected card")
	root.size = Vector2i(800,480)
	await process_frame
	host.size = root.get_visible_rect().size
	board.size = host.size
	await settle()
	board.layout_card_faces(320.0,150.0)
	for card_index: int in range(3):
		var narrow_card: Button = board.card_nodes[card_index]
		check(narrow_card.get_node("CardName").visible and not narrow_card.get_node("CardClueStrip").visible,"when six readable glyphs cannot fit only the name remains")
		check(narrow_card.tooltip_text == narrow_card.get_node("CardName").text,"narrow card tooltip also keeps the clue in zoom")
	board.show_card_zoom(0)
	detail_clue = board.card_zoom.find_child("TarotStoryClue",true,false)
	check(is_instance_valid(detail_clue) and detail_clue.text == view.cards[0].text,"narrow card retains its full clue in the detail")
	board.card_zoom.queue_free()
	await settle()
	board.card_art_index = index
	board.refresh()
	check(board.card_nodes[0].get_node("CardArt").texture != null and not board.card_nodes[0].get_node("CardBlankFace").visible,"same revealed card uses B-line art when available")
	print("R4 CARDS: %d checks, %d failures"%[checks,failures])
	host.queue_free()
	await settle()
	quit(1 if failures else 0)
