extends RefCounted
## Operate the same visible buttons as the player against an existing saved visit.
signal checkpoint(stage: String, board: Control)

var tree: SceneTree
var main: Control
var game: Node
var board: Control
var assertion: Callable

func _init(owner: SceneTree, host: Control, verify: Callable) -> void:
	tree = owner
	main = host
	game = tree.root.get_node("GameState")
	assertion = verify

func check(ok: bool, message: String) -> void:
	assertion.call(ok,message)

func settle() -> void:
	for frame: int in range(16): await tree.process_frame
	while main.busy or (is_instance_valid(board) and board._pending): await tree.process_frame
func clarity() -> void:
	check(board.flow.primary.is_visible_in_tree(),"every step retains the primary action")
	check(not board.flow.primary.disabled or (board.flow.reason.is_visible_in_tree() and not board.flow.reason.text.is_empty()),"disabled primary states exactly what remains")
func click(button: Button) -> void:
	check(not button.disabled,"necessary choice is usable: "+button.name)
	button.pressed.emit()
	if is_instance_valid(board) and board._pending: check(board.flow.reason.visible and not board.flow.reason.text.is_empty(),"pending action keeps an explicit processing hint")
	await settle()
	if is_instance_valid(board): clarity()


func exercise(first_guide: bool, check_retry: bool) -> void:
	board = main.screen.case_board
	clarity()
	check(board.flow.current == 0,"opening is a separate readable step")
	if first_guide:
		check(board.flow.guide.visible and board.flow.guide_text.size.x > 0 and tree.root.get_visible_rect().encloses(board.flow.guide.get_global_rect()),"new-save first guide stays readable and entirely inside the viewport")
		var target: Control = board.flow._guide_target()
		check(board.flow.guide_arrow.is_visible_in_tree() and target == board.flow.primary and target.is_visible_in_tree(),"first arrow targets the visible start button")
		check(board.flow.guide.get_global_rect().get_center().distance_to(target.get_global_rect().get_center()) > 0,"first arrow spans distinct on-screen positions")
	await click(board.flow.primary)
	check(board.flow.current == 1,"primary starts questions")
	for round_index: int in range(3):
		var choices: Array = board.question_buttons.get_children().filter(func(b: Node) -> bool: return not b.disabled)
		check(not choices.is_empty(),"a necessary question is offered")
		if choices.is_empty(): break
		await click(choices[0])
		if round_index == 0: check(not board.flow.guide.visible,"a committed question consumes this step's first-time guide")
	if board.flow.current == 1: await click(board.flow.primary)
	check(board.flow.current == 2,"three committed questions open the card step")
	for index: int in range(3): await click(board.card_nodes[index])
	checkpoint.emit("cards",board)
	if board.flow.current == 2: await click(board.flow.primary)
	check(board.flow.current == 3,"three committed cards open deduction")
	check(board.public_view.get("review",[]).is_empty(),"answers remain private before closure")
	check(board.drawer_open and board.paper.is_visible_in_tree(),"start deduction primary opens the actual notebook")
	for slot: Dictionary in game.case_board_view().slots:
		var related: Array = board.public_view.evidence.filter(func(row: Dictionary) -> bool: return slot.id in row.slot_ids)
		check(not related.is_empty(),"public material can fill "+slot.id)
		if related.is_empty(): continue
		var tokens: Array = board.evidence_box.get_children().filter(func(b: Node) -> bool: return b.get("evidence_id") == related[0].id)
		await click(tokens[0])
		board.activate_slot(slot.id)
		await settle()
		clarity()
		var candidates: Array = board.slot_nodes[slot.id].find_children("CaseAnswer_*","Button",true,false).filter(func(b: Node) -> bool: return not b.disabled)
		await click(candidates[0])
	check(not board.flow.primary.disabled,"three seals enable closure")
	checkpoint.emit("board",board)
	await click(board.flow.primary)
	check(board.flow.current == 4 and not game.case_board_view().closed,"closure first opens advice selection")
	var advice: Array = board.flow.body.find_children("CaseAdvicePaper_*","Button",true,false)
	check(advice.size() in [2,3],"two or three large advice papers")
	await click(advice[0])
	check(not game.case_board_view().closed,"selecting advice does not yet commit")
	if check_retry:
		var before: Dictionary = game.snapshot()
		tree.root.get_node("SaveService").fail_next_write = true
		await click(board.flow.primary)
		check(game.snapshot() == before and not game.case_board_view().closed,"failed confirmation preserves deductions and advice choice")
	await click(board.flow.primary)
	check(game.case_board_view().closed,"confirmation commits closure")
	check(game.case_echo_view().rows.size() == 3 and not game.case_board_view().has("stars") and game.case_board_view().get("review",[]).is_empty(),"committed closure retains three judgments without leaking corrections or score")
	await click(board.flow.primary)
	check(board.flow.reaction_seen,"reaction precedes result")
	checkpoint.emit("result",board)
