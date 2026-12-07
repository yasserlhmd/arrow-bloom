class_name MatchNet
extends Node
## One party of up to 4 players and the matches it plays.
##
## A party lives on its own relay topic (r/<room>). The host is whoever
## created it; if the host goes quiet, the human with the lowest id takes
## over, so a match never gets stuck. The host picks the mode, switches bots
## on or off, picks boards and runs the bots. Every player sends their own
## moves; every game computes the same scoreboard from the same messages.
##
## Modes (RaceRules.MODES):
##   race  each player has their own copy of the board; players report
##         progress counts.
##   coop  one shared board for everyone, one shared heart pool.
##   grab  one shared board, rivals: an arrow belongs to whoever's tap
##         reached the relay first.
##   team  two teams; each team shares a board, teams race each other.
## On shared boards each client keeps a shadow PuzzleState per board and
## applies every "tap" as a forced removal. Removals never block anything,
## so all copies end up identical whatever order taps arrive in.
##
## Without a relay (offline) the same flow runs locally against bots.

signal status(text: String)
signal party_changed
signal round_started(round_no: int, level: Dictionary)
signal updated
signal remote_tap(board_id: String, ids: Array, tail: bool, by: String)
signal round_finished(round_no: int, result: Dictionary)
signal match_finished(result: Dictionary)
signal left_party(reason: String)

const SILENT_OUT := 8.0
const COUNTDOWN := 3.0
const BETWEEN_ROUNDS := 6.0
const SEARCH_MAX := 20.0
const PAIR_WAIT := 3.0
const SEEK_STALE := 2.5
const BOT_NAMES := ["Lina", "Sami", "Noor", "Ziad", "Maya", "Omar", "Rania", "Faris", "Huda", "Karim"]

var my_id := ""
var room := ""
var offline := false
var host := ""
var mode := "race"
var bots_on := false
var members := {}          # party: id -> {n, bot, seen}
var phase := "idle"        # idle, seeking, party, countdown, racing, round_over, match_over
var racers := {}           # this match: id -> {n, bot, team, c, tot, m, h, fin, out, seen}
var boards := {}           # shared modes: board id -> {state, credit, fin, m, tot}
var round_no := 0
var rounds: Array = []
var level := {}
var clock := 0.0
var quick := false
var rounds_total := RaceRules.ROUNDS
var fixed_seed := -1          # solo challenges: everyone plays this board
var link: LanLink = null      # same-Wi-Fi play without internet
var seekers := {}
var search_t := 0.0
var first_other_t := -1.0
var _now := 0.0
var _beat := 0.0
var _seek_tick := 0.0
var _joined := false
var _next_round_at := -1.0
var _end_at := -1.0
var _bots := {}
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()
	my_id = Online.my_id()
	Online.room_message.connect(func(r, msg): if r == room: _handle(msg))
	Online.lobby_message.connect(_handle_lobby)


func is_host() -> bool:
	return _host_now() == my_id


func _host_now() -> String:
	if not _joined and host != "":
		return host   # still joining: never act as host
	if host != "" and (host == my_id or (members.has(host) and _now - float(members[host]["seen"]) < SILENT_OUT)):
		return host
	var best := my_id
	for id in members:
		if not members[id]["bot"] and _now - float(members[id]["seen"]) < SILENT_OUT and id < best:
			best = id
	return best


func humans() -> int:
	var n := 0
	for id in members:
		if not members[id]["bot"]:
			n += 1
	return n


func shared() -> bool:
	return mode in ["coop", "grab", "team"]


## Board the local player plays on.
func my_board() -> String:
	if not racers.has(my_id):
		return ""
	return _board_of(my_id)


func _board_of(id: String) -> String:
	match mode:
		"coop", "grab": return "all"
		"team": return str(racers[id]["team"])
		_: return id


# ---------------------------------------------------------------- party

func create_party(use_relay := true, lan: LanLink = null) -> void:
	_set_link(lan)
	rounds_total = RaceRules.ROUNDS
	fixed_seed = -1
	offline = lan == null and not (use_relay and Online.up)
	room = "%08x%04x" % [_rng.randi(), _rng.randi() & 0xFFFF]
	host = my_id
	members = {my_id: {"n": Online.my_name(), "bot": false, "seen": _now}}
	phase = "party"
	_joined = true
	_reset_match()
	if not offline and link == null:
		Online.join_room(room)
	_broadcast_party()
	party_changed.emit()


