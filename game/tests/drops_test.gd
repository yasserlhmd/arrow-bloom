extends Node
## Surprise drops: rules, rewards, fairness and the HUD lane (part of --smoke),
## plus a short scripted demo for a clip: godot --path game -- --drops-demo


func run(main) -> int:
	var f := 0
	var d: Drops = main.drops
	var saved_settings: Dictionary = Save.data.get("settings", {}).duplicate()
	var saved_drops = Save.data.get("drops", {})
	Save.data["drops"] = {}
	Drops.set_enabled(true)
	d.override = {"chance": 1.0, "hard_chance": 1.0}

	# Where drops may appear.
	main._start_level(3)
	if d.eligible():
		f += _fail("drops before min_level")
	main._start_daily()
	if d.eligible():
		f += _fail("drops in the daily puzzle")
	var lv := _plain_level(main)
	main._start_level(lv)
	if not d.eligible():
		f += _fail("no drops on a normal level %d" % lv)
	Drops.set_enabled(false)
	if d.eligible():
		f += _fail("drops while turned off")
	Drops.set_enabled(true)

	# Hard and Super hard: coins only, never bad or mystery.
	var hard := _hard_level(main)
	if hard > 0:
		main._start_level(hard)
		for i in 200:
			var p := d.plan()
			if p.get("kind", "") != "coins":
				f += _fail("hard level got %s" % p)
				break
	main._start_level(lv)

	# Mystery cap.
	Save.data["drops"] = {"day": Time.get_date_string_from_system(), "n": 0, "mystery": 99, "sponsor": 0}
	for i in 300:
		if d.plan().get("kind", "") == "mystery":
			f += _fail("mystery over the daily cap")
			break
	Save.data["drops"] = {}

	# Sponsors: only labelled known gifts, never mystery, capped per day.
	d.demo_sponsor = {"id": "t", "name": "Test Co", "short": "TC"}
	var sponsored := 0
	for i in 300:
		var p := d.plan()
		if p.get("kind", "") == "sponsor":
			sponsored += 1
			if not p.get("gift", "") in ["coins", "hint"]:
				f += _fail("sponsor gift %s" % p)
	if sponsored == 0:
		f += _fail("no sponsored drops with a sponsor available")
	Save.data["drops"] = {"day": Time.get_date_string_from_system(), "n": 0, "mystery": 0, "sponsor": 99}
	for i in 200:
		if d.plan().get("kind", "") == "sponsor":
			f += _fail("sponsor over the daily cap")
			break
	d.demo_sponsor = {}
	Save.data["drops"] = {}

	# Skin shards stay off until the skins module exists (weight 0 by default).
	if not Drops.skins_ready():
		d.override["weights"] = {"shard": 1}
		for i in 50:
			if d.plan().get("kind", "") == "shard":
				f += _fail("shard seed without the skins module")
				break
		d.override.erase("weights")
		var c1 := Save.coins()
		d.spawn({"kind": "shard"}).pressed.emit()
		if Save.coins() != c1 + int(d.cfg("coins")):
			f += _fail("shard seed without skins should fall back to coins")

	# Rewards.
	await get_tree().process_frame
	var c0 := Save.coins()
	var pod := d.spawn({"kind": "coins"})
	pod.pressed.emit()
	if Save.coins() != c0 + int(d.cfg("coins")):
		f += _fail("coins seed paid %d" % (Save.coins() - c0))
	pod.pressed.emit()  # a second tap on a popped seed pays nothing
	if Save.coins() != c0 + int(d.cfg("coins")):
		f += _fail("seed paid twice")
	main.free_hints = 0
	d.spawn({"kind": "hint"}).pressed.emit()
	if main.free_hints != 1:
		f += _fail("hint seed")
	main.hearts = 2
	d.spawn({"kind": "heart"}).pressed.emit()
	if main.hearts != 3:
		f += _fail("heart seed")
	d.spawn({"kind": "heart"}).pressed.emit()
	if main.hearts != 3 or not d.shield:
		f += _fail("heart seed at full hearts should give a shield")
	# Shield and fog forgive a mis-tap: no heart lost.
	var s: PuzzleState = main.board.state
	var blocked := _blocked(s)
	if blocked >= 0:
		main.board._tap(blocked)
		if main.hearts != 3 or d.shield:
			f += _fail("shield didn't absorb a mis-tap")
		main.board.last_wrong = -1
		d.override["fog_seconds"] = 4.0
		d.force_outcome = "fog"
		d.spawn({"kind": "mystery"}).pressed.emit()
		if d.fog_left <= 0.0:
			f += _fail("fog didn't start")
		main.board._tap(_blocked(s))
		if main.hearts != 3:
			f += _fail("fog cost a heart")
		d.clear()
	# A leak only takes this board's unbanked coins.
	main.earned = 3
	var banked := Save.coins()
	d.force_outcome = "leak"
	d.spawn({"kind": "mystery"}).pressed.emit()
	if main.earned != 0 or Save.coins() != banked:
		f += _fail("leak took earned=%d banked diff=%d" % [main.earned, Save.coins() - banked])
	# Gamble: coins and fog.
	var g0 := Save.coins()
	d.spawn({"kind": "gamble"}).pressed.emit()
	if Save.coins() != g0 + int(d.cfg("gamble_coins")) or d.fog_left <= 0.0:
		f += _fail("gamble seed")
	d.clear()

	# The lane never crosses the board's grid.
	var lp := d.spawn({"kind": "coins"})
	var grid := Rect2(main.board.global_position + main.board.origin, Vector2(main.board.state.w, main.board.state.h) * main.board.cell)
	for k in 13:
		lp.t = lp.dur * k / 12.0
		d._move(lp, 0.0)
		if not is_instance_valid(lp):
			break
		var c := lp.global_position + lp.size / 2.0
		var hit := Rect2(c - Vector2(1.0, 3.3) * Drops.Pod.R, Vector2(2.0, 4.3) * Drops.Pod.R)
		if hit.intersects(grid):
			f += _fail("seed over the board at %s (grid %s)" % [c, grid])
			break
	# Ignored seeds drift away; turning drops off clears them.
	var gone := d.spawn({"kind": "coins"})
	d._move(gone, gone.dur + 0.1)
	if d.pods.has(gone):
		f += _fail("seed didn't leave")
	d.spawn({"kind": "coins"})
	Drops.set_enabled(false)
	await get_tree().process_frame
	if not d.pods.is_empty():
		f += _fail("turning drops off left seeds")
	# Reduce motion: the seed waits in one place.
	Drops.set_enabled(true)
	Sfx.reduced_motion = true
	var still := d.spawn({"kind": "coins"})
	d._move(still, 1.0)
	var p1 := still.position
	d._move(still, 1.5)
	if still.position != p1:
		f += _fail("seed moves with Reduce motion")
	Sfx.reduced_motion = false
	d.clear()

	d.override = {}
	Save.data["settings"] = saved_settings
	Save.data["drops"] = saved_drops
	Save.save()
	print("DROPS failures=", f)
	return f


