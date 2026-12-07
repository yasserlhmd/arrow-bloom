class_name RaceNet
extends Node
## Online race: matchmaking, the shared round flow and bot seats.
##
## No game server of our own. Every player connects to a free public MQTT
## relay and talks on topics under arrowbloom/v1/.
##
## Quick Match: searching players announce themselves on the lobby topic
## once a second. The searcher with the lowest id is the leader; it seals a
## match as soon as 4 players are found, 3 s after a second player shows up,
## or after 8 s alone. Empty seats are filled with bots (always shown as
## bots). The match then moves to its own room topic.
##
## In a room the "host" is the human with the lowest id still present, so
## if the host leaves someone else takes over. The host picks the boards,
## sends rounds and runs the bots. Everyone reports their own progress and
## computes the scoreboard from the same numbers (see RaceRules).
##
## If no relay can be reached, the same match runs locally against bots.

signal status(text: String)
signal matched
signal round_started(round_no: int, level: Dictionary)
signal racer_updated(id: String)
signal round_finished(round_no: int, rows: Array)
signal match_finished(rows: Array)
signal went_offline

const PREFIX := "arrowbloom/v1/"
const BROKERS := ["wss://broker.emqx.io:8084/mqtt", "wss://broker.hivemq.com:8884/mqtt"]
static var broker_override: PackedStringArray = []   # tests: local broker
const SEARCH_MAX := 8.0       # alone this long -> play with bots
const PAIR_WAIT := 3.0        # after a 2nd player appears, wait for more
const SEEK_STALE := 2.5
const SILENT_OUT := 8.0       # no word from a racer this long -> treated as gone
const COUNTDOWN := 3.0
const BETWEEN_ROUNDS := 6.0
const BOT_NAMES := ["Lina", "Sami", "Noor", "Ziad", "Maya", "Omar", "Rania", "Faris", "Huda", "Karim"]

var my_id := ""
var my_name := "Player"
var online := false
var mqtt: MqttClient
var phase := "idle"        # idle, connecting, seeking, room, countdown, racing, round_over, match_over
var room := ""
var racers := {}           # id -> {n, bot, c, tot, m, h, fin, out, seen}
var round_no := 0
var rounds: Array = []
var level := {}
var clock := 0.0           # seconds since GO in the current round
var seekers := {}          # id -> {n, seen}
var search_t := 0.0
var first_other_t := -1.0
var _now := 0.0
var _seek_tick := 0.0
var _beat := 0.0
var _hi_until := 0.0
var _next_round_at := -1.0
var _end_at := -1.0
var _again := {}           # ids who asked for a rematch -> time
var _rematch_at := -1.0
var _bots := {}            # bot id -> {next, pace, miss}
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	_rng.randomize()
	my_id = "%08x" % _rng.randi()


func is_host() -> bool:
	return host_id() == my_id


func host_id() -> String:
	var best := my_id
	for id in racers:
		var r: Dictionary = racers[id]
		if r["bot"] or id == my_id:
			continue
		if _now - float(r["seen"]) < SILENT_OUT and id < best:
			best = id
	return best


func humans() -> int:
	var n := 0
	for id in racers:
		if not racers[id]["bot"]:
			n += 1
	return n


## Starts Quick Match. offline_only skips the relay (tests, or no network).
func find_match(name: String, offline_only := false) -> void:
	my_name = name
	_reset_match()
	racers.clear()
	seekers.clear()
	search_t = 0.0
	first_other_t = -1.0
	if offline_only:
		_go_offline()
		return
	phase = "connecting"
	status.emit("Connecting…")
	mqtt = MqttClient.new()
	mqtt.will_topic = PREFIX + "bye"
	mqtt.will_payload = JSON.stringify({"t": "bye", "id": my_id})
	add_child(mqtt)
	mqtt.connected.connect(_on_connected)
	mqtt.failed.connect(func(_r): if phase == "connecting": _go_offline())
	mqtt.disconnected.connect(_on_disconnected)
	mqtt.message.connect(_on_message)
	mqtt.start(broker_override if not broker_override.is_empty() else PackedStringArray(BROKERS), "ab-" + my_id)


func leave() -> void:
	if online and mqtt:
		_send({"t": "bye", "id": my_id})
		_send_lobby({"t": "bye", "id": my_id})
		mqtt.stop()
	online = false
	phase = "idle"
	if mqtt:
		mqtt.queue_free()
		mqtt = null


