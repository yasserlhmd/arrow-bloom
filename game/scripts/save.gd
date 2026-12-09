extends Node
## Player progress, stored in user://save.json (IndexedDB on the web build).
## Backend (net/backend.gd) backs it up to the game server: every change to
## coins, hints or boosters is journaled here as an event so the server can
## check it, and progress is merged so no device ever loses anything.

const PATH := "user://save.json"

signal changed

## Wallet currencies the server owns (Nakama wallet).
const WALLET := ["coins", "hints", "magnets", "xrays", "slides", "freezes"]
## Progress the server keeps and merges between devices.
const PROGRESS := ["level", "stars", "pictures", "daily_done", "streak", "tips", "trained",
	"owned_themes", "no_ads", "zen_n", "gift_day", "free_run", "settings", "theme", "dark", "academy", "ent", "profile", "side_spots", "level_rules", "combo", "events", "stickers"]

## Reason and one-time key for the next journaled wallet change. Set them
## just before a change that is a test purchase or a once-only reward.
var next_reason := "play"
var next_key := ""
## When the player last played a board before this session (unix time, 0 =
## never). Read by the welcome card; "played_at" in data moves on as they play.
var last_played_at := 0

var data := {
	"coins": 50,
	"hints": 3,
	"level": 1,          # highest unlocked level
	"stars": {},         # level number (as string) -> best stars
	"dark": false,
	"no_ads": false,
	"last_day": "",
	"pictures": {},      # shape name -> true once a picture board is cleared
	"daily_done": [],    # dates (YYYY-MM-DD) of finished daily puzzles
	"streak": 0,
	"freezes": 1,        # streak freezes held (max MAX_FREEZES); one to start
	"tips": {},          # tip key -> true once shown
	"settings": {},
}

const MAX_FREEZES := 2
## Streak milestones: days -> [bonus coins, freezes granted].
## Read from balance.json ("streak_milestones").
var MILESTONES: Dictionary = Balance.milestones()


func _ready() -> void:
	if FileAccess.file_exists(PATH):
		var f := FileAccess.open(PATH, FileAccess.READ)
		var parsed = JSON.parse_string(f.get_as_text())
		if parsed is Dictionary:
			for k in parsed:
				data[k] = parsed[k]
	_cloud_init()
	# Older saves have no "played_at": the last save time is close enough.
	last_played_at = int(data.get("played_at", data.get("t", 0)))
	# One free hint per day.
	var today := Time.get_date_string_from_system()
	if data["last_day"] != today:
		data["prev_day"] = data["last_day"]   # for the comeback offer (offers.gd)
		if data["last_day"] != "":
			data["hints"] = int(data["hints"]) + 1
		data["last_day"] = today
	save()


func save() -> void:
	_log_coins()
	_journal()
	data["t"] = int(Time.get_unix_time_from_system())
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(data))
	changed.emit()


## The last 20 coin changes, newest last, for "Recent" in the Get coins sheet:
## {d: change, r: reason, k: one-time key, t: unix time}.
var _logged_coins := -1

func _log_coins() -> void:
	var now := int(data.get("coins", 0))
	if _logged_coins < 0:
		_logged_coins = int(data.get("coin_log_at", now))
	var d := now - _logged_coins
	_logged_coins = now
	data["coin_log_at"] = now
	if d == 0:
		return
	var log: Array = data.get("coin_log", [])
	log.append({"d": d, "r": next_reason, "k": next_key, "t": int(Time.get_unix_time_from_system())})
	while log.size() > 20:
		log.pop_front()
	data["coin_log"] = log


# ---------------------------------------------------------------- cloud

func cloud() -> Dictionary:
	return data["cloud"]


func _wallet_now() -> Dictionary:
	var w := {}
	for c in WALLET:
		w[c] = int(data.get(c, 0))
	return w


