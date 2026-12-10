class_name BloomRush
extends RefCounted
## Bloom Rush: a daily race. Clear your next 7 new levels in a row without
## running out of hearts, within 24 hours, against 99 rivals. Everyone who
## makes it splits a coin pot.
##
## Rules (one place for all of them):
## - Join from the Home strip or the Modes screen. Free. Opens from level
##   rush.unlock_level, can be switched off in Settings > Gameplay.
## - Only NEW levels on the main path count (a level you beat before does
##   not), so easy old levels can't be farmed.
## - Running out of hearts on a counted level ends your rush at once. Coins,
##   ads and Undo can still save the board, but not the rush (fair: nothing
##   bought keeps you in a race).
## - Leaving a board, hints and boosters don't matter.
## - 24 hours from joining. After a win the next rush opens tomorrow (one
##   prize a day); after a fall or time-out you can join again right away.
## - Winners = you + every rival who also clears all 7. The pot is shared
##   evenly, clamped to rush.share_min..share_max coins.
##
## Rivals are bots for now: each one's whole run is rolled from the rush's
## seed when you join (when it clears each step, or where it falls), so
## they move along on their own clock and a reload shows the same race.
## Real players can replace them later: rivals() is the only source.
##
## Save.data["rush"] = {seed, start, step, state ("on"|"won"|"out"|"timeout"),
## won_day, coins, winners, out_at}; Save.data["rush_stats"] = {joined, won, best}.

const STEPS := 7
const RIVALS := 99
const WINDOW := 24 * 3600
const ACCENT := Color("#E5487F")
## Chance a rival survives each step (harder further in). About 14 of 99 finish.
const SURVIVE := [0.88, 0.84, 0.80, 0.76, 0.72, 0.68, 0.64]

static var now_override := -1   # tests and screenshots fix the clock
static var _cache_seed := -1
static var _cache: Array = []


static func now() -> int:
	return now_override if now_override >= 0 else int(Time.get_unix_time_from_system())


static func _d() -> Dictionary:
	var d = Save.data.get("rush")
	if not d is Dictionary:
		d = {}
		Save.data["rush"] = d
	return d


static func _stats() -> Dictionary:
	var s = Save.data.get("rush_stats")
	if not s is Dictionary:
		s = {"joined": 0, "won": 0, "best": 0}
		Save.data["rush_stats"] = s
	return s


static func _today() -> String:
	return Time.get_date_string_from_unix_time(now()) if now_override >= 0 else Time.get_date_string_from_system()


static func pot() -> int:
	return Balance.i("rush.pot", 2000)


## The Settings switch (Gameplay > Bloom Rush) and the unlock level.
static func switched_on() -> bool:
	return bool(SettingsScreen.pref("events", true))


static func unlocked() -> bool:
	return int(Save.data.get("level", 1)) >= Balance.i("rush.unlock_level", 8)


static func enabled() -> bool:
	return switched_on() and unlocked()


## "none", "on", "won", "out" or "timeout". A rush past its 24 hours
## becomes "timeout" here, the first time anyone looks.
static func status() -> String:
	var d := _d()
	var st := str(d.get("state", "none"))
	if st == "on" and now() >= int(d.get("start", 0)) + WINDOW:
		d["state"] = "timeout"
		Analytics.track("rush_timeout", {"step": int(d.get("step", 0))})
		Save.save()
		return "timeout"
	return st


static func step() -> int:
	return int(_d().get("step", 0))


static func won_today() -> bool:
	return str(_d().get("won_day", "")) == _today()


static func can_join() -> bool:
	return enabled() and status() != "on" and not won_today()


static func join() -> void:
	var d := _d()
	d.clear()
	d["seed"] = randi() % 1000000000
	d["start"] = now()
	d["step"] = 0
	d["state"] = "on"
	var s := _stats()
	s["joined"] = int(s.get("joined", 0)) + 1
	Analytics.track("rush_join", {"level": int(Save.data.get("level", 1))})
	Save.save()


static func seconds_left() -> int:
	return maxi(0, int(_d().get("start", 0)) + WINDOW - now())


static func time_text(sec: int) -> String:
	var h := sec / 3600
	var m := (sec % 3600) / 60
	if h > 0:
		return TranslationServer.translate("%dh %dm left") % [h, m]
	return TranslationServer.translate("%dm left") % maxi(1, m)


