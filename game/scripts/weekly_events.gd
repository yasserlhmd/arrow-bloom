class_name WeeklyEvents
extends RefCounted
## Weekly events, all driven by one calendar file (res://events.json).
##
##   stamps   a stamp card: stamps for clearing levels (more for a flawless
##            clear or the daily puzzle), rewards at fixed stamps
##   pieces   a 3x3 picture that fills in piece by piece as you clear levels
##            (Hard and Super hard levels give more pieces). Fixed order.
##   sprint   a 1-hour race against bots: clear N main-path levels before the
##            hour is up. Rivals are bots, always labelled as bots. Finishing
##            pays by place; everyone who finishes earns something.
##
## Weekly entries repeat by themselves (weeks start Monday, local time, counted
## from "epoch"; "weeks": all | even | odd; from_day..to_day, 0 = Monday).
## Dated entries run once between start and end (YYYY-MM-DD, inclusive).
##
## Rewards are stickers and hints, never coins, so stacked events cannot
## inflate the coin economy (premium-games review, Dec 2026). Boosters are
## never needed: every event counts normal clears only.
##
## Save.data["events"] = {instance id: {n, paid: {at: true}, race: {...},
##   races}}. Instance ids are "<id>-<first day>", so the next week starts
## fresh; ended instances are pruned.

const PATH := "res://events.json"
const DAY := 86400

static var _cfg: Dictionary = {}
## Tests and screenshots: pretend now is this unix time (local clock).
static var demo_now := 0


static func cfg() -> Dictionary:
	if _cfg.is_empty():
		var f := FileAccess.open(PATH, FileAccess.READ)
		if f:
			var d = JSON.parse_string(f.get_as_text())
			if d is Dictionary:
				_cfg = d
	return _cfg


static func enabled() -> bool:
	return bool(cfg().get("enabled", false))


static func _t(s: String) -> String:
	return TranslationServer.translate(s)


## Local time as a unix-like number (so day maths follows the player's clock).
static func now() -> int:
	if demo_now > 0:
		return demo_now
	var bias := int(Time.get_time_zone_from_system().get("bias", 0))
	return int(Time.get_unix_time_from_system()) + bias * 60


static func _epoch() -> int:
	return int(Time.get_unix_time_from_datetime_string(str(cfg().get("epoch", "2026-12-07"))))


static func _date(t: int) -> String:
	return Time.get_date_string_from_unix_time(t)


static func _p() -> Dictionary:
	var p = Save.data.get("events")
	if not p is Dictionary:
		p = {}
		Save.data["events"] = p
	return p


static func state(inst: String) -> Dictionary:
	var p := _p()
	if not p.get(inst) is Dictionary:
		p[inst] = {"n": 0, "paid": {}}
	var s: Dictionary = p[inst]
	if not s.get("paid") is Dictionary:
		s["paid"] = {}
	return s


# ---------------------------------------------------------------- calendar

## Every event live right now: the def plus inst (save id), start and end
## (local unix), left (seconds to the end).
static func live() -> Array:
	var out := []
	if not enabled():
		return out
	var t := now()
	var day := floori(float(t - _epoch()) / DAY)
	var week := floori(day / 7.0)
	var dow := day - week * 7
	for d in cfg().get("weekly", []):
		if not d is Dictionary or not bool(d.get("enabled", true)):
			continue
		var w := str(d.get("weeks", "all"))
		if (w == "even" and posmod(week, 2) != 0) or (w == "odd" and posmod(week, 2) != 1):
			continue
		var a := int(d.get("from_day", 0))
		var b := int(d.get("to_day", 6))
		if dow < a or dow > b:
			continue
		var start := _epoch() + (week * 7 + a) * DAY
		var e: Dictionary = d.duplicate(true)
		e["inst"] = "%s-%s" % [d["id"], _date(start)]
		e["start"] = start
		e["end"] = _epoch() + (week * 7 + b + 1) * DAY
		e["left"] = int(e["end"]) - t
		out.append(e)
	var today := _date(t)
	for d in cfg().get("dated", []):
		if not d is Dictionary or not bool(d.get("enabled", false)):
			continue
		if today < str(d.get("start", "")) or today > str(d.get("end", "9999")):
			continue
		var e: Dictionary = d.duplicate(true)
		e["inst"] = str(d["id"])
		e["start"] = int(Time.get_unix_time_from_datetime_string(str(d["start"])))
		e["end"] = int(Time.get_unix_time_from_datetime_string(str(d["end"]))) + DAY
		e["left"] = int(e["end"]) - t
		out.append(e)
	_prune(out)
	return out


