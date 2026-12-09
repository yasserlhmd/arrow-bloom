extends Node
## Weekly league checks (part of --smoke, or alone with
## `godot --headless --path game -- --league-test`): week clock, points
## rules (help never adds points, replays earn none), joining, 30 players,
## computer players that are fair and repeatable, the week end (up, down,
## stay, prizes paid once), the Home strip, the screen and the result card,
## and a real level clear. Stills: `-- --league-shots <dir> [--lang ar]`.

var fails := 0
const MON := 1796601600   # Monday 2026-12-07 00:00 UTC (tests use a fixed clock, no time zone)


func _ok(cond: bool, what: String) -> void:
	if not cond:
		fails += 1
		print("LEAGUE FAIL: ", what)


func run(main) -> void:
	var f: int = await run_in(main, null)
	print("LEAGUE failures=", f)
	get_tree().quit(1 if f > 0 else 0)


func run_in(main, host: Node) -> int:
	if host and get_parent() == null:
		host.add_child(self)
	fails = 0
	var saved: Dictionary = Save.data.duplicate(true)
	Save.data.erase("league")
	_clock()
	_points()
	_bots()
	_week_end()
	await _screens(main)
	await _level_clear(main)
	League.clock = 0
	Save.data = saved
	Save.save()
	main._show(main.home)
	return fails


func _clock() -> void:
	League.clock = MON
	_ok(League.week_of(MON) == League.week_of(MON + League.WEEK - 1), "one week Monday to Sunday")
	_ok(League.week_of(MON - 1) == League.week_of(MON) - 1, "Sunday night is last week")
	_ok(is_equal_approx(League.hour_now(), 0.0), "week starts at hour 0")
	League.clock = MON + 3 * 86400
	_ok(League.ends_text() == "Ends in 4 days", "ends text in days: " + League.ends_text())
	League.clock = MON + League.WEEK - 5 * 3600
	_ok(League.ends_text() == "Ends in 5 hours", "ends text in hours")


func _points() -> void:
	var clean := League.points_for({"mode": "level", "mistakes": 0, "aids": 0})
	_ok(clean == 20, "clean clear = 20, got %d" % clean)
	_ok(League.points_for({"mode": "level", "mistakes": 0, "aids": 2}) == 15, "help never adds points")
	_ok(League.points_for({"mode": "level", "mistakes": 1, "aids": 3}) == 10, "plain clear = 10")
	_ok(League.points_for({"mode": "level", "mistakes": 0, "aids": 0, "peak": "super_hard"}) == 30, "super hard bonus")
	_ok(League.points_for({"mode": "daily", "mistakes": 0, "aids": 0, "first_today": true}) == 40, "daily bonus once")
	_ok(League.points_for({"mode": "daily", "mistakes": 0, "aids": 0}) == 20, "daily again: no daily bonus")
	for m in ["", "free", "zen", "challenge", "training"]:
		_ok(League.points_for({"mode": m}) == 0, "no points in mode '%s'" % m)
	_ok(League.prize(1, 0) == 50 and League.prize(7, 0) == 15 and League.prize(8, 0) == 0, "Bronze prizes")
	_ok(League.prize(1, 4) == 100, "Diamond first = 100")


func _bots() -> void:
	League.clock = MON + 2 * 86400
	Save.data.erase("league")
	_ok(not League.joined() and League.rank() == 0, "not in a league before playing")
	var n := League.earn({"mode": "level", "mistakes": 0, "aids": 0})
	_ok(n == 20 and League.joined() and League.points() == 20, "first points join this week's league")
	var st := League.standings()
	_ok(st.size() == League.GROUP, "30 players, got %d" % st.size())
	_ok(st.filter(func(e): return e.get("you", false)).size() == 1, "you are in it once")
	var names := {}
	for e in st:
		names[e["name"]] = true
	_ok(names.size() >= League.GROUP - 1, "names are (almost) all different")
	_ok(str(League.standings()) == str(st), "same group looks the same")
	# Scores only grow during the week.
	var early := League.standings(10.0)
	var late := League.standings(160.0)
	var sum_e := 0
	var sum_l := 0
	for e in early:
		sum_e += int(e["pts"]) if not e.get("you", false) else 0
	for e in late:
		sum_l += int(e["pts"]) if not e.get("you", false) else 0
	_ok(sum_l > sum_e, "rivals keep playing during the week")
	# Fair and beatable: the 7th place in Bronze needs about 3 clean levels a
	# day; higher leagues need more.
	var r := League.BotRivals.new()
	var sevenths := [0.0, 0.0]
	for tier in [0, 4]:
		var tot := 0.0
		for s in 60:
			var d := {"week": 1, "seed": s + 1, "tier": tier, "pts": 0}
			var full: Array = r.standings(d, 168.0)
			var bots := full.filter(func(e): return not e.get("you", false))
			tot += float(bots[League.promote_n() - 1]["pts"])
		sevenths[1 if tier == 4 else 0] = tot / 60.0
	print("LEAGUE 7th place full week: bronze %.0f, diamond %.0f" % sevenths)
	_ok(sevenths[0] > 150 and sevenths[0] < 600, "Bronze 7th place is reachable (%.0f)" % sevenths[0])
	_ok(sevenths[1] > sevenths[0] * 1.6, "Diamond is harder than Bronze")