func _cloud_init() -> void:
	if not data.get("cloud") is Dictionary:
		data["cloud"] = {}
	var c: Dictionary = data["cloud"]
	if not c.has("device"):
		c["device"] = ""
	c["seeded"] = bool(c.get("seeded", false))
	if not c.get("pending") is Array:
		c["pending"] = []
	c["seq"] = int(c.get("seq", 0))
	if not c.get("base") is Dictionary or c["base"].is_empty():
		c["base"] = _wallet_now()
	if not c.has("linked"):
		c["linked"] = []
	if not c.has("last_sync"):
		c["last_sync"] = 0
	# Android keeps this id across reinstalls, so the guest account survives.
	if OS.get_name() == "Android":
		var aid := OS.get_unique_id()
		if aid.length() >= 8:
			c["device"] = "and-" + aid
	if str(c["device"]).length() < 10:
		c["device"] = "%s-%s" % [OS.get_name().to_lower().left(3), Crypto.new().generate_random_bytes(16).hex_encode()]


## Ids of events currently being sent; those can't be merged into.
var cloud_inflight := {}


## Turn any wallet change since the last journal into a pending event.
func _journal() -> void:
	var c := cloud()
	var now := _wallet_now()
	var base: Dictionary = c["base"]
	var d := {}
	for k in WALLET:
		var diff := int(now[k]) - int(base.get(k, 0))
		if diff != 0:
			d[k] = diff
	var reason := next_reason
	var key := next_key
	if d.is_empty():
		if key == "":
			next_reason = "play"
		return
	next_reason = "play"
	next_key = ""
	c["base"] = now
	var pending: Array = c["pending"]
	# Fold plain play changes into the last unsent play event.
	if reason == "play" and key == "" and not pending.is_empty():
		var last: Dictionary = pending[-1]
		if str(last.get("r", "")) == "play" and str(last.get("k", "")) == "" and not cloud_inflight.has(last["id"]):
			var ld: Dictionary = last["d"]
			for k in d:
				ld[k] = int(ld.get(k, 0)) + int(d[k])
				if int(ld[k]) == 0:
					ld.erase(k)
			return
	c["seq"] = int(c["seq"]) + 1
	var ev := {"id": "%s-%d" % [str(c["device"]).right(12), int(c["seq"])], "r": reason, "d": d}
	if key != "":
		ev["k"] = key
	pending.append(ev)
	while pending.size() > 300:
		pending.pop_front()


func progress_snapshot() -> Dictionary:
	var p := {"t": int(data.get("t", 0))}
	for k in PROGRESS:
		if data.has(k):
			p[k] = data[k]
	return p


## Build the next cloud_sync request and mark its events in flight.
func cloud_request() -> Dictionary:
	_journal()
	var c := cloud()
	var req := {"progress": progress_snapshot(), "events": []}
	if not bool(c["seeded"]):
		# First backup: the old local wallet becomes the starting balance.
		req["seed"] = _wallet_now()
		c["pending"] = []
	else:
		var batch: Array = c["pending"].slice(0, 100)
		for e in batch:
			cloud_inflight[e["id"]] = true
		req["events"] = batch
	return req


## Take the server's answer: true wallet plus what is still unsent, and
## progress merged with anything played while the request was out.
func cloud_apply(r: Dictionary, req: Dictionary) -> void:
	_journal()
	var c := cloud()
	var done := {}
	for id in r.get("accepted", []):
		done[str(id)] = true
	for id in r.get("rejected", []):
		done[str(id)] = true
	for e in req.get("events", []):
		cloud_inflight.erase(e["id"])
		done[e["id"]] = true  # answered either way
	var keep := []
	for e in c["pending"]:
		if not done.has(e["id"]):
			keep.append(e)
	c["pending"] = keep
	var w: Dictionary = r.get("wallet", {})
	for k in WALLET:
		var v := int(w.get(k, 0))
		for e in keep:
			v += int(e["d"].get(k, 0))
		data[k] = maxi(0, v)
	c["base"] = _wallet_now()
	c["seeded"] = true
	c["linked"] = r.get("linked", c["linked"])
	c["last_sync"] = int(Time.get_unix_time_from_system())
	var merged := merge_progress(progress_snapshot(), r.get("progress", {}))
	for k in PROGRESS:
		if merged.has(k):
			data[k] = merged[k]
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(data))
	changed.emit()


static func _maxv(a, b):
	if a == null:
		return b
	if b == null:
		return a
	return maxf(float(a), float(b))


static func _union_map(a, b) -> Dictionary:
	var out := {}
	for src in [a, b]:
		if src is Dictionary:
			for k in src:
				if not out.has(k) or not out[k]:
					out[k] = src[k]
	return out


