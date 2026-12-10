extends Node
## Welcome card checks (run inside the smoke test, or alone with
## `godot --headless --path game -- --welcome-test`), and stills for review
## (`-- --welcome-shots <dir>`, needs a window: xvfb-run).

var fails := 0


func _ok(cond: bool, what: String) -> void:
	if not cond:
		fails += 1
		print("WELCOME FAIL: ", what)


func run(main) -> void:
	var f: int = await run_in(main)
	print("WELCOME failures=", f)
	get_tree().quit(1 if f > 0 else 0)


func run_in(main) -> int:
	fails = 0
	_texts()
	await _live(main)
	await _home(main)
	return fails


## Home v2: tab bar, coin sheet, strip rules, Modes screen.
func _home(main) -> void:
	var saved: Dictionary = Save.data.duplicate(true)
	Save.data["trained"] = true
	Save.data["gift_day"] = ""
	Save.data.get_or_add("settings", {})["events"] = false   # Bloom Rush has its own test
	Save.data.erase("league")   # earlier smoke steps joined this week's league (its own chip)
	main._show(main.home)
	main.overlay.visible = false
	await get_tree().process_frame
	var bar: Node = main.home.find_child("TabBar", true, false)
	_ok(bar != null and bar.get_child(0).get_child_count() == 5, "tab bar with 5 tabs")
	# Other entries (a live weekly event) may join it depending on the day.
	var ents := HomeUI.strip_entries(main)
	_ok(main.home_strip.visible and not ents.is_empty() and ents[0]["id"] == "gift", "free gift in the strip")
	# Coin counter opens Get coins, not the shop.
	main.home_coin[0].pressed.emit()
	await get_tree().process_frame
	_ok(main.overlay.visible and main.overlay.find_child("CoinSheet", true, false) != null, "coins open the Get coins sheet")
	_ok(not main.shop.visible, "coins do not open the shop")
	main.overlay.visible = false
	main.play_coin[0].pressed.emit()
	await get_tree().process_frame
	_ok(main.overlay.find_child("CoinSheet", true, false) != null, "coin counter in play opens it too")
	main.overlay.visible = false
	# Fairness: never more than one offer in the strip.
	HomeUI.strip_provide("offer", func(_m): return {"label": "A", "offer": true})
	HomeUI.strip_provide("offer2", func(_m): return {"label": "B", "offer": true})
	HomeUI.strip_provide("event", func(_m): return {"label": "E", "sponsored": true})
	var e := HomeUI.strip_entries(main)
	_ok(e.filter(func(x): return x.get("offer", false)).size() == 1, "one offer at a time")
	_ok(e.size() == 3, "gift + event + one offer")
	HomeUI.strip_providers.erase("offer")
	HomeUI.strip_providers.erase("offer2")
	HomeUI.strip_providers.erase("event")
	main._claim_gift(true)
	main._refresh_home()
	await get_tree().process_frame
	_ok(not main.home_strip.visible, "strip hides when nothing is live")
	main._open_modes()
	_ok(main.modes_screen.visible and main.modes_list.get_child_count() >= 5, "Modes screen lists the modes")
	main._show(main.home)
	Save.data = saved
	Save.save()
	main._show(main.home)


