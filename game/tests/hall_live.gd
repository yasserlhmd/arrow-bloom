extends Node
## Puzzle Hall against a real Nakama (see server/README.md for a local one):
##   godot --headless --path game -- --hall-live --server=http://127.0.0.1:7350


func run(main) -> void:
	var f := 0
	var backend = get_node_or_null("/root/Backend")
	var waited := 0.0
	while backend and not backend.online and waited < 15.0:
		await get_tree().create_timer(0.25).timeout
		waited += 0.25
	if backend == null or not backend.online:
		print("HALL LIVE no server: ", backend.last_error if backend else "no Backend")
		get_tree().quit(1)
		return
	var fr: FreeRun = main.free_run
	var hall: PuzzleHall = fr.hall
	var p := fr.params()
	p.merge({"width": 7, "height": 8, "arrows": 14, "two_way": true, "lock": true, "seed": randi() % 1000000 + 1}, true)
	var l := LevelSource.custom_board(p)
	if l.is_empty():
		l = BoardCode.make_level(5, 5, [{"cells": [[0, 0], [1, 0]], "dir": "Right"}, {"cells": [[0, 2], [0, 1]], "dir": "Up"}])
	var r: Dictionary = await hall.publish(l, "Live test %d" % (randi() % 1000))
	if r.has("error"):
		f += 1
		print("FAIL live publish ", r)
	var id := str(r.get("id", ""))
	hall.open(2)
	await hall.refresh()
	if not hall.by_id.has(id) or not id in hall.section_ids():
		f += 1
		print("FAIL live board not under New ", hall.section_ids())
	hall.play_hall(id)
	await get_tree().create_timer(0.5).timeout
	var b: BoardView = main.board
	var s: PuzzleState = b.state
	var guard := 0
	while s.remaining > 0 and guard < 200:
		guard += 1
		var h := s.best_hint()
		b.anims.erase(h)
		b._tap(h)
	await get_tree().create_timer(2.0).timeout
	await hall.record(id, {"liked": true})
	await hall.refresh()
	var it: Dictionary = hall.by_id.get(id, {})
	var a: Dictionary = it.get("agg", {})
	var mine = it.get("mine", null)
	if int(a.get("players", 0)) != 1 or int(a.get("finishers", 0)) != 1 or int(a.get("likes", 0)) != 1 or not (mine is Dictionary and mine.get("l", false)):
		f += 1
		print("FAIL live stats ", a, " mine ", mine)
	print("HALL LIVE board ", id, " agg ", a, " failures=", f)
	get_tree().quit(1 if f > 0 else 0)
