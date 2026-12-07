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
	if role.begins_with("lan"):
		Online.broker_override = PackedStringArray(["ws://127.0.0.1:9/none"])
	elif broker != "":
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
	elif broker == "" and not role.begins_with("lan"):
		await _offline()
	elif role == "lanhost":
		await _lan_host()
	elif role == "languest":
		await _lan_guest()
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
	await _local("turns")
	await _local("duel")
	await _solo()


func _press_first() -> void:
	var bs := scr.popup_layer.find_children("*", "Button", true, false)
	if not bs.is_empty():
		(bs[0] as Button).pressed.emit()


## One-phone modes: drive the hand-off popups and play every turn.
func _local(kind: String) -> void:
	scr._start_local(kind, ["Ali", "Bea", "Cy"])
	var t := 0.0
	var tap_t := 0.0
	var wrongs := 0
	while t < 200.0:
		await get_tree().process_frame
		var d := get_process_delta_time()
		t += d / Engine.time_scale
		tap_t += d
		if scr.lp["rounds"].size() >= RaceRules.ROUNDS and scr.popup_layer.visible:
			break
		if scr.popup_layer.visible and tap_t > 0.5:
			tap_t = 0.0
			_press_first()
			continue
		if scr.board.locked or tap_t < 0.25:
			continue
		tap_t = 0.0
		var st: PuzzleState = scr.board.state
		if wrongs < 2 * scr.lp["round"]:
			for i in st.arrows.size():
				if not st.removed[i] and not st.is_free(i) and not st.is_locked(i) and not st.arrows[i]["two_way"]:
					wrongs += 1
					scr.board._tap(i)
					break
			continue
		var h := st.best_hint()
		if h >= 0:
			scr.board.anims.erase(h)
			scr.board._tap(h)
	check(scr.lp["rounds"].size() == RaceRules.ROUNDS, "%s: 3 rounds on one phone (%d)" % [kind, scr.lp["rounds"].size()])
	var m := RaceRules.score_match(scr.lp["rounds"])
	check(m.size() == 3, "%s: 3 players scored" % kind)
	print("LOCAL ", kind, " ", JSON.stringify(m.map(func(r): return [scr.lp["players"][r["id"]]["n"], r["total"]])))
	scr._new_party()


## Async challenge as a solo run (sending needs the relay; here just play).
func _solo() -> void:
	scr.pending = {"kind": "answer", "id": "x", "n": "Sara", "score": 100}
	Online.challenges_in()["x"] = {"id": "x", "from": "f1", "n": "Sara", "seed": 123456, "score": 100}
	net.start_solo(123456)
	await _play_match()
	check(net.rounds.size() == 1 and net.racers.size() == 1, "solo challenge: one round, one player")
	check(scr.pending.is_empty(), "solo challenge handled")
	check(not Online.challenges_in().has("x"), "answered challenge removed")
	scr._new_party()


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
	Online.challenges_in()["c1"] = {"id": "c1", "from": "f1", "n": "Sara", "seed": 1234, "score": 412}
	Online.challenges_sent()["c2"] = {"id": "c2", "to": "f2", "n": "Khalid", "seed": 99, "score": 380, "reply": {"score": 344}}
	scr._refresh_lists()
	await get_tree().create_timer(0.3).timeout
	scr.scroll.scroll_vertical = 100000
	await get_tree().create_timer(0.3).timeout
	await _snap(dir + "/1-lobby-c.png")
	scr.scroll.scroll_vertical = 0
	scr._start_local("duel", ["Yaser", "Sara", "Omar"])
	await get_tree().create_timer(1.0).timeout
	for k in 5:
		var hh := scr.board.state.best_hint()
		if hh >= 0:
			scr.board._tap(hh)
		await get_tree().create_timer(0.5).timeout
	await _snap(dir + "/4-duel.png")
	scr._new_party()
	if "--part2" in OS.get_cmdline_user_args():
		return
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
	# Async challenge: send one to the guest and wait for the reply.
	var fid: String = Online.friends().keys()[0]
	scr._new_party()
	scr.pending = {"kind": "send", "to": fid, "n": "Guest", "seed": 424242}
	net.start_solo(424242)
	await _play_match()
	await _wait(func(): return Online.challenges_sent().size() == 1 and Online.challenges_sent().values()[0].has("reply"), 90, "challenge reply")
	var c: Dictionary = Online.challenges_sent().values()[0] if Online.challenges_sent().size() > 0 else {}
	print("CHALLENGE mine=", c.get("score", -1), " reply=", c.get("reply", {}).get("score", -1))


func _lan_host() -> void:
	scr._lan_host()
	check(net.link != null and scr.lan.role == "host", "hosting a Wi-Fi game")
	await _wait(func(): return net.humans() >= 2, 40, "Wi-Fi guest joined")
	net.set_bots(true)
	for mode in ["race", "grab"]:
		net.set_mode(mode)
		await get_tree().create_timer(1.0).timeout
		net.start_match()
		var res := await _play_match()
		_check_result(res, mode, RaceRules.SEATS)
		await get_tree().create_timer(2.0).timeout
		scr._back_to_party()


func _lan_guest() -> void:
	scr.lan.scan()
	await _wait(func(): return not scr.lan.hosts.is_empty(), 30, "found a Wi-Fi game")
	if scr.lan.hosts.is_empty():
		return
	scr._lan_join(scr.lan.hosts.keys()[0])
	await _wait(func(): return net.members.size() >= 2 and not net.is_host(), 30, "joined Wi-Fi game")
	for mode in ["race", "grab"]:
		await _wait(func(): return net.phase == "countdown" and net.mode == mode, 60, "Wi-Fi host started %s" % mode)
		var res := await _play_match()
		_check_result(res, mode, RaceRules.SEATS)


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
	await _wait(func(): return Online.challenges_in().size() == 1, 90, "challenge arrived")
	if Online.challenges_in().size() == 1:
		scr._play_challenge(Online.challenges_in().keys()[0])
		await _play_match()
		check(Online.challenges_in().is_empty(), "challenge answered")
		await get_tree().create_timer(3.0).timeout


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
