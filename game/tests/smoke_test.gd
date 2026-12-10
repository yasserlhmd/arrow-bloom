extends Node
## Headless smoke test: plays every level by tapping hinted arrows, with one
## deliberate wrong tap per level.
## Run: godot --headless --path game -- --smoke

func run(main) -> void:
	await get_tree().process_frame
	var failures := 0
	var count: int = LevelSource.count()
	# The fixed path, a stretch of the endless path, a few far levels, then
	# the daily and 20 challenges.
	var plan: Array = []
	for n in range(1, mini(count, LevelSource.MAIN_LEVELS) + 1):
		plan.append(n)
	if count > LevelSource.MAIN_LEVELS:
		for n in range(301, 341):
			plan.append(n)
		plan.append_array([777, 2500, 10000])
	var levels := plan.size()
	plan.append(-1)
	for k in 20:
		plan.append(-2 - k)
	for idx in plan.size():
		var n: int = plan[idx]
		if n > 0:
			main._start_level(n)
		elif n == -1:
			main._start_daily()
		else:
			main._start_challenge(100000 + (levels + 1 - n) * 3571)
		var b: BoardView = main.board
		var s: PuzzleState = b.state
		var guard := 0
		var wrong_done := false
		if n < -1:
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
	failures += _endless_checks(count)
	# Album names on levels match the album list in level_source.gd.
	for n in ([1, 20, 21, 140, 281, 300] + ([301, 320, 321, 1301, 1321] if count > 300 else [])):
		var nm := str(LevelSource.get_level(n).get("name", ""))
		if not nm.begins_with(LevelSource.album_of(n)):
			failures += 1
			print("FAIL album name level ", n, ": ", nm)
	failures += await _win_card(main)
	failures += await _auto_next_card(main)
	failures += await _round7(main)
	failures += await _round8(main)
	failures += await _replays(main)
	failures += await _academy(main)
	failures += await _economy(main)
	failures += load("res://tests/slide_test.gd").new().run(main)
	failures += load("res://tests/audit_test.gd").new().run(main)
	failures += await _monet(main)
	failures += await _free_run(main)
	failures += await _editor(main)
	failures += await _hall(main)
	failures += await _gestures(main)
	failures += await _music_level()
	failures += await _phase1(main)
	failures += await load("res://tests/drops_test.gd").new().run_in(main, self)
	failures += await load("res://tests/combo_test.gd").new().run_in(main, self)
	failures += await load("res://tests/modes_test.gd").new().run_in(main, self)
	failures += await load("res://tests/pass_rate_test.gd").new().run(main)
	var side = load("res://tests/side_spots_test.gd").new()
	add_child(side)
	failures += await side.run(main)
	var evt = load("res://tests/events_test.gd").new()
	add_child(evt)
	failures += await evt.run(main)
	failures += await load("res://tests/league_test.gd").new().run_in(main, self)
	var wt = load("res://tests/welcome_test.gd").new()
	add_child(wt)
	failures += await wt.run_in(main)
	var rt = load("res://tests/rush_test.gd").new()
	add_child(rt)
	failures += await rt.run_in(main)
	# Sharing a picture must not crash (headless renders no pixels).
	await main._share_picture("heart")
	# Finishing the last level shows the end-of-path panel.
	main.level_no = count
	main._next_level()
	print("analytics levels tracked: ", Analytics.levels.size())
	print("SMOKE backend=", LevelSource.backend(), " levels=", levels, " of ", count, " +daily +20 challenges", " failures=", failures)
	get_tree().quit(1 if failures > 0 else 0)


