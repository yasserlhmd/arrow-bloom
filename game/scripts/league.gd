class_name League
extends RefCounted
## Weekly league (premium-games comparison, Dec 2026): every week you play
## in a group of 30 players. League points come only from clearing boards in
## normal play (new levels, the daily puzzle, map treasures and gardens). At the end of the week
## the top 7 move up a league and the bottom 5 move down, from Bronze to
## Diamond. Small coin prizes for the top places.
##
## Fairness (arrow-revenue rules): points can't be bought. Hints, boosters,
## undo and peek never add points, they only skip the "no help" bonus. No
## protection from moving down is sold. Nothing is random or paid.
##
## Until the game server is live the other 29 players are computer players
## ("bots"), and the screen says so. Their scores grow during the week from a
## seed, so the same group always looks the same. Rivals is the adapter:
## BotRivals now, ServerRivals once Backend is on (see the RPC contract there).
##
## Save.data["league"] = {tier, week, seed, pts, joined, best, firsts, weeks, result, hist}

const GROUP := 30
const TIER_NAMES := ["Bronze league", "Silver league", "Gold league", "Platinum league", "Diamond league"]
const TIER_COLORS := ["#C97B3C", "#9AA6B8", "#E9B10A", "#2BB5A6", "#5B8CFF"]
const WEEK := 604800

## Tests set this to a fixed unix time; 0 = the real clock.
static var clock := 0
static var _bot_cache := {}


# ---------------------------------------------------------------- time

static func now() -> int:
	return clock if clock > 0 else int(Time.get_unix_time_from_system())


## Local time in seconds (weeks start Monday 00:00 on the player's clock).
static func _local(t: int) -> int:
	if clock > 0:
		return t
	return t + int(Time.get_time_zone_from_system().get("bias", 0)) * 60


## Week number: weeks since Monday 5 Jan 1970.
static func week_of(t: int) -> int:
	return floori(float(_local(t) - 4 * 86400) / WEEK)


static func week() -> int:
	return week_of(now())


static func week_start(w: int) -> int:
	return w * WEEK + 4 * 86400


## Hours since this week began (0..168).
static func hour_now() -> float:
	return clampf(float(_local(now()) - week_start(week())) / 3600.0, 0.0, 168.0)


static func seconds_left() -> int:
	return maxi(0, week_start(week() + 1) - _local(now()))


static func ends_text() -> String:
	var s := seconds_left()
	var h := s / 3600
	if h >= 48:
		return TranslationServer.translate("Ends in %d days") % (h / 24)
	if h >= 1:
		return TranslationServer.translate("Ends in %d hours") % h
	return TranslationServer.translate("Ends in less than an hour")


# ---------------------------------------------------------------- state

static func _d() -> Dictionary:
	var d = Save.data.get("league")
	if not d is Dictionary:
		d = {"tier": 0, "week": -1, "seed": 0, "pts": 0, "joined": 0.0, "best": 0, "firsts": 0, "weeks": 0, "result": {}, "hist": []}
		Save.data["league"] = d
	return d


static func tier() -> int:
	return clampi(int(_d().get("tier", 0)), 0, TIER_NAMES.size() - 1)


static func tier_name(t := -1) -> String:
	return TranslationServer.translate(TIER_NAMES[tier() if t < 0 else clampi(t, 0, TIER_NAMES.size() - 1)])


static func tier_color(t := -1) -> Color:
	return Color(TIER_COLORS[tier() if t < 0 else clampi(t, 0, TIER_COLORS.size() - 1)])


## In a group this week (joins with the first points of the week).
static func joined() -> bool:
	return int(_d().get("week", -1)) == week()


static func points() -> int:
	return int(_d().get("pts", 0)) if joined() else 0


static func promote_n() -> int:
	return Balance.i("league.promote", 7)


static func demote_n() -> int:
	return Balance.i("league.demote", 5)


