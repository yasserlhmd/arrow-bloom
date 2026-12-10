class_name Skins
extends RefCounted
## Arrow skins (Phase A, step A6l): purely cosmetic looks for regular arrows.
##
## Readability rules (tested): skins only change the body colour and add an
## outline or a fade; heads, markers and special arrows (two-way, chain, coin,
## lock, key, hint, error) never change. Skin colours keep clear of the hues
## special arrows use, and keep at least 3:1 contrast with the board (the game
## pulls a skin toward the theme's ink when needed). In colour-blind mode only
## the outline/fade shows and the body stays the theme's ink.
##
## Ways to get one ("need"): "" free, "stars:N", "medals:N", "coins:N" (buy),
## "iap:<product>", "pass", "shards:N" (from surprise drops), "streak:N" (best play streak), "sponsor:<id>".
## Bought, IAP, sponsor and shard skins become entitlements "skin_<id>".
## Save.data["skins"] = {current, shards}

const SKINS := [
	{"id": "classic", "title": "Classic", "light": "", "dark": "", "style": "", "need": ""},
	{"id": "slate", "title": "Slate", "light": "#52525B", "dark": "#D4D4D8", "style": "", "need": ""},
	{"id": "teal", "title": "Lagoon", "light": "#0B7A85", "dark": "#67E8F9", "style": "", "need": "stars:40"},
	{"id": "magenta", "title": "Orchid", "light": "#A21CAF", "dark": "#F0ABFC", "style": "", "need": "stars:120"},
	{"id": "lime", "title": "Lime", "light": "#4D7C0F", "dark": "#D9F99D", "style": "", "need": "coins:400"},
	{"id": "pink", "title": "Bubblegum", "light": "#C0187A", "dark": "#F9A8D4", "style": "", "need": "coins:500"},
	{"id": "outline", "title": "Outline", "light": "", "dark": "", "style": "outline", "need": "medals:5"},
	{"id": "glow", "title": "Night glow", "light": "", "dark": "", "style": "glow", "need": "medals:15"},
	{"id": "aurora", "title": "Aurora", "light": "#0B7A85", "dark": "#67E8F9", "style": "fade", "need": "shards:10"},
	{"id": "pearl", "title": "Pearl", "light": "#3F3F46", "dark": "#F4F4F5", "style": "outline", "need": "pass"},
	{"id": "bloomfire", "title": "Bloomfire", "light": "", "dark": "", "style": "fade", "need": "streak:365"},
	{"id": "neon", "title": "Neon", "light": "#0B7A85", "dark": "#22D3EE", "style": "glow", "need": "iap:skin_neon"},
]

## Hues special arrows use (degrees): chain 20, coin 45, hint 158, two-way 214, lock 258, error 358.
const RESERVED_HUES := [20.0, 45.0, 158.0, 214.0, 258.0, 358.0]


static func _p() -> Dictionary:
	var p = Save.data.get("skins")
	if not p is Dictionary:
		p = {"current": "classic", "shards": 0}
		Save.data["skins"] = p
	return p


static func all() -> Array:
	var out := SKINS.duplicate()
	var c := Sponsors.pick("skin")
	if not c.is_empty():
		out.append(sponsor_skin(c))
	# A sponsor skin the player already took stays theirs.
	for k in Save.data.get("ent", {}):
		if str(k).begins_with("skin_sp_") and out.filter(func(s): return "skin_" + s["id"] == k).is_empty():
			out.append({"id": str(k).substr(5), "title": "Sponsor skin", "light": "", "dark": "", "style": "outline", "outline": "#64748B", "need": "sponsor:", "sponsored": true})
	return out


static func sponsor_skin(c: Dictionary) -> Dictionary:
	return {"id": "sp_" + str(c["id"]), "title": str(c.get("name", "Sponsor")), "light": "", "dark": "", "style": "outline",
		"outline": str(c.get("color", "#64748B")), "need": "sponsor:" + str(c["id"]), "sponsored": true, "campaign": c}


static func by_id(id: String) -> Dictionary:
	for s in all():
		if s["id"] == id:
			return s
	return SKINS[0]


static func shards() -> int:
	return int(_p().get("shards", 0))


## Surprise drops (A6k) call this.
static func add_shards(n: int) -> void:
	var p := _p()
	p["shards"] = shards() + n
	for s in SKINS:
		var need := str(s["need"])
		if need.begins_with("shards:") and shards() >= int(need.get_slice(":", 1)) and not owned(s):
			unlock(str(s["id"]), "shards")
	Save.save()