## The level-clear celebration always ends on a readable result card: on
## the normal path, after a tap to skip, and (watchdog) when the hand-over
## to the card is lost.
## The "Go to the next level by itself" tick box on the level result card:
## same pref as Settings, visible countdown on Next level, any tap stops it.
func _auto_next_card(main) -> int:
	var f := 0
	var was = SettingsScreen.pref("auto_next", false)
	var clear := func(n: int):
		main._start_level(n)
		var b: BoardView = main.board
		while b.state.remaining > 0:
			b.anims.erase(b.state.best_hint())
			b._tap(b.state.best_hint())
		main.win_skipped = true
		b.skip_celebration()
		await get_tree().create_timer(1.4).timeout
	# Off: the box is there, unticked, and nothing counts down.
	SettingsScreen.set_pref("auto_next", false)
	await clear.call(2)
	if not is_instance_valid(main._auto_box) or main._auto_box.button_pressed or main._auto_t >= 0.0:
		f += 1
		print("FAIL auto next: box missing or counting while off")
	# Ticking it on the card writes the Settings pref and starts the countdown.
	main._auto_box.button_pressed = true
	await get_tree().process_frame
	if not bool(SettingsScreen.pref("auto_next", false)) or main._auto_t < 0.0:
		f += 1
		print("FAIL auto next: ticking the box did not set the pref or start counting")
	if not main._auto_btn.text.ends_with(" · 3"):
		f += 1
		print("FAIL auto next: Next level shows no countdown: ", main._auto_btn.text)
	# A tap anywhere stops it, and the button text comes back.
	var tap := InputEventMouseButton.new()
	tap.button_index = MOUSE_BUTTON_LEFT
	tap.pressed = true
	main._input(tap)
	await get_tree().create_timer(3.6).timeout
	if main.level_no != 2 or main._auto_t >= 0.0 or main._auto_btn.text != tr("Next level"):
		f += 1
		print("FAIL auto next: a tap did not stop the countdown (level ", main.level_no, ")")
	# On from Settings: the next card arrives ticked and moves on by itself.
	main.overlay.visible = false
	await clear.call(4)
	if not main._auto_box.button_pressed or main._auto_t < 0.0:
		f += 1
		print("FAIL auto next: card not ticked / not counting when Settings has it on")
	await get_tree().create_timer(AUTO_WAIT).timeout
	if main.level_no != 5:
		f += 1
		print("FAIL auto next: did not move to the next level (at ", main.level_no, ")")
	# Unticking writes the pref back off.
	main.overlay.visible = false
	await clear.call(2)
	main._auto_box.button_pressed = false
	if bool(SettingsScreen.pref("auto_next", false)) or main._auto_t >= 0.0:
		f += 1
		print("FAIL auto next: unticking did not clear the pref / stop the countdown")
	# Only level cards get the box.
	main.overlay.visible = false
	main._start_daily()
	var db: BoardView = main.board
	while db.state.remaining > 0:
		db.anims.erase(db.state.best_hint())
		db._tap(db.state.best_hint())
	main.win_skipped = true
	db.skip_celebration()
	await get_tree().create_timer(1.4).timeout
	if is_instance_valid(main._auto_box) and main._auto_box.is_inside_tree():
		f += 1
		print("FAIL auto next: box shown on a daily card")
	SettingsScreen.set_pref("auto_next", was)
	main.overlay.visible = false
	print("AUTO NEXT failures=", f)
	return f

const AUTO_WAIT := 4.0


