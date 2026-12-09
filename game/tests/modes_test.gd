extends Node
## Time attack and Puzzle rush (scripts/challenge_modes.gd), run from the
## smoke test: runs start from the Modes list, boards grow, a cleared board
## adds time, a mis-tap costs time (Time attack) or a heart that carries over
## (Puzzle rush), the run ends with a result card, personal best and coins.

var failures := 0


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		print("MODES FAIL ", what)


func frames(n := 2) -> void:
	for k in n:
		await get_tree().process_frame


## Clears the board the honest way: tap free arrows until none are left.
func _clear(main) -> void:
	var b: BoardView = main.board
	for guard in 400:
		if b.state.remaining == 0:
			break
		var h := b.state.best_hint()
		if h < 0:
			break
		b.anims.erase(h)
		b._tap(h)
		await frames(1)


func run_in(main, host: Node) -> int:
	host.add_child(self)
	await run(main)
	queue_free()
	return failures


func run(main) -> void:
	var saved: Dictionary = Save.data.duplicate(true)
	Save.data["best_timeattack"] = 0
	Save.data["best_rush"] = 0
	# Board sizes grow along a run, and stay inside the pack.
	for k in ChallengeModes.MODES:
		var first := ChallengeModes.level_for(k, 0, 7)
		var late := ChallengeModes.level_for(k, 12, 7)
		check(first >= 1 and late <= 240 and late > first, "%s boards grow (%d -> %d)" % [k, first, late])
		check(ChallengeModes.level_for(k, 3, 99) == ChallengeModes.level_for(k, 3, 99), "%s board pick is repeatable" % k)
	# Both cards are on the Modes screen.
	check(main.modes_list.find_child("Mode_target", true, false) != null, "Time attack card on Modes")
	check(main.modes_list.find_child("Mode_flame", true, false) != null, "Puzzle rush card on Modes")

	# ---- Time attack
	var coins0 := Save.coins()
	main.cmodes.start(main, "timeattack")
	await frames(3)
	check(main.mode == "timeattack" and main.play.visible, "time attack starts a board")
	check(not main.magnet_btn.visible and not main.undo_btn.visible and not main.hearts_view.visible, "no boosters, no hearts in time attack")
	check(main.coach.visible and main.coach.text.contains("0 cleared"), "status line shows the clock (%s)" % main.coach.text)
	var t0: float = main.cmodes.time_left
	main._on_wrong(0, false)
	check(is_equal_approx(main.cmodes.time_left, t0 - ChallengeModes.penalty_seconds()), "a mis-tap costs %d seconds" % int(ChallengeModes.penalty_seconds()))
	main._on_wrong(0, true)
	check(is_equal_approx(main.cmodes.time_left, t0 - ChallengeModes.penalty_seconds()), "tapping the same blocked arrow again costs nothing")
	var t1: float = main.cmodes.time_left
	await _clear(main)
	for k in 240:
		if main.cmodes.boards == 1 and main.board.state.remaining > 0 and main.play.visible and not main.overlay.visible:
			break
		await frames(1)
	check(main.cmodes.boards == 1, "clearing a board counts it")
	check(main.cmodes.time_left > t1 + ChallengeModes.bonus_seconds() - 5.0, "a cleared board adds time")
	check(main.mode == "timeattack" and main.board.state.remaining == main.board.state.arrows.size(), "the next board starts by itself")
	check(main._board_at_stake(), "leaving mid-run asks first")
	# The clock runs out.
	main.cmodes.time_left = 0.05
	for k in 30:
		if main.overlay.visible:
			break
		await frames(1)
	check(main.overlay.visible and main.board.locked, "time's up shows the result card")
	check(int(Save.data.get("best_timeattack", 0)) == 1, "personal best saved")
	check(Save.coins() == coins0 + ChallengeModes.coins_for(1, true), "coins: per board + best bonus (%d)" % (Save.coins() - coins0))
	main.overlay.visible = false

	# ---- Puzzle rush
	main.cmodes.start(main, "rush")
	await frames(3)
	check(main.mode == "rush" and main.hearts_view.visible and main.hearts == 3, "rush starts with 3 hearts shown")
	main._on_wrong(0, false)
	check(main.cmodes.hearts == 2 and main.hearts == 2, "a mis-tap costs a heart")
	await _clear(main)
	for k in 240:
		if main.cmodes.boards == 1 and main.board.state.remaining > 0 and main.play.visible and not main.overlay.visible:
			break
		await frames(1)
	check(main.cmodes.boards == 1 and main.hearts == 2, "hearts carry over to the next board (%d)" % main.hearts)
	main._on_wrong(0, false)
	main._on_wrong(0, false)
	for k in 60:
		if main.overlay.visible:
			break
		await frames(1)
	check(main.overlay.visible and main.cmodes.hearts == 0, "third mis-tap ends the run")
	check(int(Save.data.get("best_rush", 0)) == 1, "rush best saved")
	check(main._level_key().begins_with("rush-"), "rush level key")
	main.overlay.visible = false
	Save.data = saved
	main._show(main.home)
	print("MODES failures=", failures)