static func unlock(id: String, source := "store") -> void:
	Entitlements.grant("skin_" + id, 0, source)


static func owned(s: Dictionary) -> bool:
	var need := str(s["need"])
	if need == "" or Entitlements.has("skin_" + str(s["id"])):
		return true
	var kind := need.get_slice(":", 0)
	var n := int(need.get_slice(":", 1)) if need.contains(":") else 0
	match kind:
		"stars": return Profile.total_stars() >= n
		"medals": return Academy.medals_in(Save.data.get("academy", {})) >= n
		"pass": return Entitlements.has("pass_premium")
		"streak": return int(Save.data.get("streak_best", 0)) >= n
	return false


static func current() -> Dictionary:
	var s := by_id(str(_p().get("current", "classic")))
	return s if owned(s) else SKINS[0]


static func set_current(id: String) -> void:
	_p()["current"] = id
	Save.save()


## Buy a coin skin. Returns true when bought.
static func buy_with_coins(s: Dictionary) -> bool:
	var need := str(s["need"])
	if not need.begins_with("coins:"):
		return false
	if not Save.spend(int(need.get_slice(":", 1))):
		return false
	unlock(str(s["id"]), "coins")
	Analytics.track("skin_bought", {"skin": s["id"]})
	return true


## Sponsor skins are opt-in: the player taps "Get it free" on a labelled card.
static func take_sponsor(s: Dictionary) -> void:
	unlock(str(s["id"]), "sponsor")
	if s.has("campaign"):
		Sponsors.shown(s["campaign"], "skin")
		Sponsors.clicked(s["campaign"], "skin")


static func need_text(s: Dictionary) -> String:
	var need := str(s["need"])
	var t := func(x): return TranslationServer.translate(x)
	var kind := need.get_slice(":", 0)
	var v := need.get_slice(":", 1) if need.contains(":") else ""
	match kind:
		"stars": return t.call("%d stars") % int(v)
		"medals": return t.call("%d medals") % int(v)
		"coins": return t.call("%d coins") % int(v)
		"pass": return t.call("Season pass")
		"shards": return t.call("%d of %d skin shards") % [mini(shards(), int(v)), int(v)]
		"iap": return Balance.price_text(v)
		"sponsor": return t.call("Free from a sponsor")
	return ""


# ---------------------------------------------------------------- colours

static func _contrast(a: Color, b: Color) -> float:
	var la := a.get_luminance() + 0.05
	var lb := b.get_luminance() + 0.05
	return maxf(la, lb) / minf(la, lb)


## Body colour for a regular arrow on this board.
static func body_color(s: Dictionary, ink: Color, bg: Color, dark: bool) -> Color:
	if Palette.colorblind:
		return ink
	var hex := str(s.get("dark" if dark else "light", ""))
	if hex == "":
		return ink
	var c := Color(hex)
	var k := 0.0
	while _contrast(c.lerp(ink, k), bg) < 3.0 and k < 1.0:
		k += 0.1
	return c.lerp(ink, minf(k, 1.0))


static func hue_ok(hex: String) -> bool:
	var c := Color(hex)
	if c.s < 0.25:
		return true
	var h := c.h * 360.0
	for r in RESERVED_HUES:
		var d := absf(h - r)
		if minf(d, 360.0 - d) < 25.0:
			return false
	return true


# ---------------------------------------------------------------- picker

static func _i18n_keys() -> Array:
	var out := [TranslationServer.translate("Arrow skins"), TranslationServer.translate("Sponsor skin"), TranslationServer.translate("Get it free")]
	for s in SKINS:
		out.append(TranslationServer.translate(s["title"]))
	return out