func _win_card(main) -> int:
	var f := 0
	for step in ["normal", "skip", "lost"]:
		main._start_level(2)
		var b: BoardView = main.board
		while b.state.remaining > 0:
			b.anims.erase(b.state.best_hint())
			b._tap(b.state.best_hint())
		match step:
			"skip":
				main.win_skipped = true
				b.skip_celebration()
			"lost":
				main._win_pending = Callable()   # pretend the hand-over never came
		await get_tree().create_timer(4.6 if step == "lost" else 2.6).timeout
		if not main._card_ok():
			f += 1
			print("FAIL win card not shown (", step, ")")
		for c in main.overlay.get_children():
			if c is PanelContainer and c.scale.x < 0.5:
				f += 1
				print("FAIL win card too small (", step, ") ", c.scale)
		main.overlay.visible = false
	# One Share button on a picture level's card, opening video + picture.
	main._start_level(12)
	var pb: BoardView = main.board
	while pb.state.remaining > 0:
		pb.anims.erase(pb.state.best_hint())
		pb._tap(pb.state.best_hint())
	main.win_skipped = true
	pb.skip_celebration()
	await get_tree().create_timer(0.5).timeout
	var shares: int = main._win_last[4].filter(func(x): return x[0] == tr("Share")).size()
	if shares != 1 or main._win_last[4].any(func(x): return x[0] == tr("Share picture")):
		f += 1
		print("FAIL win card should have exactly one Share button ", main._win_last[4].map(func(x): return x[0]))
	main._open_share(pb.replay, "tree")
	await get_tree().create_timer(0.3).timeout
	if not main._card_ok():
		f += 1
		print("FAIL share screen not shown")
	main._reshow_win_card()
	await get_tree().create_timer(0.3).timeout
	if not main._card_ok():
		f += 1
		print("FAIL back from share should show the card")
	# The card keeper brings a dismissed card back.
	main.overlay.visible = false
	await get_tree().create_timer(1.3).timeout
	if not main._card_ok():
		f += 1
		print("FAIL card keeper did not bring the card back")
	# Share later from the map: the latest replay is kept per level.
	if main._saved_replay(12) == null:
		f += 1
		print("FAIL latest replay of level 12 not kept")
	main._open_share(main._saved_replay(12), "tree", main._map_tap.bind(12))
	await get_tree().create_timer(0.3).timeout
	if not main._card_ok():
		f += 1
		print("FAIL share screen from the map not shown")
	main._show(main.home)
	# A first-time tip never lands on top of the result card.
	main._start_level(2)
	var tb: BoardView = main.board
	while tb.state.remaining > 0:
		tb.anims.erase(tb.state.best_hint())
		tb._tap(tb.state.best_hint())
	main.win_skipped = true
	tb.skip_celebration()
	await get_tree().create_timer(0.4).timeout
	var tips_before: Dictionary = Save.data.get("tips", {}).duplicate()
	Save.data["tips"] = {}
	main.guide.tip("test_tip", "Tip", "Should wait", null)
	if main.guide.busy():
		f += 1
		print("FAIL tip shown over the result card")
	Save.data["tips"] = tips_before
	main.overlay.visible = false
	# The Out of hearts card always has a way home.
	main._start_level(3)
	main._show_lose()
	await get_tree().create_timer(0.3).timeout
	var home_btn: Button = null
	for b in main.overlay.find_children("*", "Button", true, false):
		if b.text == tr("Home") or str(b.tooltip_text) == tr("Home") or b.find_children("*", "Label", true, false).any(func(l): return l.text == tr("Home")):
			home_btn = b
	if home_btn == null:
		f += 1
		print("FAIL lose card has no Home button")
	else:
		home_btn.pressed.emit()
		await get_tree().process_frame
		if not main.home.visible:
			f += 1
			print("FAIL lose card Home did not go home")
	# A panel measured on its first, too tall frame still ends up readable.
	main._open_legend()
	await get_tree().create_timer(0.5).timeout
	if not main._card_ok():
		f += 1
		print("FAIL legend panel not readable")
	for c in main.overlay.get_children():
		if c is PanelContainer and c.scale.x < 0.5:
			f += 1
			print("FAIL legend panel too small ", c.scale)
	main.overlay.visible = false
	print("WIN CARD failures=", f)
	return f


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
	# Streak rules live in streak_test.gd now (play streak, any board counts).
	var saved: Dictionary = Save.data.duplicate(true)
	var st = load("res://tests/streak_test.gd").new()
	add_child(st)
	f += await st.run_in(main)
	# Idle bloom garden (nectar.gd).
	var gt = load("res://tests/nectar_test.gd").new()
	add_child(gt)
	f += await gt.run_in(main)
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
	# A way out on every board: the Home button asks first once arrows are
	# cleared, then goes home.
	main._start_zen()
	if not main.play.find_child("PlayHome", true, false):
		f += 1
		print("FAIL no Home button on the play screen")
	var hb0: BoardView = main.board
	var h0 := hb0.state.best_hint()
	if h0 >= 0:
		hb0.anims.erase(h0)
		hb0._tap(h0)
	main._leave_play(func(): main._show(main.home))
	if not main.overlay.visible or main.home.visible:
		f += 1
		print("FAIL leaving a started board should ask first")
	main.overlay.visible = false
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
	var after_shop := 1000 - int(Balance.shop_item("magnet3")["price"])
	if Save.item("magnets") < 3 or Save.coins() != after_shop:
		f += 1
		print("FAIL shop magnet ", Save.item("magnets"), " ", Save.coins())
	Save.data["gift_day"] = ""
	main._claim_gift()
	if Save.coins() != after_shop + main.GIFT_COINS:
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
	f += _settings_checks(main)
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
	if not art._fired.has("end") or not art.ready_to_start:
		f += 1
		print("FAIL splash timeline (loader never ready)")
	# The loader waits for a tap, then fades into the game.
	var sp: Control = main.get_node_or_null("Splash")
	await get_tree().create_timer(0.5).timeout
	if not is_instance_valid(sp) or sp.get_meta("closing", false):
		f += 1
		print("FAIL loader closed without a tap")
	var tap := InputEventMouseButton.new()
	tap.button_index = MOUSE_BUTTON_LEFT
	tap.pressed = true
	if is_instance_valid(sp):
		sp.gui_input.emit(tap)
	await get_tree().create_timer(0.6).timeout
	if is_instance_valid(sp) and sp.is_inside_tree():
		f += 1
		print("FAIL loader did not close on tap")
	main._show(main.home)
	Save.data = saved
	Save.save()
	return f


func _economy(main) -> int:
	var t = load("res://tests/economy_test.gd").new()
	add_child(t)
	var n: int = t.run(main)
	t.queue_free()
	return n


func _monet(main) -> int:
	var t = load("res://tests/monet_test.gd").new()
	add_child(t)
	var n: int = await t.run(main)
	t.queue_free()
	return n


func _academy(main) -> int:
	var t = load("res://tests/academy_test.gd").new()
	add_child(t)
	var f: int = await t.run(main)
	t.queue_free()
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
	# Codes for the server test (server/tests/test_hall.py).
	var out_path := OS.get_environment("HALL_CODES_OUT")
	if out_path != "":
		var rows := []
		for l in lvls:
			rows.append({"code": BoardCode.encode(l), "arrows": l["arrows"].size(), "waves": BoardCode.check(l)["waves"]})
		var loop := BoardCode.make_level(5, 5, [
			{"cells": [[0, 0], [1, 0]], "dir": "Right"}, {"cells": [[3, 0], [2, 0]], "dir": "Left"}])
		rows.append({"code": BoardCode.encode(loop), "arrows": 2, "waves": null, "stuck": true})
		var fo := FileAccess.open(out_path, FileAccess.WRITE)
		fo.store_string(JSON.stringify(rows))
		fo.close()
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


