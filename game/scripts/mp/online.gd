extends Node
## Autoload "Online": who you are online, your friends, invites, and the
## connection to the public MQTT relay that all online play goes through.
##
## Topics (prefix arrowbloom/v1/):
##   u/<id>/on    retained presence {n}; cleared (empty) when you go offline
##   u/<id>/in    your inbox: friend requests, accepts, game invites
##   near/<hash>  players on the same network right now (hash of the public
##                IP address, so the address itself is never published)
##   u/<id>/ch/<c>   retained: a challenge waiting for <id> to play
##   u/<id>/chr/<c>  retained: a friend's reply to <id>'s challenge
##   lobby        Quick Match with anyone
##   r/<room>     one party / match (see MatchNet)
##
## Friends are added from "Nearby" (same Wi-Fi) or from people you just
## played with. Both sides must accept. No links or codes.

signal connection_changed(up: bool)
signal friends_changed
signal nearby_changed
signal invite_received(from: String, name: String, room: String, mode: String)
signal request_received(from: String, name: String)
signal room_message(room: String, msg: Dictionary)
signal lobby_message(msg: Dictionary)
signal challenges_changed

const PREFIX := "arrowbloom/v1/"
const BROKERS := ["wss://broker.emqx.io:8084/mqtt", "wss://broker.hivemq.com:8884/mqtt"]
const IP_URLS := ["https://api.ipify.org?format=json", "https://api64.ipify.org?format=json"]
const NEARBY_STALE := 8.0

static var broker_override: PackedStringArray = []   # tests: local broker
static var nearby_override := ""                      # tests: fixed network hash

var mqtt: MqttClient
var up := false
var online_friends := {}     # id -> true
var nearby := {}             # id -> {n, seen}
var requests := {}           # id -> name (incoming, not answered yet)
var outgoing := {}           # id -> name (sent, waiting)
var near_topic := ""
var scanning := false
var _scan_tick := 0.0
var _now := 0.0
var _rooms: PackedStringArray = []
var _connecting := false
var _retry := 0.0


func _ready() -> void:
	# Players with friends stay reachable for invites while the game is open.
	if not friends().is_empty() and not _is_test():
		connect_relay()


func _is_test() -> bool:
	var a := OS.get_cmdline_user_args()
	return "--smoke" in a or "--shots" in a or "--demo" in a or "--render-splash" in a


# ---------------------------------------------------------------- identity

func my_id() -> String:
	var id := str(Save.data.get("mp_id", ""))
	if id.length() != 12:
		id = "%06x%06x" % [randi() & 0xFFFFFF, randi() & 0xFFFFFF]
		Save.data["mp_id"] = id
		Save.save()
	return id


## The name other players see. Online play goes through a public relay, so a
## child (by the age answer in Settings) always shows the game's funny auto
## name there, never a typed one. Only this name, a random id and game moves
## are ever sent.
func my_name() -> String:
	if Privacy.is_child():
		return Profile.auto_name()
	var n := str(Save.data.get("mp_name", ""))
	if n == "" or n.begins_with("Player "):
		return Profile.display_name()
	return n


func set_my_name(n: String) -> void:
	Profile.set_custom_name(clean_name(n))
	if up:
		_announce()


static func clean_name(n) -> String:
	var s := str(n).strip_edges().replace("\n", " ")
	if s.length() > 14:
		s = s.substr(0, 14)
	return s if s != "" else TranslationServer.translate("Player")


# ---------------------------------------------------------------- connection