## Ends a finished week: works out the final place, moves the player up or
## down and keeps a result card to show on Home. Safe to call any time.
static func tick() -> void:
	var d := _d()
	var w := int(d.get("week", -1))
	if w < 0 or w >= week():
		return
	var st: Array = rivals().standings(d, 168.0)
	var rank := my_rank(st)
	var t := tier()
	var pts := int(d.get("pts", 0))
	var move := 0
	if rank <= promote_n() and pts > 0 and t < TIER_NAMES.size() - 1:
		move = 1
	elif rank > GROUP - demote_n() and t > 0:
		move = -1
	var coins := prize(rank, t) if pts > 0 else 0
	d["result"] = {"week": w, "tier": t, "rank": rank, "pts": pts, "move": move, "coins": coins}
	d["tier"] = t + move
	d["best"] = maxi(int(d.get("best", 0)), t + move)
	d["weeks"] = int(d.get("weeks", 0)) + 1
	if rank == 1:
		d["firsts"] = int(d.get("firsts", 0)) + 1
	var hist: Array = d.get("hist", [])
	hist.append([w, t, rank, pts])
	while hist.size() > 12:
		hist.pop_front()
	d["hist"] = hist
	d["week"] = -1
	d["pts"] = 0
	Analytics.track("league_end", {"tier": t, "rank": rank, "pts": pts, "move": move})
	Save.save()


## Coins for a final place (balance.json "league.prize"), bigger in higher leagues.
static func prize(rank: int, t: int) -> int:
	var p: Array = Balance.list("league.prize")
	if p.is_empty():
		p = [50, 35, 25, 15, 15, 15, 15]
	if rank < 1 or rank > p.size():
		return 0
	var k := 1.0 + Balance.f("league.prize_step", 0.25) * t
	return int(round(float(p[rank - 1]) * k / 5.0)) * 5


## League points for one cleared board. Help (hints, boosters, undo, peek)
## never adds points; it only skips the "no help" bonus.
static func points_for(r: Dictionary) -> int:
	var kind := str(r.get("mode", "level"))
	if not kind in ["level", "daily", "side"]:
		return 0
	var n := Balance.i("league.points.clear", 10)
	if int(r.get("mistakes", 0)) == 0:
		n += Balance.i("league.points.no_mistakes", 5)
	if int(r.get("aids", 0)) == 0:
		n += Balance.i("league.points.no_help", 5)
	match str(r.get("peak", "")):
		"hard": n += Balance.i("league.points.hard", 5)
		"super_hard": n += Balance.i("league.points.super_hard", 10)
	if kind == "daily" and r.get("first_today", false):
		n += Balance.i("league.points.daily", 20)
	return n


## Adds points for a cleared board; joins this week's group if needed.
## Returns the points added.
static func earn(r: Dictionary) -> int:
	var n := points_for(r)
	if n <= 0:
		return 0
	tick()
	var d := _d()
	if not joined():
		d["week"] = week()
		d["seed"] = randi() % 1000000000 + 1
		d["pts"] = 0
		d["joined"] = hour_now()
		Analytics.track("league_join", {"tier": tier()})
		rivals().join(d)
	d["pts"] = int(d["pts"]) + n
	rivals().report(d, n)
	Save.save()
	return n


## The result card is waiting (week over, not seen yet).
static func result_due() -> bool:
	tick()
	return not (_d().get("result", {}) as Dictionary).is_empty()


## Takes the result: pays its coins once. Returns the result.
static func collect() -> Dictionary:
	var d := _d()
	var r: Dictionary = d.get("result", {})
	if r.is_empty():
		return {}
	if int(r.get("coins", 0)) > 0:
		Save.next_reason = "league"
		Save.next_key = "league:%d" % int(r["week"])
		Save.add_coins(int(r["coins"]))
	d["result"] = {}
	Save.save()
	return r


# ---------------------------------------------------------------- rivals

static var _rivals = null


## Where the other 29 players come from: the game server when it is live
## (Backend on and balance "league.online"), otherwise computer players.
static func rivals():
	var online: bool = Balance.i("league.online", 0) == 1 and Backend.enabled()
	if _rivals == null or (_rivals is ServerRivals) != online:
		_rivals = ServerRivals.new() if online else BotRivals.new()
	return _rivals


