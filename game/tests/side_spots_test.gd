extends Node
## Side spots on the map (side_spots.gd): placement, prices, buying, rewards,
## shortcut, special and sponsored gardens, cloud merge. Part of --smoke; on
## its own: godot --headless --path game -- --side-test
## Screenshots: godot --path game --resolution 720x1440 -- --side-shots <dir> [--lang ar]

var f := 0


func check(ok: bool, what: String) -> void:
	if not ok:
		f += 1
		print("FAIL side spots: ", what)


func run(main) -> int:
	var saved := Save.data.duplicate(true)
	var tree: SceneTree = main.get_tree()
	# The path is endless when the core is live: check the fixed 300.
	var count := mini(LevelSource.count(), LevelSource.MAIN_LEVELS)

	# Placement: every album has a treasure and a garden, by rule (also past
	# the hand-made levels), never on a level that does not exist.
	var sp := SideSpots.spots(count, 1)
	var t := sp.filter(func(s): return s["kind"] == "treasure")
	var g := sp.filter(func(s): return s["kind"] == "garden")
	check(t.size() == count / 20 and g.size() == count / 20, "one treasure and one garden per album (%d, %d)" % [t.size(), g.size()])
	for s in sp:
		check(int(s["anchor"]) >= 1 and int(s["anchor"]) <= count, "%s anchored on a real level" % s["id"])
	check(SideSpots.anchor_of("garden", 30) == 30 * 20 + 14, "hook keeps going for generated levels")
	check(not SideSpots.spot("g-40").is_empty(), "a garden exists for album 41 (endless levels)")
	var big := SideSpots.spots(1000, 1)
	check(big.filter(func(s): return s["kind"] == "garden").size() == 50, "1000 levels -> 50 gardens")

	# Prices: inside the 300 to 800 band, never more than the band.
	for s in big:
		if s["kind"] in ["treasure", "garden"]:
			check(int(s["price"]) >= 300 and int(s["price"]) <= 800, "%s price %d in band" % [s["id"], s["price"]])
	check(int(SideSpots.spot("g-0")["price"]) < int(SideSpots.spot("g-10")["price"]), "garden prices grow with albums")
	# Rewards are fixed numbers: the same spot always shows the same reward.
	check(SideSpots.spot("t-3")["reward"] == SideSpots.spot("t-3")["reward"], "treasure reward is fixed")
	check(int(SideSpots.spot("t-0")["reward"]["coins"]) > 0, "treasure pays coins")

	# The main path never needs a spot: the map unlocks the same levels.
	Save.data["level"] = 50
	Save.data["side_spots"] = {}
	var before := int(Save.data["level"])
	SideSpots.spots(count, before)
	check(int(Save.data["level"]) == before, "listing spots changes nothing")

	# States: teaser until the anchor level is won, then for sale.
	var g2 := SideSpots.spot("g-2")   # anchor 54
	check(SideSpots.state(g2, 50) == "teaser", "garden past the player is a teaser")
	check(not SideSpots.unlock(g2, 50), "a teaser cannot be bought")
	check(SideSpots.state(g2, 60) == "locked", "garden behind the player is for sale")

	# Buying: exactly the price, nothing when short.
	Save.data["coins"] = int(g2["price"]) - 1
	check(not SideSpots.unlock(g2, 60), "cannot buy when short of coins")
	check(Save.coins() == int(g2["price"]) - 1, "no coins taken when short")
	Save.data["coins"] = 1000
	check(SideSpots.unlock(g2, 60), "buy with enough coins")
	check(Save.coins() == 1000 - int(g2["price"]), "exact price taken")
	check(SideSpots.state(g2, 60) == "open", "bought garden is open")
	check(not SideSpots.unlock(g2, 60), "cannot pay twice")

	# Playing it: boards are stable and different, reward paid once at the end.
	var b0 := SideSpots.board(g2, 0)
	check(not b0.is_empty() and b0.get("arrows", []).size() > 0, "garden board builds")
	check(JSON.stringify(b0.get("arrows")) == JSON.stringify(SideSpots.board(g2, 0).get("arrows")), "same board every time")
	check(JSON.stringify(b0.get("arrows")) != JSON.stringify(SideSpots.board(g2, 1).get("arrows")), "boards differ")
	var coins_before := Save.coins()
	for k in int(g2["boards"]) - 1:
		var r := SideSpots.on_clear(g2)
		check(not r["finished"] and r["reward"].is_empty(), "no reward before the last board")
	check(Save.coins() == coins_before, "no coins mid-garden")
	var done := SideSpots.on_clear(g2)
	check(done["finished"] and Save.coins() == coins_before + int(g2["reward"]["coins"]), "garden reward paid")
	check(SideSpots.state(g2, 60) == "done", "garden done")
	var again := SideSpots.on_clear(g2)
	check(again["reward"].is_empty() and Save.coins() == coins_before + int(g2["reward"]["coins"]), "reward paid once")

	# A garden with a skin reward unlocks that arrow skin (when skins exist).
	if SideSpots.skins_available():
		var og := SideSpots.spot("g-6")
		check(str(og["reward"].get("skin", "")) == "magenta", "Orchid House gives the Orchid skin")
		Save.data["coins"] = 5000
		SideSpots.unlock(og, 200)
		var got := {}
		for k in int(og["boards"]):
			got = SideSpots.on_clear(og)
		check(got["reward"].get("skin", "") == "magenta", "skin reported")
		var sk = SideSpots._global_script(&"Skins")
		check(sk.owned(sk.by_id("magenta")), "skin owned after the garden")

	# Treasure: coins and a hint, once.
	var t1 := SideSpots.spot("t-1")
	Save.data["coins"] = 2000
	var hints := int(Save.data.get("hints", 0))
	check(SideSpots.unlock(t1, 60), "buy treasure")
	SideSpots.on_clear(t1)
	check(Save.coins() == 2000 - int(t1["price"]) + int(t1["reward"]["coins"]), "treasure coins")
	check(int(Save.data["hints"]) == hints + int(t1["reward"]["hints"]), "treasure hint")

	# Shortcut: only on a Hard level after losing it, keeps the level open.
	var hard := 0
	for n in range(15, count):
		if LevelSource.beat(n) == "hard":
			hard = n
			break
	Save.data["level"] = hard
	Save.data["stars"] = {}
	Save.data["academy"] = {"skills": {}, "fails": {}}
	check(SideSpots.shortcut_for(hard).is_empty(), "no shortcut before losing")
	Save.data["academy"]["fails"][str(hard)] = 2
	var sc := SideSpots.shortcut_for(hard)
	check(not sc.is_empty() and int(sc["price"]) >= 300, "shortcut after 2 losses on Hard")
	check(SideSpots.shortcut_for(hard + 1).is_empty(), "no shortcut on a normal level")
	Save.data["academy"]["fails"][str(hard + 1)] = 9
	check(SideSpots.shortcut_for(hard + 1).is_empty(), "no shortcut on a normal level even after losses")
	Save.data["coins"] = 1000
	check(SideSpots.unlock(sc, hard), "skip")
	check(int(Save.data["level"]) == hard + 1, "path moves on")
	check(SideSpots.skipped(hard) and Save.stars_for(hard) == 0, "skipped level kept for its stars")
	SideSpots.on_level_won(hard)
	Save.record_win(hard, 3)
	check(not SideSpots.skipped(hard) and Save.stars_for(hard) == 3, "winning a skipped level later gives its stars")
	check(int(Save.data["level"]) == hard + 1, "replaying it does not move the path back")

	# Special gardens: the sample is off; dates and sponsor rules apply.
	check(SideSpots.specials().is_empty(), "sample event garden is switched off")
	var cfg := SideSpots.cfg()
	var sample: Dictionary = cfg["special_gardens"][0]
	sample["enabled"] = true
	SideSpots.demo_today = "2027-03-01"
	check(SideSpots.specials().size() == 1, "event garden on inside its dates")
	SideSpots.demo_today = "2027-04-01"
	check(SideSpots.specials().is_empty(), "event garden off after its end")
	SideSpots.demo_today = "2027-03-01"
	sample["kind"] = "sponsored"
	sample["sponsor"] = "bloomco"
	SideSpots.demo_sponsor = {}
	check(SideSpots.specials().is_empty(), "sponsored garden hidden when the sponsor gate says no (child, unknown age, opted out)")
	SideSpots.demo_sponsor = {"id": "bloomco", "name": "Bloom Co"}
	var live := SideSpots.specials()
	check(live.size() == 1, "sponsored garden shows when allowed")
	var es := SideSpots.spot("e-" + str(sample["id"]))
	check(es["kind"] == "sponsored" and es["sponsor_name"] == "Bloom Co", "sponsored garden carries the sponsor name for its label")
	Save.data["level"] = 40
	var on_map := SideSpots.spots(count, 40).filter(func(s): return s["kind"] == "sponsored")
	check(on_map.size() == 1 and int(on_map[0]["anchor"]) == 39, "special garden placed beside the player")
	Save.data["level"] = 80
	on_map = SideSpots.spots(count, 80).filter(func(s): return s["kind"] == "sponsored")
	check(int(on_map[0]["anchor"]) == 39, "special garden stays where it was first seen")
	SideSpots.demo_sponsor = null
	check(SideSpots.specials().is_empty(), "real Sponsors gate: unknown age or no campaign -> no sponsored garden")
	SideSpots.demo_sponsor = null
	SideSpots.demo_today = ""
	sample["enabled"] = false
	sample["kind"] = "event"
	sample["sponsor"] = ""

	# Cloud merge keeps everything opened or finished on either device.
	var m := SideSpots.merge({"open": {"g-1": true}, "steps": {"g-1": 2}, "done": {}},
		{"open": {"g-1": true, "t-0": true}, "steps": {"g-1": 1}, "done": {"t-0": true}, "skipped": {"15": true}})
	check(m["open"].has("g-1") and not m["open"].has("t-0") and m["done"].has("t-0"), "merge open/done")
	check(int(m["steps"]["g-1"]) == 2 and m["skipped"].has("15"), "merge steps and skips")
	var pm := Save.merge_progress({"t": 1, "side_spots": {"done": {"g-0": true}}}, {"t": 2, "side_spots": {"open": {"t-0": true}}})
	check(pm["side_spots"]["done"].has("g-0") and pm["side_spots"]["open"].has("t-0"), "Save.merge_progress keeps side spots")

	# Every theme name is translated.
	var ar = JSON.parse_string(FileAccess.get_file_as_string("res://i18n/ar.json"))
	for th in cfg["themes"]:
		check(ar.has(th["name"]), "Arabic name for " + th["name"])
	for sg in cfg["special_gardens"]:
		check(ar.has(sg["name"]), "Arabic name for " + sg["name"])

	# UI: the map shows spots, a tap opens a panel with the price, buying plays.
	Save.data = saved.duplicate(true)
	Save.data["level"] = 60
	Save.data["coins"] = 5000
	Save.data["side_spots"] = {}
	main._open_map()
	await tree.process_frame
	await tree.process_frame
	var mv: MapView = main.map_view
	check(mv.spots.size() >= 4, "map has side spots")
	check(mv.spot_pos("g-1") != Vector2.ZERO, "garden placed on the map")
	for s in mv.spots:
		var q := mv.spot_pos(s["id"])
		for n in range(1, mv.count + 1):
			if q.distance_to(mv.node_pos(n)) < MapView.NODE_R + MapView.SPOT_R - 4:
				check(false, "%s overlaps level %d" % [s["id"], n])
	main._spot_tap("g-1")
	check(main.overlay.visible, "spot panel opens")
	main._buy_spot(SideSpots.spot("g-1"))
	check(main.mode == "side" and main.play.visible, "buying a garden starts its first board")
	check(Save.coins() == 5000 - int(SideSpots.spot("g-1")["price"]), "map purchase takes the price")
	# Clear the board: the panel offers the next board.
	var b: BoardView = main.board
	var guard := 0
	while b.state.remaining > 0 and guard < 2000:
		guard += 1
		var h := b.state.best_hint()
		if h < 0:
			break
		b.anims.erase(h)
		b._tap(h)
	await tree.create_timer(0.7).timeout
	check(SideSpots.step("g-1") == 1, "first garden board counted")
	main._restart()
	check(main.mode == "side" and main._level_key() == "side-g-1-1", "next board key")

	Save.data = saved
	Save.save()
	main._show(main.home)
	main.overlay.visible = false
	print("side spots: ", f, " failures")
	return f