## In-memory stand-in for server/modules/hall.lua (same replies).
class FakeHall extends RefCounted:
	var online := true
	var me := "me"
	var now := 1765000000
	var boards := {}   # id -> record
	var stats := {}    # id -> {player: stat}

	func hall_rpc(id: String, p: Dictionary) -> Dictionary:
		await Engine.get_main_loop().process_frame
		match id:
			"hall_publish":
				var l := BoardCode.decode(p["code"])
				if l.is_empty() or not BoardCode.check(l)["ok"]:
					return {"error": "invalid board"}
				var bid := str(p["code"]).sha256_text().substr(0, 12)
				if boards.has(bid):
					return {"id": bid, "existed": true}
				boards[bid] = {"code": p["code"], "name": p["name"], "by": p.get("by", "P"), "by_id": me, "t": now}
				return {"id": bid}
			"hall_stat":
				var st: Dictionary = stats.get(p["id"], {}).get(me, {})
				if p.get("played", false):
					st["p"] = int(st.get("p", 0)) + 1
				if p.get("won", false):
					if int(st.get("w", 0)) == 0 and int(st.get("p", 0)) <= 1:
						st["f"] = true
					st["w"] = int(st.get("w", 0)) + 1
				if p.has("liked"):
					st["l"] = p["liked"]
				if p.get("reported", false):
					st["r"] = true
				if p.get("shared", false):
					st["sh"] = int(st.get("sh", 0)) + 1
				st["t"] = now
				if not stats.has(p["id"]):
					stats[p["id"]] = {}
				stats[p["id"]][me] = st
				return {"ok": true}
			"hall_list":
				var out := []
				for bid in boards:
					var it: Dictionary = boards[bid].duplicate()
					it["id"] = bid
					var agg := HallRank.summarize(stats.get(bid, {}))
					agg["week"] = HallRank.week_id(now)
					agg["wk"] = HallRank.summarize(stats.get(bid, {}), now - 7 * 86400)
					it["agg"] = agg
					it["mine"] = stats.get(bid, {}).get(me, null)
					out.append(it)
				return {"boards": out, "now": now}
		return {"error": "unknown rpc"}


## Puzzle Hall: ranking rules, publish, play, like, report, classics.
func _hall(main) -> int:
	var f := 0
	var saved: Dictionary = Save.data.duplicate(true)
	var now := 1765000000
	# Ranking: a sweet-spot board beats a too-easy and an impossible one.
	var mk := func(id: String, players: int, fin: int, first: int, likes: int, reports := 0, age_days := 1, by := "a"):
		var agg := {"players": players, "plays": players + fin, "finishers": fin, "first_try": first, "likes": likes,
			"reports": reports, "replays": fin, "shares": 0}
		var wk := agg.duplicate()
		agg["week"] = HallRank.week_id(now)
		agg["wk"] = wk
		return {"id": id, "t": now - age_days * 86400, "by_id": by, "agg": agg}
	var items := [
		mk.call("sweet", 40, 30, 8, 14, 0, 20, "ann"),
		mk.call("easy", 40, 40, 40, 4, 0, 20, "bob"),
		mk.call("wall", 40, 2, 0, 3, 0, 20, "bob"),
		mk.call("bad", 40, 30, 8, 14, 3, 20, "cat"),
		mk.call("fresh", 3, 2, 1, 1, 0, 0, "dan"),
	]
	var fame := HallRank.hall_of_fame(items)
	if fame.is_empty() or fame[0] != "sweet" or "bad" in fame or "fresh" in fame:
		f += 1
		print("FAIL hall of fame order ", fame)
	if fame.find("easy") < 0 or fame.find("wall") < 0 or fame.find("easy") < fame.find("sweet"):
		f += 1
		print("FAIL fame should rank sweet over easy ", fame)
	var newest := HallRank.newest(items, now)
	if newest.is_empty() or newest[0] != "fresh" or "bad" in newest:
		f += 1
		print("FAIL newest ", newest)
	var tr := HallRank.trending(items, now)
	if tr.is_empty() or tr[0] != "sweet":
		f += 1
		print("FAIL trending ", tr)
	items[3]["agg"]["reviewed"] = true
	if not "bad" in HallRank.hall_of_fame(items):
		f += 1
		print("FAIL reviewed board should come back")
	var bd := HallRank.badges(items)
	if bd.get("ann", "") != "Top creator" or bd.has("dan"):
		f += 1
		print("FAIL badges ", bd)
	# Publish from the editor, then play it from the Hall.
	var fr: FreeRun = main.free_run
	var fake := FakeHall.new()
	fr.hall.backend = fake
	fr.open_editor()
	var ed: BoardEditor = fr.editor
	ed.clear()
	ed.w = 5
	ed.h = 5
	ed.add_path([Vector2i(0, 0), Vector2i(1, 0)])
	ed.add_path([Vector2i(0, 2), Vector2i(0, 1)])
	ed.add_path([Vector2i(4, 4), Vector2i(3, 4), Vector2i(3, 3)])
	var r: Dictionary = await fr.hall.publish(ed.level(), "Tiny")
	if r.has("error") or fake.boards.size() != 1:
		f += 1
		print("FAIL hall publish ", r)
	var loop := BoardCode.make_level(5, 5, [{"cells": [[0, 0], [1, 0]], "dir": "Right"}, {"cells": [[3, 0], [2, 0]], "dir": "Left"}])
	if not (await fr.hall.publish(loop, "Loop")).has("error"):
		f += 1
		print("FAIL unsolvable board published")
	fr.hall.open(2)
	await fr.hall.refresh()
	var ids := fr.hall.section_ids()
	if ids.size() != 1:
		f += 1
		print("FAIL hall New list ", ids)
	else:
		fr.hall.play_hall(ids[0])
		await get_tree().process_frame
		var b: BoardView = main.board
		var s: PuzzleState = b.state
		var guard := 0
		while s.remaining > 0 and guard < 50:
			guard += 1
			var h := s.best_hint()
			b.anims.erase(h)
			b._tap(h)
		await get_tree().create_timer(1.6).timeout
		await get_tree().process_frame
		var st: Dictionary = fake.stats.get(ids[0], {}).get("me", {})
		if int(st.get("p", 0)) != 1 or int(st.get("w", 0)) != 1 or not st.get("f", false):
			f += 1
			print("FAIL hall play stats ", st)
		await fr.hall.record(ids[0], {"liked": true})
		await fr.hall.record(ids[0], {"reported": true})
		if not fake.stats[ids[0]]["me"].get("l", false) or not fake.stats[ids[0]]["me"].get("r", false):
			f += 1
			print("FAIL like/report")
	main.overlay.visible = false
	# Classics work offline.
	fr.hall.backend = null
	fr.hall.open()
	if fr.hall.tab != 3 or fr.hall.classics().size() < PuzzleHall.CLASSIC_DAYS:
		f += 1
		print("FAIL classics ", fr.hall.classics().size())
	main._show(main.home)
	Save.data = saved
	Save.save()
	print("hall ok")
	return f