static func _prune(live_now: Array) -> void:
	var keep := {}
	for e in live_now:
		keep[str(e["inst"])] = true
	var p := _p()
	for k in p.keys():
		if not keep.has(k):
			p.erase(k)


static func by_kind(kind: String) -> Dictionary:
	for e in live():
		if str(e["kind"]) == kind:
			return e
	return {}


## "2 d 5 h", "3 h 10 min" or "12 min".
static func left_text(secs: int) -> String:
	secs = maxi(0, secs)
	var d := secs / DAY
	var h := (secs % DAY) / 3600
	var m := (secs % 3600) / 60
	if d > 0:
		return _t("%d d %d h") % [d, h]
	if h > 0:
		return _t("%d h %d min") % [h, m]
	return _t("%d min") % maxi(1, m) if secs > 0 else _t("%d min") % 0


static func name_of(e: Dictionary) -> String:
	return _t(str(e.get("name", "")))


# ---------------------------------------------------------------- progress

static func progress(e: Dictionary) -> int:
	return int(state(str(e["inst"])).get("n", 0))


## How many stamps / pieces a clear is worth for this event.
static func earn_for(e: Dictionary, info: Dictionary) -> int:
	var earn: Dictionary = e.get("earn", {})
	var mode := str(info.get("mode", "level"))
	if mode == "daily":
		return int(earn.get("daily", 0))
	if mode != "level":
		return 0
	var n := 0
	if str(e["kind"]) == "pieces":
		var peak := str(info.get("peak", ""))
		n = int(earn.get(peak, earn.get("level", 1))) if peak != "" else int(earn.get("level", 1))
	else:
		n = int(earn.get("level", 1))
		if bool(info.get("flawless", false)):
			n += int(earn.get("flawless", 0))
	return n


## A board was cleared. info = {mode: "level"|"daily"|..., flawless, peak}.
## Moves every live event on, pays rewards reached and returns
## {lines: [result-card lines], stickers: [Stickers.grant results]}.
static func on_clear(info: Dictionary) -> Dictionary:
	var res := {"lines": [], "stickers": []}
	for e in live():
		match str(e["kind"]):
			"stamps", "pieces":
				_on_clear_card(e, info, res)
			"sprint":
				_on_clear_sprint(e, info, res)
	Save.save()
	return res


static func _on_clear_card(e: Dictionary, info: Dictionary, res: Dictionary) -> void:
	var add := earn_for(e, info)
	if add <= 0:
		return
	var s := state(str(e["inst"]))
	var goal := int(e.get("goal", 10))
	var before := int(s["n"])
	if before >= goal:
		return
	s["n"] = mini(goal, before + add)
	var got := int(s["n"]) - before
	res["lines"].append(_t("%s: +%d (%d/%d)") % [name_of(e), got, int(s["n"]), goal])
	for r in e.get("rewards", []):
		var at := int(r.get("at", goal))
		if int(s["n"]) >= at and not s["paid"].has(str(at)):
			s["paid"][str(at)] = true
			_pay(e, r, res, "%s:%d" % [e["inst"], at])
	Analytics.track("event_progress", {"id": e["id"], "n": s["n"]})


static func _pay(e: Dictionary, r: Dictionary, res: Dictionary, why: String) -> void:
	var n := int(r.get("stickers", 0))
	var h := int(r.get("hints", 0))
	if h > 0:
		Save.data["hints"] = int(Save.data.get("hints", 0)) + h
	var reward := reward_text(r)
	if reward != "":
		res["lines"].append(_t("%s reward: %s") % [name_of(e), reward])
	if n > 0:
		var got := Stickers.grant(n, "event:" + why)
		res["stickers"].append_array(got)
	Analytics.track("event_reward", {"id": e["id"], "why": why})