## Screenshots of the map with spots in every state, and the panels.
func shots(main, dir: String) -> void:
	var tree: SceneTree = main.get_tree()
	DirAccess.make_dir_recursive_absolute(dir)
	Save.data["level"] = 35
	Save.data["coins"] = 640
	Save.data["side_spots"] = {"open": {"t-1": true}, "done": {"t-0": true, "g-0": true}, "steps": {"g-0": 4}, "skipped": {"25": true}, "anchor": {}}
	for n in range(1, 35):
		Save.data["stars"][str(n)] = 1 + n % 3
	Save.data["stars"].erase("25")
	var hard := 35
	main.overlay.visible = false
	Save.data["academy"] = {"skills": {}, "fails": {str(hard): 2}}
	var sample: Dictionary = SideSpots.cfg()["special_gardens"][0]
	sample["enabled"] = true
	SideSpots.demo_today = "2027-03-01"
	main._open_map()
	for i in 20:
		await tree.process_frame
	var mv: MapView = main.map_view
	mv.center_on(mv.node_pos(33).y)
	await _snap(tree, dir + "/1-map-current.png")
	mv.center_on(mv.node_pos(14).y)
	await _snap(tree, dir + "/2-map-done-garden.png")
	mv.center_on(mv.node_pos(50).y)
	await _snap(tree, dir + "/3-map-next-album.png")
	main._spot_tap("g-1")
	await _snap(tree, dir + "/4-garden-panel.png")
	main.overlay.visible = false
	main._spot_tap("s-%d" % hard)
	await _snap(tree, dir + "/5-shortcut-panel.png")
	main.overlay.visible = false
	main._spot_tap("t-1")
	await _snap(tree, dir + "/6-treasure-open.png")
	main.overlay.visible = false
	main._spot_tap("e-lantern_2027")
	await _snap(tree, dir + "/7-event-panel.png")
	main.overlay.visible = false
	Save.data["coins"] = 2000
	main._buy_spot(SideSpots.spot("g-1"))
	await _snap(tree, dir + "/8-garden-board.png")
	tree.quit()


func _snap(tree: SceneTree, path: String) -> void:
	for i in 12:
		await tree.process_frame
	tree.root.get_texture().get_image().save_png(path)
	print("shot ", path)