func _week_end() -> void:
	# Top of the group: moves up and wins the prize, paid once.
	League.clock = MON + 86400
	Save.data.erase("league")
	League.earn({"mode": "level"})
	League._d()["pts"] = 50000
	League.clock = MON + League.WEEK + 3600
	_ok(League.result_due(), "result waits after the week ends")
	var res: Dictionary = League._d()["result"]
	_ok(int(res["rank"]) == 1 and int(res["move"]) == 1 and League.tier() == 1, "first place moves up")
	var c0 := Save.coins()
	var got := League.collect()
	_ok(Save.coins() == c0 + 50 and int(got["coins"]) == 50, "prize paid")
	League.collect()
	_ok(Save.coins() == c0 + 50 and not League.result_due(), "prize paid once")
	_ok(not League.joined(), "new week: join again by playing")
	# Bottom of a Gold group moves down; Bronze never moves down.
	for tc in [[2, 1], [0, 0]]:
		Save.data.erase("league")
		League._d()["tier"] = tc[0]
		League.clock = MON + League.WEEK * 3 + 86400
		League.earn({"mode": "level", "mistakes": 2, "aids": 1})
		League.clock = MON + League.WEEK * 4 + 60
		League.tick()
		_ok(League.tier() == tc[1], "last place in tier %d -> %d (got %d, rank %d)" % [tc[0], tc[1], League.tier(), int(League._d()["result"].get("rank", 0))])
	# Diamond winners stay in Diamond.
	Save.data.erase("league")
	League._d()["tier"] = 4
	League.clock = MON + 86400
	League.earn({"mode": "level"})
	League._d()["pts"] = 50000
	League.clock = MON + League.WEEK + 60
	League.tick()
	_ok(League.tier() == 4 and int(League._d()["best"]) == 4, "Diamond is the top")
	Save.data.erase("league")


func _screens(main) -> void:
	Save.data["trained"] = true
	League.clock = MON + 2 * 86400
	Save.data.erase("league")
	_ok(League.strip_entry(main).is_empty(), "no strip chip before joining")
	League.open(main)
	await get_tree().process_frame
	_ok(League.screen.visible and League.screen.find_child("LeagueMe", true, false) == null, "screen before joining asks you to play")
	main._go_back()
	_ok(main.home.visible, "Back goes Home")
	League.earn({"mode": "level"})
	var e: Dictionary = League.strip_entry(main)
	_ok(e.get("label", "").begins_with("Bronze league · #"), "strip chip shows league and place")
	main._show(main.home)
	await get_tree().process_frame
	var chips: Array = main.home_strip.get_children()
	_ok(main.home_strip.visible and chips.size() >= 1, "chip on Home")
	League.open(main)
	await get_tree().process_frame
	await get_tree().process_frame
	_ok(League.screen.visible and not main.home.visible, "league screen open")
	_ok(League.screen.find_child("LeagueMe", true, false) != null, "your row is there")
	var list: Node = League.screen.find_child("LeagueList", true, false)
	_ok(list != null and list.get_child(0).get_child_count() >= League.GROUP, "30 rows")
	main._open_modes()
	var card: Node = main.modes_list.find_child("Mode_trophy", false, false)
	_ok(card != null, "league card in Modes")
	# Week over: chip turns into the result, Home shows the card.
	League.clock = MON + League.WEEK + 600
	_ok(str(League.strip_entry(main).get("label", "")) == "League week over", "strip shows the result")
	main.overlay.visible = false
	main._show(main.home)
	await get_tree().process_frame
	await get_tree().process_frame
	_ok(main.overlay.visible, "result card on Home")
	var btn: Button = null
	for b in main.overlay.find_children("*", "Button", true, false):
		if b.text.begins_with("Collect") or b.text == "OK":
			btn = b
	_ok(btn != null, "result card has a collect button")
	if btn:
		btn.pressed.emit()
	await get_tree().process_frame
	_ok(not League.result_due(), "result taken")


func _level_clear(main) -> void:
	League.clock = MON + 4 * 86400
	Save.data.erase("league")
	var n := int(Save.data["level"])
	main._start_level(n)
	await get_tree().create_timer(0.3).timeout
	main.hearts_lost = 0
	main.aids_used = 0
	main.level_peak = ""
	main._on_cleared()
	_ok(League.points() >= 20, "clearing a new level earns league points (%d)" % League.points())
	var before := League.points()
	main._start_level(1)
	await get_tree().create_timer(0.2).timeout
	main._on_cleared()
	_ok(n == 1 or League.points() == before, "replaying an old level earns none")
	main.overlay.visible = false


## Stills for review: Home chip, league table, result card (phone + wide).
func shots(main, dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	await get_tree().process_frame
	Save.data["trained"] = true
	Save.data["level"] = maxi(int(Save.data["level"]), 34)
	Save.data["gift_day"] = Time.get_date_string_from_system()
	Save.data.erase("league")
	League._d()["tier"] = 2
	League.clock = MON + 3 * 86400 + 15 * 3600
	League.earn({"mode": "level"})
	League._d()["pts"] = 265
	main.overlay.visible = false
	main._show(main.home)
	await _wait(0.8)
	if main.welcome:
		main.welcome.close(true)
	main.overlay.visible = false
	await _wait(0.4)
	await _snap(dir + "/1-home-chip.png")
	League.open(main)
	await _wait(0.6)
	await _snap(dir + "/2-league.png")
	League.clock = MON + League.WEEK + 600
	main._show(main.home)
	await _wait(1.0)
	await _snap(dir + "/3-result.png")
	get_tree().quit()


func _wait(s: float) -> void:
	await get_tree().create_timer(s).timeout


func _snap(path: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	print("shot ", path)