## The local player's GO: their round clock starts now.
func go() -> void:
	if phase != "countdown":
		return
	phase = "racing"
	clock = 0.0
	if is_host():
		for id in _bots:
			_bots[id]["next"] = _bot_delay(id, true)


## Local player progress. fin_ms < 0 while still playing.
func report(cleared: int, total: int, misses: int, hearts: int, fin_ms: int, out: bool) -> void:
	_send(_progress_msg(my_id, cleared, total, misses, hearts, fin_ms, out))


func rematch() -> void:
	_send({"t": "again", "id": my_id})


# ---------------------------------------------------------------- transport

func _go_offline() -> void:
	online = false
	if mqtt:
		mqtt.stop()
		mqtt.queue_free()
		mqtt = null
	went_offline.emit()
	status.emit("Online players unavailable. Racing bots.")
	_enter_room("local-" + my_id, [my_id], {my_id: my_name})


func _on_connected(_url: String) -> void:
	online = true
	mqtt.subscribe(PREFIX + "lobby")
	mqtt.subscribe(PREFIX + "bye")
	phase = "seeking"
	status.emit("Looking for players…")


func _on_disconnected() -> void:
	online = false
	if phase in ["connecting", "seeking"]:
		_go_offline()
	else:
		status.emit("Connection lost. Finishing against bots.")
		# Everyone else goes silent and drops out; bots keep playing for us.


func _send(msg: Dictionary) -> void:
	msg["v"] = 1
	if online and mqtt and room != "":
		mqtt.publish(PREFIX + "r/" + room, JSON.stringify(msg))
	else:
		_handle_room(msg) # local loopback


func _send_lobby(msg: Dictionary) -> void:
	msg["v"] = 1
	if online and mqtt:
		mqtt.publish(PREFIX + "lobby", JSON.stringify(msg))


func _on_message(topic: String, payload: String) -> void:
	var msg = JSON.parse_string(payload)
	if not msg is Dictionary or int(msg.get("v", 0)) != 1:
		return
	if topic == PREFIX + "lobby":
		_handle_lobby(msg)
	elif topic == PREFIX + "bye":
		var id := str(msg.get("id", ""))
		seekers.erase(id)
		if racers.has(id):
			racers[id]["seen"] = -100.0
	elif room != "" and topic == PREFIX + "r/" + room:
		_handle_room(msg)


# ---------------------------------------------------------------- lobby

func _handle_lobby(msg: Dictionary) -> void:
	var id := str(msg.get("id", ""))
	match str(msg.get("t", "")):
		"seek":
			if id != my_id and id != "":
				seekers[id] = {"n": _clean_name(msg.get("n", "")), "seen": _now}
		"bye":
			seekers.erase(id)
		"match":
			var ids: Array = msg.get("ids", [])
			for x in ids:
				seekers.erase(str(x))
			if phase == "seeking" and my_id in ids:
				_enter_room(str(msg.get("room", "")), ids, msg.get("names", {}))


func _seek_step(delta: float) -> void:
	search_t += delta
	_seek_tick -= delta
	if _seek_tick <= 0.0:
		_seek_tick = 1.0
		_send_lobby({"t": "seek", "id": my_id, "n": my_name})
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
	var lead: bool = ids[0] == my_id
	var ready: bool = ids.size() >= RaceRules.SEATS \
		or (ids.size() >= 2 and search_t - first_other_t >= PAIR_WAIT) \
		or search_t >= SEARCH_MAX
	if (lead and ready) or search_t >= SEARCH_MAX + 6.0:
		var pick: Array = ids.slice(0, RaceRules.SEATS) if lead else [my_id]
		var names := {my_id: my_name}
		for id in pick:
			if seekers.has(id):
				names[id] = seekers[id]["n"]
		var r := "%08x%04x" % [_rng.randi(), _rng.randi() & 0xFFFF]
		_send_lobby({"t": "match", "id": my_id, "room": r, "ids": pick, "names": names})
		_enter_room(r, pick, names)


# ---------------------------------------------------------------- room

func _reset_match() -> void:
	round_no = 0
	rounds.clear()
	_next_round_at = -1.0
	_end_at = -1.0
	_rematch_at = -1.0
	_again.clear()


