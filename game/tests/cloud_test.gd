extends Node
## Cloud save end-to-end test against a running Nakama (see server/README.md):
##   godot --headless --path game res://tests/cloud_test.tscn -- --server=http://127.0.0.1:7350
## Prints CLOUD failures=N.

var fails := 0


func check(name: String, ok: bool, extra = "") -> void:
	print(("ok   " if ok else "FAIL ") + name + ("" if ok else "  (%s)" % str(extra)))
	if not ok:
		fails += 1


func fresh_device(coins: int, level: int) -> void:
	Save.data = {"coins": coins, "hints": 3, "level": level, "stars": {}, "dark": false, "no_ads": false,
		"last_day": "", "pictures": {}, "daily_done": [], "streak": 0, "freezes": 1, "tips": {}, "settings": {}}
	Save._cloud_init()
	Save.cloud()["device"] = "test-" + Crypto.new().generate_random_bytes(12).hex_encode()
	Backend.session = null


func _ready() -> void:
	await get_tree().process_frame
	if not Backend.enabled():
		print("CLOUD skipped: no --server")
		get_tree().quit(1)
		return
	while not Backend.booted:
		await get_tree().process_frame
	# Device A: an old local-only save with 777 coins.
	fresh_device(777, 9)
	Save.data["stars"] = {"1": 3, "2": 1}
	check("login", await Backend.login(), Backend.last_error)
	check("first sync", await Backend.sync())
	check("seeded from local wallet", Save.coins() == 777, Save.coins())
	Save.add_coins(30)
	check("change waits as an event", Save.cloud()["pending"].size() == 1, Save.cloud()["pending"])
	await Backend.sync()
	check("event applied", Save.coins() == 807 and Save.cloud()["pending"].is_empty(), Save.coins())
	Save.data["coins"] = 999999
	Save.save()
	await Backend.sync()
	check("edited save corrected by server", Save.coins() == 807, Save.coins())
	Save.next_reason = "purchase"
	Save.add_coins(500)
	await Backend.sync()
	check("test purchase", Save.coins() == 1307, Save.coins())
	Save.next_key = "gift:2026-12-07"
	Save.add_coins(25)
	await Backend.sync()
	check("gift", Save.coins() == 1332, Save.coins())
	var code := await Backend.make_code()
	check("code", code.length() == 8, code)

	# Device B: new install, played a bit offline, got the same day's gift.
	fresh_device(50, 3)
	Save.data["pictures"] = {"tree": true}
	await Backend.login()
	await Backend.sync()
	Save.next_key = "gift:2026-12-07"
	Save.add_coins(25)
	Save.add_coins(10)
	Save.data["level"] = 4
	Save.save()
	var r := await Backend.redeem_code(code)
	check("joined account", r.get("switched", false), r)
	check("coins combined, gift once", Save.coins() == 1332 + 50 + 10, Save.coins())
	check("furthest level kept", int(Save.data["level"]) == 9, Save.data["level"])
	check("stars from A", int(Save.data["stars"].get("1", 0)) == 3, Save.data["stars"])
	check("picture from B", Save.data["pictures"].has("tree"), Save.data["pictures"])
	# Offline play then reconnect.
	var real_url := Backend.client
	Backend.client = null
	Save.add_coins(5)
	check("offline sync is a no-op", not await Backend.sync())
	Backend.client = real_url
	await Backend.sync()
	check("offline coins arrive", Save.coins() == 1397 and Save.cloud()["pending"].is_empty(), Save.coins())
	# Merge rule parity with the server.
	var m := Save.merge_progress({"t": 1, "level": 5, "daily_done": ["2026-12-01"], "streak": 4},
		{"t": 2, "level": 2, "daily_done": ["2026-12-03"], "streak": 1})
	check("merge parity", int(m["level"]) == 5 and int(m["streak"]) == 1 and m["daily_done"].size() == 2, m)
	print("CLOUD failures=%d" % fails)
	get_tree().quit(1 if fails else 0)