## A one-player run on a fixed board (async challenges).
func start_solo(seed: int) -> void:
	create_party(false)
	rounds_total = 1
	fixed_seed = seed
	bots_on = false
	mode = "race"
	_host_round(1)


func _set_link(lan: LanLink) -> void:
	if link and link != lan and link.message.is_connected(_handle):
		link.message.disconnect(_handle)
	link = lan
	if link and not link.message.is_connected(_handle):
		link.message.connect(_handle)


## Same-Wi-Fi guest: join the host found on the local network.
func join_lan(lan: LanLink, host_id: String, r: String) -> void:
	_set_link(lan)
	offline = false
	room = r
	host = host_id
	members = {my_id: {"n": Online.my_name(), "bot": false, "seen": _now}}
	phase = "party"
	_joined = false
	_reset_match()
	status.emit("Joining…")
	_send({"t": "hi", "id": my_id, "n": Online.my_name()})
	party_changed.emit()


func join_party(r: String, from_host: String) -> void:
	_set_link(null)
	rounds_total = RaceRules.ROUNDS
	offline = false
	room = r
	host = from_host
	members = {my_id: {"n": Online.my_name(), "bot": false, "seen": _now}}
	phase = "party"
	_joined = false
	_reset_match()
	Online.join_room(room)
	status.emit("Joining…")
	_send({"t": "hi", "id": my_id, "n": Online.my_name()})
	party_changed.emit()


func leave() -> void:
	if room != "":
		_send({"t": "bye", "id": my_id})
		if not offline and link == null:
			Online.leave_room(room)
	if link:
		link.stop()
		_set_link(null)
	if quick:
		Online.watch_lobby(false)
	room = ""
	phase = "idle"


func set_mode(m: String) -> void:
	if is_host() and m in RaceRules.MODES and phase == "party":
		mode = m
		_broadcast_party()
		party_changed.emit()


func set_bots(on: bool) -> void:
	if is_host() and phase == "party":
		bots_on = on
		_broadcast_party()
		party_changed.emit()


func seat_count() -> int:
	return RaceRules.SEATS if bots_on else humans()


func can_start() -> bool:
	return is_host() and phase in ["party", "match_over"] and seat_count() >= 2


func _broadcast_party() -> void:
	var ms := {}
	for id in members:
		if not members[id]["bot"]:
			ms[id] = members[id]["n"]
	_send({"t": "party", "id": my_id, "host": my_id, "mode": mode, "bots": bots_on, "members": ms})


# ---------------------------------------------------------------- quick match

## Quick Match with anyone searching right now. The lowest-id searcher seals
## the match and becomes host; it starts a race once players are found.
func find_quick() -> void:
	quick = true
	offline = false
	seekers.clear()
	search_t = 0.0
	first_other_t = -1.0
	phase = "seeking"
	Online.watch_lobby(true)
	status.emit("Looking for players…")


func _handle_lobby(msg: Dictionary) -> void:
	var id := str(msg.get("id", ""))
	match str(msg.get("t", "")):
		"seek":
			if id != my_id and id != "":
				seekers[id] = {"n": Online.clean_name(msg.get("n", "")), "seen": _now}
		"match":
			var ids: Array = msg.get("ids", [])
			for x in ids:
				seekers.erase(str(x))
			if phase == "seeking" and my_id in ids:
				Online.watch_lobby(false)
				join_party(str(msg.get("room", "")), id)


