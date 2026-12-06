extends Node
## Headless smoke test: plays every level by tapping hinted arrows, with one
## deliberate wrong tap per level.
## Run: godot --headless --path game -- --smoke

func run(main) -> void:
	await get_tree().process_frame
	var failures := 0
	var count: int = LevelSource.count()
	for n in range(1, count + 1 + 21):
		if n <= count:
			main._start_level(n)
		elif n == count + 1:
			main._start_daily()
		else:
			main._start_challenge(100000 + n * 3571)
		var b: BoardView = main.board
		var s: PuzzleState = b.state
		var guard := 0
		var wrong_done := false
		if n > count + 1:
			b.magnet()
			b.start_xray()
		while s.remaining > 0 and guard < 2000:
			guard += 1
			if not wrong_done:
				for i in s.arrows.size():
					if s.is_locked(i):
						b._tap(i)
						assert(not s.removed[i])
				for i in s.arrows.size():
					if not s.removed[i] and not s.is_free(i):
						b._tap(i)
						wrong_done = true
						break
			var h := s.best_hint()
			if h < 0:
				break
			b.anims.erase(h)
			b._tap(h)
		if s.remaining != 0:
			failures += 1
			print("FAIL level ", n, " remaining ", s.remaining)
		await get_tree().process_frame
	# Album names on levels match the album list in level_source.gd.
	for n in [1, 20, 21, 140, 281, 300]:
		var nm := str(LevelSource.get_level(n).get("name", ""))
		if not nm.begins_with(LevelSource.album_of(n)):
			failures += 1
			print("FAIL album name level ", n, ": ", nm)
	# Sharing a picture must not crash (headless renders no pixels).
	await main._share_picture("heart")
	# Finishing the last level shows the end-of-path panel.
	main.level_no = count
	main._next_level()
	print("analytics levels tracked: ", Analytics.levels.size())
	print("SMOKE backend=", LevelSource.backend(), " levels=", count, " +daily +20 challenges", " failures=", failures)
	get_tree().quit(1 if failures > 0 else 0)
