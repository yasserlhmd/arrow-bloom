extends Node
## Weekly events (weekly_events.gd) and the sticker book (stickers.gd):
## calendar, stamp card, picture pieces, sprint race vs bots, rewards paid
## once and never in coins, earned-only stickers, spares and swaps, cloud
## merge, and the screens. Part of --smoke; on its own:
##   godot --headless --path game -- --events-test
## Screenshots: godot --path game --resolution 720x1440 -- --events-shots <dir> [--lang ar]

var f := 0


func check(ok: bool, what: String) -> void:
	if not ok:
		f += 1
		print("FAIL events: ", what)


static func at(date: String, hm := "10:00:00") -> int:
	return int(Time.get_unix_time_from_datetime_string(date + "T" + hm))


func run(main) -> int:
	var saved := Save.data.duplicate(true)
	var tree: SceneTree = main.get_tree()
	Save.data["events"] = {}
	Save.data["stickers"] = {}
	Save.data["trained"] = true

	# ------------------------------------------------ calendar
	WeeklyEvents.demo_now = at("2026-12-07")   # Monday, week 0 (even)
	var kinds := WeeklyEvents.live().map(func(e): return e["kind"])
	check(kinds == ["stamps"], "even Monday: stamp card only (%s)" % [kinds])
	WeeklyEvents.demo_now = at("2026-12-11")   # Friday
	kinds = WeeklyEvents.live().map(func(e): return e["kind"])
	check("stamps" in kinds and "sprint" in kinds and not "pieces" in kinds, "Friday: stamps + sprint (%s)" % [kinds])
	WeeklyEvents.demo_now = at("2026-12-14")   # next Monday, odd week
	kinds = WeeklyEvents.live().map(func(e): return e["kind"])
	check(kinds == ["pieces"], "odd Monday: picture pieces (%s)" % [kinds])
	WeeklyEvents.demo_now = at("2026-11-30")   # before the epoch still works
	check(WeeklyEvents.live().size() == 1, "weeks before the epoch work")
	var e0: Dictionary = WeeklyEvents.by_kind("pieces")
	check(not e0.is_empty() and str(e0["inst"]) == "pieces-2026-11-30", "instance id is kind + first day (%s)" % e0.get("inst"))
	WeeklyEvents.demo_now = at("2026-12-13", "23:30:00")
	var sp := WeeklyEvents.by_kind("sprint")
	check(int(sp["left"]) == 30 * 60, "Sunday 23:30 has 30 min left (%d)" % int(sp["left"]))
	check(WeeklyEvents.left_text(2 * 86400 + 3 * 3600) == "2 d 3 h", "left text days")

	# Rewards are never coins (no coin inflation from events).
	var cfg := WeeklyEvents.cfg()
	for d in cfg["weekly"] + cfg["dated"]:
		for r in d.get("rewards", []) + d.get("places", []):
			check(int(r.get("coins", 0)) == 0, "%s pays no coins" % d["id"])

	# ------------------------------------------------ stamp card
	WeeklyEvents.demo_now = at("2026-12-08")
	var coins0 := Save.coins()
	var hints0 := int(Save.data["hints"])
	var st := WeeklyEvents.by_kind("stamps")
	var r := WeeklyEvents.on_clear({"mode": "level", "flawless": true})
	check(WeeklyEvents.progress(st) == 2, "flawless level clear = 2 stamps")
	WeeklyEvents.on_clear({"mode": "level", "flawless": false})
	check(WeeklyEvents.progress(st) == 3, "plain clear = 1 stamp")
	WeeklyEvents.on_clear({"mode": "challenge"})
	WeeklyEvents.on_clear({"mode": "zen"})
	check(WeeklyEvents.progress(st) == 3, "other modes give no stamps")
	r = WeeklyEvents.on_clear({"mode": "daily"})
	check(WeeklyEvents.progress(st) == 5, "daily = 2 stamps")
	check(r["stickers"].size() == 1 and Stickers.owned() == 1, "5 stamps -> 1 sticker")
	for i in 10:
		WeeklyEvents.on_clear({"mode": "level", "flawless": true})
	check(WeeklyEvents.progress(st) == 10, "card stops at its goal")
	check(Stickers.owned() + Stickers.spares() == 3, "10 stamps -> 2 more stickers, paid once (%d)" % (Stickers.owned() + Stickers.spares()))
	check(int(Save.data["hints"]) == hints0 + 1, "card pays its hint once")
	check(Save.coins() == coins0, "stamp card paid no coins")

	# ------------------------------------------------ picture pieces
	WeeklyEvents.demo_now = at("2026-12-15")
	var pc := WeeklyEvents.by_kind("pieces")
	check(WeeklyEvents.by_kind("stamps").is_empty(), "new week: stamp card gone")
	check(not Save.data["events"].has(str(st["inst"])), "ended events are pruned")
	WeeklyEvents.on_clear({"mode": "level", "peak": "hard"})
	check(WeeklyEvents.progress(pc) == 2, "Hard level = 2 pieces")
	WeeklyEvents.on_clear({"mode": "level", "peak": "super_hard"})
	check(WeeklyEvents.progress(pc) == 5, "Super hard = 3 pieces")
	var before := Stickers.owned() + Stickers.spares()
	for i in 6:
		WeeklyEvents.on_clear({"mode": "level"})
	check(WeeklyEvents.progress(pc) == 9, "picture caps at 9")
	check(Stickers.owned() + Stickers.spares() == before + 3, "picture done -> 3 stickers once")

	# ------------------------------------------------ sprint race
	WeeklyEvents.demo_now = at("2026-12-18")   # Friday
	var race := WeeklyEvents.by_kind("sprint")
	check(not WeeklyEvents.race_running(race), "race waits for Start")
	WeeklyEvents.on_clear({"mode": "level"})
	check(int(WeeklyEvents.race_status(race)["n"]) == 0, "clears before Start do not count")
	check(WeeklyEvents.sprint_start(race), "race starts")
	check(not WeeklyEvents.sprint_start(race), "only one race at a time")
	var b1 := WeeklyEvents.bots(race)
	check(b1.size() == 4 and WeeklyEvents.bots(race) == b1, "4 bots, fixed for the race")
	WeeklyEvents.on_clear({"mode": "daily"})
	WeeklyEvents.on_clear({"mode": "side"})
	check(int(WeeklyEvents.race_status(race)["n"]) == 0, "only main-path levels count")
	var t0 := WeeklyEvents.demo_now
	var got0 := Stickers.owned() + Stickers.spares()
	for i in 6:
		WeeklyEvents.demo_now = t0 + (i + 1) * 60   # one level a minute
		WeeklyEvents.on_clear({"mode": "level"})
	var rs := WeeklyEvents.race_status(race)
	check(rs["done"] and int(rs["place"]) == 1, "6 levels in 6 minutes wins (place %d)" % int(rs["place"]))
	check(Stickers.owned() + Stickers.spares() == got0 + 3, "1st place pays 3 stickers")
	WeeklyEvents.demo_now = t0 + 30 * 60
	rs = WeeklyEvents.race_status(race)
	check(int(rs["n"]) == 6 and rs["done"], "a finished race stays finished")
	check(WeeklyEvents.races_left(race) == 2, "2 races left")
	# A slow race: time runs out.
	check(WeeklyEvents.sprint_start(race), "second race starts")
	var t1 := WeeklyEvents.demo_now
	WeeklyEvents.on_clear({"mode": "level"})
	WeeklyEvents.demo_now = t1 + 61 * 60
	rs = WeeklyEvents.race_status(race)
	check(rs["over"] and not rs["running"] and int(rs["n"]) == 1, "time runs out after an hour")
	WeeklyEvents.on_clear({"mode": "level"})
	check(int(WeeklyEvents.race_status(race)["n"]) == 1, "no clears count after the hour")
	for b in rs["bots"]:
		check(int(b["n"]) <= int(rs["goal"]), "bot never passes the goal")
	# Late finish: place follows the bots that finished first.
	check(WeeklyEvents.sprint_start(race), "third race starts")
	var t2 := WeeklyEvents.demo_now
	var bs := WeeklyEvents.bots(race)
	for i in 6:
		WeeklyEvents.demo_now = t2 + (i + 1) * 9 * 60   # finish at 54 min
		WeeklyEvents.on_clear({"mode": "level"})
	var want := 1
	for b in bs:
		if float(b["finish"]) < 54.0:
			want += 1
	check(int(WeeklyEvents.race_status(race)["place"]) == want, "place counts faster bots (%d vs %d)" % [int(WeeklyEvents.race_status(race)["place"]), want])
	check(WeeklyEvents.races_left(race) == 0 and not WeeklyEvents.sprint_start(race), "no 4th race this weekend")

	# ------------------------------------------------ stickers
	Save.data["stickers"] = {}
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var c0 := Save.coins()
	var first := Stickers.grant(12, "test", rng)
	for g in first:
		check(str(g["id"]).begins_with("blooms.") or str(g["id"]).begins_with("tricks."), "stickers come from the first open sets")
	# Pity: never more than pity_after duplicates in a row while some are missing.
	var run_d := 0
	var worst := 0
	for g in first + Stickers.grant(40, "test", rng):
		run_d = 0 if g["new"] else run_d + 1
		worst = maxi(worst, run_d)
	check(worst <= int(Stickers.cfg().get("pity_after", 2)), "at most 2 duplicates in a row (%d)" % worst)
	check(Stickers.owned() > 9, "52 stickers fill more than one set")
	var done_sets := 0
	for s in Stickers.sets():
		if Stickers.set_done(s):
			done_sets += 1
	check(Save.coins() == c0 + done_sets * int(Stickers.set_reward()["coins"]), "each finished set paid once")
	# Swap spares for a missing sticker.
	var missing := ""
	for s in Stickers.sets():
		for x in s["stickers"]:
			if missing == "" and not Stickers.has(str(x["id"])):
				missing = str(x["id"])
	var sp0 := Stickers.spares()
	if sp0 >= Stickers.swap_cost() and missing != "":
		check(Stickers.swap(missing), "swap works with enough spares")
		check(Stickers.has(missing) and Stickers.spares() == sp0 - Stickers.swap_cost(), "swap spends exactly the cost")
		check(not Stickers.swap(missing), "cannot swap for a sticker you have")
	Save.data["stickers"] = {"got": {"blooms.rose": 2}}
	check(not Stickers.swap("blooms.tulip"), "no swap without enough spares")
	# Level clears: one sticker every Nth.
	Save.data["stickers"] = {}
	var every := int(Stickers.cfg()["level_every"])
	var n := 0
	for i in every * 2:
		n += Stickers.on_level_clear().size()
	check(n == 2, "one sticker every %d level clears" % every)
	# Earned only: no shop item, product or offer gives stickers.
	var bal := FileAccess.get_file_as_string("res://balance.json")
	check(not "sticker" in bal.to_lower(), "balance.json sells nothing with stickers")
	var store_src := FileAccess.get_file_as_string("res://scripts/monet/store.gd") + FileAccess.get_file_as_string("res://scripts/monet/offers.gd")
	check(not "Stickers." in store_src, "store and offers never grant stickers")
	check(not Stickers.gift_available() and not Stickers.gift("blooms.rose", "x")["ok"], "gifting waits for the server")
	# Cloud merge: nothing goes backwards.
	var m := Stickers.merge({"got": {"blooms.rose": 3, "blooms.lotus": 1}, "used": 3, "paid": {"blooms": true}},
		{"got": {"blooms.rose": 1, "tricks.slide": 2}, "used": 0, "clears": 9})
	check(int(m["got"]["blooms.rose"]) == 3 and m["got"].has("tricks.slide") and int(m["used"]) == 3 and int(m["clears"]) == 9 and m["paid"].has("blooms"), "merge keeps the larger counts")
	var mp := Save.merge_progress({"t": 1, "stickers": {"got": {"blooms.rose": 1}}}, {"t": 2, "stickers": {"got": {"blooms.iris": 1}}})
	check(mp["stickers"]["got"].has("blooms.rose") and mp["stickers"]["got"].has("blooms.iris"), "cloud merge unions stickers")
	check("events" in Save.PROGRESS and "stickers" in Save.PROGRESS, "events and stickers are backed up")

	# ------------------------------------------------ in the game
	Save.data["events"] = {}
	WeeklyEvents.demo_now = at("2026-12-11")
	var strip: Dictionary = HomeUI.strip_providers["event"].call(main) if HomeUI.strip_providers.has("event") else {}
	check(not strip.is_empty() and str(strip["label"]).begins_with("Sprint"), "Home strip shows the sprint race (%s)" % strip.get("label"))
	var lv := mini(int(Save.data["level"]), LevelSource.count())
	var stamps0 := WeeklyEvents.progress(WeeklyEvents.by_kind("stamps"))
	main._start_level(lv)
	var bd: BoardView = main.board
	while bd.state.remaining > 0:
		bd.anims.erase(bd.state.best_hint())
		bd._tap(bd.state.best_hint())
	await tree.create_timer(0.3).timeout
	check(WeeklyEvents.progress(WeeklyEvents.by_kind("stamps")) > stamps0, "clearing the next level adds stamps")
	var stamps1 := WeeklyEvents.progress(WeeklyEvents.by_kind("stamps"))
	main._start_level(1 if lv > 1 else lv)
	bd = main.board
	while bd.state.remaining > 0:
		bd.anims.erase(bd.state.best_hint())
		bd._tap(bd.state.best_hint())
	await tree.create_timer(0.3).timeout
	if lv > 1:
		check(WeeklyEvents.progress(WeeklyEvents.by_kind("stamps")) == stamps1, "replaying an old level adds nothing")
	main.overlay.visible = false
	WeeklyEvents.open(main)
	await tree.process_frame
	check(main.overlay.visible and main.overlay.find_child("Event_sprint", true, false) != null, "events panel shows the sprint race")
	var start: Button = main.overlay.find_child("StartRace", true, false)
	check(start != null, "Start race button")
	Stickers.open(main)
	await tree.process_frame
	check(main.overlay.find_child("Set_blooms", true, false) != null, "sticker book shows the sets")
	main._open_modes()
	await tree.process_frame
	check(main.modes_list.find_child("Mode_flag", false, false) != null and main.modes_list.find_child("Mode_album", false, false) != null, "Modes lists events and the sticker book")
	main.overlay.visible = false
	main._show(main.home)

	WeeklyEvents.demo_now = 0
	Save.data = saved
	Save.save()
	print("EVENTS failures=", f)
	return f


