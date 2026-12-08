extends RefCounted
## "x% of players passed this level": numbers (LevelStats) and the chip.
## Run from the smoke test (godot --headless --path game -- --smoke).

var f := 0


func check(ok: bool, what: String) -> void:
	if not ok:
		f += 1
		print("FAIL pass rate: ", what)


func run(main) -> int:
	var tree: SceneTree = main.get_tree()
	# Numbers: stable, in range, harder levels lower.
	var normal := []
	var hard := []
	var superh := []
	for n in range(1, mini(LevelSource.count(), LevelSource.MAIN_LEVELS) + 1):
		var l := LevelSource.get_level(n)
		var r := LevelStats.DummyProvider.rate_for(str(n), l)
		check(r >= 9 and r <= 98, "level %d rate %d in range" % [n, r])
		check(r == LevelStats.DummyProvider.rate_for(str(n), l), "level %d rate stable" % n)
		var tg: Array = l.get("tags", [])
		(superh if tg.has("super_hard") else (hard if tg.has("hard") else normal)).append(r)
	var avg := func(a: Array) -> float:
		return a.reduce(func(s, x): return s + x, 0.0) / maxf(1.0, a.size())
	check(LevelStats.DummyProvider.rate_for("1", LevelSource.get_level(1)) >= 90, "level 1 is easy")
	check(avg.call(normal) > avg.call(hard) and avg.call(hard) > avg.call(superh),
		"normal %.0f > hard %.0f > super hard %.0f" % [avg.call(normal), avg.call(hard), avg.call(superh)])
	print("pass rate averages: normal ", avg.call(normal), " hard ", avg.call(hard), " super hard ", avg.call(superh))
	# Server source while offline: falls back to the dummy number.
	LevelStats.clear_cache()
	var s: Dictionary = await LevelStats.fetch("7", LevelSource.get_level(7), "server")
	check(not s.is_empty() and s["source"] == "dummy", "server source offline falls back")
	check(LevelStats.message(s).contains("%d%%" % int(s["rate"])), "message shows the number")
	check(LevelStats.message({}) == "", "no stats, no message")
	LevelStats.clear_cache()

	# The chip: shown on a level start, gone by itself, once per session.
	PassRateChip.reset_session()
	Save.data["trained"] = true
	Save.data["fail_streak"] = 0
	main._start_level(12)
	await tree.create_timer(0.6).timeout
	var chip: Control = main.play.get_node_or_null("PassRateChip")
	check(chip != null, "chip shown at level start")
	if chip:
		var br: Rect2 = main.board.get_rect()
		check(chip.position.x >= br.position.x - 1 and chip.position.x + chip.size.x <= br.end.x + 1, "chip fits the board width")
		check(chip.position.y >= br.position.y and chip.position.y < br.position.y + 60, "chip just under the header")
		var t := InputEventMouseButton.new()
		t.pressed = true
		chip._input(t)
		await tree.create_timer(0.3).timeout
		check(not is_instance_valid(chip), "a tap hides it")
	main._restart()
	await tree.create_timer(0.6).timeout
	check(main.play.get_node_or_null("PassRateChip") == null, "not again after Restart")
	# Fades out by itself; Reduce motion: no slide.
	Sfx.reduced_motion = true
	main._start_level(13)
	await tree.create_timer(0.4).timeout
	chip = main.play.get_node_or_null("PassRateChip")
	check(chip != null, "chip shown with Reduce motion")
	await tree.create_timer(PassRateChip.FADE_IN + PassRateChip.HOLD + PassRateChip.FADE_OUT + 0.3).timeout
	check(main.play.get_node_or_null("PassRateChip") == null, "chip fades out by itself")
	Sfx.reduced_motion = false
	# Not in daily puzzles or challenges.
	main._start_daily()
	await tree.create_timer(0.6).timeout
	check(main.play.get_node_or_null("PassRateChip") == null, "no chip on the daily")
	return f