func _seek_step(delta: float) -> void:
	search_t += delta
	_seek_tick -= delta
	if _seek_tick <= 0.0:
		_seek_tick = 1.0
		Online.send_lobby({"t": "seek", "id": my_id, "n": Online.my_name()})
	for id in seekers.keys():
		if _now - float(seekers[id]["seen"]) > SEEK_STALE:
			seekers.erase(id)
	var ids: Array = seekers.keys()
	ids.append(my_id)
	ids.sort()
	if ids.size() > 1 and first_other_t < 0.0:
		first_other_t = search_t
	var found := ids.size() - 1
	status.emit("Looking for players…" if found == 0 else "Found %d player%s…" % [found, "" if found == 1 else "s"])
	if ids[0] != my_id or ids.size() < 2:
		return
	if ids.size() >= RaceRules.SEATS or search_t - first_other_t >= PAIR_WAIT:
		var pick: Array = ids.slice(0, RaceRules.SEATS)
		Online.watch_lobby(false)
		create_party()
		mode = "race"
		for id in pick:
			if id != my_id:
				members[id] = {"n": seekers[id]["n"], "bot": false, "seen": _now}
		Online.send_lobby({"t": "match", "id": my_id, "room": room, "ids": pick})
		_broadcast_party()
		party_changed.emit()
		_next_round_at = _now + 2.5   # auto start


# ---------------------------------------------------------------- messages

func _send(msg: Dictionary) -> void:
	if offline:
		msg["v"] = 1
		_handle(msg)
	elif link:
		link.send(msg)
	else:
		Online.send_room(room, msg)


func _handle(msg: Dictionary) -> void:
	var id := str(msg.get("id", ""))
	if members.has(id):
		members[id]["seen"] = _now
	if racers.has(id):
		racers[id]["seen"] = _now
	match str(msg.get("t", "")):
		"hi":
			if is_host() and not members.has(id) and phase in ["party", "match_over"] and humans() < RaceRules.SEATS:
				members[id] = {"n": Online.clean_name(msg.get("n", "")), "bot": false, "seen": _now}
				_broadcast_party()
				party_changed.emit()
		"party":
			if id == my_id or host == my_id:
				return   # the party's own host ignores stray claims
			var ms: Dictionary = msg.get("members", {})
			host = str(msg.get("host", id))
			mode = str(msg.get("mode", "race"))
			if not mode in RaceRules.MODES:
				mode = "race"
			bots_on = bool(msg.get("bots", false))
			if not ms.has(my_id):
				if _joined:
					left_party.emit("The party closed.")
				return
			if not _joined:
				_joined = true
				status.emit("")
			var keep := {}
			for mid in ms:
				keep[mid] = {"n": Online.clean_name(ms[mid]), "bot": false, "seen": members.get(mid, {}).get("seen", _now)}
			if keep.has(host):
				keep[host]["seen"] = _now
			members = keep
			party_changed.emit()
		"round":
			_start_round(msg)
		"p":
			if racers.has(id) and int(msg.get("r", 0)) == round_no:
				var r: Dictionary = racers[id]
				for k in ["c", "tot", "m", "h", "fin"]:
					r[k] = int(msg.get(k, r[k]))
				r["out"] = bool(msg.get("out", false))
				updated.emit()
		"tap":
			if racers.has(id) and int(msg.get("r", 0)) == round_no:
				_apply_tap(id, str(msg.get("b", "")), msg.get("g", []), bool(msg.get("tail", false)), int(msg.get("ms", 0)))
		"miss":
			if racers.has(id) and int(msg.get("r", 0)) == round_no:
				_apply_miss(id, str(msg.get("b", "")))
		"bye":
			if members.has(id):
				members.erase(id)
				party_changed.emit()
			if racers.has(id):
				racers[id]["seen"] = -100.0
				updated.emit()
			if id == host:
				host = ""


# ---------------------------------------------------------------- rounds

func _reset_match() -> void:
	round_no = 0
	rounds.clear()
	_next_round_at = -1.0
	_end_at = -1.0


## Host: seat everyone (bots if switched on) and start round 1.
func start_match() -> void:
	if not can_start():
		return
	_reset_match()
	_host_round(1)


