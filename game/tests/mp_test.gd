extends Node
## Multiplayer tests.
##   godot --headless --path game -- --mptest
##       scoring rules + a full match of every mode against bots, offline
##   godot --headless --path game -- --mptest --broker ws://127.0.0.1:8080/mqtt --role host --players 2
##   godot --headless --path game -- --mptest --broker ws://127.0.0.1:8080/mqtt --role guest
##       real play through an MQTT broker: the players find each other on
##       "Nearby", become friends, the host invites, then they play every mode.

var failures := 0
var main
var scr: PartyScreen
var net: MatchNet


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		print("FAIL ", what)


func _arg(args: Array, k: String, def: String) -> String:
	return str(args[args.find(k) + 1]) if k in args and args.find(k) + 1 < args.size() else def


func run(m, args: Array) -> void:
	main = m
	await get_tree().process_frame
	if "--homeshot" in args:
		await get_tree().create_timer(1.0).timeout
		await _snap(_arg(args, "--homeshot", "/tmp/home.png"))
		get_tree().quit()
		return
	_rules()
	var broker := _arg(args, "--broker", "")
	var role := _arg(args, "--role", "")
	var players := int(_arg(args, "--players", "2"))
	Engine.time_scale = 5.0
	if broker != "":
		Online.broker_override = PackedStringArray([broker])
		Online.nearby_override = "testnet"
	else:
		Online.broker_override = PackedStringArray(["ws://127.0.0.1:9/none"])
	Save.data["mp_name"] = _arg(args, "--name", role if role != "" else "Solo")
	main.open_online()
	await get_tree().process_frame
	scr = main.online_screen
	net = scr.net
	if "--mpshots" in args:
		await _shots(_arg(args, "--mpshots", "/tmp/mpshots"))
	elif broker == "":
		await _offline()
	elif role == "host":
		await _host(players)
	else:
		await _guest()
	scr.leave()
	await get_tree().process_frame
	check(main.online_screen == null and main.home.visible, "leave returns home")
	print("MPTEST role=", role, " failures=", failures)
	get_tree().quit(1 if failures > 0 else 0)


func _wait(cond: Callable, limit: float, what: String) -> bool:
	var t := 0.0
	while not cond.call() and t < limit:
		await get_tree().process_frame
		t += get_process_delta_time() / Engine.time_scale
	if not cond.call():
		check(false, "timeout: " + what)
		return false
	return true


## Plays the local board until the match ends. Returns the match result.
func _play_match() -> Dictionary:
	var res := [{}]
	var cb := func(r): res[0] = r
	net.match_finished.connect(cb)
	var tap_t := 0.0
	var wrong_round := -1
	var t := 0.0
	while res[0].is_empty() and t < 240.0:
		await get_tree().process_frame
		var d := get_process_delta_time()
		t += d / Engine.time_scale
		tap_t += d
		if net.phase == "round_over" and net.shared():
			# Every copy of a shared board ended up the same.
			for bid in net.boards:
				if bid == net.my_board():
					check(scr.board.state.remaining == net.boards[bid]["state"].remaining,
						"visible board matches shared board %s (%d vs %d)" % [bid, scr.board.state.remaining, net.boards[bid]["state"].remaining])
		if net.phase != "racing" or scr.board.locked or tap_t < 0.3:
			continue
		tap_t = 0.0
		var s: PuzzleState = scr.board.state
		if wrong_round != net.round_no:
			wrong_round = net.round_no
			for i in s.arrows.size():
				if not s.removed[i] and not s.is_free(i) and not s.is_locked(i) and not s.arrows[i]["two_way"]:
					scr.board._tap(i)
					break
			continue
		var h := s.best_hint()
		if h >= 0:
			scr.board.anims.erase(h)
			scr.board._tap(h)
	net.match_finished.disconnect(cb)
	check(not res[0].is_empty(), "match finished (%s)" % net.mode)
	return res[0]


