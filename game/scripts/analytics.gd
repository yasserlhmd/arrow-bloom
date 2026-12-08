extends Node
## Gameplay analytics. Events are kept on the device (user://analytics.json)
## and summarised per level: starts, wins, losses, quits, hearts lost, hints
## and time.
##
## Sending: when ENDPOINT is set (a self-hosted PostHog, or anything that
## takes PostHog's /batch/ JSON) and the player allows it in Settings,
## events go out in batches with an anonymous id: no name, no account, no
## device id. ENDPOINT is empty in this build, so nothing leaves the device.
## Ads add a formal consent prompt later (Phase B).

const PATH := "user://analytics.json"
const ENDPOINT := ""          # e.g. https://stats.example.com (PostHog host), empty = off
const API_KEY := ""           # PostHog project key
const MAX_EVENTS := 500
const FLUSH_SECONDS := 30.0
const MAX_OUTBOX := 400

var outbox: Array = []
var allowed := true           # Settings: "Share anonymous play stats"
var anon_id := ""
var session_id := ""
var _flush_t := 0.0
var _http: HTTPRequest
var _sending := false

var events: Array = []
var levels := {}              # level key -> aggregate dictionary


func _ready() -> void:
	if FileAccess.file_exists(PATH):
		var parsed = JSON.parse_string(FileAccess.open(PATH, FileAccess.READ).get_as_text())
		if parsed is Dictionary:
			events = parsed.get("events", [])
			levels = parsed.get("levels", {})
			outbox = parsed.get("outbox", [])
			anon_id = str(parsed.get("anon_id", ""))
			allowed = bool(parsed.get("allowed", true))
	if anon_id == "":
		anon_id = "%08x%08x" % [randi(), randi()]
	session_id = "%08x" % randi()
	_http = HTTPRequest.new()
	_http.timeout = 15.0
	add_child(_http)
	_http.request_completed.connect(_on_sent)


func enabled() -> bool:
	return ENDPOINT != "" and allowed


func set_allowed(on: bool) -> void:
	allowed = on
	if not on:
		outbox.clear()
	_save()


func _process(delta: float) -> void:
	if not enabled() or outbox.is_empty() or _sending:
		return
	_flush_t += delta
	if _flush_t >= FLUSH_SECONDS or outbox.size() >= 20:
		flush()


## Send queued events now (also called when the app goes to the background).
func flush() -> void:
	if not enabled() or outbox.is_empty() or _sending:
		return
	_flush_t = 0.0
	var batch := outbox.slice(0, 100)
	var body := JSON.stringify({"api_key": API_KEY, "batch": batch})
	var err := _http.request(ENDPOINT.trim_suffix("/") + "/batch/", ["Content-Type: application/json"], HTTPClient.METHOD_POST, body)
	if err == OK:
		_sending = true
		_in_flight = batch.size()


var _in_flight := 0

func _on_sent(result: int, code: int, _h: PackedStringArray, _b: PackedByteArray) -> void:
	_sending = false
	if result == HTTPRequest.RESULT_SUCCESS and code >= 200 and code < 300:
		outbox = outbox.slice(_in_flight)
		_save()
	_in_flight = 0


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_WM_CLOSE_REQUEST:
		flush()


## The PostHog-style record for one event.
func _record(event: String, props: Dictionary) -> Dictionary:
	var p := props.duplicate()
	p["distinct_id"] = anon_id
	p["$session_id"] = session_id
	p["app_version"] = str(ProjectSettings.get_setting("application/config/version", ""))
	p["platform"] = OS.get_name()
	p["lang"] = TranslationServer.get_locale()
	return {"event": event, "properties": p, "timestamp": Time.get_datetime_string_from_system(true) + "Z"}


func track(event: String, props := {}) -> void:
	# "Share play statistics" off in Settings, Privacy: record nothing.
	if not Privacy.analytics_on():
		return
	var e := props.duplicate()
	e["event"] = event
	e["t"] = int(Time.get_unix_time_from_system())
	events.append(e)
	while events.size() > MAX_EVENTS:
		events.pop_front()
	if enabled():
		outbox.append(_record(event, props))
		while outbox.size() > MAX_OUTBOX:
			outbox.pop_front()
	if props.has("level"):
		_aggregate(event, props)
	_save()


func _aggregate(event: String, p: Dictionary) -> void:
	var key := str(p["level"])
	var a: Dictionary = levels.get(key, {"starts": 0, "wins": 0, "losses": 0, "quits": 0, "hearts": 0, "hints": 0, "time": 0.0})
	match event:
		"level_start": a["starts"] += 1
		"level_win":
			a["wins"] += 1
			a["time"] += float(p.get("time", 0.0))
		"level_lose": a["losses"] += 1
		"level_quit": a["quits"] += 1
		"wrong_tap": a["hearts"] += 1
		"hint_used": a["hints"] += 1
	levels[key] = a


func _save() -> void:
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"events": events, "levels": levels, "outbox": outbox, "anon_id": anon_id, "allowed": allowed}))


## One line per played level, newest levels first.
func summary_lines(limit := 40) -> Array[String]:
	var keys := levels.keys()
	keys.sort_custom(func(a, b): return str(a).naturalnocasecmp_to(str(b)) > 0)
	var out: Array[String] = []
	for k in keys.slice(0, limit):
		var a: Dictionary = levels[k]
		var wins: int = a["wins"]
		var avg := "%ds" % int(a["time"] / wins) if wins > 0 else "-"
		out.append(tr("%s: %d/%d won, %d hearts lost, %d hints, avg %s, %d quits") % [k, wins, a["starts"], a["hearts"], a["hints"], avg, a["quits"]])
	return out