func _host_round(n: int) -> void:
	var seats := {}
	if n == 1:
		var ids: Array = []
		for id in members:
			if not members[id]["bot"] and (id == my_id or _now - float(members[id]["seen"]) < SILENT_OUT):
				ids.append(id)
		ids.sort()
		var used := []
		for id in ids:
			seats[id] = {"n": members[id]["n"], "bot": false}
			used.append(members[id]["n"])
		var b := 0
		while bots_on and seats.size() < RaceRules.SEATS:
			var nm: String = BOT_NAMES[_rng.randi() % BOT_NAMES.size()]
			if nm in used:
				continue
			used.append(nm)
			seats["bot-%s-%d" % [my_id.substr(0, 6), b]] = {"n": nm, "bot": true}
			b += 1
		# Teams: humans alternate, then bots balance the sides.
		var order: Array = ids.duplicate()
		for id in seats:
			if seats[id]["bot"]:
				order.append(id)
		for i in order.size():
			seats[order[i]]["team"] = "A" if i % 2 == 0 else "B"
	else:
		for id in racers:
			seats[id] = {"n": racers[id]["n"], "bot": racers[id]["bot"], "team": racers[id]["team"]}
	var seed := _rng.randi() % 900000 + 100000
	var lv := LevelSource.get_seeded(seed * 7919 + 101 * n, "Round %d" % n)
	if fixed_seed >= 0:
		lv = LevelSource.get_seeded(fixed_seed, "Challenge")
	lv.erase("stats")
	_send({"t": "round", "id": my_id, "r": n, "of": rounds_total, "lv": lv, "mode": mode, "seats": seats})


func _start_round(msg: Dictionary) -> void:
	var n := int(msg.get("r", 0))
	var seats: Dictionary = msg.get("seats", {})
	if n <= 0 or not seats.has(my_id):
		return
	if n == round_no and phase in ["countdown", "racing", "round_over"]:
		return
	if n == 1:
		_reset_match()
	mode = str(msg.get("mode", mode))
	rounds_total = int(msg.get("of", RaceRules.ROUNDS))
	round_no = n
	level = msg.get("lv", {})
	var tot: int = level.get("arrows", []).size()
	var keep := {}
	for id in seats:
		keep[id] = {"n": Online.clean_name(seats[id].get("n", "")), "bot": bool(seats[id].get("bot", false)),
			"team": str(seats[id].get("team", "A")), "c": 0, "tot": tot, "m": 0, "h": RaceRules.HEARTS,
			"fin": -1, "out": false, "seen": racers.get(id, members.get(id, {})).get("seen", _now)}
	racers = keep
	boards.clear()
	if shared():
		var ids := ["all"] if mode != "team" else ["A", "B"]
		for bid in ids:
			var st := PuzzleState.new()
			st.setup(level)
			boards[bid] = {"state": st, "credit": {}, "fin": -1, "m": 0, "tot": tot}
	_bots.clear()
	for id in racers:
		if racers[id]["bot"]:
			var skill := float(absi(hash(id + room + str(n))) % 1000) / 1000.0
			_bots[id] = {"next": 0.0, "pace": lerpf(2.6, 1.4, skill), "miss": lerpf(0.10, 0.03, skill)}
	_next_round_at = -1.0
	_end_at = -1.0
	phase = "countdown"
	clock = 0.0
	if not offline and link == null:
		Online.remember_players(racers)
	round_started.emit(n, level)


## The local player's GO.
func go() -> void:
	if phase != "countdown":
		return
	phase = "racing"
	clock = 0.0
	for id in _bots:
		_bots[id]["next"] = 1.2 + float(_bots[id]["pace"]) * _rng.randf_range(0.6, 1.4)


## Race mode: local progress.
func report(cleared: int, total: int, misses: int, hearts: int, fin_ms: int, out: bool) -> void:
	_send(_p(my_id, cleared, total, misses, hearts, fin_ms, out))


## Shared modes: the local player cleared these arrows.
func tap(ids: Array, tail: bool) -> void:
	_send({"t": "tap", "id": my_id, "r": round_no, "b": my_board(), "g": ids, "tail": tail, "ms": int(clock * 1000)})


## Shared modes: the local player hit a blocked arrow.
func miss() -> void:
	_send({"t": "miss", "id": my_id, "r": round_no, "b": my_board()})


func _p(id: String, c: int, tot: int, m: int, h: int, fin: int, out: bool) -> Dictionary:
	return {"t": "p", "id": id, "r": round_no, "c": c, "tot": tot, "m": m, "h": h, "fin": fin, "out": out}