## Screenshots of the events panel, a running race and the sticker book.
func shots(main, dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	var tree: SceneTree = main.get_tree()
	await tree.create_timer(1.0).timeout
	Save.data["trained"] = true
	Save.data["events"] = {}
	Save.data["stickers"] = {}
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	Stickers.grant(16, "demo", rng)
	Stickers._p()["new"] = []
	Stickers.grant(1, "demo", rng)
	WeeklyEvents.demo_now = at("2026-12-11", "18:00:00")
	for i in 7:
		WeeklyEvents.on_clear({"mode": "level", "flawless": i % 2 == 0})
	var race := WeeklyEvents.by_kind("sprint")
	WeeklyEvents.sprint_start(race)
	WeeklyEvents.demo_now += 17 * 60
	for i in 3:
		WeeklyEvents.on_clear({"mode": "level"})
	WeeklyEvents.demo_now += 2 * 60
	main._show(main.home)
	main._refresh_home()
	await tree.create_timer(0.8).timeout
	await _snap(tree, dir + "/1-home-strip.png")
	WeeklyEvents.open(main)
	await tree.create_timer(0.8).timeout
	await _snap(tree, dir + "/2-events.png")
	var sc: ScrollContainer = main.overlay.find_child("EventsScroll", true, false)
	if sc:
		sc.scroll_vertical = 10000
		await tree.create_timer(0.4).timeout
		await _snap(tree, dir + "/3-events-race.png")
	WeeklyEvents.demo_now = at("2026-12-15", "18:00:00")
	for i in 5:
		WeeklyEvents.on_clear({"mode": "level"})
	WeeklyEvents.open(main)
	await tree.create_timer(0.8).timeout
	await _snap(tree, dir + "/4-pieces.png")
	Stickers.open(main)
	await tree.create_timer(0.8).timeout
	await _snap(tree, dir + "/5-sticker-book.png")
	var bs: ScrollContainer = main.overlay.find_child("StickerScroll", true, false)
	if bs:
		bs.scroll_vertical = 700
		await tree.create_timer(0.4).timeout
		await _snap(tree, dir + "/6-sticker-book-2.png")
	main._open_modes()
	await tree.create_timer(0.6).timeout
	await _snap(tree, dir + "/7-modes.png")
	tree.quit()


func _snap(tree: SceneTree, path: String) -> void:
	await RenderingServer.frame_post_draw
	tree.root.get_viewport().get_texture().get_image().save_png(path)
	print("shot ", path)