func _texts() -> void:
	var now := 1_800_000_000
	_ok(Welcome.last_played_text(0, now, 0) == "", "never played -> no line")
	_ok(Welcome.last_played_text(now - 600, now, 0) == "Last played a few minutes ago", "minutes")
	_ok(Welcome.last_played_text(now - 5 * 3600, now, 0) == "Last played earlier today", "today")
	_ok(Welcome.last_played_text(now - 86400, now, 1) == "Last played yesterday", "yesterday")
	_ok(Welcome.last_played_text(now - 2 * 86400, now, 2) == "Last played 2 days ago", "2 days")
	_ok(Welcome.last_played_text(now - 5 * 86400, now, 5) == "Last played 5 days ago", "5 days")
	_ok(Welcome.last_played_text(now - 15 * 86400, now, 15) == "It's been 15 days since you last played", "15 days")
	_ok(Welcome.last_played_text(now - 40 * 86400, now, 40) == "Last played over a month ago", "month")
	_ok(Welcome.headline("Sir Wobbles", 4 * 86400, 10) == "We missed you, Sir Wobbles!", "missed you")
	_ok(Welcome.headline("", 20 * 3600, 10) == "Welcome back!", "welcome back")
	_ok(Welcome.headline("Pickle", 3 * 3600, 9) == "Good morning, Pickle!", "morning")
	_ok(Welcome.headline("", 3 * 3600, 21) == "Good evening!", "evening")
	_ok(Welcome.streak_note(4, true, 0, true) == "Done for today. See you tomorrow!", "done today")
	_ok(Welcome.streak_note(1, false, 0, false) == "Finish a board today to start a streak", "no streak")
	_ok(Welcome.streak_note(1, false, 0, true) == "Your streak ended. Finish a board today to start again", "ended")
	_ok(Welcome.streak_note(4, false, 1, true) == "A freeze saved your streak. Finish a board today!", "freeze")
	_ok(Welcome.streak_note(4, false, 0, true) == "Finish one board today to keep it going", "keep")
	_ok(Welcome.title_text(6, "Hi!") == "Day 6 in a row!" and Welcome.title_text(1, "Hi!") == "Hi!", "title")
	_ok(Welcome.tomorrow_text(Streak.reward_for(7, 0)) == "Tomorrow: 90 coins + week chest", "tomorrow chest")
	# Every text the card can show has an Arabic translation.
	var ar = JSON.parse_string(FileAccess.get_file_as_string("res://i18n/ar.json"))
	for k in ["We missed you, %s!", "We missed you!", "Welcome back, %s!", "Welcome back!",
			"Good night, %s!", "Good morning, %s!", "Good afternoon, %s!", "Good evening, %s!",
			"Good night!", "Good morning!", "Good afternoon!", "Good evening!",
			"Last played a few minutes ago", "Last played earlier today", "Last played yesterday",
			"Last played 2 days ago", "Last played %d days ago", "It's been %d days since you last played",
			"Last played over a month ago", "Done for today. See you tomorrow!", "Finish a board today to start a streak",
			"Your streak ended. Finish a board today to start again", "A freeze saved your streak. Finish a board today!",
			"Finish one board today to keep it going", "Day %d gift", "Opening...", "Gift claimed", "Next gift tomorrow",
			"+%d coins", "Day %d in a row!", "Tomorrow: %d coins", "Tomorrow: %d coins + week chest", "Today",
			"Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun", "%d gifts parachuted in", "Today's gift",
			"Bring back your %d-day streak", "Once a month, today only", "Close"]:
		_ok(ar is Dictionary and ar.has(k), "Arabic for: " + k)


func _live(main) -> void:
	var saved: Dictionary = Save.data.duplicate(true)
	var calm := Sfx.reduced_motion
	Save.data["trained"] = true
	Save.data["gift_day"] = ""
	Save.data["welcome_day"] = ""
	Sfx.reduced_motion = false
	main._show(main.home)
	await get_tree().process_frame
	await get_tree().process_frame
	var w: Welcome = main.welcome
	_ok(w.due(), "due once a day")
	SettingsScreen.set_pref("welcome_card", false)
	_ok(not w.due(), "Settings can turn it off")
	SettingsScreen.set_pref("welcome_card", true)
	_ok(not w.showing, "not shown by itself in tests")
	var coins := Save.coins()
	main.overlay.visible = false   # e.g. What's new; the card waits for popups
	w.maybe_show(true)
	await get_tree().process_frame
	await get_tree().process_frame
	_ok(w.showing and w.visible, "shows")
	_ok(not main.home_hero.visible, "takes the place of the album garden")
	_ok(not w.due(), "not due again today")
	_ok(main.home_play.visible and not main.home_play.disabled, "PLAY still there")
	_ok(not w.get_global_rect().intersects(main.home_play.get_global_rect()), "card never covers PLAY")
	# The gift opens on its own.
	await get_tree().create_timer(Welcome.OPEN + 0.2).timeout
	_ok(Save.coins() == coins + main.GIFT_COINS, "gift claimed when the box opens")
	_ok(not main._gift_ready(), "gift used for today")
	_ok(is_instance_valid(w.shower) and w.shower.chutes.size() >= 1, "gift falls on parachutes")
	await get_tree().create_timer(GiftShower.FALL + 1.2).timeout
	_ok(not is_instance_valid(w.shower), "every parachute landed")
	_ok(int(main.home_coin[1].text) == Save.coins(), "wallet counted up")
	# A tap after the show closes it.
	w.t = Welcome.END + 0.1
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	w._on_input(ev)
	await get_tree().create_timer(0.4).timeout
	_ok(not w.showing and not w.visible, "tap closes")
	_ok(main.home_hero.visible, "album garden back after")
	# Skipping early still gives the gift; PLAY ends the card at once.
	Save.data["gift_day"] = ""
	coins = Save.coins()
	main.overlay.visible = false
	w.maybe_show(true)
	await get_tree().process_frame
	w._on_input(ev)
	_ok(w.t >= Welcome.END, "first tap skips to the end")
	_ok(Save.coins() == coins + main.GIFT_COINS, "skip still gives the gift (showing=%s overlay=%s coins %d -> %d)" % [w.showing, main.overlay.visible, coins, Save.coins()])
	main._show(main.map_screen)
	_ok(not w.showing, "leaving Home ends it")
	main._show(main.home)
	await get_tree().process_frame
	_ok(not w.showing, "only once a day")
	# Reduce motion: finished card, no flight.
	Save.data["gift_day"] = ""
	Sfx.reduced_motion = true
	main.overlay.visible = false
	w.maybe_show(true)
	await get_tree().process_frame
	_ok(w.t >= Welcome.END and not main._gift_ready(), "reduce motion: final state at once")
	w.close(true)
	_ok(not w.showing, "close")
	Sfx.reduced_motion = calm
	Save.data = saved
	Save.save()
	main._show(main.home)