func _apply_tap(id: String, bid: String, gone: Array, tail: bool, ms: int) -> void:
	if not boards.has(bid):
		return
	var b: Dictionary = boards[bid]
	var st: PuzzleState = b["state"]
	var fresh: Array = []
	for g in gone:
		var k := int(g)
		if k < 0 or k >= st.arrows.size():
			continue
		if not b["credit"].has(k):
			b["credit"][k] = id
			racers[id]["c"] += 1
			fresh.append(k)
		st.remove(k)
	if st.remaining == 0 and int(b["fin"]) < 0:
		b["fin"] = ms
		for rid in racers:
			if _board_of(rid) == bid:
				racers[rid]["fin"] = ms
	if id != my_id and not fresh.is_empty():
		remote_tap.emit(bid, fresh, tail, id)
	updated.emit()


func _apply_miss(id: String, bid: String) -> void:
	var r: Dictionary = racers[id]
	r["m"] += 1
	if boards.has(bid):
		boards[bid]["m"] += 1
	if mode == "grab":
		r["h"] = RaceRules.HEARTS - int(r["m"])
		r["out"] = r["h"] <= 0
	updated.emit()


## Shared heart pool left on a board (co-op, team).
func board_hearts(bid: String) -> int:
	if not boards.has(bid):
		return 0
	return maxi(0, RaceRules.TEAM_HEARTS - int(boards[bid]["m"]))


func board_out(bid: String) -> bool:
	return mode != "grab" and board_hearts(bid) <= 0


func _round_done() -> bool:
	if clock >= RaceRules.ROUND_SECONDS + 1.0:
		return true
	match mode:
		"race":
			for id in racers:
				var r: Dictionary = racers[id]
				var gone: bool = id != my_id and _now - float(r["seen"]) > SILENT_OUT
				if int(r["fin"]) < 0 and not r["out"] and not gone:
					return false
			return true
		"grab":
			if int(boards["all"]["fin"]) >= 0:
				return true
			for id in racers:
				var gone: bool = id != my_id and _now - float(racers[id]["seen"]) > SILENT_OUT
				if not racers[id]["out"] and not gone:
					return false
			return true
		_:
			for bid in boards:
				if int(boards[bid]["fin"]) < 0 and not board_out(bid):
					return false
			return true


func _finish_round() -> void:
	var res := {"mode": mode, "round": round_no}
	var players := {}
	for id in racers:
		players[id] = {"c": racers[id]["c"], "m": racers[id]["m"]}
	res["players"] = players
	match mode:
		"race":
			var data := {}
			for id in racers:
				var r: Dictionary = racers[id]
				data[id] = {"c": r["c"], "tot": r["tot"], "m": r["m"], "fin": r["fin"]}
			res["rows"] = RaceRules.score_round(data)
		"grab":
			res["rows"] = RaceRules.score_grab(players)
		"coop":
			var b: Dictionary = boards["all"]
			res["rows"] = [RaceRules.score_coop({"c": b["tot"] - b["state"].remaining, "tot": b["tot"], "m": b["m"], "fin": b["fin"]})]
		"team":
			var data := {}
			for bid in boards:
				var b: Dictionary = boards[bid]
				data[bid] = {"c": b["tot"] - b["state"].remaining, "tot": b["tot"], "m": b["m"], "fin": b["fin"]}
			res["rows"] = RaceRules.score_round(data)
	rounds.append(res)
	_record_round(res)
	phase = "round_over"
	round_finished.emit(round_no, res)
	if round_no >= rounds_total:
		_finish_match()
	else:
		_next_round_at = _now + BETWEEN_ROUNDS


func _finish_match() -> void:
	phase = "match_over"
	var res := {"mode": mode}
	var all_rows: Array = []
	for r in rounds:
		all_rows.append(r["rows"])
	var my_place := 1
	if mode == "coop":
		var total := 0
		var stars := 0
		var cleared := 0
		for r in rounds:
			total += int(r["rows"][0]["score"])
			stars += int(r["rows"][0]["stars"])
			cleared += 1 if int(r["rows"][0]["fin"]) >= 0 else 0
		res["total"] = total
		res["stars"] = stars
		res["cleared"] = cleared
		my_place = 1 if cleared == rounds.size() else 2
	else:
		res["rows"] = RaceRules.score_match(all_rows)
		var mine := my_id if mode != "team" else str(racers[my_id]["team"])
		for row in res["rows"]:
			if row["id"] == mine:
				my_place = int(row["place"])
	# Arrows each player cleared across the match (MVP for shared modes).
	var tally := {}
	for r in rounds:
		for id in r["players"]:
			tally[id] = int(tally.get(id, 0)) + int(r["players"][id]["c"])
	res["arrows"] = tally
	res["my_place"] = my_place
	RaceRules.record_match(my_place, mode)
	match_finished.emit(res)


