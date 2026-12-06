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
}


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
		"last_day": data["last_day"], "pictures": {}, "daily_done": [], "streak": 0}
	save()


static func _date(offset_days := 0) -> String:
	var bias: int = Time.get_time_zone_from_system().get("bias", 0)
	return Time.get_date_string_from_unix_time(int(Time.get_unix_time_from_system()) + bias * 60 + offset_days * 86400)


func daily_done_today() -> bool:
	return Time.get_date_string_from_system() in data["daily_done"]


## Streak still counts if the last daily was today or yesterday.
func current_streak() -> int:
	var done: Array = data["daily_done"]
	if done.is_empty():
		return 0
	var last: String = done[-1]
	if last == Time.get_date_string_from_system() or last == _date(-1):
		return int(data["streak"])
	return 0


func record_daily() -> int:
	var today := Time.get_date_string_from_system()
	var done: Array = data["daily_done"]
	if today in done:
		return int(data["streak"])
	data["streak"] = current_streak() + 1
	done.append(today)
	while done.size() > 60:
		done.pop_front()
	save()
	return int(data["streak"])