## "2 stickers and 1 hint".
static func reward_text(r: Dictionary) -> String:
	var parts := []
	var n := int(r.get("stickers", 0))
	var h := int(r.get("hints", 0))
	if n > 0:
		parts.append(_t("1 sticker") if n == 1 else _t("%d stickers") % n)
	if h > 0:
		parts.append(_t("1 hint") if h == 1 else _t("%d hints") % h)
	return _t(" and ").join(parts)


# ---------------------------------------------------------------- sprint race

static func _race(e: Dictionary) -> Dictionary:
	var s := state(str(e["inst"]))
	return s.get("race") if s.get("race") is Dictionary else {}


static func races_left(e: Dictionary) -> int:
	var s := state(str(e["inst"]))
	return int(e.get("races", 1)) - int(s.get("races", 0))


static func race_running(e: Dictionary) -> bool:
	var r := _race(e)
	if r.is_empty() or r.has("done_at") or r.has("over"):
		return false
	return now() < int(r["start"]) + int(e.get("minutes", 60)) * 60


## Starts a race. False if one is running or no races are left.
static func sprint_start(e: Dictionary) -> bool:
	if race_running(e) or races_left(e) <= 0:
		return false
	var s := state(str(e["inst"]))
	s["races"] = int(s.get("races", 0)) + 1
	var seed_v := hash(str(e["inst"]) + ":" + str(s["races"]))
	s["race"] = {"start": now(), "n": 0, "seed": seed_v}
	Analytics.track("sprint_start", {"id": e["inst"], "race": s["races"]})
	Save.save()
	return true


## The rival bots for the race: names and finish times (minutes), fixed by
## the race seed so they never change while you play.
static func bots(e: Dictionary) -> Array:
	var r := _race(e)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(r.get("seed", 1))
	var out := []
	for band in e.get("bots", [[20, 40]]):
		var fin := rng.randf_range(float(band[0]), float(band[1]))
		var name := "%s %s" % [_t(Profile.ADJECTIVES[rng.randi() % Profile.ADJECTIVES.size()]), _t(Profile.ANIMALS[rng.randi() % Profile.ANIMALS.size()])]
		if TranslationServer.get_locale().begins_with("ar"):
			var parts := name.split(" ")
			name = "%s %s" % [parts[1], parts[0]] if parts.size() == 2 else name
		out.append({"name": name, "finish": fin})
	return out


## Levels a bot has cleared after `mins` minutes.
static func bot_levels(e: Dictionary, b: Dictionary, mins: float) -> int:
	var goal := int(e.get("goal", 6))
	return mini(goal, int(floor(goal * clampf(mins / float(b["finish"]), 0.0, 1.0))))


## Where things stand: {running, over, done, mins, left, n, goal, place, bots}.
static func race_status(e: Dictionary) -> Dictionary:
	var r := _race(e)
	var goal := int(e.get("goal", 6))
	var limit := int(e.get("minutes", 60))
	var st := {"running": false, "over": false, "done": false, "n": 0, "goal": goal, "mins": 0.0,
		"left": 0, "place": 0, "bots": [], "races_left": races_left(e)}
	if r.is_empty():
		return st
	var end_t := int(r["start"]) + limit * 60
	var stop_t: int = int(r["done_at"]) if r.has("done_at") else mini(now(), end_t)
	st["mins"] = (stop_t - int(r["start"])) / 60.0
	st["n"] = int(r["n"])
	st["done"] = r.has("done_at")
	st["over"] = not st["done"] and now() >= end_t
	st["running"] = not st["done"] and not st["over"]
	st["left"] = maxi(0, end_t - now())
	st["place"] = int(r.get("place", 0))
	for b in bots(e):
		b["n"] = bot_levels(e, b, st["mins"])
		st["bots"].append(b)
	return st


