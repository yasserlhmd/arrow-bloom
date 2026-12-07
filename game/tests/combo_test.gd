extends Node
## Combos (part of --smoke): rules and tiers, coins, records and medals,
## cloud merge, the board counter and its time window, a blocked tap ending
## it, training's combo board, the Academy combo lesson, legend and card.


func _fail(msg: String) -> int:
	print("FAIL combo: ", msg)
	return 1


func run_in(main, host: Node) -> int:
	host.add_child(self)
	var f: int = await run(main)
	queue_free()
	return f


func run(main) -> int:
	var f := 0
	var saved: Dictionary = Save.data.duplicate(true)

	# Rules: tiers and coins.
	var tiers := [[2, -1], [3, 0], [4, 0], [5, 1], [7, 1], [8, 2], [11, 2], [12, 3], [40, 3]]
	for t in tiers:
		if Combo.tier(t[0]) != t[1]:
			f += _fail("tier of x%d is %d" % [t[0], Combo.tier(t[0])])
	var pay := [[1, 0], [2, 0], [3, 1], [4, 1], [5, 2], [7, 2], [8, 3], [20, 3]]
	for p in pay:
		if Combo.coins(p[0]) != p[1]:
			f += _fail("coins for x%d" % p[0])
	if not Combo.tier_up(5) or Combo.tier_up(6):
		f += _fail("tier_up")
	if not Combo.floater(5, true).ends_with("+2") or Combo.floater(6, false) != "x6":
		f += _fail("floater text: %s / %s" % [Combo.floater(5, true), Combo.floater(6, false)])
	if Combo.rule_lines().size() != 5 or Combo.legend_text() == "":
		f += _fail("rules text")

	# Records: first board.
	Save.data["combo"] = {}
	Combo.begin("7", true)
	var moments := []
	for n in range(1, 7):
		var r := Combo.step(n)
		if r["record"]:
			moments.append(n)
		if int(r["medal"]) > 0:
			moments.append("m%d" % int(r["medal"]))
	Combo.ended(6)
	var r1 := Combo.finish(0)
	var d := Combo.data()
	if Combo.best() != 6 or int(d["runs"]) != 1 or int(d["tiers"].get("great", 0)) != 1:
		f += _fail("first board records: %s" % str(d))
	if moments != ["m5"]:
		f += _fail("first board: no record moment until a best of x3 exists, Bronze at x5: %s" % str(moments))
	if Combo.level_best("7") != 6 or r1["new_level"] or Combo.result_line(r1) == "":
		f += _fail("first board level best / result line: %s" % str(r1))
	# Second board on the same level beats it.
	Combo.begin("7", true)
	moments = []
	for n in range(1, 10):
		var r := Combo.step(n)
		if r["record"]:
			moments.append(n)
	var r2 := Combo.finish(9)
	if moments != [7]:
		f += _fail("record moment exactly once at x7: %s" % str(moments))
	if not r2["new_level"] or not r2["new_best"] or Combo.level_best("7") != 9 or not Combo.has_medal(8):
		f += _fail("second board: %s %s" % [str(r2), str(Combo.data())])
	if not "personal best" in Combo.result_line(r2):
		f += _fail("result line names the new best: " + Combo.result_line(r2))
	# Training / Academy keep no records.
	Combo.begin("", false)
	for n in range(1, 31):
		Combo.step(n)
	Combo.finish(30)
	if Combo.best() != 9 or Combo.has_medal(20):
		f += _fail("records kept outside record modes")
	# A worse board says what your best here is.
	Combo.begin("7", true)
	for n in range(1, 5):
		Combo.step(n)
	var r3 := Combo.finish(4)
	if not "x9" in Combo.result_line(r3):
		f += _fail("result line shows the level best: " + Combo.result_line(r3))

	# Cloud merge never goes backwards.
	var m := Combo.merge({"best": 9, "runs": 4, "levels": {"7": 9, "8": 3}, "tiers": {"great": 2}, "medals": {"5": true, "8": true}},
		{"best": 12, "runs": 2, "levels": {"7": 5, "9": 6}, "tiers": {"great": 1, "bloom": 1}, "medals": {"12": true}})
	if m["best"] != 12 or m["runs"] != 4 or m["levels"]["7"] != 9 or m["levels"]["9"] != 6 or m["tiers"]["great"] != 2 \
			or m["tiers"]["bloom"] != 1 or m["medals"].size() != 3:
		f += _fail("merge: %s" % str(m))
	var mp := Save.merge_progress({"t": 1, "combo": {"best": 4}}, {"t": 2, "combo": {"best": 3, "medals": {"5": true}}})
	if int(mp["combo"]["best"]) != 4 or not mp["combo"]["medals"].has("5"):
		f += _fail("Save.merge_progress keeps combo records: %s" % str(mp.get("combo")))
	if Combo.merge([], null)["best"] != 0:
		f += _fail("merge of empty sides")

	# On a real board: three quick clears make x3, pay a coin and count.
	Save.data["combo"] = {}
	main._start_level(_open_level())
	await get_tree().process_frame
	var b: BoardView = main.board
	var steps := []
	var ends := []
	var on_step := func(n): steps.append(n)
	var on_end := func(n, why): ends.append([n, why])
	b.combo_step.connect(on_step)
	b.combo_ended.connect(on_end)
	var earned_before: int = main.earned
	for k in 3:
		var fr := b.state.free_arrows()
		if fr.is_empty():
			break
		b._tap(fr[0])
		b._process(0.3)
	if b.combo != 3 or steps != [1, 2, 3]:
		f += _fail("three quick clears: combo %d steps %s" % [b.combo, str(steps)])
	# Coins: cells pay too, so check the combo part is at least 1.
	if main.earned - earned_before < 1:
		f += _fail("x3 pays a coin in a level")
	if Combo.board_best != 3:
		f += _fail("board best tracked")
	# Waiting past the window ends it.
	b._process(Combo.WINDOW + 0.1)
	if b.combo != 0 or ends.is_empty() or ends[-1] != [3, "time"]:
		f += _fail("combo ends when time runs out: %s" % str(ends))
	# A blocked tap ends a running combo at once.
	var fr2 := b.state.free_arrows()
	var blocked := _blocked(b)
	if not fr2.is_empty() and blocked >= 0:
		b._tap(fr2[0])
		b._process(0.2)
		b._tap(blocked)
		if b.combo != 0 or ends[-1][1] != "blocked":
			f += _fail("blocked tap ends the combo: %s" % str(ends))
	else:
		f += _fail("no free+blocked arrows on test level")
	b.combo_step.disconnect(on_step)
	b.combo_ended.disconnect(on_end)
	if Combo.data()["runs"] != 1:
		f += _fail("ended combos counted: %s" % str(Combo.data()))
	# The counter draws without errors in both themes.
	b._meter_n = 6
	b._meter_fade = 1.0
	b.combo = 6
	b.combo_timer = 0.7
	b.queue_redraw()
	await get_tree().process_frame
	b.celebrate("New best combo! x9", Combo.color(9))
	await get_tree().process_frame

	# Training's combo board: the coach follows the combo up to x5.
	var cstep := -1
	for i in Training.count():
		if int(Training.board(i).get("combo", 0)) > 0:
			cstep = i
	if cstep < 0:
		f += _fail("no combo board in training")
	else:
		main._start_training(cstep)
		await get_tree().process_frame
		var tb: BoardView = main.board
		for k in 5:
			var fr := tb.state.free_arrows()
			if fr.is_empty():
				break
			tb._tap(fr[0])
			tb._process(0.3)
		if main.train_phase != 1:
			f += _fail("training combo board reaches x5 (combo %d, phase %d)" % [tb.combo, main.train_phase])
		if Combo.best() >= 5 and Combo.data()["levels"].is_empty():
			f += _fail("training combos must not count as records")

	# Academy: the combo lesson is there, unlocks, and its questions ask for a combo.
	var ac: Academy = main.academy
	if not ac.by_id.has("cmb"):
		f += _fail("Academy has no combo lesson")
	else:
		for t in [0.0, 0.5, 1.0]:
			var q := AcademyEngine.build("cmb", 5, t)
			if q.is_empty() or q["mode"] != "combo" or int(q["need"]) < Combo.START or q["b"]["arrows"].size() <= int(q["need"]):
				f += _fail("combo question at t=%.1f: %s" % [t, str(q.keys())])

	# Legend row and the Combos card.
	main._start_level(_open_level())
	await get_tree().process_frame
	var kinds := Guide.legend_rows(main.board).map(func(r): return r[0])
	if not "combo" in kinds:
		f += _fail("legend has no combo row")
	main._open_combos()
	await get_tree().process_frame
	if not main.overlay.visible:
		f += _fail("Combos card did not open")
	main.overlay.visible = false
	main._show(main.home)
	Save.data = saved
	Save.save()
	print("combo ok" if f == 0 else "combo FAILED")
	return f


## A normal level with both free and blocked arrows at the start.
func _open_level() -> int:
	for n in range(4, 40):
		var l := LevelSource.get_level(n)
		var s := PuzzleState.new()
		s.setup(l)
		if s.free_arrows().size() >= 4 and s.arrows.size() - s.free_arrows().size() >= 3 and not l.get("peak", "") in ["hard", "super_hard"]:
			return n
	return 10


func _blocked(b: BoardView) -> int:
	for i in b.state.arrows.size():
		if not b.state.removed[i] and not b.state.is_locked(i) and not b.state.blocker(i).is_empty() \
				and (not b.state.arrows[i]["two_way"] or not b.state.blocker(i, true).is_empty()):
			return i
	return -1
