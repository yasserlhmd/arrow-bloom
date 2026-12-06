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
	data = {"coins": 50, "hints": 3, "level": 1, "stars": {}, "dark": data["dark"], "no_ads": false, "last_day": data["last_day"]}
	save()
