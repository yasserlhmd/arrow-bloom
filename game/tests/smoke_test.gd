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
