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
	failures += await _round8(main)
	failures += await _replays(main)
	failures += await _free_run(main)
	failures += await _editor(main)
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


## Splash/home/map/shop/training/Zen (round 8).
func _round8(main) -> int:
	var f := 0
	var saved: Dictionary = Save.data.duplicate(true)
	# Training: every board is solvable, wrong taps are free.
	for step in Training.count():
		main._start_training(step)
		var b: BoardView = main.board
		var s: PuzzleState = b.state
		for i in s.arrows.size():
			if not s.is_free(i):
				b._tap(i)
				break
		if main.hearts != main.MAX_HEARTS:
			f += 1
			print("FAIL training cost a heart")
		var guard := 0
		while s.remaining > 0 and guard < 50:
			guard += 1
			var h := s.best_hint()
			if h < 0:
				break
			b.anims.erase(h)
			b._tap(h)
		if s.remaining != 0:
			f += 1
			print("FAIL training board ", step + 1, " not solvable")
	# Zen: a wrong tap arms the arrow; it leaves by itself once clear.
	main._start_zen()
	var zb: BoardView = main.board
	var zs: PuzzleState = zb.state
	var armed := -1
	for i in zs.arrows.size():
		if not zs.removed[i] and not zs.is_free(i) and not zs.is_locked(i):
			zb._tap(i)
			armed = i
			break
	if armed >= 0:
		if not zb.armed.has(armed) or main.zen_mistakes != 1 or main.hearts != main.MAX_HEARTS:
			f += 1
			print("FAIL zen arm ", zb.armed, " mistakes ", main.zen_mistakes)
		var guard2 := 0
		while not zs.removed[armed] and guard2 < 400:
			guard2 += 1
			var h := zs.best_hint()
			if h >= 0 and h != armed:
				zb.anims.erase(h)
				zb._tap(h)
			for k in 3:
				await get_tree().process_frame
			zb._process(0.2)
		if not zs.removed[armed]:
			f += 1
			print("FAIL armed arrow never launched")
	# Map: nodes laid out, locked levels refuse, replay works.
	Save.data["level"] = 25
	main._open_map(25)
	await get_tree().process_frame
	if main.map_view.count != 60 or main.map_view.node_pos(25) == Vector2.ZERO:
		f += 1
		print("FAIL map count ", main.map_view.count)
	main._map_tap(3)
	main.overlay.visible = false
	main._map_tap(25)
	if main.level_no != 25 or main.mode != "level":
		f += 1
		print("FAIL map start level")
	# Shop: buying moves coins into items.
	Save.data["coins"] = 1000
	main._open_shop()
	main._buy("magnet3")
	if Save.item("magnets") < 3 or Save.coins() != 700:
		f += 1
		print("FAIL shop magnet ", Save.item("magnets"), " ", Save.coins())
	Save.data["gift_day"] = ""
	main._claim_gift()
	if Save.coins() != 700 + main.GIFT_COINS:
		f += 1
		print("FAIL gift")
	main._start_level(30)
	var before := Save.item("magnets")
	main._use_magnet()
	if Save.item("magnets") != before - 1:
		f += 1
		print("FAIL magnet from inventory")
	# Home for a first-time player sends Play to training.
	Save.data["level"] = 1
	Save.data["trained"] = false
	main._show(main.home)
	main._home_play()
	if main.mode != "training":
		f += 1
		print("FAIL first Play should open training")
	main._pause()
	main.overlay.visible = false
	main._open_settings()
	main.overlay.visible = false
	# Music volume: 0 mutes the Music bus, and it is remembered.
	var mv: float = Sfx.music_volume
	Sfx.music_volume = 0.0
	if not AudioServer.is_bus_mute(AudioServer.get_bus_index("Music")) or float(Save.data["settings"].get("music_volume", -1)) != 0.0:
		f += 1
		print("FAIL music volume mute")
	Sfx.music_volume = mv
	# Not muted by default; the speaker button toggles the master bus.
	if Sfx.muted or AudioServer.is_bus_mute(0):
		f += 1
		print("FAIL starts muted")
	main._toggle_mute()
	if not AudioServer.is_bus_mute(0):
		f += 1
		print("FAIL mute button")
	main._toggle_mute()
	# The splash runs its whole timeline (sounds included) without errors.
	main._splash()
	var art = main.get_child(main.get_child_count() - 1).get_child(1)
	art._process(0.0)
	for step in 40:
		art._process(0.1)
	if not art._fired.has("end"):
		f += 1
		print("FAIL splash timeline")
	main._show(main.home)
	Save.data = saved
	Save.save()
	return f