static func _on_clear_sprint(e: Dictionary, info: Dictionary, res: Dictionary) -> void:
	if str(info.get("mode", "")) != "level" or not race_running(e):
		return
	var r := _race(e)
	r["n"] = int(r["n"]) + 1
	var goal := int(e.get("goal", 6))
	if int(r["n"]) < goal:
		res["lines"].append(_t("Sprint race: %d of %d levels.") % [int(r["n"]), goal])
		return
	r["done_at"] = now()
	var mins := (int(r["done_at"]) - int(r["start"])) / 60.0
	var place := 1
	for b in bots(e):
		if float(b["finish"]) < mins:
			place += 1
	r["place"] = place
	res["lines"].append(_t("Sprint race finished in place %d!") % place)
	for p in e.get("places", []):
		if int(p.get("place", 0)) == place:
			_pay(e, p, res, "%s:race%d" % [e["inst"], int(state(str(e["inst"])).get("races", 1))])
	Analytics.track("sprint_done", {"id": e["inst"], "place": place, "mins": mins})


# ---------------------------------------------------------------- home strip

## The Home reward strip entry: the event that needs the player most.
static func strip_entry(main) -> Dictionary:
	if not main._trained():
		return {}
	var evs := live()
	if evs.is_empty():
		return {}
	var pick: Dictionary = evs[0]
	var label := ""
	for e in evs:
		if str(e["kind"]) == "sprint":
			var st := race_status(e)
			if st["running"]:
				pick = e
				label = _t("Sprint race %d/%d · %s") % [st["n"], st["goal"], left_text(st["left"])]
				break
			if races_left(e) > 0 and not st["running"]:
				pick = e
				label = _t("Sprint race: start")
				break
	if label == "":
		for e in evs:
			if str(e["kind"]) != "sprint" and progress(e) < int(e.get("goal", 10)):
				pick = e
				label = "%s %d/%d" % [name_of(e), progress(e), int(e.get("goal", 10))]
				break
	if label == "":
		return {}
	return {"label": label, "icon": icon_of(pick), "color": Color(str(pick.get("color", "#FF7A3D"))),
		"badge": str(pick["kind"]) == "sprint" and not race_running(pick), "cb": func(): open(main)}


static func icon_of(e: Dictionary) -> String:
	match str(e.get("kind", "")):
		"sprint": return "flag"
		"pieces": return "album"
		_: return "star"


# ---------------------------------------------------------------- screen

## The events panel: every live event with its card, plus the sticker book.
static func open(main) -> void:
	var evs := live()
	var box := ScrollContainer.new()
	box.name = "EventsScroll"
	box.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.custom_minimum_size = Vector2(520, minf(760.0, main.size.y - 430.0))
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 14)
	box.add_child(v)
	if evs.is_empty():
		v.add_child(main._label(_t("No event right now. A new one starts every week."), 24))
	for e in evs:
		v.add_child(_event_card(main, e))
	main._panel(_t("Weekly events"), "", -1, _t("Stickers: %d of %d") % [Stickers.owned(), Stickers.total()], [
		[_t("Sticker book"), func(): Stickers.open(main, func(): open(main)), Color("#FF7A3D"), "album"],
		[_t("Close"), func(): main.overlay.visible = false, null],
	], box)