func _fail(msg: String) -> int:
	print("FAIL drops: ", msg)
	return 1


func _blocked(s: PuzzleState) -> int:
	for i in s.arrows.size():
		if not s.removed[i] and not s.is_free(i) and not s.is_locked(i):
			return i
	return -1


func _plain_level(main) -> int:
	for n in range(10, 60):
		if LevelSource.beat(n) not in ["hard", "super_hard"] and not LevelSource.get_level(n).get("tags", []).has("hard") and not LevelSource.get_level(n).get("tags", []).has("super_hard"):
			return n
	return 12


func _hard_level(main) -> int:
	for n in range(10, 80):
		var tg: Array = LevelSource.get_level(n).get("tags", [])
		if tg.has("hard") or tg.has("super_hard"):
			return n
	return 0


# ---------------------------------------------------------------- demo clip

func demo(main) -> void:
	await get_tree().process_frame
	Save.data["trained"] = true
	var tips := {}
	for k in ["lock", "key", "two_way", "chain", "coin", "picture", "zoom", "peek", "help", "magnet", "xray", "hint", "undo"]:
		tips[k] = true
	Save.data["tips"] = tips
	var d: Drops = main.drops
	d.override = {"float_seconds": 5.0}
	main._start_level(_plain_level(main))
	main.guide.clear()
	await _wait(1.2)
	var a := d.spawn({"kind": "coins"})
	await _wait(2.2)
	var args := OS.get_cmdline_user_args()
	if "--drops-shot" in args:
		# Still picture at any window size: --resolution WxH -- --drops-demo --drops-shot out.png
		get_viewport().get_texture().get_image().save_png(args[args.find("--drops-shot") + 1])
		d.demo_sponsor = {"id": "demo", "name": "Your brand", "short": "YB"}
		d.spawn({"kind": "sponsor", "gift": "coins", "sponsor": d.demo_sponsor})
		await _wait(1.0)
		get_viewport().get_texture().get_image().save_png(args[args.find("--drops-shot") + 1].replace(".png", "-2.png"))
		get_tree().quit()
		return
	a.pressed.emit()
	await _wait(1.6)
	d.force_outcome = "fog"
	var m := d.spawn({"kind": "mystery"})
	await _wait(2.0)
	m.pressed.emit()
	await _wait(1.4)
	var b := _blocked(main.board.state)
	if b >= 0:
		main.board._tap(b)
	await _wait(3.4)
	d.demo_sponsor = {"id": "demo", "name": "Your brand", "short": "YB", "color": "#2F80ED"}
	var sp := d.spawn({"kind": "sponsor", "gift": "coins", "sponsor": d.demo_sponsor})
	await _wait(2.4)
	sp.pressed.emit()
	await _wait(1.8)
	d.spawn({"kind": "gamble"})
	await _wait(5.2)
	d.spawn({"kind": "heart"})
	await _wait(1.6)
	main._pause()
	await _wait(2.5)
	get_tree().quit()


func _wait(s: float) -> void:
	await get_tree().create_timer(s).timeout


## Called from the smoke test: joins the tree for timers, runs, leaves.
func run_in(main, host: Node) -> int:
	host.add_child(self)
	var f: int = await run(main)
	queue_free()
	return f