## Synthetic touches and clicks on the board: taps, pinch, drag, double-tap,
## long-press peek, the fit button, and drag-scrolling lists.
## Music must be clearly audible next to the effects on a phone speaker
## (v0.9.0 and earlier mixed it about 30 dB under them: it sounded missing).
func _music_level() -> int:
	var f := 0
	var peak_of := func(w: AudioStreamWAV) -> float:
		var d := w.data
		var pk := 0
		for i in range(0, d.size(), 2):
			pk = maxi(pk, absi(d.decode_s16(i)))
		return float(pk) / 32767.0
	var t0 := Time.get_ticks_msec()
	Sfx._start_music_render(0)
	Sfx.render_now()
	var ms := Time.get_ticks_msec() - t0
	var wav: AudioStreamWAV = Sfx._music_cache.get(0)
	if wav == null:
		print("FAIL music did not render")
		return 1
	var music_db := linear_to_db(peak_of.call(wav)) + Sfx.MUSIC_DB + linear_to_db(Sfx.music_volume)
	var pop_db := linear_to_db(peak_of.call(Sfx._streams["pop"])) + linear_to_db(Sfx.sound_volume)
	var gap := pop_db - music_db
	print("music peak %.1f dB, tap note %.1f dB, gap %.1f dB, render %d ms" % [music_db, pop_db, gap, ms])
	# Audio routing: Music and Sfx must lead to Master (see sfx.gd bus setup;
	# add_bus() broke this on the web), and the Audio settings page builds.
	if not Sfx.routing_ok():
		f += 1
		print("FAIL audio routing: " + Sfx.diagnostics())
	if AudioServer.get_bus_index("Music") != 1 or AudioServer.get_bus_index("Sfx") != 2:
		f += 1
		print("FAIL audio buses out of order")
	var ap := VBoxContainer.new()
	AudioPanel.fill(ap)
	if ap.get_child_count() < 12 or not Sfx.diagnostics().contains("Routing OK"):
		f += 1
		print("FAIL audio settings page: %d rows, %s" % [ap.get_child_count(), Sfx.diagnostics()])
	ap.free()
	var keep := Sfx.music_pick
	Sfx.music_pick = 3
	Sfx.set_mood(0)
	if Sfx.mood != 3:
		f += 1
		print("FAIL music pick ignored")
	Sfx.music_pick = keep
	if gap > 14.0 or gap < 2.0:
		f += 1
		print("FAIL music level: %.1f dB under the effects (want 2 to 14)" % gap)
	if wav.loop_mode != AudioStreamWAV.LOOP_FORWARD:
		f += 1
		print("FAIL music does not loop")
	# Ducking under a win comes back to full level.
	Sfx._music.stream = wav
	Sfx._music.volume_db = Sfx.MUSIC_DB
	Sfx._music.play()
	Sfx.duck(0.01)
	Sfx.duck(0.01)
	await get_tree().create_timer(1.6).timeout
	if absf(Sfx._music.volume_db - Sfx.MUSIC_DB) > 0.1:
		f += 1
		print("FAIL music stuck quiet after a duck: ", Sfx._music.volume_db)
	Sfx._music.stop()
	return f