## Does a clear or a loss on this level count for the rush? Call before the
## win is saved (Save.record_win moves the level on).
static func counts(level_no: int) -> bool:
	return enabled() and status() == "on" and level_no == int(Save.data.get("level", 1))


## A counted level was cleared. Returns {line, won, coins, winners}: the line
## goes on the result card; coins are already paid when won.
static func on_level_cleared(level_no: int) -> Dictionary:
	if not counts(level_no):
		return {}
	var d := _d()
	var s := step() + 1
	d["step"] = s
	var st := _stats()
	st["best"] = maxi(int(st.get("best", 0)), s)
	Analytics.track("rush_step", {"step": s, "level": level_no})
	if s < STEPS:
		Save.save()
		var still := still_in()
		return {"line": TranslationServer.translate("Bloom Rush: %d of %d. %d of %d still in.") % [s, STEPS, still, RIVALS + 1],
			"won": false, "coins": 0}
	var w := winners()
	var c := share(w)
	d["state"] = "won"
	d["won_day"] = _today()
	d["coins"] = c
	d["winners"] = w
	st["won"] = int(st.get("won", 0)) + 1
	Analytics.track("rush_win", {"winners": w, "coins": c, "minutes": int((now() - int(d.get("start", 0))) / 60)})
	Save.add_coins(c)
	return {"line": TranslationServer.translate("You won Bloom Rush! %d winners share the pot: +%d coins.") % [w, c],
		"won": true, "coins": c, "winners": w}


## Out of hearts on a counted level: the rush ends. Returns the line for
## the lose card, or "" when no rush was at stake.
static func on_out_of_hearts(level_no: int) -> String:
	if not counts(level_no):
		return ""
	var d := _d()
	d["state"] = "out"
	d["out_at"] = step()
	Analytics.track("rush_out", {"step": step(), "level": level_no})
	Save.save()
	return TranslationServer.translate("Your Bloom Rush ended at %d of %d. Join a new one from Home.") % [step(), STEPS]


static func share(n_winners: int) -> int:
	return clampi(pot() / maxi(1, n_winners), Balance.i("rush.share_min", 60), Balance.i("rush.share_max", 500))


# ---------------------------------------------------------------- rivals

## The 99 rivals of this rush, rolled from its seed:
## {name, avatar, clears: [unix time per cleared step], fall: unix time or -1}.
static func rivals() -> Array:
	var d := _d()
	var sd := int(d.get("seed", 0))
	if sd == _cache_seed and not _cache.is_empty():
		return _cache
	_cache_seed = sd
	_cache = []
	var t0 := int(d.get("start", 0))
	for i in RIVALS:
		var rng := RandomNumberGenerator.new()
		rng.seed = hash(sd * 131 + i)
		var speed := rng.randf_range(0.5, 1.7)
		var t := 0.0
		var clears := []
		var fall := -1
		for s in STEPS:
			# The first board goes quickly for most; later ones take longer.
			t += rng.randf_range(0.08, 0.9 if s == 0 else 2.6) * 3600.0 * speed
			if t >= WINDOW:
				fall = t0 + WINDOW
				break
			if rng.randf() > SURVIVE[s]:
				fall = t0 + int(t)
				break
			clears.append(t0 + int(t))
		_cache.append({"name": _bot_name(rng), "avatar": Profile.AVATARS[rng.randi() % Profile.AVATARS.size()], "clears": clears, "fall": fall})
	return _cache


static func _bot_name(rng: RandomNumberGenerator) -> String:
	var tr := func(s): return TranslationServer.translate(s)
	if rng.randi() % 2 == 0:
		return "%s %s" % [tr.call(Profile.TITLES[rng.randi() % Profile.TITLES.size()]), tr.call(Profile.THINGS[rng.randi() % Profile.THINGS.size()])]
	var adj: String = tr.call(Profile.ADJECTIVES[rng.randi() % Profile.ADJECTIVES.size()])
	var an: String = tr.call(Profile.ANIMALS[rng.randi() % Profile.ANIMALS.size()])
	return "%s %s" % [an, adj] if TranslationServer.get_locale().begins_with("ar") else "%s %s" % [adj, an]


## Steps a rival has cleared by time t, and whether it has fallen.
static func rival_at(r: Dictionary, t: int) -> Array:
	var n := 0
	for c in r["clears"]:
		if int(c) <= t:
			n += 1
	return [n, int(r["fall"]) >= 0 and int(r["fall"]) <= t]