func _enter_room(r: String, ids: Array, names: Dictionary) -> void:
	room = r
	phase = "room"
	_reset_match()
	racers.clear()
	for id in ids:
		_add_racer(str(id), _clean_name(names.get(id, "Player")), false)
	if online:
		mqtt.subscribe(PREFIX + "r/" + room)
	matched.emit()
	status.emit("Players found. Get ready…")
	_hi_until = _now + 2.0
	_send({"t": "hi", "id": my_id, "n": my_name})


func _add_racer(id: String, n: String, bot: bool) -> void:
	racers[id] = {"n": n, "bot": bot, "c": 0, "tot": 0, "m": 0, "h": RaceRules.HEARTS, "fin": -1, "out": false, "seen": _now}


func _handle_room(msg: Dictionary) -> void:
	var id := str(msg.get("id", ""))
	if racers.has(id):
		racers[id]["seen"] = _now
	match str(msg.get("t", "")):
		"hi":
			if not racers.has(id) and phase == "room" and round_no == 0:
				_add_racer(id, _clean_name(msg.get("n", "")), false)
				racer_updated.emit(id)
		"round":
			_start_round(msg)
		"p":
			if not racers.has(id) or int(msg.get("r", 0)) != round_no:
				return
			var r: Dictionary = racers[id]
			for k in ["c", "tot", "m", "h", "fin"]:
				r[k] = int(msg.get(k, r[k]))
			r["out"] = bool(msg.get("out", false))
			racer_updated.emit(id)
		"again":
			if phase == "match_over" or phase == "round_over":
				_again[id] = _now
				if _rematch_at < 0.0:
					_rematch_at = _now + 3.0
				status.emit("%s wants a rematch" % (racers[id]["n"] if racers.has(id) else "Someone"))
		"bye":
			if racers.has(id):
				racers[id]["seen"] = -100.0
				racers[id]["out"] = true
				racer_updated.emit(id)


## Host only: pick a board and start a round for everyone.
func _host_round(n: int) -> void:
	if n == 1:
		# Seal the seats: fill with bots up to 4.
		var used := []
		for id in racers:
			used.append(racers[id]["n"])
		var b := 0
		var keys: Array = racers.keys()
		for id in keys:
			if not racers[id]["bot"] and id != my_id and _now - float(racers[id]["seen"]) > SILENT_OUT:
				racers.erase(id)
		while racers.size() < RaceRules.SEATS:
			var nm: String = BOT_NAMES[_rng.randi() % BOT_NAMES.size()]
			if nm in used:
				continue
			used.append(nm)
			_add_racer("bot-%s-%d" % [my_id, b], nm, true)
			b += 1
	var seed := _rng.randi() % 900000 + 100000
	var lv := LevelSource.get_seeded(seed * 7919 + 101 * n, "Round %d" % n)
	lv.erase("stats")
	var seats := {}
	for id in racers:
		seats[id] = {"n": racers[id]["n"], "bot": racers[id]["bot"]}
	_send({"t": "round", "id": my_id, "r": n, "lv": lv, "seats": seats})


func _start_round(msg: Dictionary) -> void:
	var n := int(msg.get("r", 0))
	if n <= 0 or (n == round_no and phase != "match_over"):
		return
	if n == 1:
		_reset_match()
	var seats: Dictionary = msg.get("seats", {})
	if not seats.has(my_id):
		return
	round_no = n
	level = msg.get("lv", {})
	var tot: int = level.get("arrows", []).size()
	var keep := {}
	for id in seats:
		var old: Dictionary = racers.get(id, {})
		keep[id] = {"n": _clean_name(seats[id].get("n", "")), "bot": bool(seats[id].get("bot", false)),
			"c": 0, "tot": tot, "m": 0, "h": RaceRules.HEARTS, "fin": -1, "out": false,
			"seen": old.get("seen", _now)}
	racers = keep
	_bots.clear()
	for id in racers:
		if racers[id]["bot"]:
			_bot_setup(id)
	_next_round_at = -1.0
	_end_at = -1.0
	_again.clear()
	_rematch_at = -1.0
	phase = "countdown"
	clock = 0.0
	round_started.emit(n, level)