## Everyone in the group now: [{name, avatar, pts, you, bot}], best first.
## Ties go to the player.
static func standings(h := -1.0) -> Array:
	return rivals().standings(_d(), hour_now() if h < 0 else h)


static func my_rank(st: Array) -> int:
	for i in st.size():
		if st[i].get("you", false):
			return i + 1
	return GROUP


static func rank() -> int:
	return my_rank(standings()) if joined() else 0


static func _me(d: Dictionary) -> Dictionary:
	return {"name": Profile.display_name(), "avatar": str(Profile.avatar()["id"]), "pts": int(d.get("pts", 0)), "you": true}


static func _sorted(rows: Array) -> Array:
	rows.sort_custom(func(a, b):
		if int(a["pts"]) != int(b["pts"]):
			return int(a["pts"]) > int(b["pts"])
		return a.get("you", false) and not b.get("you", false))
	return rows


## Computer players. Each one has a play style (idle, casual, keen,
## grinder) and a week of play sessions made from the group's seed; its
## points at hour h are its weekly total times the share of sessions played
## by then. Higher leagues have busier rivals.
class BotRivals:
	const STYLES := [[0.15, 30.0], [0.55, 160.0], [0.25, 320.0], [0.05, 600.0]]   # [share, weekly points in Bronze]
	const TIER_K := [1.0, 1.3, 1.6, 1.9, 2.2]

	func join(_d: Dictionary) -> void:
		pass

	func report(_d: Dictionary, _n: int) -> void:
		pass

	func bots(seed: int, t: int) -> Array:
		var key := "%d:%d" % [seed, t]
		if League._bot_cache.has(key):
			return League._bot_cache[key]
		var out := []
		var used := {Profile.auto_name(): true}
		var free := []
		for a in Profile.AVATARS:
			if a["need"] == "" or a["need"].begins_with("stars"):
				free.append(a["id"])
		for i in League.GROUP - 1:
			var rng := RandomNumberGenerator.new()
			rng.seed = hash([seed, i])
			var roll := rng.randf()
			var style := 0
			var acc := 0.0
			for s in STYLES.size():
				acc += STYLES[s][0]
				if roll < acc:
					style = s
					break
			var nm := []
			for _try in 6:
				var kind := rng.randi() % 2
				nm = [kind, rng.randi() % (Profile.TITLES.size() if kind == 0 else Profile.ADJECTIVES.size()),
					rng.randi() % (Profile.THINGS.size() if kind == 0 else Profile.ANIMALS.size())]
				if not used.has(str(nm)):
					break
			used[str(nm)] = true
			var target: float = STYLES[style][1] * TIER_K[clampi(t, 0, TIER_K.size() - 1)] * rng.randf_range(0.7, 1.3)
			var sessions := []
			var per_day: Array = [[0, 1], [1, 2], [2, 3], [3, 4]][style]
			var skip: float = [0.6, 0.3, 0.12, 0.03][style]
			for day in 7:
				if rng.randf() < skip:
					continue
				for _k in rng.randi_range(per_day[0], per_day[1]):
					sessions.append([day * 24.0 + rng.randf_range(7.0, 23.5), rng.randf_range(0.5, 1.5)])
			var total := 0.0
			for s in sessions:
				total += s[1]
			out.append({"name": nm, "avatar": free[rng.randi() % free.size()], "target": target, "sessions": sessions, "total": total})
		League._bot_cache[key] = out
		return out

	func bot_points(b: Dictionary, h: float) -> int:
		if b["total"] <= 0.0:
			return 0
		var w := 0.0
		for s in b["sessions"]:
			if s[0] <= h:
				w += s[1]
		return int(round(b["target"] * w / b["total"] / 5.0)) * 5

	func standings(d: Dictionary, h: float) -> Array:
		var rows := [League._me(d)]
		if int(d.get("week", -1)) < 0:
			return rows
		for b in bots(int(d.get("seed", 1)), int(d.get("tier", 0))):
			rows.append({"name": Profile.name_of(b["name"][0], b["name"][1], b["name"][2]), "avatar": b["avatar"],
				"pts": bot_points(b, h), "bot": true})
		return League._sorted(rows)