func connect_relay() -> void:
	if up or _connecting:
		return
	_connecting = true
	if mqtt:
		mqtt.queue_free()
	mqtt = MqttClient.new()
	mqtt.will_topic = PREFIX + "u/%s/on" % my_id()
	mqtt.will_payload = ""
	mqtt.will_retain = true
	add_child(mqtt)
	mqtt.connected.connect(_on_up)
	mqtt.failed.connect(func(_r):
		_connecting = false
		_retry = 20.0
		connection_changed.emit(false))
	mqtt.disconnected.connect(func():
		up = false
		_connecting = false
		online_friends.clear()
		_retry = 5.0
		connection_changed.emit(false))
	mqtt.message.connect(_on_message)
	var urls := broker_override if not broker_override.is_empty() else PackedStringArray(BROKERS)
	mqtt.start(urls, "ab-%s-%04x" % [my_id(), randi() & 0xFFFF])


func _on_up(_url: String) -> void:
	up = true
	_connecting = false
	mqtt.subscribe(PREFIX + "u/%s/in" % my_id())
	mqtt.subscribe(PREFIX + "u/%s/ch/+" % my_id())
	mqtt.subscribe(PREFIX + "u/%s/chr/+" % my_id())
	for f in friends():
		mqtt.subscribe(PREFIX + "u/%s/on" % f)
	for r in _rooms:
		mqtt.subscribe(PREFIX + "r/" + r)
	if near_topic != "":
		mqtt.subscribe(near_topic)
	_announce()
	connection_changed.emit(true)


func _announce() -> void:
	publish_raw(PREFIX + "u/%s/on" % my_id(), JSON.stringify({"n": my_name(), "v": 1}), true)


func publish_raw(topic: String, payload: String, retain := false) -> void:
	if up:
		mqtt.publish(topic, payload, retain)


func send_to(id: String, msg: Dictionary) -> void:
	msg["v"] = 1
	msg["from"] = my_id()
	msg["n"] = my_name()
	publish_raw(PREFIX + "u/%s/in" % id, JSON.stringify(msg))


func join_room(room: String) -> void:
	if room in _rooms:
		return
	_rooms.append(room)
	if up:
		mqtt.subscribe(PREFIX + "r/" + room)


func leave_room(room: String) -> void:
	var i := _rooms.find(room)
	if i >= 0:
		_rooms.remove_at(i)
	if up:
		mqtt.unsubscribe(PREFIX + "r/" + room)


func send_room(room: String, msg: Dictionary) -> void:
	msg["v"] = 1
	publish_raw(PREFIX + "r/" + room, JSON.stringify(msg))


func watch_lobby(on: bool) -> void:
	if not up:
		return
	if on:
		mqtt.subscribe(PREFIX + "lobby")
	else:
		mqtt.unsubscribe(PREFIX + "lobby")


func send_lobby(msg: Dictionary) -> void:
	msg["v"] = 1
	publish_raw(PREFIX + "lobby", JSON.stringify(msg))


func _on_message(topic: String, payload: String) -> void:
	var rest := topic.trim_prefix(PREFIX)
	if rest.begins_with("u/") and rest.ends_with("/on"):
		var id := rest.substr(2, rest.length() - 5)
		if payload == "":
			online_friends.erase(id)
		else:
			online_friends[id] = true
			var p = JSON.parse_string(payload)
			if p is Dictionary and is_friend(id):
				var f: Dictionary = Save.data["friends"][id]
				f["n"] = clean_name(p.get("n", f.get("n", "")))
		friends_changed.emit()
		return
	if rest.begins_with("u/%s/ch" % my_id()):
		if payload != "":
			_on_challenge(rest, payload)
		return
	var msg = JSON.parse_string(payload)
	if not msg is Dictionary or int(msg.get("v", 0)) != 1:
		return
	if rest.begins_with("r/"):
		room_message.emit(rest.substr(2), msg)
	elif rest == "lobby":
		lobby_message.emit(msg)
	elif rest.begins_with("near/"):
		var id := str(msg.get("id", ""))
		if id != my_id() and id != "":
			nearby[id] = {"n": clean_name(msg.get("n", "")), "seen": _now}
			nearby_changed.emit()
	elif rest == "u/%s/in" % my_id():
		_inbox(msg)