func _finish_round() -> void:
	var data := {}
	for id in racers:
		var r: Dictionary = racers[id]
		data[id] = {"c": r["c"], "tot": r["tot"], "m": r["m"], "fin": r["fin"]}
	var rows := RaceRules.score_round(data)
	rounds.append(rows)
	for row in rows:
		if row["id"] == my_id:
			RaceRules.record_round(row)
	phase = "round_over"
	round_finished.emit(round_no, rows)
	if round_no >= RaceRules.ROUNDS:
		phase = "match_over"
		var m := RaceRules.score_match(rounds)
		for row in m:
			if row["id"] == my_id:
				RaceRules.record_match(int(row["place"]))
		match_finished.emit(m)
	else:
		_next_round_at = _now + BETWEEN_ROUNDS


func _round_done() -> bool:
	if clock >= RaceRules.ROUND_SECONDS + 1.0:
		return true
	for id in racers:
		var r: Dictionary = racers[id]
		var gone := id != my_id and _now - float(r["seen"]) > SILENT_OUT
		if int(r["fin"]) < 0 and not r["out"] and not gone:
			return false
	return true


# ---------------------------------------------------------------- bots

## Bots get a steady pace with some wobble and the odd mis-tap. A typical
## bot clears an arrow every 1.3 to 2.4 s, so a quick human beats them.
func _bot_setup(id: String) -> void:
	var h := absi(hash(id + room))
	var skill := float(h % 1000) / 1000.0
	_bots[id] = {"next": 0.0, "pace": lerpf(2.4, 1.3, skill), "miss": lerpf(0.10, 0.03, skill)}


func _bot_delay(id: String, first := false) -> float:
	var b: Dictionary = _bots[id]
	return clock + (1.2 if first else 0.0) + float(b["pace"]) * _rng.randf_range(0.6, 1.4)


func _bot_step() -> void:
	for id in _bots:
		var r: Dictionary = racers[id]
		if int(r["fin"]) >= 0 or r["out"] or clock < float(_bots[id]["next"]):
			continue
		_bots[id]["next"] = _bot_delay(id)
		var c := int(r["c"])
		var m := int(r["m"])
		var h := int(r["h"])
		var fin := -1
		var out := false
		if _rng.randf() < float(_bots[id]["miss"]) and h > 1:
			m += 1
			h -= 1
		else:
			c = mini(int(r["tot"]), c + 1)
			if c >= int(r["tot"]):
				fin = int(clock * 1000)
		_send(_progress_msg(id, c, int(r["tot"]), m, h, fin, out))


# ---------------------------------------------------------------- loop

func _process(delta: float) -> void:
	_now += delta
	match phase:
		"seeking":
			_seek_step(delta)
		"room":
			if _now < _hi_until:
				return
			if is_host() and round_no == 0:
				_host_round(1)
				phase = "starting"
		"racing":
			clock += delta
			if is_host():
				_bot_step()
		"round_over":
			if _next_round_at > 0.0 and _now >= _next_round_at and is_host():
				_next_round_at = -1.0
				_host_round(round_no + 1)
		"match_over":
			if _rematch_at > 0.0 and _now >= _rematch_at and is_host():
				_rematch_at = -1.0
				for id in racers.keys():
					if not racers[id]["bot"] and id != my_id and not _again.has(id):
						racers.erase(id)
				_host_round(1)
	if phase == "racing" or phase == "countdown":
		if phase == "racing" and _round_done():
			if _end_at < 0.0:
				_end_at = _now + 1.0 # grace for last messages in flight
			elif _now >= _end_at:
				_finish_round()
	# Heartbeat so others know we're still here.
	_beat -= delta
	if _beat <= 0.0 and room != "" and phase not in ["idle", "connecting", "seeking"]:
		_beat = 2.0
		if racers.has(my_id) and round_no > 0:
			var r: Dictionary = racers[my_id]
			_send(_progress_msg(my_id, r["c"], r["tot"], r["m"], r["h"], r["fin"], r["out"]))
		else:
			_send({"t": "hi", "id": my_id, "n": my_name})


func _progress_msg(id: String, c: int, tot: int, m: int, h: int, fin: int, out: bool) -> Dictionary:
	return {"t": "p", "id": id, "r": round_no, "c": c, "tot": tot, "m": m, "h": h, "fin": fin, "out": out}


static func _clean_name(n) -> String:
	var s := str(n).strip_edges().replace("\n", " ")
	if s.length() > 14:
		s = s.substr(0, 14)
	return s if s != "" else "Player"