func _gestures(main) -> int:
	var f := 0
	main._start_level(40)
	await get_tree().process_frame
	await get_tree().process_frame
	var b: BoardView = main.board
	var s: PuzzleState = b.state
	b._layout()
	var at := func(i: int) -> Vector2:
		return b._center(Vector2(s.arrows[i]["cells"][-1]))
	var mouse := func(p: Vector2, down: bool):
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = p
		b._gui_input(e)
	# The mouse events the engine makes from the first finger.
	var emu := func(p: Vector2, down: bool):
		var e := InputEventMouseButton.new()
		e.device = InputEvent.DEVICE_ID_EMULATION
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = p
		b._gui_input(e)
	var touch := func(idx: int, p: Vector2, down: bool):
		var e := InputEventScreenTouch.new()
		e.index = idx
		e.pressed = down
		e.position = p
		b._gui_input(e)
	var drag := func(idx: int, p: Vector2, rel: Vector2):
		var e := InputEventScreenDrag.new()
		e.index = idx
		e.position = p
		e.relative = rel
		b._gui_input(e)
	var motion := func(p: Vector2, rel: Vector2):
		var e := InputEventMouseMotion.new()
		e.position = p
		e.relative = rel
		b._gui_input(e)

	# 1. A plain tap launches a free arrow.
	var h := s.best_hint()
	var p: Vector2 = at.call(h)
	mouse.call(p, true)
	mouse.call(p, false)
	if not s.removed[h]:
		f += 1
		print("FAIL gesture: tap did not launch")
	var empty := p

	# 2. A pinch that starts on an arrow zooms and never launches it.
	h = s.best_hint()
	p = at.call(h)
	emu.call(p, true)
	touch.call(0, p, true)
	touch.call(1, p + Vector2(80, 0), true)
	drag.call(1, p + Vector2(200, 0), Vector2(120, 0))
	touch.call(1, p + Vector2(200, 0), false)
	emu.call(p, false)
	touch.call(0, p, false)
	if s.removed[h] or b.zoom <= 1.01:
		f += 1
		print("FAIL gesture: pinch removed=", s.removed[h], " zoom=", b.zoom)
	if not main.fit_btn.visible:
		f += 1
		print("FAIL gesture: fit button hidden while zoomed")
	# 3. The fit button resets the zoom.
	main.fit_btn.pressed.emit()
	await get_tree().create_timer(0.4).timeout
	if b.zoom > 1.01 or main.fit_btn.visible:
		f += 1
		print("FAIL gesture: fit zoom=", b.zoom)

	# 4. A drag that starts on an arrow is not a tap.
	b._layout()
	h = s.best_hint()
	p = at.call(h)
	mouse.call(p, true)
	motion.call(p + Vector2(40, 0), Vector2(40, 0))
	mouse.call(p + Vector2(40, 0), false)
	if s.removed[h]:
		f += 1
		print("FAIL gesture: drag launched an arrow")

	# 5. Double-tap empty space zooms in there; again fits.
	b._layout()
	empty = b._center(Vector2(s.arrows[s.removed.find(true)]["cells"][0]))
	for k in 2:
		mouse.call(empty, true)
		mouse.call(empty, false)
	await get_tree().create_timer(0.4).timeout
	if b.zoom < 1.9:
		f += 1
		print("FAIL gesture: double-tap zoom=", b.zoom)
	# Dragging pans while zoomed.
	var pan0: Vector2 = b.pan
	mouse.call(empty, true)
	motion.call(empty + Vector2(30, 30), Vector2(30, 30))
	mouse.call(empty + Vector2(30, 30), false)
	if b.pan == pan0:
		f += 1
		print("FAIL gesture: drag did not pan")
	b._layout()
	var e2: Vector2 = b._center(Vector2(s.arrows[s.removed.find(true)]["cells"][0]))
	await get_tree().create_timer(0.4).timeout
	for k in 2:
		mouse.call(e2, true)
		mouse.call(e2, false)
	await get_tree().create_timer(0.4).timeout
	if b.zoom > 1.01:
		f += 1
		print("FAIL gesture: second double-tap zoom=", b.zoom)

	# 6. Long-press peeks and does not launch.
	b._layout()
	h = s.best_hint()
	p = at.call(h)
	mouse.call(p, true)
	await get_tree().create_timer(0.7).timeout
	var peeked: int = b.peek
	mouse.call(p, false)
	if peeked != h or s.removed[h] or b.peek != -1:
		f += 1
		print("FAIL gesture: peek=", peeked, " removed=", s.removed[h])

	# 7. Buttons inside scroll areas pass touches on, so lists drag-scroll.
	main._open_shop()
	await get_tree().process_frame
	var stops := 0
	var checked := 0
	for sc in main.find_children("*", "ScrollContainer", true, false):
		for c in sc.find_children("*", "BaseButton", true, false):
			checked += 1
			if c.mouse_filter == Control.MOUSE_FILTER_STOP:
				stops += 1
	if checked == 0 or stops > 0:
		f += 1
		print("FAIL gesture: scroll buttons checked=", checked, " stopping=", stops)

	# 8. Training's gesture lesson walks peek -> zoom -> fit.
	main._start_training(Training.count() - 1)
	await get_tree().process_frame
	b = main.board
	b._on_peek_for_test()
	main._on_zoomed(2.0)
	main._on_zoomed(1.0)
	if main.train_phase != 3:
		f += 1
		print("FAIL gesture lesson phase ", main.train_phase)
	print("gestures ok" if f == 0 else "gestures FAILED")
	return f


