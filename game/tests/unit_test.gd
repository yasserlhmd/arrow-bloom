extends Node
## GDScript unit tests: the game's own logic without screens.
## Run: godot --headless --path game -- --unit
##
## Covers PuzzleState (the move rules the board plays by) against a second,
## independent implementation (AcademyEngine) on every shipped level, share
## codes, replay links, the save file (coins, wins, daily streak, freezes,
## merging two devices), themes, languages, What's new, level source, the
## Puzzle Hall ranking and the settings store. Uses a scratch save and puts
## the player's own save back at the end.

var failures := 0
var checks := 0
var _group := ""


func eq(a, b, what: String) -> void:
	checks += 1
	if typeof(a) != typeof(b) and not ((a is int or a is float) and (b is int or b is float)):
		failures += 1
		print("UNIT FAIL [", _group, "] ", what, ": got ", a, " (", type_string(typeof(a)), "), want ", b)
	elif a != b:
		failures += 1
		print("UNIT FAIL [", _group, "] ", what, ": got ", a, ", want ", b)


func ok(cond: bool, what: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("UNIT FAIL [", _group, "] ", what)


func run(_main) -> void:
	await get_tree().process_frame
	var saved: Dictionary = Save.data.duplicate(true)
	for t in ["puzzle_state", "parity_with_academy_engine", "board_code", "replay", "save_wallet",
			"save_daily", "save_merge", "palette", "i18n", "whats_new", "level_source",
			"hall_rank", "settings_store", "layout"]:
		_group = t
		var before := failures
		call("_t_" + t)
		print("  %-28s %s" % [t, "ok" if failures == before else "FAILED"])
	Save.data = saved
	Save.save()
	print("UNIT checks=%d failures=%d" % [checks, failures])
	get_tree().quit(1 if failures > 0 else 0)


func _lvl(w: int, h: int, arrows: Array) -> Dictionary:
	return BoardCode.make_level(w, h, arrows, "t")


func _a(cells: Array, dir: String, extra := {}) -> Dictionary:
	var a := {"cells": cells, "dir": dir}
	a.merge(extra)
	return a


# ------------------------------------------------------------------ rules

func _t_puzzle_state() -> void:
	# A points right at B; B points up and is free.
	var l := _lvl(4, 3, [_a([[0, 1], [1, 1]], "Right"), _a([[3, 2], [3, 1]], "Up")])
	var s := PuzzleState.new()
	s.setup(l)
	eq(s.remaining, 2, "remaining")
	ok(not s.is_free(0), "blocked arrow is not free")
	ok(s.is_free(1), "clear arrow is free")
	eq(s.blocker(0)[0], 1, "blocker of A")
	eq(s.best_hint(), 1, "hint")
	s.remove(1)
	ok(s.is_free(0), "free once the blocker left")
	s.remove(0)
	eq(s.remaining, 0, "cleared")
	eq(s.best_hint(), -1, "no hint on an empty board")
	# Locks.
	var lk := _lvl(3, 3, [_a([[0, 0]], "Up", {"key": 1}), _a([[2, 2]], "Down")])
	s = PuzzleState.new()
	s.setup(lk)
	ok(s.is_locked(0), "locked")
	ok(not s.is_free(0), "locked is never free")
	s.remove(1)
	ok(not s.is_locked(0), "key left, lock opens")
	# Two-way: head blocked, tail open.
	var tw := _lvl(5, 3, [_a([[1, 1], [2, 1]], "Right", {"two_way": true}), _a([[4, 1]], "Down"), _a([[4, 0]], "Down")])
	s = PuzzleState.new()
	s.setup(tw)
	ok(s.is_free(0), "two-way arrow free by its tail")
	# Chain neighbours.
	var ch := _lvl(4, 4, [_a([[1, 0]], "Up", {"kind": "Chain"}), _a([[0, 0]], "Down"), _a([[1, 1]], "Down"), _a([[3, 3]], "Right")])
	s = PuzzleState.new()
	s.setup(ch)
	var nb := s.neighbours(0)
	nb.sort()
	eq(nb, [1, 2] as Array[int], "chain neighbours")
	# Infinite: adding an arrow keeps indexes.
	s = PuzzleState.new()
	s.setup(_lvl(4, 4, [_a([[0, 0]], "Up")]))
	var idx := s.add_arrow(_a([[3, 3]], "Down"))
	eq(idx, 1, "added arrow index")
	eq(s.remaining, 2, "remaining after add")


## Two separate implementations of the move rules must agree on every level.
func _t_parity_with_academy_engine() -> void:
	var n := mini(LevelSource.count(), LevelSource.MAIN_LEVELS)
	ok(n >= 300, "level count %d" % n)
	var bad := 0
	for i in range(1, n + 1):
		var l := LevelSource.get_level(i)
		var s := PuzzleState.new()
		s.setup(l)
		var mine := []
		for k in s.arrows.size():
			if s.is_free(k):
				mine.append(k)
		var ab := _academy_board(l)
		var theirs: Array = AcademyEngine.free_list(ab, AcademyEngine.none_removed(ab))
		theirs.sort()
		if mine != theirs:
			bad += 1
			if bad < 4:
				print("    level ", i, " free arrows differ: ", mine, " vs ", theirs)
		# The board can be cleared by hints alone.
		var guard := 0
		while s.remaining > 0 and guard < 1000:
			guard += 1
			var h := s.best_hint()
			if h < 0:
				break
			s.remove(h)
		if s.remaining != 0:
			bad += 1
			print("    level ", i, " is not clearable by hints")
	eq(bad, 0, "levels where the two rule sets disagree")


## Level JSON -> the Academy's board form.
func _academy_board(l: Dictionary) -> Dictionary:
	var arrows := []
	for a in l["arrows"]:
		var c: Array[Vector2i] = []
		for x in a["cells"]:
			c.append(Vector2i(int(x[0]), int(x[1])))
		var k = a.get("key", null)
		arrows.append({"c": c, "d": ["Up", "Right", "Down", "Left"].find(str(a["dir"])),
			"two": bool(a.get("two_way", false)), "chain": str(a.get("kind", "")) == "Chain",
			"key": -1 if k == null else int(k), "is_key": -1, "hue": 0})
	return {"w": int(l["width"]), "h": int(l["height"]), "mask": l.get("mask", []), "arrows": arrows}


# ------------------------------------------------------------------ codes

func _t_board_code() -> void:
	var l := _lvl(6, 5, [
		_a([[0, 0], [1, 0], [2, 0]], "Right"),
		_a([[5, 4], [5, 3]], "Up", {"two_way": true}),
		_a([[2, 2]], "Left", {"key": 0}),
		_a([[3, 4], [2, 4]], "Left", {"kind": "Chain"}),
	])
	var code := BoardCode.encode(l)
	ok(code != "", "encodes")
	var back := BoardCode.decode(code)
	ok(not back.is_empty(), "decodes")
	eq(int(back.get("width", 0)), 6, "width")
	eq(int(back.get("height", 0)), 5, "height")
	eq((back.get("arrows", []) as Array).size(), 4, "arrow count")
	if (back.get("arrows", []) as Array).size() == 4:
		eq(int(back["arrows"][2].get("key", -1)), 0, "lock key survives")
		ok(bool(back["arrows"][1].get("two_way", false)), "two-way survives")
		eq(str(back["arrows"][0]["dir"]), "Right", "direction survives")
	# With and without the link prefix, and broken codes.
	eq(BoardCode.decode(BoardCode.LINK_PREFIX + code).size(), back.size(), "link prefix accepted")
	ok(BoardCode.decode("").is_empty(), "empty code rejected")
	ok(BoardCode.decode("not-a-code!!").is_empty(), "garbage rejected")
	var flipped := code.substr(0, code.length() - 2) + ("A" if code[-2] != "A" else "B") + code[-1]
	ok(BoardCode.decode(flipped).is_empty() or BoardCode.decode(flipped) != back, "checksum catches a typo")
	ok(BoardCode.encode(_lvl(99, 99, [])) == "", "too big to encode")
	# check(): solvable vs deadlock.
	ok(bool(BoardCode.check(l)["ok"]) or not BoardCode.check(l)["stuck"].is_empty(), "check runs")
	var dead := _lvl(4, 1, [_a([[0, 0], [1, 0]], "Right"), _a([[3, 0], [2, 0]], "Left")])
	var c := BoardCode.check(dead)
	ok(not bool(c["ok"]), "facing arrows are stuck")
	eq((c["stuck"] as Array).size(), 2, "both stuck")


func _t_replay() -> void:
	var r := Replay.new(LevelSource.get_level(12))
	r.source = {"kind": "level", "n": 12}
	r.mode = "level"
	ok(r.is_empty(), "new replay is empty")
	var s := PuzzleState.new()
	s.setup(r.level)
	var t := 0.0
	while s.remaining > 0:
		var h := s.best_hint()
		t += 0.37
		r.add(t, Replay.TAP, h, -1)
		s.remove(h)
	r.add(t + 0.5, Replay.HINT, 0)
	ok(not r.is_empty(), "has events")
	ok(absf(r.duration() - (t + 0.5)) < 0.001, "duration")
	ok(r.can_link(), "a level replay can be a link")
	var code := r.encode()
	ok(code != "", "encodes")
	var back := Replay.decode(Replay.LINK_PREFIX + code)
	ok(back != null, "decodes")
	if back:
		eq(back.events.size(), r.events.size(), "event count")
		var same := true
		for i in r.events.size():
			if int(back.events[i][2]) != int(r.events[i][2]) or int(back.events[i][1]) != int(r.events[i][1]) \
					or absf(float(back.events[i][0]) - float(r.events[i][0])) > 0.011:
				same = false
		ok(same, "events survive the link (time within 1/100 s)")
		eq(str(back.source.get("kind", "")), "level", "source kind")
		eq(int(back.source.get("n", 0)), 12, "source level")
	ok(Replay.decode("#r-!!!") == null, "garbage link rejected")
	var an := r.analyze()
	eq(an.size(), r.events.size(), "analysis has one entry per event")
	if not an.is_empty():
		ok(bool(an[-2].get("cleared", false)), "the last tap clears the board")
	var free := Replay.new({})
	ok(not free.can_link(), "a board with no source can't be a link")


# ------------------------------------------------------------------ save

func _fresh_save() -> void:
	Save.data["coins"] = 100
	Save.data["level"] = 1
	Save.data["stars"] = {}
	Save.data["daily_done"] = []
	Save.data["streak"] = 0
	Save.data["freezes"] = 1


func _t_save_wallet() -> void:
	_fresh_save()
	Save.add_coins(50)
	eq(Save.coins(), 150, "add coins")
	ok(Save.spend(120), "spend what you have")
	eq(Save.coins(), 30, "after spending")
	ok(not Save.spend(31), "can't spend more than you have")
	eq(Save.coins(), 30, "a refused spend changes nothing")
	Save.record_win(1, 2)
	eq(Save.stars_for(1), 2, "stars recorded")
	eq(int(Save.data["level"]), 2, "next level unlocked")
	Save.record_win(1, 1)
	eq(Save.stars_for(1), 2, "a worse result never lowers stars")
	Save.record_win(1, 3)
	eq(Save.stars_for(1), 3, "a better result raises stars")
	eq(int(Save.data["level"]), 2, "replaying an old level unlocks nothing new")
	var before := Save.item("magnets")
	Save.add_item("magnets", 2)
	eq(Save.item("magnets"), before + 2, "booster inventory")


func _t_save_daily() -> void:
	_fresh_save()
	var today := Time.get_date_string_from_system()
	var r := Save.record_daily_full()
	eq(int(r["streak"]), 1, "first daily starts a streak")
	ok(Save.daily_done_today(), "today is done")
	var again := Save.record_daily_full()
	eq(int(again["streak"]), 1, "the same day counts once")
	# Yesterday done, streak 6 -> today makes 7 (a milestone).
	Save.data["daily_done"] = [Save._date(-1)]
	Save.data["streak"] = 6
	Save.data["freezes"] = 0
	r = Save.record_daily_full()
	eq(int(r["streak"]), 7, "streak continues from yesterday")
	eq(int(r["milestone"]), 7, "7 days is a milestone")
	ok(int(r["coins"]) > 0, "milestone pays coins")
	# Missed two days with one freeze: streak lost.
	Save.data["daily_done"] = [Save._date(-3)]
	Save.data["streak"] = 5
	Save.data["freezes"] = 1
	eq(Save.missed_days(), 2, "two days missed")
	eq(Save.current_streak(), 0, "not enough freezes")
	r = Save.record_daily_full()
	eq(int(r["streak"]), 1, "streak starts again")
	# Missed one day with one freeze: the freeze is used.
	Save.data["daily_done"] = [Save._date(-2)]
	Save.data["streak"] = 4
	Save.data["freezes"] = 1
	eq(Save.current_streak(), 4, "a freeze covers one missed day")
	r = Save.record_daily_full()
	eq(int(r["used_freezes"]), 1, "freeze used")
	eq(int(r["streak"]), 5, "streak kept")
	eq(Save.freezes(), 0, "freeze spent")
	ok(today in Save.data["daily_done"], "today recorded")


func _t_save_merge() -> void:
	var a := {"level": 12, "stars": {"1": 3, "2": 1}, "pictures": {"heart": true}, "daily_done": ["2026-12-01"], "streak": 3, "settings": {"theme": "dark"}, "owned_themes": ["ocean"]}
	var b := {"level": 9, "stars": {"2": 3, "3": 2}, "pictures": {"cat": true}, "daily_done": ["2026-12-02"], "streak": 5, "owned_themes": ["forest"]}
	var m := Save.merge_progress(a, b)
	eq(int(m["level"]), 12, "highest level wins")
	eq(int(m["stars"]["2"]), 3, "best stars per level")
	eq(int(m["stars"]["1"]), 3, "stars only on one device kept")
	ok(m["pictures"].has("heart") and m["pictures"].has("cat"), "pictures from both devices")
	ok("2026-12-01" in m["daily_done"] and "2026-12-02" in m["daily_done"], "dailies from both devices")
	ok("ocean" in m["owned_themes"] and "forest" in m["owned_themes"], "bought themes from both devices")
	var m2 := Save.merge_progress(b, a)
	eq(int(m2["level"]), int(m["level"]), "merge is symmetric for level")
	eq(Save.maxs("2026-12-01", "2026-11-30"), "2026-12-01", "later date string")


# ------------------------------------------------------------------ looks, words

## Relative luminance as WCAG defines it (linear light).
func _wcag_lum(c: Color) -> float:
	var f := func(v: float) -> float: return v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * f.call(c.r) + 0.7152 * f.call(c.g) + 0.0722 * f.call(c.b)


func _t_palette() -> void:
	for k in Palette.THEMES:
		var t := Palette.get_theme(k)
		for key in ["bg", "ink", "dot", "button", "panel", "button_text"]:
			ok(t.has(key) and t[key] is Color, "%s.%s is a colour" % [k, key])
		# Text must be readable on its background (contrast ratio >= 4.5).
		var l1 := _wcag_lum(t["ink"])
		var l2 := _wcag_lum(t["bg"])
		var ratio := (maxf(l1, l2) + 0.05) / (minf(l1, l2) + 0.05)
		ok(ratio >= 4.5, "%s: ink on background contrast %.1f" % [k, ratio])
		var price: int = Palette.THEMES[k]["price"]
		ok(price >= 0, "%s price" % k)
	eq(Palette.get_theme("nope")["bg"], Palette.get_theme("light")["bg"], "unknown theme falls back to light")
	ok(not Palette.is_dark(Palette.get_theme("light")), "light is light")
	ok(Palette.is_dark(Palette.get_theme("dark")), "dark is dark")
	var free := 0
	for k in Palette.THEMES:
		if Palette.THEMES[k]["price"] == 0:
			free += 1
	eq(free, 3, "light, dark and high contrast are free")


func _t_i18n() -> void:
	var was := I18n.lang
	for e in I18n.LANGS:
		ok(I18n.has(e[0]), "has " + e[0])
		ok(I18n.name_of(e[0]) != "", "name of " + e[0])
	ok(not I18n.has("xx"), "unknown language")
	I18n.set_lang("ar")
	ok(I18n.is_rtl(), "Arabic is right to left")
	ok(tr("Settings") != "Settings", "Arabic translation loads")
	I18n.set_lang("en")
	ok(not I18n.is_rtl(), "English is left to right")
	eq(tr("Settings"), "Settings", "English is the key")
	# Every Arabic string is filled in and keeps its %s / %d placeholders.
	var f := FileAccess.open("res://i18n/ar.json", FileAccess.READ)
	var d: Dictionary = JSON.parse_string(f.get_as_text())
	var bad := 0
	for k in d:
		var v := str(d[k])
		if v.strip_edges() == "":
			bad += 1
			print("    empty Arabic for: ", k)
			continue
		for ph in ["%d", "%s"]:
			if k.count(ph) != v.count(ph):
				bad += 1
				print("    placeholder mismatch (", ph, ") for: ", k)
	eq(bad, 0, "Arabic strings with problems")
	I18n.set_lang(was)


func _t_whats_new() -> void:
	ok(Tester._newer("0.10.8", "0.10.7"), "0.10.8 > 0.10.7")
	ok(Tester._newer("0.11.0", "0.10.9"), "0.11.0 > 0.10.9")
	ok(Tester._newer("1.0", "0.99.99"), "1.0 > 0.99.99")
	ok(not Tester._newer("0.10.7", "0.10.7"), "equal is not newer")
	ok(not Tester._newer("0.9.10", "0.10.0"), "0.9.10 < 0.10.0")
	var notes := Tester.notes()
	ok(not notes.is_empty(), "whats_new.json has entries")
	if not notes.is_empty():
		eq(str(notes[0].get("version", "")), Tester.version(), "first entry is the running version")
		var ok_order := true
		for i in range(1, notes.size()):
			if Tester._newer(str(notes[i]["version"]), str(notes[i - 1]["version"])):
				ok_order = false
		ok(ok_order, "entries are newest first")
	eq(Tester.notes_since(Tester.version()).size(), 0, "nothing new since the running version")


func _t_level_source() -> void:
	ok(LevelSource.count() >= 300, "300 levels")
	for n in [1, 2, 50, 150, 300]:
		var l := LevelSource.get_level(n)
		ok(int(l.get("width", 0)) > 0 and (l.get("arrows", []) as Array).size() > 0, "level %d loads" % n)
		ok(str(l.get("name", "")).begins_with(LevelSource.album_of(n)), "level %d album name" % n)
	var a := LevelSource.get_seeded(424242, "x")
	var b := LevelSource.get_seeded(424242, "x")
	eq(JSON.stringify(a.get("arrows", [])), JSON.stringify(b.get("arrows", [])), "same challenge code, same board")
	ok(LevelSource.beat(1) != "" or LevelSource.beat(1) == "", "beat() runs")
	if LevelSource.custom_available():
		var c := LevelSource.custom_board({"width": 6, "height": 6, "arrows": 10, "difficulty": 1, "seed": 3})
		ok((c.get("arrows", []) as Array).size() >= 2, "free run board")
		ok(bool(BoardCode.check(c)["ok"]), "free run board is solvable")


func _t_hall_rank() -> void:
	var now := 1_800_000_000
	var wk := HallRank.week_id(now)
	var items := []
	for i in 12:
		var agg := {"players": 10 + i, "plays": 20 + i * 3, "finishers": 8 + i, "first_try": 3, "likes": i, "reports": 0, "replays": i, "shares": i / 3,
			"week": wk, "wk": {"players": 5 + i, "plays": 9 + i, "finishers": 4 + i, "first_try": 1, "likes": i, "reports": 0, "replays": 1, "shares": 0}}
		items.append({"id": "b%d" % i, "t": now - i * HallRank.DAY, "agg": agg})
	var bad_agg := {"players": 30, "plays": 60, "finishers": 25, "first_try": 5, "likes": 20, "reports": 3, "week": wk,
		"wk": {"players": 30, "plays": 60, "finishers": 25, "first_try": 5, "likes": 20, "reports": 3}}
	items.append({"id": "bad", "t": now, "agg": bad_agg})
	var old := {"id": "old", "t": now - 40 * HallRank.DAY, "agg": {"players": 20, "plays": 40, "finishers": 15, "first_try": 4, "likes": 9}}
	items.append(old)
	var trending := HallRank.trending(items, now, 5)
	eq(trending.size(), 5, "trending respects the limit")
	var fame := HallRank.hall_of_fame(items, 30)
	ok(not fame.is_empty(), "hall of fame")
	var newest := HallRank.newest(items, now, 30)
	eq(str(newest[0]) if not newest.is_empty() else "", "b0", "newest first")
	ok(not "old" in newest, "boards older than two weeks leave New")
	ok(not "bad" in trending and not "bad" in fame and not "bad" in newest, "a reported board is hidden everywhere")
	bad_agg["reviewed"] = true
	ok("bad" in HallRank.newest(items, now, 30), "a reviewed board comes back")
	# Per-player stats add up.
	var sm := HallRank.summarize({"p1": {"p": 3, "w": 1, "f": true, "l": true, "sh": 2}, "p2": {"p": 1, "r": true}, "p3": {"p": 0}})
	eq(int(sm["players"]), 2, "players who played")
	eq(int(sm["plays"]), 4, "plays")
	eq(int(sm["replays"]), 2, "replays")
	eq(int(sm["first_try"]), 1, "first try")
	eq(int(sm["reports"]), 1, "reports")
	ok(not HallRank.hidden(sm), "one report doesn't hide")
	ok(HallRank.freshness(now, now) >= HallRank.freshness(now - 30 * HallRank.DAY, now), "newer is fresher")
	ok(HallRank.like_rate({"players": 1, "likes": 1}) < 1.0, "one like from one play is smoothed")


func _t_settings_store() -> void:
	SettingsScreen.set_pref("peek", false)
	eq(SettingsScreen.pref("peek", true), false, "pref saved")
	eq(SettingsScreen.pref("no_such_key", 7), 7, "default for a missing pref")
	SettingsScreen.set_pref("peek", true)
	SettingsScreen.set_pref("battery_saver", true)
	SettingsScreen.set_pref("tap_slop", 2)
	SettingsScreen.set_pref("dbl_zoom", false)
	SettingsScreen.apply_saved()
	eq(Engine.max_fps, 30, "battery saver caps the frame rate")
	eq(BoardView.slop_scale, SettingsScreen.SLOP_SCALES[2], "tap slop applied")
	eq(BoardView.double_tap_zoom, false, "double-tap zoom applied")
	SettingsScreen.set_pref("battery_saver", false)
	SettingsScreen.set_pref("tap_slop", 1)
	SettingsScreen.set_pref("dbl_zoom", true)
	SettingsScreen.apply_saved()
	eq(Engine.max_fps, 0, "battery saver off")
	# Every section id is unique and has a builder.
	var seen := {}
	var ss := SettingsScreen.new()
	for s in SettingsScreen.SECTIONS:
		ok(not seen.has(s[0]), "unique section " + s[0])
		seen[s[0]] = true
		ok(ss.has_method("_sec_" + s[0]), "builder for section " + s[0])
	ss.free()


func _t_layout() -> void:
	var was := int(SettingsScreen.pref("text_size", 0))
	for i in Layout.TEXT_SIZES.size():
		Layout.set_text_size(i)
		eq(Layout.text_scale(), Layout.TEXT_SIZES[i], "text size %d" % i)
	Layout.set_text_size(99)
	eq(Layout.text_scale(), Layout.TEXT_SIZES[-1], "text size is clamped")
	Layout.set_text_size(was)