func _record_round(res: Dictionary) -> void:
	var me: Dictionary = racers[my_id]
	var row := {"arrows": me["c"], "misses": me["m"], "score": 0, "place": 2, "fin": -1}
	for r in res["rows"]:
		var key := my_id
		if mode == "team":
			key = str(me["team"])
		elif mode == "coop":
			key = "team"
		if r["id"] == key:
			row["score"] = r["score"]
			row["place"] = r["place"] if mode != "coop" else (1 if int(r["fin"]) >= 0 else 2)
			row["fin"] = r["fin"]
	RaceRules.record_round(row)


# ---------------------------------------------------------------- bots

func _bot_step() -> void:
	for id in _bots:
		var r: Dictionary = racers[id]
		if clock < float(_bots[id]["next"]) or int(r["fin"]) >= 0 or r["out"]:
			continue
		_bots[id]["next"] = clock + float(_bots[id]["pace"]) * _rng.randf_range(0.6, 1.4)
		var misses := _rng.randf() < float(_bots[id]["miss"])
		if mode == "race":
			var c := int(r["c"])
			var m := int(r["m"])
			var h := int(r["h"])
			var fin := -1
			if misses and h > 1:
				m += 1
				h -= 1
			else:
				c = mini(int(r["tot"]), c + 1)
				if c >= int(r["tot"]):
					fin = int(clock * 1000)
			_send(_p(id, c, int(r["tot"]), m, h, fin, false))
			continue
		var bid := _board_of(id)
		var b: Dictionary = boards[bid]
		var st: PuzzleState = b["state"]
		if int(b["fin"]) >= 0 or board_out(bid):
			continue
		var safe: bool = (mode == "grab" and int(r["h"]) <= 1) or (mode != "grab" and board_hearts(bid) <= 2)
		if misses and not safe:
			_send({"t": "miss", "id": id, "r": round_no, "b": bid})
			continue
		var h := st.best_hint()
		if h < 0:
			continue
		var gone: Array = [h]
		if st.arrows[h]["kind"] == "Chain":
			for nb in st.neighbours(h):
				gone.append(nb)
		var tail := false
		if st.arrows[h]["two_way"] and not st.blocker(h).is_empty():
			tail = true
		_send({"t": "tap", "id": id, "r": round_no, "b": bid, "g": gone, "tail": tail, "ms": int(clock * 1000)})


# ---------------------------------------------------------------- loop

func _process(delta: float) -> void:
	_now += delta
	match phase:
		"seeking":
			_seek_step(delta)
		"party":
			if _next_round_at > 0.0 and _now >= _next_round_at and is_host():
				_next_round_at = -1.0
				start_match()
		"racing":
			clock += delta
			if is_host():
				_bot_step()
		"round_over":
			if _next_round_at > 0.0 and _now >= _next_round_at and is_host():
				_next_round_at = -1.0
				_host_round(round_no + 1)
	if phase == "racing" and _round_done():
		if _end_at < 0.0:
			_end_at = _now + 1.0   # grace for messages still in flight
		elif _now >= _end_at:
			_finish_round()
	_beat -= delta
	if _beat <= 0.0 and room != "" and phase != "idle":
		_beat = 2.0
		if phase in ["party", "match_over"]:
			if is_host():
				host = my_id
				for id in members.keys():
					if id != my_id and _now - float(members[id]["seen"]) > SILENT_OUT:
						members.erase(id)
						party_changed.emit()
				_broadcast_party()
			else:
				_send({"t": "hi", "id": my_id, "n": Online.my_name()})
		elif racers.has(my_id) and mode == "race" and round_no > 0:
			var r: Dictionary = racers[my_id]
			_send(_p(my_id, r["c"], r["tot"], r["m"], r["h"], r["fin"], r["out"]))
		else:
			_send({"t": "hb", "id": my_id})
