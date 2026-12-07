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
	failures += await _round7(main)
	# Sharing a picture must not crash (headless renders no pixels).
	await main._share_picture("heart")
	# Finishing the last level shows the end-of-path panel.
	main.level_no = count
	main._next_level()
	print("analytics levels tracked: ", Analytics.levels.size())
	print("SMOKE backend=", LevelSource.backend(), " levels=", count, " +daily +20 challenges", " failures=", failures)
	get_tree().quit(1 if failures > 0 else 0)


## Undo, zoom, legend, tour and streak freezes (round 7).
func _round7(main) -> int:
	var f := 0
	main._start_level(30)
	var b: BoardView = main.board
	var s: PuzzleState = b.state
	for i in s.arrows.size():
		if not s.removed[i] and not s.is_free(i) and not s.is_locked(i):
			b._tap(i)
			break
	if main.hearts != main.MAX_HEARTS - 1 or not main.can_undo:
		f += 1
		print("FAIL undo setup hearts=", main.hearts)
	main._undo()
	if main.hearts != main.MAX_HEARTS or main.can_undo:
		f += 1
		print("FAIL undo hearts=", main.hearts)
	b.zoom_at(b.size / 2, 2.0)
	if absf(b.zoom - minf(2.0, BoardView.MAX_ZOOM)) > 0.01:
		f += 1
		print("FAIL zoom ", b.zoom)
	b.zoom_at(b.size / 2, 100.0)
	if b.zoom > BoardView.MAX_ZOOM + 0.001:
		f += 1
		print("FAIL zoom clamp ", b.zoom)
	main._open_legend()
	main.overlay.visible = false
	main._play_tour()
	main.guide.clear()
	# Streak: a missed day is covered by a freeze, and day 7 is a milestone.
	var saved: Dictionary = Save.data.duplicate(true)
	var today := Time.get_unix_time_from_datetime_string(Time.get_date_string_from_system())
	Save.data["daily_done"] = [Time.get_date_string_from_unix_time(today - 2 * 86400)]
	Save.data["streak"] = 6
	Save.data["freezes"] = 1
	if Save.current_streak() != 6:
		f += 1
		print("FAIL freeze keeps streak ", Save.current_streak())
	var r: Dictionary = Save.record_daily_full()
	if r["streak"] != 7 or r["used_freezes"] != 1 or r["milestone"] != 7 or Save.freezes() != 1:
		f += 1
		print("FAIL streak record ", r, " freezes ", Save.freezes())
	Save.data["daily_done"] = [Time.get_date_string_from_unix_time(today - 3 * 86400)]
	Save.data["streak"] = 9
	Save.data["freezes"] = 1
	if Save.current_streak() != 0:
		f += 1
		print("FAIL two missed days with one freeze should break ", Save.current_streak())
	Save.data = saved
	Save.save()
	return f
