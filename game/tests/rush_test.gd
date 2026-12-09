extends Node
## Bloom Rush checks (inside the smoke test, or alone with
## `godot --headless --path game -- --rush-test`), and stills for review
## (`-- --rush-shots <dir> [--lang ar]`, needs a window: xvfb-run).

var fails := 0


func _ok(cond: bool, what: String) -> void:
	if not cond:
		fails += 1
		print("RUSH FAIL: ", what)


func run(main) -> void:
	await get_tree().process_frame
	var f: int = await run_in(main)
	print("RUSH failures=", f)
	get_tree().quit(1 if f > 0 else 0)


func run_in(main) -> int:
	fails = 0
	var saved: Dictionary = Save.data.duplicate(true)
	_rivals()
	_rules()
	await _live(main)
	Save.data = saved
	Save.save()   # leave the save file as we found it (later CI steps share it)
	BloomRush.now_override = -1
	main.overlay.visible = false
	return fails


func _fresh(level := 20) -> void:
	Save.data["rush"] = {}
	Save.data["trained"] = true
	Save.data["level"] = level
	Save.data.get_or_add("settings", {})["events"] = true


## Rivals are the same on every look, thin out over the day, and a fair
## number of them finish.
func _rivals() -> void:
	_fresh()
	BloomRush.now_override = 1_800_000_000
	var total := 0
	for k in 20:
		BloomRush.join()
		var r1: Array = BloomRush.rivals()
		_ok(r1.size() == BloomRush.RIVALS, "99 rivals")
		var w := BloomRush.winners()
		total += w
		_ok(w >= 1 and w <= 40, "winners in a sane range (%d)" % w)
		BloomRush._cache = []
		var r2: Array = BloomRush.rivals()
		_ok(str(r1[5]["clears"]) == str(r2[5]["clears"]) and r1[5]["name"] == r2[5]["name"], "rivals rebuilt from the seed")
		for r in r2:
			for c in r["clears"]:
				_ok(int(c) < int(Save.data["rush"]["start"]) + BloomRush.WINDOW, "rival clears inside 24 h")
	var avg := total / 20.0
	_ok(avg > 6 and avg < 25, "about 15 winners on average (%.1f)" % avg)
	var t0 := int(Save.data["rush"]["start"])
	_ok(BloomRush.still_in() == BloomRush.RIVALS + 1, "everyone in at the start")
	var crowd: Array = BloomRush.crowd()
	_ok(crowd.size() == BloomRush.STEPS + 1 and int(crowd[0]) == BloomRush.RIVALS, "all rivals on step 0 at the start")
	BloomRush.now_override = t0 + 6 * 3600
	var mid := BloomRush.still_in()
	_ok(mid < BloomRush.RIVALS + 1 and mid > 1, "some fell after 6 h (%d in)" % mid)
	BloomRush.now_override = t0 + BloomRush.WINDOW - 1
	_ok(BloomRush.still_in() <= mid, "never more rivals later")
	_ok(BloomRush.share(1) == Balance.i("rush.share_max", 500), "a lone winner gets the cap")
	_ok(BloomRush.share(1000) == Balance.i("rush.share_min", 60), "a crowd gets the floor")
	_ok(BloomRush.near_you().size() == 3, "three rivals near you")


func _rules() -> void:
	BloomRush.now_override = 1_800_000_000
	_fresh(20)
	# The Settings switch and the unlock level.
	Save.data["settings"]["events"] = false
	_ok(not BloomRush.enabled() and not BloomRush.can_join(), "switched off")
	Save.data["settings"]["events"] = true
	Save.data["level"] = 3
	_ok(not BloomRush.enabled(), "locked before level 8")
	Save.data["level"] = 20
	_ok(BloomRush.can_join() and BloomRush.status() == "none", "can join")
	BloomRush.join()
	_ok(BloomRush.status() == "on" and not BloomRush.can_join(), "joined")
	# Only the next new level counts.
	_ok(BloomRush.on_level_cleared(12).is_empty(), "an old level does not count")
	_ok(BloomRush.on_out_of_hearts(12) == "", "losing an old level does not end it")
	var coins := Save.coins()
	for i in BloomRush.STEPS - 1:
		var r := BloomRush.on_level_cleared(int(Save.data["level"]))
		_ok(not r.is_empty() and not r["won"] and str(r["line"]).contains("%d of 7" % (i + 1)), "step %d" % (i + 1))
		Save.data["level"] = int(Save.data["level"]) + 1
	_ok(BloomRush.step() == 6 and Save.coins() == coins, "6 of 7, nothing paid yet")
	var win := BloomRush.on_level_cleared(int(Save.data["level"]))
	_ok(win.get("won", false) and int(win["coins"]) == BloomRush.share(int(win["winners"])), "7th clear wins a share")
	_ok(Save.coins() == coins + int(win["coins"]), "share paid once")
	_ok(BloomRush.status() == "won" and BloomRush.won_today() and not BloomRush.can_join(), "one prize a day")
	_ok(BloomRush.on_level_cleared(int(Save.data["level"]) + 1).is_empty(), "no more steps after a win")
	_ok(int(Save.data["rush_stats"]["won"]) >= 1 and int(Save.data["rush_stats"]["best"]) == 7, "stats kept")
	# Next day: join, fall, join again at once.
	BloomRush.now_override += 86400
	_ok(BloomRush.can_join(), "a new race the next day")
	BloomRush.join()
	BloomRush.on_level_cleared(int(Save.data["level"]))
	var line := BloomRush.on_out_of_hearts(int(Save.data["level"]))
	_ok(line.contains("1 of 7") and BloomRush.status() == "out", "out of hearts ends it")
	_ok(BloomRush.can_join(), "join again right away after a fall")
	# Time runs out.
	BloomRush.join()
	BloomRush.now_override += BloomRush.WINDOW
	_ok(BloomRush.status() == "timeout" and BloomRush.can_join(), "24 h then time-out")
	_ok(BloomRush.time_text(3 * 3600 + 120) == "3h 2m left" or TranslationServer.get_locale().begins_with("ar"), "time text")