static func _union_list(a, b) -> Array:
	var seen := {}
	for src in [a, b]:
		if src is Array:
			for v in src:
				seen[str(v)] = true
	var out := seen.keys()
	out.sort()
	return out


## Same rules as merge() in server/modules/cloud.lua: never behind either side.
static func merge_progress(a: Dictionary, b: Dictionary) -> Dictionary:
	var newer := a
	var older := b
	if float(b.get("t", 0)) > float(a.get("t", 0)):
		newer = b
		older = a
	var out := older.duplicate(true)
	for k in newer:
		out[k] = newer[k]
	out["t"] = int(_maxv(a.get("t", 0), b.get("t", 0)))
	var lv = _maxv(a.get("level"), b.get("level"))
	out["level"] = int(lv) if lv != null else 1
	# Endless rules: version -> first level; the later start wins, so no
	# level either device has played changes its rules.
	if a.get("level_rules") is Dictionary or b.get("level_rules") is Dictionary:
		var lr := {}
		for src in [a.get("level_rules", {}), b.get("level_rules", {})]:
			if src is Dictionary:
				for k in src:
					lr[k] = maxi(int(lr.get(k, 0)), int(src[k]))
		out["level_rules"] = lr
	if a.has("zen_n") or b.has("zen_n"):
		out["zen_n"] = int(_maxv(a.get("zen_n"), b.get("zen_n")))
	var stars := {}
	for src in [a.get("stars", {}), b.get("stars", {})]:
		if src is Dictionary:
			for k in src:
				stars[k] = maxi(int(stars.get(k, 0)), int(src[k]))
	out["stars"] = stars
	out["pictures"] = _union_map(a.get("pictures"), b.get("pictures"))
	if a.has("side_spots") or b.has("side_spots"):
		out["side_spots"] = SideSpots.merge(a.get("side_spots"), b.get("side_spots"))
	out["tips"] = _union_map(a.get("tips"), b.get("tips"))
	out["owned_themes"] = _union_list(a.get("owned_themes"), b.get("owned_themes"))
	out["trained"] = a.get("trained", false) == true or b.get("trained", false) == true
	out["no_ads"] = a.get("no_ads", false) == true or b.get("no_ads", false) == true
	if a.has("ent") or b.has("ent"):
		out["ent"] = load("res://scripts/monet/entitlements.gd").merge(a.get("ent"), b.get("ent"))
	out["gift_day"] = maxs(str(a.get("gift_day", "")), str(b.get("gift_day", "")))
	var da: Array = a.get("daily_done", []) if a.get("daily_done") is Array else []
	var db: Array = b.get("daily_done", []) if b.get("daily_done") is Array else []
	var la := str(da[-1]) if not da.is_empty() else ""
	var lb := str(db[-1]) if not db.is_empty() else ""
	if la > lb:
		out["streak"] = int(a.get("streak", 0))
	elif lb > la:
		out["streak"] = int(b.get("streak", 0))
	else:
		out["streak"] = maxi(int(a.get("streak", 0)), int(b.get("streak", 0)))
	var done := _union_list(da, db)
	while done.size() > 60:
		done.pop_front()
	out["daily_done"] = done
	if a.get("free_run") is Dictionary or b.get("free_run") is Dictionary:
		var fa: Dictionary = a.get("free_run") if a.get("free_run") is Dictionary else {}
		var fb: Dictionary = b.get("free_run") if b.get("free_run") is Dictionary else {}
		var fr: Dictionary = (older.get("free_run") if older.get("free_run") is Dictionary else {}).duplicate(true)
		var fn: Dictionary = newer.get("free_run") if newer.get("free_run") is Dictionary else {}
		for k in fn:
			fr[k] = fn[k]
		if fa.get("best") is float or fa.get("best") is int or fb.get("best") is float or fb.get("best") is int:
			fr["best"] = _maxv(fa.get("best"), fb.get("best"))
		out["free_run"] = fr
	if a.get("academy") is Dictionary or b.get("academy") is Dictionary:
		out["academy"] = Academy.merge(a.get("academy"), b.get("academy"), newer == b)
	if a.get("combo") is Dictionary or b.get("combo") is Dictionary:
		out["combo"] = Combo.merge(a.get("combo"), b.get("combo"))
	if a.get("stickers") is Dictionary or b.get("stickers") is Dictionary:
		out["stickers"] = Stickers.merge(a.get("stickers"), b.get("stickers"))
	return out


