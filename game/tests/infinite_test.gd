extends Node
## Plays Free run Infinite through the real game (BoardView + PuzzleState +
## the Rust refill) at every difficulty and checks the board never runs out
## of moves, and that the game's own rules agree with the core's solver.
## Run: godot --headless --path game -- --infinite-test

var failures := 0


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		print("INFINITE FAIL: ", what)


func run(main) -> void:
	await get_tree().process_frame
	var saved: Dictionary = Save.data.duplicate(true)
	var fr = main.free_run
	var taps_total := 0
	for d in 4:
		for r in 6:
			fr.settings = fr.DEFAULTS.duplicate()
			fr.settings.merge({"two_way": true, "chain": true, "coin": true, "lock": r % 3 == 2,
				"difficulty": d, "infinite": true, "length": r % 3}, true)
			fr.run_seed = 1000 * d + r + 1
			fr.start(false)
			await get_tree().process_frame
			var b: BoardView = main.board
			var s: PuzzleState = b.state
			for step in 120:
				var free := s.free_arrows()
				if free.is_empty():
					check(s.remaining == 0, "d%d run %d step %d: no free arrow, %d left" % [d, r, step, s.remaining])
					break
				# Mix fast taps (before the last refill has landed) with slow ones.
				var pick: int = free[(step * 7 + r) % free.size()]
				b.anims.erase(pick)
				b._tap(pick)
				taps_total += 1
				var frames := 1 if step % 3 == 0 else 25
				for k in frames:
					await get_tree().process_frame
			check(fr.rescues == 0, "d%d run %d: safety net had to open the board %d times" % [d, r, fr.rescues])
			print("INFINITE d%d run %d: cleared %d, on board %d" % [d, r, fr.cleared, s.remaining])
	# The safety net itself: a board with no move gets one arrow taken out.
	var st := PuzzleState.new()
	st.setup({"width": 3, "height": 3, "arrows": [
		{"cells": [[0, 0], [1, 0]], "dir": "Right"}, {"cells": [[2, 0], [2, 1]], "dir": "Down"},
		{"cells": [[2, 2], [1, 2]], "dir": "Left"}, {"cells": [[0, 2], [0, 1]], "dir": "Up"}]})
	check(st.free_arrows().is_empty(), "test board should be stuck")
	var pick: int = fr.stuck_rescue(st)
	check(pick >= 0, "rescue found no arrow")
	st.remove(pick)
	check(not st.free_arrows().is_empty(), "rescue left the board stuck")
	Save.data = saved
	Save.save()
	print("INFINITE taps=%d failures=%d" % [taps_total, failures])
	get_tree().quit(1 if failures > 0 else 0)
