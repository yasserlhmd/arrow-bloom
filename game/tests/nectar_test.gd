extends Node
## Idle bloom garden rules (nectar.gd): rate, 8 h cap, collect, clock
## changes, decorations, hive, and the Home garden sheet. Runs inside the
## smoke test; alone: `-- --garden-test`; stills: `-- --garden-shots <dir> [--lang ar]`.

var fails := 0


func _ok(cond: bool, what: String) -> void:
	if not cond:
		fails += 1
		print("GARDEN FAIL: ", what)


func run(main) -> void:
	var n: int = await run_in(main)
	get_tree().quit(1 if n > 0 else 0)


func run_in(main) -> int:
	fails = 0
	var saved: Dictionary = Save.data.duplicate(true)
	_rules()
	await _sheet(main)
	await _welcome(main)
	Save.data = saved
	Save.save()
	print("GARDEN failures=", fails)
	return fails


func _fresh(now: int) -> void:
	Save.data["trained"] = true
	Save.data.erase("garden")
	Nectar.ensure_started(now)


func _rules() -> void:
	var now := 1_800_000_000
	var coins := Save.coins()
	# A new garden starts with one hour of nectar.
	_fresh(now)
	_ok(Nectar.rate() == 6 and Nectar.cap_hours() == 8 and Nectar.capacity() == 48, "start: 6 an hour, 8 h, 48")
	_ok(Nectar.pending(now) == 6, "head start of one hour")
	_ok(Nectar.collect(now) == 6 and Nectar.balance() == 6 and Nectar.pending(now) == 0, "collect the head start")
	# Half an hour = 3; a part drop keeps filling.
	_ok(Nectar.pending(now + 1800) == 3, "half an hour = 3")
	_ok(Nectar.collect(now + 1900) == 3, "collect 3")
	_ok(Nectar.pending(now + 2400) == 1, "part of a drop is kept")
	# Away for two days: one full jar, no more.
	_fresh(now)
	Nectar.collect(now)
	_ok(Nectar.full(now + 2 * 86400) and Nectar.pending(now + 2 * 86400) == 48, "cap: 8 hours = 48")
	_ok(Nectar.fill(now + 4 * 3600) == 0.5, "half full after 4 h")
	_ok(Nectar.full_in(now + 4 * 3600) == 4 * 3600, "full in 4 h")
	_ok(Nectar.collect(now + 2 * 86400) == 48, "collect a full jar")
	_ok(Nectar.pending(now + 2 * 86400 + 3600) == 6, "a full jar restarts from collect time")
	# Clock moved back: nothing lost, nothing gained, counting starts again.
	var before := Nectar.balance()
	_ok(Nectar.collect(now) == 0 and Nectar.balance() == before, "clock back gives nothing")
	_ok(Nectar.pending(now + 3600) == 6, "clock back: counts again from now")
	# Decorations: price, +1 an hour each, can't buy twice, not enough nectar.
	_fresh(now)
	Nectar.state()["nectar"] = 100
	_ok(not Nectar.buy("pond", now), "pond (220) too dear with 100")
	_ok(Nectar.balance() == 100 + 6, "a failed buy still collected the jar, took nothing")
	_ok(Nectar.buy("mushrooms", now), "buy mushrooms (30)")
	_ok(Nectar.balance() == 76 and Nectar.rate() == 7 and Nectar.owns("mushrooms"), "mushrooms: -30, 7 an hour")
	_ok(not Nectar.buy("mushrooms", now), "can't buy twice")
	_ok(not Nectar.buy("nope", now), "unknown decoration")
	# Hive: 8 -> 10 -> 12 hours, then no more.
	Nectar.state()["nectar"] = 500
	_ok(Nectar.hive_next().get("hours", 0) == 10 and Nectar.upgrade_hive(now), "hive to 10 h")
	_ok(Nectar.cap_hours() == 10 and Nectar.balance() == 380, "hive cost 120")
	_ok(Nectar.upgrade_hive(now) and Nectar.cap_hours() == 12 and Nectar.balance() == 80, "hive to 12 h (300)")
	_ok(Nectar.hive_next().is_empty() and not Nectar.upgrade_hive(now), "biggest hive")
	_ok(Nectar.pending(now + 86400) == 7 * 12, "cap follows the hive and the rate")
	# Fairness: nectar never touches coins.
	_ok(Save.coins() == coins, "coins untouched")
	_ok(not "garden" in Save.WALLET and "garden" in Save.PROGRESS, "garden is progress, not wallet")
	# Not started before training.
	Save.data.erase("garden")
	Save.data["trained"] = false
	var lv = Save.data.get("level", 1)
	Save.data["level"] = 1
	Nectar.ensure_started(now)
	_ok(int(Nectar.state()["since"]) == 0 and Nectar.pending(now + 3600) == 0, "locked before training")
	Save.data["level"] = lv
	Save.data["trained"] = true
	_ok(Nectar.duration_text(3 * 3600 + 20 * 60) == "3 h 20 min" and Nectar.duration_text(45 * 60) == "45 min", "duration text")


