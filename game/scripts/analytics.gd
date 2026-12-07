extends Node
## Gameplay analytics. Events are kept on the device (user://analytics.json)
## and summarised per level: starts, wins, losses, quits, hearts lost, hints
## and time. A sender (self-hosted PostHog in the roadmap) can be plugged in by
## setting ENDPOINT; it is off in this build, so nothing leaves the device.

const PATH := "user://analytics.json"
const ENDPOINT := ""          # e.g. https://posthog.example.com/capture/ (disabled)
const MAX_EVENTS := 500

var events: Array = []
var levels := {}              # level key -> aggregate dictionary


func _ready() -> void:
	if FileAccess.file_exists(PATH):
		var parsed = JSON.parse_string(FileAccess.open(PATH, FileAccess.READ).get_as_text())
		if parsed is Dictionary:
			events = parsed.get("events", [])
			levels = parsed.get("levels", {})


func track(event: String, props := {}) -> void:
	var e := props.duplicate()
	e["event"] = event
	e["t"] = int(Time.get_unix_time_from_system())
	events.append(e)
	while events.size() > MAX_EVENTS:
		events.pop_front()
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
		f.store_string(JSON.stringify({"events": events, "levels": levels}))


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