## Real players through the game server (Nakama), once it is live. Until a
## server answer arrives it shows the computer players, so the screen never
## waits. RPC contract for server/modules/league.lua (not written yet):
##   league_join  {week, tier}            -> {group, members: [{id, name, avatar, pts}]}
##   league_add   {week, group, pts}      -> {pts}
##   league_board {week, group}           -> {members: [...]}
## The server owns the group, its 30 members, the scores and the week end;
## the client sends only the points of each cleared board.
class ServerRivals:
	var fallback := BotRivals.new()
	var members: Array = []
	var group := ""

	func join(d: Dictionary) -> void:
		var r: Dictionary = await Backend.call_rpc("league_join", {"week": d["week"], "tier": d.get("tier", 0)})
		group = str(r.get("group", ""))
		members = r.get("members", [])

	func report(d: Dictionary, n: int) -> void:
		if group != "":
			Backend.call_rpc("league_add", {"week": d["week"], "group": group, "pts": n})

	func refresh(d: Dictionary) -> void:
		if group == "":
			return
		var r: Dictionary = await Backend.call_rpc("league_board", {"week": d["week"], "group": group})
		if r.has("members"):
			members = r["members"]

	func standings(d: Dictionary, h: float) -> Array:
		if members.is_empty():
			return fallback.standings(d, h)
		var rows := [League._me(d)]
		for m in members:
			if str(m.get("id", "")) != Backend.user_id:
				rows.append({"name": str(m.get("name", "?")), "avatar": str(m.get("avatar", "smile")), "pts": int(m.get("pts", 0))})
		return League._sorted(rows)


# ---------------------------------------------------------------- Home strip

## Reward-strip chip: shows once you are in this week's group, or when the
## week's result is waiting.
static func strip_entry(main) -> Dictionary:
	if not main._trained():
		return {}
	if result_due():
		return {"label": TranslationServer.translate("League week over"), "icon": "trophy", "color": tier_color(), "badge": true,
			"cb": func(): show_result(main)}
	if not joined():
		return {}
	return {"label": "%s · #%d" % [tier_name(), rank()], "icon": "trophy", "color": tier_color(),
		"cb": func(): open(main)}


# ---------------------------------------------------------------- screens

## A league badge: a shield in the league colour with a bloom on it.
class Badge extends Control:
	var t := 0
	var dim := false

	func _init(tt := 0, sz := 96.0) -> void:
		t = tt
		custom_minimum_size = Vector2(sz, sz)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var c := size / 2
		var r := minf(size.x, size.y) / 2 - 2
		var col := League.tier_color(t)
		if dim:
			col = Color(col, 0.35)
		var pts := PackedVector2Array([c + Vector2(-r * 0.8, -r * 0.85), c + Vector2(r * 0.8, -r * 0.85),
			c + Vector2(r * 0.8, r * 0.05), c + Vector2(0, r * 0.95), c + Vector2(-r * 0.8, r * 0.05)])
		draw_colored_polygon(pts, col)
		var edge := pts.duplicate()
		edge.append(pts[0])
		draw_polyline(edge, Color(1, 1, 1, 0.5 if not dim else 0.2), maxf(2.0, r * 0.06), true)
		UiKit.draw_bloom(self, c + Vector2(0, -r * 0.05), r * 0.42, 1.0, Color(1, 1, 1, 0.95 if not dim else 0.4), 0.0)
		# Pips: one per league step.
		for i in t + 1:
			var x := (i - t / 2.0) * r * 0.22
			draw_circle(c + Vector2(x, r * 0.62), r * 0.07, Color(1, 1, 1, 0.9 if not dim else 0.3))