func _inbox(msg: Dictionary) -> void:
	var from := str(msg.get("from", ""))
	var n := clean_name(msg.get("n", ""))
	if from == "" or from == my_id():
		return
	match str(msg.get("t", "")):
		"req":
			if is_friend(from):
				send_to(from, {"t": "acc"})
			elif outgoing.has(from):
				_make_friend(from, n)
				send_to(from, {"t": "acc"})
			else:
				requests[from] = n
				request_received.emit(from, n)
		"acc":
			if outgoing.has(from) or is_friend(from):
				_make_friend(from, n)
		"unfriend":
			_drop_friend(from)
		"inv":
			invite_received.emit(from, n, str(msg.get("room", "")), str(msg.get("mode", "race")))


# ---------------------------------------------------------------- friends

func friends() -> Dictionary:
	var f = Save.data.get("friends", {})
	if not f is Dictionary:
		f = {}
	Save.data["friends"] = f
	return f


func is_friend(id: String) -> bool:
	return friends().has(id)


func add_friend(id: String, n: String) -> void:
	if is_friend(id) or id == my_id():
		return
	if requests.has(id):
		accept(id)
		return
	outgoing[id] = n
	send_to(id, {"t": "req"})


func accept(id: String) -> void:
	var n: String = requests.get(id, tr("Player"))
	requests.erase(id)
	_make_friend(id, n)
	send_to(id, {"t": "acc"})


func decline(id: String) -> void:
	requests.erase(id)


func remove_friend(id: String) -> void:
	send_to(id, {"t": "unfriend"})
	_drop_friend(id)


func _make_friend(id: String, n: String) -> void:
	outgoing.erase(id)
	friends()[id] = {"n": n}
	Save.save()
	if up:
		mqtt.subscribe(PREFIX + "u/%s/on" % id)
	friends_changed.emit()


func _drop_friend(id: String) -> void:
	friends().erase(id)
	online_friends.erase(id)
	Save.save()
	if up:
		mqtt.unsubscribe(PREFIX + "u/%s/on" % id)
	friends_changed.emit()


func invite(id: String, room: String, mode: String) -> void:
	send_to(id, {"t": "inv", "room": room, "mode": mode})


## People you played with recently (for "Add friend" after a match).
func recent() -> Array:
	var r = Save.data.get("mp_recent", [])
	return r if r is Array else []


func remember_players(players: Dictionary) -> void:
	var r := recent()
	for id in players:
		if id == my_id() or players[id].get("bot", false):
			continue
		for k in range(r.size() - 1, -1, -1):
			if r[k]["id"] == id:
				r.remove_at(k)
		r.push_front({"id": id, "n": players[id]["n"]})
	Save.data["mp_recent"] = r.slice(0, 10)
	Save.save()


# ---------------------------------------------------------------- challenges
## Async challenges: play a board, a friend tries to beat your score on the
## same board whenever they like. Kept as retained messages on the relay so
## they wait for friends who are offline.
## Save.data["chal_in"]:   id -> {from, n, seed, score, arrows, misses, fin, t}
## Save.data["chal_sent"]: id -> {to, n, seed, score, ..., reply: {...}}

func challenges_in() -> Dictionary:
	return _dict("chal_in")


func challenges_sent() -> Dictionary:
	return _dict("chal_sent")


func _dict(k: String) -> Dictionary:
	var d = Save.data.get(k, {})
	if not d is Dictionary:
		d = {}
	Save.data[k] = d
	return d


static func new_seed() -> int:
	return randi() % 900000 + 100000


## Send my finished run on `seed` to a friend.
func send_challenge(to: String, to_name: String, seed: int, row: Dictionary) -> void:
	var id := "%08x" % randi()
	var c := {"v": 1, "id": id, "from": my_id(), "n": my_name(), "seed": seed, "score": int(row["score"]),
		"arrows": int(row["arrows"]), "misses": int(row["misses"]), "fin": int(row["fin"]), "t": int(Time.get_unix_time_from_system())}
	publish_raw(PREFIX + "u/%s/ch/%s" % [to, id], JSON.stringify(c), true)
	var sent := c.duplicate()
	sent["to"] = to
	sent["n"] = to_name
	challenges_sent()[id] = sent
	Save.save()
	challenges_changed.emit()