static func maxs(x: String, y: String) -> String:
	return x if x > y else y


## Notes that a board was started now (for "Last played ..." on Home).
func mark_played() -> void:
	data["played_at"] = int(Time.get_unix_time_from_system())


func coins() -> int:
	return int(data["coins"])


func add_coins(n: int) -> void:
	data["coins"] = coins() + n
	save()


func spend(n: int) -> bool:
	if coins() < n:
		return false
	data["coins"] = coins() - n
	save()
	return true


## Booster inventory bought in the shop ("magnets", "xrays", "slides").
func item(key: String) -> int:
	return int(data.get(key, 0))


func add_item(key: String, n: int) -> void:
	data[key] = maxi(0, item(key) + n)
	save()


func hints() -> int:
	return int(data["hints"])


func stars_for(n: int) -> int:
	return int(data["stars"].get(str(n), 0))


func record_win(n: int, stars: int) -> void:
	if stars > stars_for(n):
		data["stars"][str(n)] = stars
	if n + 1 > int(data["level"]):
		data["level"] = n + 1
	save()


func reset() -> void:
	var c: Dictionary = data["cloud"]
	data = {"coins": 50, "hints": 3, "level": 1, "stars": {}, "dark": data["dark"], "no_ads": false,
		"last_day": data["last_day"], "pictures": {}, "daily_done": [], "streak": 0,
		"freezes": 1, "tips": {}, "settings": data.get("settings", {}), "trained": data.get("trained", false)}
	# The server starts over too (Backend.reset_cloud); nothing to journal.
	c["pending"] = []
	data["cloud"] = c
	c["base"] = _wallet_now()
	save()


static func _date(offset_days := 0) -> String:
	var bias: int = Time.get_time_zone_from_system().get("bias", 0)
	return Time.get_date_string_from_unix_time(int(Time.get_unix_time_from_system()) + bias * 60 + offset_days * 86400)


func daily_done_today() -> bool:
	return Time.get_date_string_from_system() in data["daily_done"]


static func _days_between(a: String, b: String) -> int:
	var ua := Time.get_unix_time_from_datetime_string(a)
	var ub := Time.get_unix_time_from_datetime_string(b)
	return int(roundf(float(ub - ua) / 86400.0))


## Days missed since the last daily (0 = played today or yesterday).
func missed_days() -> int:
	var done: Array = data["daily_done"]
	if done.is_empty():
		return 0
	return maxi(0, _days_between(done[-1], Time.get_date_string_from_system()) - 1)


func freezes() -> int:
	return int(data.get("freezes", 0))


## Streak still counts if the last daily was today or yesterday, or if the
## days missed since can be covered by streak freezes.
func current_streak() -> int:
	var done: Array = data["daily_done"]
	if done.is_empty():
		return 0
	if missed_days() <= freezes():
		return int(data["streak"])
	return 0


## Record today's daily. Returns {streak, used_freezes, milestone, coins, freezes_won}.
func record_daily_full() -> Dictionary:
	var out := {"streak": int(data["streak"]), "used_freezes": 0, "milestone": 0, "coins": 0, "freezes_won": 0}
	var today := Time.get_date_string_from_system()
	var done: Array = data["daily_done"]
	if today in done:
		return out
	var missed := missed_days()
	var keep := missed <= freezes() and not done.is_empty()
	if keep and missed > 0:
		data["freezes"] = freezes() - missed
		out["used_freezes"] = missed
	data["streak"] = (int(data["streak"]) if keep else 0) + 1
	var st := int(data["streak"])
	out["streak"] = st
	if MILESTONES.has(st):
		var m: Array = MILESTONES[st]
		out["milestone"] = st
		out["coins"] = m[0]
		var won := mini(int(m[1]), MAX_FREEZES - freezes())
		data["freezes"] = freezes() + won
		out["freezes_won"] = won
	done.append(today)
	while done.size() > 60:
		done.pop_front()
	save()
	return out


func record_daily() -> int:
	return int(record_daily_full()["streak"])