class Face extends Control:
	var id := "smile"

	func _init(a: String, sz: float) -> void:
		id = a
		custom_minimum_size = Vector2(sz, sz)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var c := size / 2
		var r := minf(size.x, size.y) / 2 - 1
		var col := Color("#FF7A3D")
		for a in Profile.AVATARS:
			if a["id"] == id:
				col = Color(a["col"])
		draw_circle(c, r, col)
		Profile.draw_face(self, id, c, r * 0.85)


static var screen: Control = null


## The full-screen league table.
static func open(main) -> void:
	tick()
	if result_due():
		show_result(main)
		return
	if screen == null or not is_instance_valid(screen):
		screen = Control.new()
		screen.name = "LeagueScreen"
		screen.set_anchors_preset(Control.PRESET_FULL_RECT)
		main.add_child(screen)
		Layout.column(screen, main.COLUMN)
	for c in screen.get_children():
		c.queue_free()
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	v.offset_left = 34
	v.offset_right = -34
	v.offset_top = 26
	v.offset_bottom = -20
	v.add_theme_constant_override("separation", 14)
	screen.add_child(v)
	var hd: Array = main._header(main.tr("Weekly league"), func(): main._show(main.home))
	v.add_child(hd[0])
	hd[1][1].text = str(Save.coins())
	main._fit_pill(hd[1])
	# Top: badge, league name, time left, your place.
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 18)
	v.add_child(top)
	top.add_child(Badge.new(tier(), 104))
	var tv := VBoxContainer.new()
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.alignment = BoxContainer.ALIGNMENT_CENTER
	tv.add_theme_constant_override("separation", 2)
	top.add_child(tv)
	var tn: Label = main._label(tier_name(), 34)
	tn.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if not I18n.is_rtl() else HORIZONTAL_ALIGNMENT_RIGHT
	tv.add_child(tn)
	var sub: Label = main._label(ends_text(), 22)
	sub.horizontal_alignment = tn.horizontal_alignment
	sub.modulate.a = 0.75
	tv.add_child(sub)
	if joined():
		var me: Label = main._label(main.tr("You: #%d · %d points") % [rank(), points()], 24)
		me.horizontal_alignment = tn.horizontal_alignment
		tv.add_child(me)
	# The ladder of leagues.
	var lad := HBoxContainer.new()
	lad.alignment = BoxContainer.ALIGNMENT_CENTER
	lad.add_theme_constant_override("separation", 10)
	v.add_child(lad)
	for i in TIER_NAMES.size():
		var b := Badge.new(i, 50 if i != tier() else 62)
		b.dim = i != tier()
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		b.tooltip_text = tier_name(i)
		lad.add_child(b)
	var how: Label = main._label(main.tr("Top %d move up, bottom %d move down. Earn points by clearing boards: no mis-taps and no help earn more.") % [promote_n(), demote_n()], 20)
	how.modulate.a = 0.8
	v.add_child(how)
	var sc := ScrollContainer.new()
	sc.name = "LeagueList"
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(sc)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 6)
	sc.add_child(list)
	var my_row: Control = null
	if not joined():
		var j: Label = main._label(main.tr("Clear a level to join this week's league."), 26)
		j.custom_minimum_size.y = 120
		list.add_child(j)
		var go: Button = main._button(main.tr("Play"), func(): main._home_play(), 30)
		main._accent_button(go, UiKit.CORAL)
		list.add_child(go)
	else:
		var st := standings()
		for i in st.size():
			if i == promote_n() and tier() < TIER_NAMES.size() - 1:
				list.add_child(_zone(main, main.tr("Move up zone ends here"), UiKit.GREEN))
			if i == GROUP - demote_n() and tier() > 0:
				list.add_child(_zone(main, main.tr("Move down zone"), Color("#E5484D")))
			var row := _row(main, i + 1, st[i])
			list.add_child(row)
			if st[i].get("you", false):
				my_row = row
	var note: Label = main._label(main.tr("Practice league: the other players are computer players until online leagues open."), 18)
	note.modulate.a = 0.6
	v.add_child(note)
	v.add_child(HomeUI.tab_bar(main, "modes"))
	main._show(screen)
	if my_row:
		_scroll_to(main, sc, my_row)


