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
	return fails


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
	_ok(Welcome.streak_note(0, false, 0, false) == "Play the daily puzzle to start one", "no streak")
	_ok(Welcome.streak_note(0, false, 5, true) == "Your streak ended. Play the daily to start again", "ended")
	_ok(Welcome.streak_note(3, false, 1, true) == "A freeze saved your streak. Play the daily today!", "freeze")
	_ok(Welcome.streak_note(3, false, 0, true) == "Play today's daily to keep it going", "keep")
	# Every text the card can show has an Arabic translation.
	var ar = JSON.parse_string(FileAccess.get_file_as_string("res://i18n/ar.json"))
	for k in ["We missed you, %s!", "We missed you!", "Welcome back, %s!", "Welcome back!",
			"Good night, %s!", "Good morning, %s!", "Good afternoon, %s!", "Good evening, %s!",
			"Good night!", "Good morning!", "Good afternoon!", "Good evening!",
			"Last played a few minutes ago", "Last played earlier today", "Last played yesterday",
			"Last played 2 days ago", "Last played %d days ago", "It's been %d days since you last played",
			"Last played over a month ago", "Done for today. See you tomorrow!", "Play the daily puzzle to start one",
			"Your streak ended. Play the daily to start again", "A freeze saved your streak. Play the daily today!",
			"Play today's daily to keep it going", "Daily gift", "Opening...", "Gift claimed", "Next gift tomorrow",
			"+%d coins", "A new gift every day", "Day streak", "Close"]:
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
	_ok(not main.logo.visible and not main.greet.visible, "takes the place of the greeting")
	_ok(not w.due(), "not due again today")
	_ok(main.home_play.visible and not main.home_play.disabled, "PLAY still there")
	_ok(not w.get_global_rect().intersects(main.home_play.get_global_rect()), "card never covers PLAY")
	# The gift opens on its own.
	await get_tree().create_timer(Welcome.OPEN + 0.2).timeout
	_ok(Save.coins() == coins + main.GIFT_COINS, "gift claimed when the box opens")
	_ok(not main._gift_ready(), "gift used for today")
	await get_tree().create_timer(1.0).timeout
	_ok(int(main.home_coin[1].text) == Save.coins(), "wallet counted up")
	# A tap after the show closes it.
	w.t = Welcome.END + 0.1
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	w._on_input(ev)
	await get_tree().create_timer(0.4).timeout
	_ok(not w.showing and not w.visible, "tap closes")
	_ok(main.logo.visible and main.greet.visible, "greeting back after")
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
	Save.data["streak"] = 6
	Save.data["freezes"] = 1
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
		for at in [0.5, 1.0, 1.45, 2.4]:
			while main.welcome.t < at:
				await get_tree().process_frame
			await RenderingServer.frame_post_draw
			var img := get_viewport().get_texture().get_image()
			img.save_png("%s/welcome-%dx%d-%.2f.png" % [dir, size.x, size.y, at])
		main.welcome.close(true)
	print("WELCOME shots in ", dir)
	get_tree().quit()