## Through the real game: strip chip, panel in every state, lose card, the
## win card line and the Settings switch.
func _live(main) -> void:
	BloomRush.register()   # other tests may have cleared the strip
	BloomRush.now_override = 1_800_000_000
	_fresh(20)
	Save.data["gift_day"] = Time.get_date_string_from_system()
	main.overlay.visible = false
	main._show(main.home)
	await get_tree().process_frame
	var labels := func() -> String:
		var t := ""
		for c in main.home_strip.get_children():
			if c.is_queued_for_deletion():
				continue
			for l in c.find_children("*", "Label", true, false):
				t += l.text + "|"
		return t
	_ok(main.home_strip.visible and labels.call().contains("Bloom Rush"), "strip offers Bloom Rush")
	BloomRush.open(main)
	await get_tree().process_frame
	_ok(main.overlay.visible and _overlay_text(main).contains("Join Bloom Rush"), "panel offers Join")
	BloomRush.join()
	BloomRush.open(main)
	await get_tree().process_frame
	_ok(_overlay_text(main).contains("Play level 20"), "panel offers the next level")
	main.overlay.visible = false
	main._refresh_home()
	_ok(labels.call().contains("Bloom Rush 0/7"), "strip shows progress")
	# Out of hearts on the counted level.
	main._start_level(20)
	await get_tree().process_frame
	main._show_lose()
	await get_tree().process_frame
	_ok(_overlay_text(main).contains("Bloom Rush ended"), "lose card says the rush ended")
	_ok(BloomRush.status() == "out", "lose ends it")
	BloomRush.open(main)
	await get_tree().process_frame
	_ok(_overlay_text(main).contains("Join again"), "panel offers Join again")
	# A cleared counted level puts the line on the result card.
	BloomRush.join()
	main.overlay.visible = false
	main._start_level(20)
	await get_tree().process_frame
	main.board.state.remaining = 0
	main._on_cleared()
	main.board.skip_celebration()
	for i in 90:
		await get_tree().process_frame
		if _overlay_text(main).contains("Bloom Rush: 1 of 7"):
			break
	_ok(_overlay_text(main).contains("Bloom Rush: 1 of 7"), "result card shows the rush step")
	_ok(BloomRush.step() == 1, "the clear counted")
	main.overlay.visible = false
	# Switched off: no chip, no Modes card.
	SettingsScreen.set_pref("events", false)
	main._show(main.home)
	main._refresh_home()
	_ok(not labels.call().contains("Bloom Rush"), "switch hides the chip")
	main._open_modes()
	_ok(not main.modes_list.get_node("Mode_trophy").visible, "switch hides the Modes card")
	SettingsScreen.set_pref("events", true)
	main._open_modes()
	_ok(main.modes_list.get_node("Mode_trophy").visible, "Modes card back")
	main._show(main.home)


func _overlay_text(main) -> String:
	var t := ""
	for c in main.overlay.find_children("*", "", true, false):
		if c is Label or c is Button:
			t += str(c.text) + "|"
	return t


## Stills: Home strip, join panel, race panel, result line, lose card, win.
func shots(main, dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	var lang := "ar" if TranslationServer.get_locale().begins_with("ar") else "en"
	_fresh(37)
	Save.data["gift_day"] = Time.get_date_string_from_system()
	Save.data["welcome_day"] = Time.get_date_string_from_system()
	Save.data["news_seen"] = Tester.version()
	var t0 := int(Time.get_unix_time_from_system())
	BloomRush.now_override = t0
	for size in [Vector2i(540, 960), Vector2i(1280, 800)]:
		get_window().size = size
		Save.data["rush"] = {}
		BloomRush.now_override = t0
		main.overlay.visible = false
		main._show(main.home)
		main._refresh_home()
		await _snap(dir, "1-home-strip", lang, size)
		BloomRush.open(main)
		await _snap(dir, "2-join", lang, size)
		BloomRush.join()
		for i in 3:
			BloomRush.on_level_cleared(int(Save.data["level"]))
			Save.data["level"] = int(Save.data["level"]) + 1
		BloomRush.now_override = t0 + 5 * 3600 + 1200
		BloomRush.open(main)
		await _snap(dir, "3-race", lang, size)
		main.overlay.visible = false
		main._start_level(int(Save.data["level"]))
		await get_tree().process_frame
		main.guide.clear()
		main._show_lose()
		await _snap(dir, "4-out", lang, size)
		BloomRush.now_override = t0 + 9 * 3600
		Save.data["rush"]["step"] = 7
		Save.data["rush"]["state"] = "won"
		Save.data["rush"]["won_day"] = BloomRush._today()
		Save.data["rush"]["winners"] = BloomRush.winners()
		Save.data["rush"]["coins"] = BloomRush.share(BloomRush.winners())
		main.guide.clear()
		main.overlay.visible = false
		main._show(main.home)
		main._refresh_home()
		BloomRush.open(main)
		await _snap(dir, "5-won", lang, size)
	print("RUSH shots in ", dir)
	get_tree().quit()


func _snap(dir: String, name: String, lang: String, size: Vector2i) -> void:
	for i in 12:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("%s/%s-%s-%dx%d.png" % [dir, name, lang, size.x, size.y])