func _replays(main) -> int:
	var t = load("res://tests/replay_test.gd").new()
	add_child(t)
	var f: int = await t.run(main)
	t.queue_free()
	return f


## Custom free run: settings screen, Finite board, Infinite refills, hearts.
func _free_run(main) -> int:
	var f := 0
	var saved: Dictionary = Save.data.duplicate(true)
	var fr: FreeRun = main.free_run
	if not FreeRun.available():
		print("free run skipped: no live Rust core")
		return 0
	fr.open()
	if not fr.screen.visible or main.home.visible:
		f += 1
		print("FAIL free run screen not shown")
	fr._surprise()
	# Finite, every special type, Expert: the board follows the settings.
	fr.settings.merge({"width": 8, "height": 10, "arrows": 24, "length": 1, "two_way": true, "chain": true,
		"coin": true, "lock": true, "difficulty": 3, "infinite": false, "hearts": false}, true)
	fr.start(true)
	var b: BoardView = main.board
	var s: PuzzleState = b.state
	if main.mode != "free" or s.w != 8 or s.h != 10 or s.arrows.size() != 24:
		f += 1
		print("FAIL free run finite board ", main.mode, " ", s.w, "x", s.h, " arrows ", s.arrows.size())
	var guard := 0
	while s.remaining > 0 and guard < 500:
		guard += 1
		var h := s.best_hint()
		if h < 0:
			break
		b.anims.erase(h)
		b._tap(h)
	if s.remaining != 0:
		f += 1
		print("FAIL free run finite board not cleared, left ", s.remaining)
	# Infinite: the count stays up, new arrows start blocked, never stuck.
	fr.settings.merge({"width": 7, "height": 9, "arrows": 16, "difficulty": 2, "infinite": true, "lock": true, "chain": false}, true)
	fr.start(true)
	b = main.board
	s = b.state
	var start_n := s.remaining
	var blocked_spawns := 0
	var spawns := 0
	for step in 80:
		var before := s.arrows.size()
		var h := s.best_hint()
		if h < 0:
			f += 1
			print("FAIL infinite board stuck at step ", step)
			break
		b.anims.erase(h)
		b._tap(h)
		for j in range(before, s.arrows.size()):
			spawns += 1
			if not s.is_free(j):
				blocked_spawns += 1
	if spawns < 70 or blocked_spawns != spawns:
		f += 1
		print("FAIL infinite spawns ", spawns, " blocked ", blocked_spawns)
	if s.remaining < start_n - 2 or fr.cleared < 80:
		f += 1
		print("FAIL infinite count ", s.remaining, " of ", start_n, " cleared ", fr.cleared)
	main._refresh_hud()
	if not main.progress_pill.label_override.begins_with("Cleared"):
		f += 1
		print("FAIL infinite progress label")
	fr.finish()
	if fr.best() < 80:
		f += 1
		print("FAIL infinite best not saved ", fr.best())
	main.overlay.visible = false
	# Hearts on: three different blocked taps end the run.
	fr.settings["hearts"] = true
	fr.settings["infinite"] = false
	fr.start(true)
	b = main.board
	s = b.state
	var wrongs := 0
	for i in s.arrows.size():
		if wrongs < 3 and not s.removed[i] and not s.is_free(i) and not s.is_locked(i):
			b.anims.clear()
			b._tap(i)
			wrongs += 1
	if wrongs == 3 and (main.hearts != 0 or not b.locked):
		f += 1
		print("FAIL free run hearts ", main.hearts)
	# Restart replays the same board.
	fr.settings["hearts"] = false
	fr.start(true)
	var first: Array = main.board.level["arrows"].duplicate(true)
	main._restart()
	if JSON.stringify(first) != JSON.stringify(main.board.level["arrows"]):
		f += 1
		print("FAIL free run restart changed the board")
	main.overlay.visible = false
	main._show(main.home)
	Save.data = saved
	Save.save()
	print("free run ok: infinite spawns ", spawns, " all blocked")
	return f