## Stills of the card at a few moments, on a phone and a wide screen.
func shots(main, dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	Save.data["trained"] = true
	Save.data["level"] = 23
	Save.data["streak"] = 5
	Save.data["freezes"] = 1
	Save.data["play_days"] = [Save._date(-5), Save._date(-4), Save._date(-3), Save._date(-2), Save._date(-1)]
	Save.data["daily_done"] = [Save._date(-1)]
	Save.last_played_at = int(Time.get_unix_time_from_system()) - 2 * 86400 - 3600
	for size in [Vector2i(540, 960), Vector2i(1280, 800)]:
		get_window().size = size
		for i in 6:
			await get_tree().process_frame
		Save.data["gift_day"] = ""
		Save.data["welcome_day"] = ""
		main._show(main.home)
		await get_tree().process_frame
		main.overlay.visible = false
		main.welcome.maybe_show(true)
		for at in [0.3, 1.0, 1.6, 3.2]:
			while main.welcome.t < at:
				await get_tree().process_frame
			await RenderingServer.frame_post_draw
			var img := get_viewport().get_texture().get_image()
			img.save_png("%s/welcome-%dx%d-%.2f.png" % [dir, size.x, size.y, at])
		main.welcome.close(true)
	print("WELCOME shots in ", dir)
	get_tree().quit()


## Stills of Home v2, the Modes screen and the Get coins sheet on a phone,
## an open foldable and a TV-shaped screen (`-- --home-shots <dir>`).
func home_shots(main, dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	Save.data["trained"] = true
	Save.data["level"] = 28
	Save.data["streak"] = 2
	Save.data["daily_done"] = [Save._date(-1)]
	for i in 27:
		Save.data["stars"][str(i + 1)] = 1 + (i % 3)
	Save.data["gift_day"] = ""
	Save.data["welcome_day"] = Time.get_date_string_from_system()
	for theme in ["dark", "light"]:
		main._pick_theme(theme)
		main._clear_toast()
		for size in [Vector2i(540, 1170), Vector2i(1180, 1000), Vector2i(1280, 720)]:
			get_window().size = size
			for i in 8:
				await get_tree().process_frame
			main._show(main.home)
			main.overlay.visible = false
			for i in 8:
				await get_tree().process_frame
			await RenderingServer.frame_post_draw
			get_viewport().get_texture().get_image().save_png("%s/home-%s-%dx%d.png" % [dir, theme, size.x, size.y])
			if theme == "dark" and size.x == 540:
				main._open_modes()
				for i in 6:
					await get_tree().process_frame
				await RenderingServer.frame_post_draw
				get_viewport().get_texture().get_image().save_png("%s/modes.png" % dir)
				main._show(main.home)
				main.open_coins()
				for i in 8:
					await get_tree().process_frame
				await RenderingServer.frame_post_draw
				get_viewport().get_texture().get_image().save_png("%s/coins.png" % dir)
				main.overlay.visible = false
	print("HOME shots in ", dir)
	get_tree().quit()
