extends Node
## Player progress, stored in user://save.json (IndexedDB on the web build).

const PATH := "user://save.json"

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
const MILESTONES := {3: [50, 0], 7: [100, 1], 14: [150, 0], 30: [300, 1], 50: [400, 1], 100: [1000, 2], 365: [3000, 2]}


func _ready() -> void:
	if FileAccess.file_exists(PATH):
		var f := FileAccess.open(PATH, FileAccess.READ)
		var parsed = JSON.parse_string(f.get_as_text())
		if parsed is Dictionary:
			for k in parsed:
				data[k] = parsed[k]
	# One free hint per day.
	var today := Time.get_date_string_from_system()
	if data["last_day"] != today:
		if data["last_day"] != "":
			data["hints"] = int(data["hints"]) + 1
		data["last_day"] = today
	save()


func save() -> void:
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(data))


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


## Booster inventory bought in the shop ("magnets", "xrays").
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
	data = {"coins": 50, "hints": 3, "level": 1, "stars": {}, "dark": data["dark"], "no_ads": false,
		"last_day": data["last_day"], "pictures": {}, "daily_done": [], "streak": 0,
		"freezes": 1, "tips": {}, "settings": data.get("settings", {}), "trained": data.get("trained", false)}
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