## Level editor: draw, loop detection, codes, beat-before-share, friend boards.
func _editor(main) -> int:
	var f := 0
	var saved: Dictionary = Save.data.duplicate(true)
	var fr: FreeRun = main.free_run
	fr.open_editor()
	var ed: BoardEditor = fr.editor
	ed.clear()
	ed.w = 6
	ed.h = 6
	# Two arrows facing each other can never leave.
	ed.add_path([Vector2i(0, 0), Vector2i(1, 0)])
	ed.add_path([Vector2i(3, 0), Vector2i(2, 0)])
	if ed.result["ok"] or ed.result["stuck"].size() != 2 or not ed.share_btn.disabled:
		f += 1
		print("FAIL editor loop not caught ", ed.result)
	# Flip one: now both can leave.
	ed.tool = "flip"
	ed.tap_cell(Vector2i(3, 0))
	if not ed.result["ok"]:
		f += 1
		print("FAIL editor flip ", ed.arrows)
	# An arrow pointing into its own body is refused.
	var n := ed.arrows.size()
	ed.add_path([Vector2i(0, 3), Vector2i(0, 2), Vector2i(1, 2), Vector2i(1, 3), Vector2i(1, 4), Vector2i(0, 4)])
	if ed.arrows.size() != n + 1:
		f += 1
		print("FAIL editor path ")
	ed.add_path([Vector2i(3, 3), Vector2i(4, 3), Vector2i(4, 4), Vector2i(3, 4)])
	if ed.arrows.size() != n + 2:
		f += 1
		print("FAIL editor U-turn arrow")
	ed.add_path([Vector2i(5, 1), Vector2i(5, 2), Vector2i(4, 2), Vector2i(4, 1), Vector2i(3, 1), Vector2i(3, 2)])
	# One-cell arrow, turned; type and lock tools; undo.
	ed.tool = "draw"
	ed.tap_cell(Vector2i(5, 5))
	ed.tap_cell(Vector2i(5, 5))
	var one: Dictionary = ed.arrows[ed._occupant(Vector2i(5, 5))]
	if one["dir"] != "Down":
		f += 1
		print("FAIL editor turn ", one)
	ed.tool = "type"
	ed.tap_cell(Vector2i(0, 0))
	ed.tool = "lock"
	ed.tap_cell(Vector2i(5, 5))
	ed.tap_cell(Vector2i(3, 0))
	if ed.arrows[ed._occupant(Vector2i(5, 5))].get("key", null) == null:
		f += 1
		print("FAIL editor lock")
	var before := JSON.stringify(_norm(ed.arrows))
	ed.tool = "erase"
	ed.tap_cell(Vector2i(3, 0))
	if ed.arrows[ed._occupant(Vector2i(5, 5))].get("key", null) != null:
		f += 1
		print("FAIL erasing the key should drop the lock")
	ed.undo()
	if JSON.stringify(_norm(ed.arrows)) != before:
		f += 1
		print("FAIL editor undo")
	# Codes round-trip exactly, including every arrow type, and damage is caught.
	var lvls := [ed.level()]
	if FreeRun.available():
		fr.settings.merge({"two_way": true, "chain": true, "coin": true, "lock": true, "width": 12, "height": 14}, true)
		var p := fr.params()
		p["arrows"] = 60
		lvls.append(LevelSource.custom_board(p))
	for l in lvls:
		var code := BoardCode.encode(l)
		var back := BoardCode.decode("Try this: " + main.SHARE_URL + BoardCode.LINK_PREFIX + code)
		if back.is_empty() or JSON.stringify(_norm(back["arrows"])) != JSON.stringify(_norm(l["arrows"])):
			f += 1
			print("FAIL board code round trip ", code)
		var bad := code.substr(0, 10) + ("A" if code[10] != "A" else "B") + code.substr(11)
		if not BoardCode.decode(bad).is_empty():
			f += 1
			print("FAIL damaged code accepted")
	# Share only after the creator beats it.
	ed._changed()
	if not ed.result["ok"] or not ed.share_btn.disabled:
		f += 1
		print("FAIL share should wait for a win ", ed.result)
	ed.test_play()
	var b: BoardView = main.board
	var s: PuzzleState = b.state
	var guard := 0
	while s.remaining > 0 and guard < 200:
		guard += 1
		var h := s.best_hint()
		if h < 0:
			break
		b.anims.erase(h)
		b._tap(h)
	await get_tree().create_timer(1.6).timeout
	if s.remaining != 0 or ed.beaten_code != BoardCode.encode(ed.level()):
		f += 1
		print("FAIL test play win not recorded")
	main.overlay.visible = false
	fr.open_editor()
	if ed.share_btn.disabled:
		f += 1
		print("FAIL share still locked after beating it")
	ed.share()
	main.overlay.visible = false
	# A friend opens the code and plays the same board.
	if not BoardEditor.open_code(main, fr, BoardCode.encode(ed.level())) or main.board.state.arrows.size() != ed.arrows.size():
		f += 1
		print("FAIL friend board")
	if BoardEditor.open_code(main, fr, "nonsense"):
		f += 1
		print("FAIL nonsense code opened")
	main.overlay.visible = false
	main._show(main.home)
	Save.data = saved
	Save.save()
	print("editor ok")
	return f


func _norm(arrows: Array) -> Array:
	var out := []
	for a in arrows:
		out.append(FreeRun._clean(a))
	return out
