extends "res://tests/integration/story_playthrough.gd"

const GREETING := "你还记得上次的约定吧？我也还记着。"

class ReturningStudio:
	extends RefCounted
	var returning: Array = []

	func is_available() -> bool:
		return true

	func request_reply(body: Dictionary) -> Dictionary:
		if body.dialogue_mode != "returning_guest":
			return {"ok":false,"reason":"UPSTREAM_INVALID_OR_UNAVAILABLE"}
		returning.append(body.duplicate(true))
		return {"ok":true,"reply":{"intent":"clarify","reply_text":GREETING,"clue_ids":[],"branch_id":"",
			"needs_clarification":true,"error_code":"","mood":"neutral"}}

var studio := ReturningStudio.new()
var returning_openings := 0

func run() -> void:
	game = root.get_node("GameState")
	saves = root.get_node("SaveService")
	rules = JSON.parse_string(FileAccess.get_file_as_string("res://data/story/rules.json"))
	for id: String in rules.case_order:
		definitions[id] = JSON.parse_string(FileAccess.get_file_as_string("res://data/cases/"+id+".json"))
	game.set_people_generation_options(false)
	game.configure_api("","","")
	game._modelscope_dialogue = studio
	save_root = "res://.tools/modelscope-story-tests/"+game.make_id("run")
	saves.base_dir = save_root+"/active"
	await play_route("best")
	if failures == 0 and returning_openings == 0:
		await serve_return_day()
	check(returning_openings > 0,"a returning epilogue used the committed greeting in the normal story route")
	finish()

func serve_return_day() -> void:
	if not (await act("next_day")).get("success",false) or not (await act("read_morning_letters")).get("success",false):
		return
	var daily: Dictionary = game.daily_loop_view()
	while daily.completed < daily.total:
		if not (await act("next_customer")).get("success",false):
			return
		if returning_openings > 0:
			return
		var board: Dictionary = game.case_board_view()
		if board.get("enabled",false) and not await solve_board(board.id):
			return
		if not (await act("end_visit")).get("success",false):
			return
		daily = game.daily_loop_view()

func act(kind: String, fields: Dictionary = {}, command_id: String = "") -> Dictionary:
	var before := studio.returning.size()
	var result := await super.act(kind,fields,command_id)
	if kind == "next_customer" and result.get("success",false) and studio.returning.size() > before:
		var visit: Dictionary = game.active_visit()
		var transcript: Array = game.state.visits.filter(func(row: Dictionary) -> bool: return row.visit_id==visit.visit_id)[0].dialogue
		var commission: Dictionary = game.commission_view()
		check(result.result.get("modelscope_opening")==GREETING and str(visit.dialogue[0].text).begins_with(GREETING),"the returning reply appears only from the committed next_customer result")
		check(not str(transcript[0].text).begins_with(GREETING),"the authored return line remains canonical")
		if commission.get("kind") == "epilogue":
			returning_openings += 1
			check(str(commission.opening).begins_with(GREETING) and str(commission.opening).ends_with(transcript[0].text),"the visible epilogue opening shows the greeting and the original line")
			var latest: Dictionary = studio.returning.back()
			check(latest.known_memories.any(func(row: Dictionary) -> bool: return row.kind=="statement" and str(row.get("memory_id","")).ends_with(":advice")),"returning epilogue receives the latest completed case's actual advice")
	return result