## I played a friend's challenge: tell them my score and clear it.
func answer_challenge(id: String, row: Dictionary) -> void:
	var c: Dictionary = challenges_in().get(id, {})
	if c.is_empty():
		return
	var reply := {"v": 1, "id": id, "from": my_id(), "n": my_name(), "score": int(row["score"]),
		"arrows": int(row["arrows"]), "misses": int(row["misses"]), "fin": int(row["fin"])}
	publish_raw(PREFIX + "u/%s/chr/%s" % [c["from"], id], JSON.stringify(reply), true)
	publish_raw(PREFIX + "u/%s/ch/%s" % [my_id(), id], "", true)
	c["mine"] = reply
	_dict("chal_done")[id] = c
	challenges_in().erase(id)
	Save.save()
	challenges_changed.emit()


func dismiss_result(id: String) -> void:
	challenges_sent().erase(id)
	Save.save()
	challenges_changed.emit()


func _on_challenge(rest: String, payload: String) -> void:
	var d = JSON.parse_string(payload)
	if not d is Dictionary:
		return
	var id := str(d.get("id", ""))
	if id == "":
		return
	if rest.contains("/chr/"):
		var s: Dictionary = challenges_sent()
		if s.has(id):
			s[id]["reply"] = d
		publish_raw(PREFIX + rest, "", true)   # delivered: clear it
	elif not _dict("chal_done").has(id):
		d["n"] = clean_name(d.get("n", ""))
		challenges_in()[id] = d
	Save.save()
	challenges_changed.emit()


# ---------------------------------------------------------------- nearby

## While on: say "I'm here" on this network's channel and list others.
func scan_nearby(on: bool) -> void:
	scanning = on
	if not on:
		return
	if near_topic != "":
		return
	if nearby_override != "":
		_set_near(nearby_override)
		return
	_fetch_ip(0)


func _fetch_ip(i: int) -> void:
	if i >= IP_URLS.size():
		return
	var req := HTTPRequest.new()
	req.timeout = 6.0
	add_child(req)
	req.request_completed.connect(func(result, code, _h, body):
		req.queue_free()
		var ip := ""
		if result == HTTPRequest.RESULT_SUCCESS and code == 200:
			var d = JSON.parse_string(body.get_string_from_utf8())
			if d is Dictionary:
				ip = str(d.get("ip", ""))
		if ip == "":
			_fetch_ip(i + 1)
		else:
			_set_near(("arrowbloom-near-" + ip).sha256_text().substr(0, 20)))
	if req.request(IP_URLS[i]) != OK:
		req.queue_free()
		_fetch_ip(i + 1)


func _set_near(h: String) -> void:
	near_topic = PREFIX + "near/" + h
	if up:
		mqtt.subscribe(near_topic)


func nearby_ready() -> bool:
	return near_topic != ""


func _process(delta: float) -> void:
	_now += delta
	if not up and not _connecting and _retry > 0.0:
		_retry -= delta
		if _retry <= 0.0 and (not friends().is_empty() or not _rooms.is_empty() or scanning):
			connect_relay()
	if scanning and up and near_topic != "":
		_scan_tick -= delta
		if _scan_tick <= 0.0:
			_scan_tick = 2.0
			publish_raw(near_topic, JSON.stringify({"v": 1, "id": my_id(), "n": my_name()}))
	var changed := false
	for id in nearby.keys():
		if _now - float(nearby[id]["seen"]) > NEARBY_STALE:
			nearby.erase(id)
			changed = true
	if changed:
		nearby_changed.emit()