## Rivals still in the race now (plus you, if you are).
static func still_in() -> int:
	var t := now()
	var n := 1 if status() in ["on", "won"] else 0
	for r in rivals():
		if not rival_at(r, t)[1]:
			n += 1
	return n


## How many rivals stand on each step 0..7 right now (fallen ones left out).
static func crowd() -> Array:
	var out := []
	out.resize(STEPS + 1)
	out.fill(0)
	var t := now()
	for r in rivals():
		var a := rival_at(r, t)
		if not a[1]:
			out[a[0]] += 1
	return out


## Everyone who clears all 7: you and the rivals who finish their run.
static func winners() -> int:
	var n := 1
	for r in rivals():
		if (r["clears"] as Array).size() == STEPS:
			n += 1
	return n


## A few rivals near you (still in), for the panel: [[name, avatar, steps]].
static func near_you(k := 3) -> Array:
	var t := now()
	var me := step()
	var list := []
	for r in rivals():
		var a := rival_at(r, t)
		if not a[1]:
			list.append([r["name"], r["avatar"], a[0], absi(int(a[0]) - me)])
	list.sort_custom(func(x, y): return x[3] < y[3] if x[3] != y[3] else x[2] > y[2])
	return list.slice(0, k)


# ---------------------------------------------------------------- UI

## The Home strip entry (id "rush"): join, progress, or try again.
static func strip_entry(main) -> Dictionary:
	if not enabled() or not main._trained():
		return {}
	var st := status()
	if st == "on":
		return {"label": TranslationServer.translate("Bloom Rush %d/%d") % [step(), STEPS], "icon": "trophy", "color": ACCENT,
			"cb": func(): open(main)}
	if won_today():
		return {}
	return {"label": TranslationServer.translate("Bloom Rush"), "icon": "trophy", "color": ACCENT, "badge": true,
		"cb": func(): open(main)}


static func register() -> void:
	HomeUI.strip_provide("rush", strip_entry)


## The race panel: the track, who's still in, time left, the pot, and the
## one button that matters (Join, Play level N, or Join again).
static func open(main) -> void:
	var st := status()
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	var body := ""
	var buttons := []
	var next := mini(int(Save.data.get("level", 1)), LevelSource.count())
	var play := func():
		main.overlay.visible = false
		main._start_level(next)
	if not switched_on():
		body = main.tr("Bloom Rush is off. Switch it on in Settings, Gameplay.")
		buttons = [[main.tr("Settings"), func(): main._open_settings("gameplay"), ACCENT], [main.tr("Close"), func(): main.overlay.visible = false, null]]
	elif not unlocked():
		body = main.tr("Opens at level %d.") % Balance.i("rush.unlock_level", 8)
		buttons = [[main.tr("Close"), func(): main.overlay.visible = false, null]]
	elif st == "on":
		body = main.tr("Clear your next %d new levels in a row. Run out of hearts and you're out.") % STEPS
		box.add_child(_track(main))
		box.add_child(_facts(main, [
			[main.tr("Still in"), "%d / %d" % [still_in(), RIVALS + 1]],
			[main.tr("Time"), time_text(seconds_left())],
			[main.tr("Pot"), main._thousands(pot())]]))
		for r in near_you():
			box.add_child(_rival_row(main, r))
		var cp: Label = main._label(main.tr("The other racers are computer players until online races open."), 18)
		cp.modulate.a = 0.65
		box.add_child(cp)
		buttons = [[main.tr("Play level %d") % next, play, ACCENT, "play"], [main.tr("Close"), func(): main.overlay.visible = false, null]]
	elif st == "won" and won_today():
		var d := _d()
		body = main.tr("You won today's Bloom Rush with %d winners: +%d coins. A new race opens tomorrow.") % [int(d.get("winners", 1)), int(d.get("coins", 0))]
		box.add_child(_track(main))
		buttons = [[main.tr("Close"), func(): main.overlay.visible = false, ACCENT]]
	else:
		if st == "out":
			body = main.tr("You were out at %d of %d. A new race starts the moment you join.") % [int(_d().get("out_at", 0)), STEPS] + "\n"
		elif st == "timeout":
			body = main.tr("Time ran out at %d of %d.") % [step(), STEPS] + "\n"
		body += main.tr("Clear your next %d new levels in a row within 24 hours, without running out of hearts. %d computer players race too. Everyone who makes it shares %d coins.") % [STEPS, RIVALS, pot()]
		box.add_child(_track(main, true))
		buttons = [[main.tr("Join Bloom Rush") if st == "none" else main.tr("Join again"), func():
			join()
			Sfx.play("click")
			open(main), ACCENT, "trophy"], [main.tr("Not now"), func(): main.overlay.visible = false, null]]
	main._panel(main.tr("Bloom Rush"), body, -1, "", buttons, box)