static func open(main) -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	var sub: Label = main._label(main.tr("Only looks. Directions and special arrows always stay the same."), 20)
	sub.modulate.a = 0.7
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(sub)
	var grid := GridContainer.new()
	grid.columns = 2 if Layout.size.x < 900 else 4
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	box.add_child(grid)
	var cur := str(current()["id"])
	for s in all():
		var sk: Dictionary = s
		var cell := VBoxContainer.new()
		cell.add_theme_constant_override("separation", 4)
		var prev := Preview.new(sk, main._ink(), main.pal["bg"], Palette.is_dark(main.pal))
		prev.selected = sk["id"] == cur
		cell.add_child(prev)
		var title: String = main.tr(str(sk["title"]))
		if sk.get("sponsored", false):
			title = Sponsors.label() + " · " + title
		var l: Label = main._label(title, 18)
		cell.add_child(l)
		var have := owned(sk)
		var btn: Button
		if have:
			btn = main._button(main.tr("Use") if sk["id"] != cur else main.tr("In use"), func():
				set_current(str(sk["id"]))
				Sfx.play("click")
				main.board.queue_redraw()
				open(main), 18)
			btn.disabled = sk["id"] == cur
		elif str(sk["need"]).begins_with("coins:"):
			btn = main._button(need_text(sk), func():
				if buy_with_coins(sk):
					set_current(str(sk["id"]))
					Sfx.play("coin")
					main.board.queue_redraw()
				else:
					main._toast(main.tr("Not enough coins"))
				open(main), 18)
			main._accent_button(btn, Color("#E9B10A"))
		elif str(sk["need"]).begins_with("iap:"):
			var pid := str(sk["need"]).get_slice(":", 1)
			btn = main._button(need_text(sk), func():
				main._buy_product(pid)
				open.call_deferred(main), 18)
			main._accent_button(btn, Color("#E9B10A"))
		elif str(sk["need"]).begins_with("sponsor:"):
			btn = main._button(main.tr("Get it free"), func():
				take_sponsor(sk)
				set_current(str(sk["id"]))
				open(main), 18)
			main._accent_button(btn, UiKit.CORAL)
		else:
			btn = main._button(need_text(sk), func(): main._toast(main.tr("Unlocks at: %s") % need_text(sk)), 18)
			btn.modulate.a = 0.6
		cell.add_child(btn)
		grid.add_child(cell)
	main._panel(main.tr("Arrow skins"), "", -1, "", [[main.tr("Done"), func(): main.overlay.visible = false, UiKit.CORAL]], box)


## A small sample: two arrows in the skin on the board's colours.
class Preview extends Control:
	var skin: Dictionary
	var ink: Color
	var bg: Color
	var dark: bool
	var selected := false

	func _init(s: Dictionary, i: Color, b: Color, d: bool) -> void:
		skin = s
		ink = i
		bg = b
		dark = d
		custom_minimum_size = Vector2(220, 90)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		var sb := StyleBoxFlat.new()
		sb.bg_color = bg
		sb.set_corner_radius_all(16)
		if selected:
			sb.border_color = UiKit.CORAL
			sb.set_border_width_all(4)
		draw_style_box(sb, r)
		var col := Skins.body_color(skin, ink, bg, dark)
		var w := 12.0
		var a := [Vector2(28, 30), Vector2(118, 30), Vector2(118, 62), Vector2(134, 62)]
		Skins.draw_body(self, PackedVector2Array(a), col, w, skin, bg)
		var tip := Vector2(134, 62)
		draw_colored_polygon(PackedVector2Array([tip + Vector2(18, 0), tip + Vector2(-2, -13), tip + Vector2(-2, 13)]), col)
		Skins.draw_body(self, PackedVector2Array([Vector2(184, 70), Vector2(184, 34)]), col, w, skin, bg)
		var t2 := Vector2(184, 24)
		draw_colored_polygon(PackedVector2Array([t2 + Vector2(0, -12), t2 + Vector2(-12, 6), t2 + Vector2(12, 6)]), col)


## Draws an arrow body with the skin's style under/over the plain line.
static func draw_body(ci: CanvasItem, pts: PackedVector2Array, col: Color, width: float, s: Dictionary, bg: Color) -> void:
	var style := str(s.get("style", ""))
	if style == "outline" or style == "glow":
		# A soft halo between the body and the board, so the shape stays the same.
		var oc := Color(str(s["outline"])) if s.has("outline") else col.lerp(bg, 0.6)
		if style == "glow":
			oc = Color(col.lightened(0.3), 0.35)
			ci.draw_polyline(pts, oc, width * 2.0, true)
		else:
			var ow := width + maxf(6.0, width * 0.5)
			ci.draw_polyline(pts, Color(oc, col.a), ow, true)
			for p in pts:
				ci.draw_circle(p, ow * 0.5, Color(oc, col.a))
	if style == "fade" and pts.size() >= 2:
		var n := pts.size()
		for k in n - 1:
			var f := 0.45 + 0.55 * float(k + 1) / float(n - 1)
			ci.draw_line(pts[k], pts[k + 1], Color(col, col.a * f), width, true)
		for k in n:
			ci.draw_circle(pts[k], width * 0.5, Color(col, col.a * (0.45 + 0.55 * float(k) / float(maxi(1, n - 1)))))
		return
	ci.draw_polyline(pts, col, width, true)
	for p in pts:
		ci.draw_circle(p, width * 0.5, col)