func _overlay_text(main) -> String:
	var t := ""
	for c in main.overlay.find_children("*", "", true, false):
		if c is Button or c is Label:
			t += str(c.text) + "|"
	return t


## Phase 1: Hard levels, real fail + continue, peek budget, help rules,
## toast clearing, analytics stays local without an endpoint.
func _phase1(main) -> int:
	var f := 0
	Save.data["coins"] = 1000
	Save.data["fail_streak"] = 0
	main._start_level(45)
	await get_tree().process_frame
	if main.level_peak != "hard" or main.board.peek_budget != main.PEEK_HARD or not main.peek_chip.visible:
		f += 1
		print("FAIL phase1 hard setup peak=", main.level_peak, " budget=", main.board.peek_budget)
	# Lose on a Hard level: no undo, higher continue price, try again.
	main.hearts = 1
	main.can_undo = true
	var b: BoardView = main.board
	var s: PuzzleState = b.state
	var blocked := -1
	for i in s.arrows.size():
		if not s.removed[i] and not s.is_free(i) and not s.is_locked(i):
			blocked = i
			break
	b._tap(blocked)
	await get_tree().create_timer(0.6).timeout
	var t := _overlay_text(main)
	if not t.contains("Level failed") or t.contains("take back") or not t.contains(str(main.CONTINUE_PRICE_HARD)) or not t.contains("Try again"):
		f += 1
		print("FAIL phase1 hard lose panel: ", t)
	if int(Save.data.get("fail_streak", 0)) != 1:
		f += 1
		print("FAIL phase1 fail streak ", Save.data.get("fail_streak"))
	# Not enough coins: the coin offer appears and its test pack grants coins.
	Save.data["coins"] = 0
	main._show_lose()
	t = _overlay_text(main)
	if not t.contains("Get coins to continue"):
		f += 1
		print("FAIL phase1 no-coin lose panel: ", t)
	main._coin_offer()
	if not _overlay_text(main).contains("500 coins"):
		f += 1
		print("FAIL phase1 coin offer")
	# Continue with coins revives.
	Save.data["coins"] = 1000
	main._show_lose()
	main._revive()
	if main.hearts != 1 or b.locked:
		f += 1
		print("FAIL phase1 revive")
	# Peek budget drains while peeking and refills for coins.
	b.peek_budget = 0.3
	b.peek = s.best_hint()
	b._process(0.5)
	if b.peek != -1 or b.peek_budget > 0.0:
		f += 1
		print("FAIL phase1 peek budget ", b.peek, " ", b.peek_budget)
	var c0 := Save.coins()
	main._buy_peek()
	if b.peek_budget != main.PEEK_REFILL or Save.coins() != c0 - main.PEEK_REFILL_PRICE:
		f += 1
		print("FAIL phase1 peek refill ", b.peek_budget, " ", Save.coins())
	# Normal level: unlimited peek, soft lose panel with undo.
	main._start_level(43)
	await get_tree().process_frame
	if main.level_peak != "" or main.board.peek_budget != -1.0 or main.peek_chip.visible:
		f += 1
		print("FAIL phase1 normal level peek")
	# Two levels lost in a row: next level starts easier (free arrows out).
	Save.data["fail_streak"] = 2
	main._start_level(44)
	var before: int = main.board.state.remaining
	await get_tree().create_timer(1.3).timeout
	if main.board.state.remaining >= before:
		f += 1
		print("FAIL phase1 easier start ", before, " -> ", main.board.state.remaining)
	Save.data["fail_streak"] = 0
	# Two fails on one board: a free hint.
	main.academy._p()["fails"]["46"] = 2
	main._start_level(46)
	await get_tree().process_frame
	if main.free_hints != 1:
		f += 1
		print("FAIL phase1 free hint")
	# Toasts don't follow you to another screen.
	main._toast("hello")
	main._show(main.home)
	if main.toast.modulate.a > 0.01:
		f += 1
		print("FAIL phase1 toast stayed")
	# No endpoint: nothing queued to send.
	if Analytics.enabled() or not Analytics.outbox.is_empty():
		f += 1
		print("FAIL phase1 analytics would send")
	print("phase1 ok" if f == 0 else "phase1 FAILED")
	return f