static func _facts(main, items: Array) -> Control:
	var h := HBoxContainer.new()
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_theme_constant_override("separation", 28)
	for it in items:
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 0)
		var a: Label = main._label(it[1], 30)
		var b: Label = main._label(it[0], 20)
		a.autowrap_mode = TextServer.AUTOWRAP_OFF
		b.autowrap_mode = TextServer.AUTOWRAP_OFF
		b.modulate.a = 0.65
		v.add_child(a)
		v.add_child(b)
		h.add_child(v)
	return h


static func _rival_row(main, r: Array) -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 12)
	var av := Profile.AvatarView.new(r[1], 44)
	h.add_child(av)
	var n: Label = main._label(str(r[0]), 24)
	n.autowrap_mode = TextServer.AUTOWRAP_OFF
	n.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	n.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if I18n.is_rtl() else HORIZONTAL_ALIGNMENT_LEFT
	n.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(n)
	var k: Label = main._label("%d/%d" % [int(r[2]), STEPS], 24)
	k.autowrap_mode = TextServer.AUTOWRAP_OFF
	h.add_child(k)
	return h


static func _track(main, preview := false) -> Control:
	var t := Track.new()
	t.ink = main._ink()
	t.me = 0 if preview else step()
	t.crowd = [] if preview else crowd()
	t.avatar = Profile.avatar()
	t.done = status() == "won"
	return t


## Seven flowers on a path. Rivals' heads cluster above the step they're on,
## your avatar sits on yours; the last flower is the pot.
class Track extends Control:
	var me := 0
	var crowd: Array = []
	var avatar: Dictionary = {}
	var ink := Color.BLACK
	var done := false

	func _init() -> void:
		custom_minimum_size = Vector2(500, 130)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _x(i: int) -> float:
		var pad := 40.0
		var f := pad + (size.x - pad * 2) * float(i) / float(BloomRush.STEPS)
		return size.x - f if I18n.is_rtl() else f

	func _draw() -> void:
		var y := size.y * 0.66
		var font := get_theme_default_font()
		draw_line(Vector2(_x(0), y), Vector2(_x(BloomRush.STEPS), y), Color(ink, 0.15), 8, true)
		draw_line(Vector2(_x(0), y), Vector2(_x(me), y), BloomRush.ACCENT, 8, true)
		for i in BloomRush.STEPS + 1:
			var c := Vector2(_x(i), y)
			var reached := i <= me
			var col := BloomRush.ACCENT if reached else Color(ink, 0.25)
			if i == BloomRush.STEPS:
				# The pot: a gold coin.
				draw_circle(c, 20, UiKit.GOLD if (done or reached) else Color(UiKit.GOLD, 0.45))
				draw_arc(c, 13, 0, TAU, 24, Color(1, 1, 1, 0.7), 3, true)
			elif i > 0:
				for k in 5:
					var a := TAU * k / 5.0 - PI / 2
					draw_circle(c + Vector2(cos(a), sin(a)) * 9, 8, col)
				draw_circle(c, 6, Color.WHITE if reached else Color(ink, 0.1))
			else:
				draw_circle(c, 9, col)
			if i < crowd.size() and int(crowd[i]) > 0 and i != me:
				var n := int(crowd[i])
				var heads := mini(3, n)
				for h in heads:
					draw_circle(c + Vector2((h - (heads - 1) / 2.0) * 13, -36), 8, Color(ink, 0.35 - h * 0.07))
				if font:
					var s := str(n)
					var w := font.get_string_size(s, HORIZONTAL_ALIGNMENT_CENTER, -1, 18).x
					draw_string(font, c + Vector2(-w / 2, -54), s, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(ink, 0.6))
		# You.
		var mc := Vector2(_x(me), y - 40)
		draw_circle(mc, 24, Color.WHITE)
		draw_circle(mc, 21, Color(str(avatar.get("col", "#FF7A3D"))))
		Profile.draw_face(self, str(avatar.get("id", "smile")), mc, 17)