## Centres your row in the list once the layout has settled.
static func _scroll_to(main, sc: ScrollContainer, row: Control) -> void:
	for _i in 3:
		await main.get_tree().process_frame
	if is_instance_valid(row) and is_instance_valid(sc):
		sc.scroll_vertical = maxi(0, int(row.position.y - (sc.size.y - row.size.y) / 2.0))


static func _zone(main, text: String, col: Color) -> Control:
	var l: Label = main._label(text, 18)
	l.add_theme_color_override("font_color", col)
	return l


static func _row(main, n: int, e: Dictionary) -> Control:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	var you: bool = e.get("you", false)
	sb.bg_color = Color(tier_color(), 0.28) if you else Color(main._ink(), 0.05)
	if you:
		sb.border_color = tier_color()
		sb.set_border_width_all(3)
	sb.set_corner_radius_all(16)
	sb.content_margin_left = 14
	sb.content_margin_right = 14
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	p.add_theme_stylebox_override("panel", sb)
	if you:
		p.name = "LeagueMe"
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	p.add_child(row)
	var rk: Label = main._label(str(n), 24)
	rk.custom_minimum_size.x = 46
	if n <= promote_n() and tier() < TIER_NAMES.size() - 1:
		rk.add_theme_color_override("font_color", UiKit.GREEN)
	elif n > GROUP - demote_n() and tier() > 0:
		rk.add_theme_color_override("font_color", Color("#E5484D"))
	row.add_child(rk)
	var f := Face.new(str(e.get("avatar", "smile")), 48)
	f.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(f)
	var nm: Label = main._label(str(e["name"]) + (main.tr(" (you)") if you else ""), 24)
	nm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nm.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if not I18n.is_rtl() else HORIZONTAL_ALIGNMENT_RIGHT
	nm.autowrap_mode = TextServer.AUTOWRAP_OFF
	nm.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	nm.clip_text = true
	row.add_child(nm)
	var pt: Label = main._label(str(int(e["pts"])), 24)
	pt.custom_minimum_size.x = 70
	row.add_child(pt)
	return p


## The end-of-week card: your place, moving up/down, and the coin prize.
static func show_result(main) -> void:
	var r: Dictionary = _d().get("result", {})
	if r.is_empty():
		return
	var t := int(r["tier"])
	var nt := t + int(r["move"])
	var title: String = main.tr("League week over")
	var body: String = main.tr("You finished #%d in the %s with %d points.") % [int(r["rank"]), tier_name(t), int(r["pts"])]
	match int(r["move"]):
		1:
			title = main.tr("Moving up!")
			body += "\n" + main.tr("Next week you play in the %s.") % tier_name(nt)
		-1:
			body += "\n" + main.tr("Next week you play in the %s. Climb back up!") % tier_name(nt)
		_:
			body += "\n" + (main.tr("You stay at the top!") if t == TIER_NAMES.size() - 1 and int(r["rank"]) <= promote_n() else main.tr("You stay in this league next week."))
	var box := HBoxContainer.new()
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 22)
	if nt != t:
		var a := Badge.new(t, 90)
		a.dim = true
		box.add_child(a)
		var arrow := UiKit.Icon.new("play", League.tier_color(nt), 40)
		arrow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		box.add_child(arrow)
	box.add_child(Badge.new(nt, 130))
	var coins := int(r.get("coins", 0))
	var label: String = main.tr("Collect +%d coins") % coins if coins > 0 else main.tr("OK")
	main._panel(title, body, -1, "", [[label, func():
		var got := collect()
		if int(got.get("coins", 0)) > 0:
			Sfx.play("coin")
			main._toast("+%d" % int(got["coins"]))
		main.overlay.visible = false
		main._refresh_home(), tier_color(nt)]], box)
	Sfx.play("win", 1.0, -6.0, 0.0)