static func _event_card(main, e: Dictionary) -> Control:
	var col := Color(str(e.get("color", "#FF7A3D")))
	var pc := PanelContainer.new()
	pc.name = "Event_" + str(e["id"])
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(col, 0.12)
	sb.set_corner_radius_all(22)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 12
	sb.content_margin_bottom = 14
	pc.add_theme_stylebox_override("panel", sb)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	pc.add_child(v)
	var head: Label = main._label(name_of(e), 30)
	head.add_theme_color_override("font_color", col.darkened(0.15))
	v.add_child(head)
	var goal := int(e.get("goal", 10))
	var sub := ""
	match str(e["kind"]):
		"stamps":
			var earn: Dictionary = e.get("earn", {})
			sub = _t("Clear levels to fill the card: %d stamp each, +%d for a flawless clear, %d for the daily puzzle.") % [int(earn.get("level", 1)), int(earn.get("flawless", 0)), int(earn.get("daily", 0))]
		"pieces":
			sub = _t("Each level you clear adds a piece to the picture. Hard levels add 2, Super hard 3.")
		"sprint":
			sub = _t("Clear %d levels in %d minutes. Race 4 bots. Everyone who finishes earns stickers.") % [goal, int(e.get("minutes", 60))]
	var sl: Label = main._label(sub, 21)
	sl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(sl)
	var art := EventArt.new()
	art.ev = e
	art.ink = main._ink()
	art.font = main.ui_theme.default_font
	v.add_child(art)
	var rw := []
	if str(e["kind"]) == "sprint":
		for p in e.get("places", []):
			if int(p["place"]) <= 3:
				rw.append(_t("Place %d: %s") % [int(p["place"]), reward_text(p)])
	else:
		for r in e.get("rewards", []):
			rw.append(_t("At %d: %s") % [int(r["at"]), reward_text(r)])
	var rl: Label = main._label("\n".join(rw), 20)
	rl.add_theme_color_override("font_color", Color("#C99700"))
	v.add_child(rl)
	var ends: Label = main._label(_t("Ends in %s") % left_text(int(e["left"])), 19)
	ends.modulate.a = 0.7
	v.add_child(ends)
	if str(e["kind"]) == "sprint":
		var st := race_status(e)
		if not st["running"] and races_left(e) > 0:
			var b: Button = main._button(_t("Start race (%d left)") % races_left(e), func():
				if sprint_start(e):
					Sfx.play("unlock")
					main.overlay.visible = false
					main._home_play()
				, 26)
			b.name = "StartRace"
			main._accent_button(b, col)
			b.custom_minimum_size.y = 78
			v.add_child(b)
		elif st["running"]:
			var b: Button = main._button(_t("Play the next level"), func():
				main.overlay.visible = false
				main._home_play(), 26)
			main._accent_button(b, col)
			b.custom_minimum_size.y = 78
			v.add_child(b)
	return pc