func _sheet(main) -> void:
	_fresh(Nectar.now_s())
	Nectar.state()["nectar"] = 40
	main._show(main.home)
	main.overlay.visible = false
	await get_tree().process_frame
	_ok(main.home_garden.nectar_on and main.home_garden.mouse_filter == Control.MOUSE_FILTER_STOP, "Home garden opens the sheet")
	main.home_garden.on_tap.call()
	await get_tree().process_frame
	var sheet: Node = main.overlay.find_child("GardenSheet", true, false)
	_ok(sheet != null and main.overlay.visible, "sheet open")
	if sheet == null:
		return
	var col: Button = sheet.find_child("Collect", true, false)
	_ok(col != null and not col.disabled, "Collect ready")
	col.pressed.emit()
	await get_tree().process_frame
	_ok(Nectar.balance() >= 46, "collected from the sheet")
	sheet = main.overlay.find_child("GardenSheet", true, false)
	var buy: Button = sheet.find_child("Buy_mushrooms", true, false)
	var pond: Button = sheet.find_child("Buy_pond", true, false)
	_ok(buy != null and not buy.disabled and pond != null and pond.disabled, "price buttons follow the balance")
	buy.pressed.emit()
	await get_tree().process_frame
	_ok(Nectar.owns("mushrooms"), "bought from the sheet")
	main.overlay.visible = false


func _welcome(main) -> void:
	var now := Nectar.now_s()
	_fresh(now)
	Nectar.state()["since"] = now - 3 * 3600
	Save.data["welcome_day"] = ""
	main._show(main.home)
	main.overlay.visible = false
	main.welcome.maybe_show(true)
	_ok(main.welcome._nectar_row.is_visible_in_tree(), "welcome card shows the garden's nectar")
	main.welcome.close(true)
	_ok(Nectar.balance() == 18 and Nectar.pending() == 0, "welcome card collected 3 hours (18)")


## Stills: Home garden with decorations and a waiting bubble, the sheet,
## and the welcome card's nectar row.
func shots(main, dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	Save.data["trained"] = true
	Save.data["level"] = 33
	for i in 32:
		Save.data["stars"][str(i + 1)] = 1 + (i % 3)
	Save.data["gift_day"] = Time.get_date_string_from_system()
	Save.data["welcome_day"] = Time.get_date_string_from_system()
	var now := Nectar.now_s()
	Save.data["garden"] = {"nectar": 140, "since": now - 5 * 3600, "hive": 1, "decor": ["mushrooms", "butterflies", "lanterns"], "total": 300}
	for size in [Vector2i(540, 1170), Vector2i(1280, 800)]:
		get_window().size = size
		for i in 8:
			await get_tree().process_frame
		main._show(main.home)
		main.overlay.visible = false
		for i in 10:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("%s/1-home-%dx%d.png" % [dir, size.x, size.y])
		Nectar.open_sheet(main)
		for i in 10:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("%s/2-sheet-%dx%d.png" % [dir, size.x, size.y])
		main.overlay.visible = false
	# Full jar bubble.
	get_window().size = Vector2i(540, 1170)
	Save.data["garden"]["since"] = now - 20 * 3600
	main._show(main.home)
	for i in 10:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("%s/3-home-full.png" % dir)
	# Welcome card with the nectar row.
	Save.data["welcome_day"] = ""
	Save.data["gift_day"] = ""
	main.welcome.maybe_show(true)
	while main.welcome.t < 3.2:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("%s/4-welcome.png" % dir)
	main.welcome.close(true)
	print("GARDEN shots in ", dir)
	get_tree().quit()
