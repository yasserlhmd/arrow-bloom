extends Node
## Online race tests.
##   godot --headless --path game -- --mptest
##       scoring rules + a full 3-round match against bots (offline relay)
##   godot --headless --path game -- --mptest --broker ws://127.0.0.1:8080 --name A --humans 2
##       real Quick Match through an MQTT broker; run 2+ copies at once

var failures := 0


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		print("FAIL ", what)


func run(main, args: Array) -> void:
	await get_tree().process_frame
	_rules()
	var broker := ""
	if "--broker" in args:
		broker = args[args.find("--broker") + 1]
	var pname: String = args[args.find("--name") + 1] if "--name" in args else "Tester"
	var want_humans: int = int(args[args.find("--humans") + 1]) if "--humans" in args else 1
	Engine.time_scale = 6.0
	main.open_online()
	await get_tree().process_frame
	var scr: RaceScreen = main.online_screen
	var net: RaceNet = scr.net
	scr.name_edit.text = pname
	if broker != "":
		RaceNet.broker_override = PackedStringArray([broker])
		scr._find()
	else:
		Save.data["mp_name"] = pname
		net.find_match(pname, true)
	var done := [false]
	var final_rows := []
	var rounds_seen := []
	net.round_started.connect(func(n, _l): rounds_seen.append(n))
	net.match_finished.connect(func(rows):
		final_rows.append_array(rows)
		done[0] = true)
	var t := 0.0
	var tap_t := 0.0
	var wrong_done := false
	while not done[0] and t < 400.0:
		await get_tree().process_frame
		var d := get_process_delta_time()
		t += d
		tap_t += d
		if net.phase == "racing" and not scr.board.locked and tap_t > 0.25:
			tap_t = 0.0
			var s: PuzzleState = scr.board.state
			if not wrong_done:
				for i in s.arrows.size():
					if not s.removed[i] and not s.is_free(i) and not s.is_locked(i):
						scr.board._tap(i)
						wrong_done = true
						break
				continue
			var h := s.best_hint()
			if h >= 0:
				scr.board.anims.erase(h)
				scr.board._tap(h)
		if net.phase == "round_over":
			wrong_done = false
	check(done[0], "match finished")
	check(rounds_seen == [1, 2, 3], "3 rounds played: %s" % [rounds_seen])
	check(final_rows.size() == RaceRules.SEATS, "4 seats in final table (%d)" % final_rows.size())
	check(net.humans() >= want_humans, "humans matched %d >= %d" % [net.humans(), want_humans])
	var me := {}
	for r in final_rows:
		if r["id"] == net.my_id:
			me = r
	check(not me.is_empty(), "I am on the scoreboard")
	# Each player cleared every board with one mis-tap, so 3 misses total.
	check(int(me.get("misses", -1)) == 3, "my misses = 3 (%s)" % me.get("misses", -1))
	var s := RaceRules.stats()
	check(int(s["matches"]) >= 1 and int(s["rounds"]) >= 3, "stats recorded")
	print("MP final: ", JSON.stringify(final_rows))
	print("MP humans=", net.humans(), " online=", net.online, " host=", net.is_host())
	# Leaving returns to the home screen.
	scr.leave()
	await get_tree().process_frame
	check(main.online_screen == null and main.home.visible, "leave returns home")
	print("MPTEST failures=", failures)
	get_tree().quit(1 if failures > 0 else 0)


func _rules() -> void:
	var rows := RaceRules.score_round({
		"a": {"c": 20, "tot": 20, "m": 0, "fin": 30000},
		"b": {"c": 20, "tot": 20, "m": 2, "fin": 25000},
		"c": {"c": 12, "tot": 20, "m": 3, "fin": -1},
		"d": {"c": 20, "tot": 20, "m": 1, "fin": 60000},
	})
	# a: 200 + 30 (2nd) + 90 speed + 20 clean = 340
	# b: 200 - 10 + 50 (1st) + 95 speed = 335
	# d: 200 - 5 + 20 (3rd) + 60 = 275 ; c: 120 - 15 = 105
	var by := {}
	for r in rows:
		by[r["id"]] = r
	check(by["a"]["score"] == 340, "a score %d" % by["a"]["score"])
	check(by["b"]["score"] == 335, "b score %d" % by["b"]["score"])
	check(by["d"]["score"] == 275, "d score %d" % by["d"]["score"])
	check(by["c"]["score"] == 105, "c score %d" % by["c"]["score"])
	check(rows[0]["id"] == "a" and rows[3]["id"] == "c", "round order")
	var m := RaceRules.score_match([rows, RaceRules.score_round({
		"a": {"c": 5, "tot": 20, "m": 3, "fin": -1}, "b": {"c": 20, "tot": 20, "m": 0, "fin": 20000},
		"c": {"c": 0, "tot": 20, "m": 0, "fin": -1}, "d": {"c": 0, "tot": 20, "m": 0, "fin": -1}})])
	check(m[0]["id"] == "b", "match winner b (%s)" % m[0]["id"])
	# Tie: same total -> more round wins.
	var tie := RaceRules.score_match([
		[{"id": "x", "score": 100, "misses": 0, "arrows": 10, "fin": -1, "place": 1}, {"id": "y", "score": 50, "misses": 0, "arrows": 5, "fin": -1, "place": 2}],
		[{"id": "y", "score": 60, "misses": 0, "arrows": 6, "fin": -1, "place": 1}, {"id": "x", "score": 10, "misses": 0, "arrows": 1, "fin": -1, "place": 2}],
		[{"id": "y", "score": 50, "misses": 0, "arrows": 5, "fin": -1, "place": 1}, {"id": "x", "score": 50, "misses": 0, "arrows": 5, "fin": -1, "place": 2}],
	])
	check(tie[0]["id"] == "y", "tie-break by round wins")
	print("MP rules checked")