## The picture of an event: race lanes, the 3x3 picture or the stamp card.
class EventArt extends Control:
	var ev := {}
	var ink := Color.WHITE
	var font: Font
	var t := 0.0

	func _init() -> void:
		custom_minimum_size = Vector2(0, 230)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _process(d: float) -> void:
		if not is_visible_in_tree():
			return
		t += d
		queue_redraw()

	func _text(s: String, p: Vector2, fs: int, col: Color, right := false) -> void:
		if font == null:
			return
		var w := font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(font, p - Vector2(w if right else 0.0, 0), s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)

	func _draw() -> void:
		match str(ev.get("kind", "")):
			"sprint": _draw_race()
			"pieces": _draw_pieces()
			_: _draw_stamps()

	func _draw_stamps() -> void:
		var goal := int(ev.get("goal", 10))
		var n := WeeklyEvents.progress(ev)
		var cols := 5
		var rows := int(ceil(goal / float(cols)))
		var cell := minf(size.x / cols, size.y / rows)
		var o := Vector2((size.x - cell * cols) / 2.0, (size.y - cell * rows) / 2.0)
		var col := Color(str(ev.get("color", "#E5487A")))
		var rewards := {}
		for r in ev.get("rewards", []):
			rewards[int(r["at"])] = true
		for i in goal:
			var x := i % cols
			if I18n.is_rtl():
				x = cols - 1 - x
			var c := o + Vector2((x + 0.5) * cell, (i / cols + 0.5) * cell)
			var r := cell * 0.38
			if i < n:
				draw_circle(c, r, col)
				UiKit.draw_flower(self, c, r * 0.7, Color.WHITE, 5, 1.0, 0.0)
			else:
				draw_arc(c, r, 0, TAU, 40, Color(ink, 0.25), 3.0, true)
				if rewards.has(i + 1):
					UiKit.draw_icon(self, "gift", c, r * 0.55, Color(col, 0.7), t)

	func _draw_pieces() -> void:
		var goal := int(ev.get("goal", 9))
		var n := WeeklyEvents.progress(ev)
		var side := minf(size.x, size.y)
		var cell := side / 3.0
		var o := Vector2((size.x - side) / 2.0, (size.y - side) / 2.0)
		var col := Color(str(ev.get("color", "#5B6CFF")))
		var full := Rect2(o, Vector2(side, side))
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(col, 0.18)
		sb.set_corner_radius_all(18)
		draw_style_box(sb, full)
		# The picture: one big flower on a pond, drawn whole, then every piece
		# not earned yet is covered by a tile.
		var c := full.get_center()
		draw_circle(c, side * 0.42, Color(col, 0.35))
		UiKit.draw_flower(self, c, side * 0.36, Color("#E5487A"), 6, 1.0, 0.0)
		draw_circle(c, side * 0.1, Color("#FFD24A"))
		for k in 3:
			var a := PI * 0.15 + k * PI * 0.62
			draw_circle(c + Vector2(cos(a), sin(a)) * side * 0.44, side * 0.05, Color("#22A06B"))
		var cover := col.lerp(Color.WHITE, 0.82)
		for i in mini(goal, 9):
			var x := i % 3
			var y := i / 3
			var r := Rect2(o + Vector2(x * cell, y * cell), Vector2(cell, cell)).grow(-2)
			if i >= n:
				var ps := StyleBoxFlat.new()
				ps.bg_color = cover
				ps.border_color = Color(col, 0.35)
				ps.set_border_width_all(2)
				ps.set_corner_radius_all(10)
				draw_style_box(ps, r)
				_text("?", r.get_center() + Vector2(-7, 11), int(cell * 0.3), Color(col, 0.6))
			else:
				draw_rect(r.grow(2), Color(1, 1, 1, 0.5), false, 2.0)
		if n >= goal:
			_text(TranslationServer.translate("Picture done!"), Vector2(o.x + side + 12, size.y / 2.0), 22, col.darkened(0.2))

	func _draw_race() -> void:
		var st := WeeklyEvents.race_status(ev)
		var goal := int(st["goal"])
		var col := Color(str(ev.get("color", "#FF7A3D")))
		var lanes := [{"name": TranslationServer.translate("You"), "n": int(st["n"]), "me": true}]
		for b in st["bots"]:
			lanes.append({"name": str(b["name"]) + TranslationServer.translate("  (bot)"), "n": int(b["n"]), "me": false})
		if st["bots"].is_empty():
			for i in ev.get("bots", []).size():
				lanes.append({"name": TranslationServer.translate("Bot") + " %d" % (i + 1), "n": 0, "me": false})
		var top := 30.0
		var lh := (size.y - top) / lanes.size()
		var rtl := I18n.is_rtl()
		var x0 := size.x * 0.5
		var x1 := size.x - 24.0 if not rtl else 24.0
		var status := ""
		if st["running"]:
			status = TranslationServer.translate("%s left") % WeeklyEvents.left_text(int(st["left"]))
		elif st["done"]:
			status = TranslationServer.translate("Finished in place %d") % int(st["place"])
		elif st["over"]:
			status = TranslationServer.translate("Time's up")
		else:
			status = TranslationServer.translate("Not started")
		_text(status, Vector2(4 if rtl else size.x - 4, 22), 20, col.darkened(0.2), not rtl)
		for i in lanes.size():
			var L: Dictionary = lanes[i]
			var y := top + (i + 0.5) * lh
			var name_col := col.darkened(0.2) if L["me"] else Color(ink, 0.75)
			_text(str(L["name"]), Vector2(size.x - 4 if rtl else 4, y + 7), 17 if not L["me"] else 22, name_col, rtl)
			draw_line(Vector2(x0, y), Vector2(x1, y), Color(ink, 0.12), 6.0, true)
			var k := float(L["n"]) / maxf(1.0, goal)
			draw_line(Vector2(x0, y), Vector2(lerpf(x0, x1, k), y), col if L["me"] else Color(ink, 0.35), 6.0, true)
			var head := Vector2(lerpf(x0, x1, k), y)
			draw_circle(head, 11.0 if L["me"] else 8.0, col if L["me"] else Color(ink, 0.5))
			UiKit.draw_icon(self, "flag", Vector2(x1 + (4 if not rtl else -4), y - 8), 10.0, Color(ink, 0.4))
			_text("%d" % int(L["n"]), head + Vector2(-5, -14), 16, Color(ink, 0.7))


## Text used from data (events.json names, Modes cards), so check_i18n.py sees it.
static func _i18n_keys() -> Array:
	return [_t("Stamp card"), _t("Picture pieces"), _t("Sprint race"), _t("Lantern stamp card"),
		_t("Sprint races, stamp cards and picture pieces."), _t("Collect sets of 9. Earned in play, never sold.")]