## Endless path: no cap, rules versioning, background prefetch, replay links.
func _endless_checks(count: int) -> int:
	if count <= LevelSource.MAIN_LEVELS:
		print("endless: no live core, pack only")
		return 0
	var f := 0
	var r := LevelSource.rules()
	if not r.has(str(LevelSource.engine_version())):
		f += 1
		print("FAIL endless rules ", r)
	# Prefetch then fetch gives the same board as a direct build.
	LevelSource.prefetch(4321)
	var a := LevelSource.get_level(4321)
	var b := LevelSource._parse(LevelSource._core.call("make_endless", 4321, LevelSource.rules_version(4321))) if LevelSource._core else a
	if a.is_empty() or JSON.stringify(a["arrows"]) != JSON.stringify(b["arrows"]):
		f += 1
		print("FAIL endless prefetch")
	# Outlines are not album pictures.
	if BoardView.is_picture("outline") or not BoardView.is_picture("heart"):
		f += 1
		print("FAIL is_picture")
	# Replay links keep the rules version of an endless level.
	var rp := Replay.new()
	rp.source = {"kind": "level", "n": 555, "v": 1}
	rp.mode = "level"
	rp.events = [[0.5, 0, 3, 0]]
	var code := rp.encode()
	var back := Replay.decode(code)
	if code != "" and (back == null or int(back.source.get("n", 0)) != 555 or int(back.source.get("v", 0)) != 1):
		f += 1
		print("FAIL endless replay link ", back.source if back else null)
	# A newer rules version starts after the player's furthest level.
	var saved = Save.data.get("level_rules")
	var lvl = Save.data["level"]
	Save.data["level"] = 420
	Save.data["level_rules"] = {"0": 301}
	var r2 := LevelSource.rules()
	if int(r2.get(str(LevelSource.engine_version()), 0)) != 421 or LevelSource.rules_version(400) != 0 or LevelSource.rules_version(421) != LevelSource.engine_version():
		f += 1
		print("FAIL endless rules epoch ", r2)
	Save.data["level"] = lvl
	Save.data["level_rules"] = saved
	print("endless checks failures=", f)
	return f


## The full-screen Settings: every section builds, search finds options, a
## switch saves, Back walks list <- section <- close.
func _settings_checks(main) -> int:
	var f := 0
	main._open_settings()
	var ss: SettingsScreen = main.settings_screen
	if not ss or not is_instance_valid(ss):
		print("FAIL settings screen did not open")
		return 1
	if ss._index.size() < 40:
		f += 1
		print("FAIL settings search index too small: ", ss._index.size())
	for s in SettingsScreen.SECTIONS:
		ss._open_section(s[0])
		if ss._page().get_child_count() < 2:
			f += 1
			print("FAIL settings section empty: ", s[0])
	ss._set_query("timer")
	var found := false
	for e in ss._index:
		if "timer" in str(e[1]).to_lower():
			found = true
	if not found:
		f += 1
		print("FAIL settings search: no timer option")
	ss._open_section("gameplay", tr("Show the timer"))
	var row = ss._rows.get(tr("Show the timer"))
	if not row is Button:
		f += 1
		print("FAIL settings timer row missing")
	else:
		row.button_pressed = true
		if not bool(SettingsScreen.pref("show_timer", false)):
			f += 1
			print("FAIL settings switch did not save")
		row.button_pressed = false
	ss._open_section("controls")
	var pd = ss._rows.get(tr("Hold-to-peek delay"))
	if not pd:
		f += 1
		print("FAIL settings peek delay row missing")
	else:
		var seg: Array = pd.find_children("*", "Button", true, false)
		seg[2].pressed.emit()
		if absf(BoardView.peek_hold - SettingsScreen.PEEK_DELAYS[2]) > 0.001:
			f += 1
			print("FAIL peek delay not applied")
		seg[1].pressed.emit()
	ss._open_section("")
	if not ss._two_pane:
		ss._open_section("display")
		ss.back()
		if ss._current != "" or not is_instance_valid(main.settings_screen):
			f += 1
			print("FAIL settings back should return to the list")
	ss.back()
	if main.settings_screen != null:
		f += 1
		print("FAIL settings back should close")
	return f