func _check_result(res: Dictionary, mode: String, seats: int) -> void:
	if res.is_empty():
		return
	check(res["mode"] == mode, "mode %s" % mode)
	check(net.rounds.size() == RaceRules.ROUNDS, "%s: 3 rounds" % mode)
	if mode == "coop":
		check(res.has("total") and res.has("stars"), "coop totals")
	else:
		var want := 2 if mode == "team" else seats
		check(res["rows"].size() == want, "%s: %d rows (got %d)" % [mode, want, res["rows"].size()])
	check(res["arrows"].size() == seats, "%s: arrows per player" % mode)
	print("RESULT ", mode, " ", JSON.stringify(_digest(res)))


## The parts every player must agree on.
func _digest(res: Dictionary) -> Dictionary:
	var d := {"mode": res["mode"]}
	if res.has("rows"):
		var rows := []
		for r in res["rows"]:
			rows.append([str(r["id"]), int(r["total"]), int(r["place"])])
		d["rows"] = rows
	if res.has("total"):
		d["total"] = res["total"]
		d["stars"] = res["stars"]
	return d


func _offline() -> void:
	await _wait(func(): return net.phase == "party", 10, "party")
	check(net.offline, "offline party without a relay")
	check(not net.can_start(), "can't start alone without bots")
	net.set_bots(true)
	check(net.can_start(), "can start with bots")
	for mode in RaceRules.MODE_ORDER:
		net.set_mode(mode)
		scr._close_popup()
		net.start_match()
		var res := await _play_match()
		_check_result(res, mode, RaceRules.SEATS)
		scr._back_to_party()
	var s := RaceRules.stats()
	check(int(s["matches"]) >= 4, "stats: matches counted")
	print(RaceRules.stats_text())


func _snap(path: String) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	get_viewport().get_texture().get_image().save_png(path)
	print("shot ", path)


## Screenshots for the PR: lobby, a co-op round, a race round, results.
func _shots(dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	Engine.time_scale = 1.0
	Online.friends()["f1"] = {"n": "Sara"}
	Online.friends()["f2"] = {"n": "Khalid"}
	Online.online_friends["f1"] = true
	Online.nearby["n1"] = {"n": "Ahmed", "seen": 1e9}
	scr._refresh_all()
	net.set_bots(true)
	net.set_mode("coop")
	await get_tree().create_timer(0.5).timeout
	print("sizes main=", main.size, " scr=", scr.size, " lobby=", scr.lobby.size, " game=", scr.game.size, " board=", scr.board.size)
	await _snap(dir + "/1-lobby.png")
	scr.scroll.scroll_vertical = 100000
	await get_tree().create_timer(0.3).timeout
	await _snap(dir + "/1-lobby-b.png")
	scr.scroll.scroll_vertical = 0
	for mode in ["coop", "race"]:
		net.set_mode(mode)
		net.start_match()
		await get_tree().create_timer(9.0).timeout
		for k in 4:
			var h := scr.board.state.best_hint()
			if h >= 0:
				scr.board._tap(h)
			await get_tree().create_timer(0.4).timeout
		await _snap(dir + "/2-%s.png" % mode)
		Engine.time_scale = 8.0
		var res := await _play_match()
		Engine.time_scale = 1.0
		await get_tree().create_timer(0.6).timeout
		await _snap(dir + "/3-%s-result.png" % mode)
		scr._back_to_party()


func _host(players: int) -> void:
	await _wait(func(): return Online.up, 20, "relay up")
	await _wait(func(): return Online.nearby.size() >= players - 1, 30, "guests nearby")
	for id in Online.nearby:
		Online.add_friend(id, Online.nearby[id]["n"])
	await _wait(func(): return Online.friends().size() >= players - 1, 20, "friends accepted")
	await _wait(func(): return Online.online_friends.size() >= players - 1, 20, "friends online")
	if net.offline:
		scr._new_party()
	for id in Online.friends():
		Online.invite(id, net.room, net.mode)
	await _wait(func(): return net.humans() >= players, 20, "guests joined")
	net.set_bots(true)
	for mode in RaceRules.MODE_ORDER:
		net.set_mode(mode)
		await get_tree().create_timer(1.0).timeout
		scr._close_popup()
		net.start_match()
		var res := await _play_match()
		_check_result(res, mode, RaceRules.SEATS)
		check(net.humans() >= players, "%s: everyone still here" % mode)
		await get_tree().create_timer(2.0).timeout
		scr._back_to_party()
	check(Online.recent().size() >= players - 1, "recent players remembered")


func _guest() -> void:
	# Accept the friend request and the invite automatically.
	Online.request_received.connect(func(from, _n): Online.accept(from))
	Online.invite_received.connect(func(from, _n, room, _m): scr.join(room, from))
	await _wait(func(): return Online.up, 20, "relay up")
	await _wait(func(): return net.members.size() >= 2 and net.phase == "party" and not net.is_host(), 60, "joined host's party")
	for mode in RaceRules.MODE_ORDER:
		await _wait(func(): return net.phase == "countdown" and net.mode == mode, 60, "host started %s" % mode)
		var res := await _play_match()
		_check_result(res, mode, RaceRules.SEATS)


func _rules() -> void:
	var rows := RaceRules.score_round({
		"a": {"c": 20, "tot": 20, "m": 0, "fin": 30000},
		"b": {"c": 20, "tot": 20, "m": 2, "fin": 25000},
		"c": {"c": 12, "tot": 20, "m": 3, "fin": -1},
		"d": {"c": 20, "tot": 20, "m": 1, "fin": 60000},
	})
	var by := {}
	for r in rows:
		by[r["id"]] = r
	# a: 200 + 30 (2nd) + 90 speed + 20 clean = 340 ; b: 200 - 10 + 50 + 95 = 335
	check(by["a"]["score"] == 340, "a score %d" % by["a"]["score"])
	check(by["b"]["score"] == 335, "b score %d" % by["b"]["score"])
	check(by["d"]["score"] == 275, "d score %d" % by["d"]["score"])
	check(by["c"]["score"] == 105, "c score %d" % by["c"]["score"])
	check(rows[0]["id"] == "a" and rows[3]["id"] == "c", "round order")
	var tie := RaceRules.score_match([
		[{"id": "x", "score": 100, "misses": 0, "arrows": 10, "fin": -1, "place": 1}, {"id": "y", "score": 50, "misses": 0, "arrows": 5, "fin": -1, "place": 2}],
		[{"id": "y", "score": 60, "misses": 0, "arrows": 6, "fin": -1, "place": 1}, {"id": "x", "score": 10, "misses": 0, "arrows": 1, "fin": -1, "place": 2}],
		[{"id": "y", "score": 50, "misses": 0, "arrows": 5, "fin": -1, "place": 1}, {"id": "x", "score": 50, "misses": 0, "arrows": 5, "fin": -1, "place": 2}],
	])
	check(tie[0]["id"] == "y", "tie-break by round wins")
	var g := RaceRules.score_grab({"p": {"c": 8, "m": 1}, "q": {"c": 5, "m": 0}})
	check(g[0]["id"] == "p" and g[0]["score"] == 80 - 5 + 30 and g[1]["score"] == 50, "grab scores")
	var co := RaceRules.score_coop({"c": 30, "tot": 30, "m": 1, "fin": 50000})
	check(co["score"] == 300 - 5 + 50 + 70 and co["stars"] == 3, "coop score %d" % co["score"])
	var co2 := RaceRules.score_coop({"c": 16, "tot": 30, "m": 5, "fin": -1})
	check(co2["score"] == 160 - 25 and co2["stars"] == 1, "coop partial")
	print("MP rules checked")
