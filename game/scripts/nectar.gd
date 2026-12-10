class_name Nectar
extends RefCounted
## The idle bloom garden (premium-games gap #3, Yaser approved 2026-12-09).
##
## Bees make nectar from your Home garden while you are away. It fills a jar
## at a steady rate per hour until the jar is full (8 hours at the start).
## You collect it on the welcome card or by tapping the garden on Home, and
## spend it on garden decorations and a bigger hive that holds more hours.
##
## Fairness (kids play this):
##  - Nectar is its own soft resource. It never turns into coins, hints or
##    boosters, it cannot be bought, and no video or offer speeds it up.
##  - Nothing is ever taken away. A full jar just stops filling; collect it
##    when you like. Turning the device clock back loses nothing, and moving
##    it forward gives no more than one full jar.
##  - Every decoration adds one bee (+1 nectar an hour) and shows in the
##    garden. Prices are printed before you buy; buying is the tap on the price.
##
## Numbers live in balance.json ("garden"). Save.data["garden"] =
## {nectar, since (unix time the jar was last emptied), hive (0..), decor [ids], total}.

const KEY := "garden"
const DECOR_COLORS := {
	"mushrooms": Color("#E5484D"),
	"butterflies": Color("#8B5CF6"),
	"birdbath": Color("#0EA5E9"),
	"lanterns": Color("#FF7A3D"),
	"pond": Color("#22A06B"),
	"rainbow": Color("#E9B10A"),
}
const AMBER := Color("#F59E0B")
const HONEY := Color("#FCD34D")


# ---------------------------------------------------------------- numbers

static func base_rate() -> int:
	return maxi(1, Balance.i("garden.rate_per_hour", 6))


static func decor_bonus() -> int:
	return Balance.i("garden.decor_rate", 1)


static func hive_table() -> Array:
	var t := Balance.list("garden.hive")
	return t if not t.is_empty() else [{"hours": 8, "cost": 0}, {"hours": 10, "cost": 120}, {"hours": 12, "cost": 300}]


static func decor_table() -> Array:
	var t := Balance.list("garden.decor")
	if not t.is_empty():
		return t
	return [{"id": "mushrooms", "cost": 30}, {"id": "butterflies", "cost": 60}, {"id": "birdbath", "cost": 100},
		{"id": "lanterns", "cost": 150}, {"id": "pond", "cost": 220}, {"id": "rainbow", "cost": 320}]


static func decor_name(id: String) -> String:
	match id:
		"mushrooms": return TranslationServer.translate("Mushrooms")
		"butterflies": return TranslationServer.translate("Butterflies")
		"birdbath": return TranslationServer.translate("Bird bath")
		"lanterns": return TranslationServer.translate("Lanterns")
		"pond": return TranslationServer.translate("Lily pond")
		"rainbow": return TranslationServer.translate("Rainbow arch")
	return id


# ---------------------------------------------------------------- state

static func now_s() -> int:
	return int(Time.get_unix_time_from_system())


static func state() -> Dictionary:
	var g = Save.data.get(KEY)
	if not g is Dictionary:
		g = {}
		Save.data[KEY] = g
	for k in ["nectar", "since", "hive", "total"]:
		if not g.has(k):
			g[k] = 0
	if not g.get("decor") is Array:
		g["decor"] = []
	return g


## The garden works once training is done (the Home garden shows then too).
static func unlocked() -> bool:
	return bool(Save.data.get("trained", false)) or int(Save.data.get("level", 1)) > 1


## Starts the jar the first time the garden is seen. A new garden starts
## with one hour of nectar so there is something to collect right away.
static func ensure_started(now := -1) -> void:
	if now < 0:
		now = now_s()
	var g := state()
	if int(g["since"]) <= 0 and unlocked():
		g["since"] = now - 3600
		Save.save()


static func balance() -> int:
	return int(state()["nectar"])


static func hive_level() -> int:
	return clampi(int(state()["hive"]), 0, hive_table().size() - 1)


static func cap_hours() -> int:
	return int(hive_table()[hive_level()].get("hours", 8))


static func owned() -> Array:
	return state()["decor"]


static func owns(id: String) -> bool:
	return id in owned()


## Nectar made per hour: the bees of the garden plus one per decoration.
static func rate() -> int:
	return base_rate() + decor_bonus() * owned().size()


## How much a full jar holds right now.
static func capacity() -> int:
	return rate() * cap_hours()


## Seconds of filling counted so far (clock moved back = 0; never more than the jar).
static func _elapsed(now: int) -> int:
	var since := int(state()["since"])
	if since <= 0:
		return 0
	return clampi(now - since, 0, cap_hours() * 3600)


## Nectar waiting in the jar.
static func pending(now := -1) -> int:
	if now < 0:
		now = now_s()
	return int(floor(_elapsed(now) * rate() / 3600.0))


static func full(now := -1) -> bool:
	if now < 0:
		now = now_s()
	return int(state()["since"]) > 0 and _elapsed(now) >= cap_hours() * 3600


## 0..1 how full the jar is.
static func fill(now := -1) -> float:
	if now < 0:
		now = now_s()
	return clampf(_elapsed(now) / float(cap_hours() * 3600), 0.0, 1.0)


## Seconds until the jar is full (0 when full).
static func full_in(now := -1) -> int:
	if now < 0:
		now = now_s()
	if int(state()["since"]) <= 0:
		return cap_hours() * 3600
	return maxi(0, cap_hours() * 3600 - _elapsed(now))


## Empties the jar into the player's nectar. Returns how much was added.
## Part of an unfinished drop keeps filling (the clock only moves on by the
## time the collected drops took), unless the jar was full.
static func collect(now := -1) -> int:
	if now < 0:
		now = now_s()
	var g := state()
	if int(g["since"]) <= 0:
		ensure_started(now)
		return 0
	if now < int(g["since"]):
		# The clock went back: start counting again from now, lose nothing.
		g["since"] = now
		Save.save()
		return 0
	var n := pending(now)
	if full(now):
		g["since"] = now
	elif n > 0:
		g["since"] = int(g["since"]) + int(ceil(n * 3600.0 / rate()))
	if n <= 0:
		return 0
	g["nectar"] = int(g["nectar"]) + n
	g["total"] = int(g["total"]) + n
	Save.save()
	Analytics.track("garden_collect", {"n": n, "rate": rate(), "hours": cap_hours()})
	return n


static func _spend(n: int) -> bool:
	var g := state()
	if int(g["nectar"]) < n:
		return false
	g["nectar"] = int(g["nectar"]) - n
	return true


static func decor_cost(id: String) -> int:
	for d in decor_table():
		if str(d.get("id", "")) == id:
			return int(d.get("cost", 0))
	return -1


## Buys a decoration. The jar is emptied first, so the new bee only counts
## from now on.
static func buy(id: String, now := -1) -> bool:
	var cost := decor_cost(id)
	if cost < 0 or owns(id):
		return false
	collect(now)
	if not _spend(cost):
		return false
	owned().append(id)
	Save.save()
	Analytics.track("garden_buy", {"id": id, "cost": cost})
	return true


## The next hive size, {hours, cost}, or {} when the hive is at full size.
static func hive_next() -> Dictionary:
	var lv := hive_level()
	var t := hive_table()
	return t[lv + 1] if lv + 1 < t.size() else {}


static func upgrade_hive(now := -1) -> bool:
	var nx := hive_next()
	if nx.is_empty():
		return false
	collect(now)
	if not _spend(int(nx.get("cost", 0))):
		return false
	state()["hive"] = hive_level() + 1
	Save.save()
	Analytics.track("garden_hive", {"level": hive_level(), "hours": cap_hours()})
	return true


## "3 h 20 min" / "45 min".
static func duration_text(s: int) -> String:
	var m := int(ceil(s / 60.0))
	if m >= 60:
		var h := m / 60
		var r := m % 60
		if r == 0:
			return TranslationServer.translate("%d h") % h
		return TranslationServer.translate("%d h %d min") % [h, r]
	return TranslationServer.translate("%d min") % maxi(1, m)


# ---------------------------------------------------------------- drawing

## A drop of nectar (the currency icon): amber with a shine.
static func draw_drop(ci: CanvasItem, c: Vector2, r: float) -> void:
	if not (r >= 0.5):   # nothing to draw (also NaN); a zero size makes degenerate polygons
		return
	var pts := PackedVector2Array()
	for i in 25:
		var a := PI * i / 24.0
		pts.append(c + Vector2(cos(a) * r * 0.62, r * 0.25 + sin(a) * r * 0.62))
	pts.append(c + Vector2(0, -r * 0.95))
	UiKit.poly(ci, pts, AMBER)
	ci.draw_circle(c + Vector2(0, r * 0.25), r * 0.45, HONEY)
	ci.draw_circle(c + Vector2(-r * 0.2, r * 0.12), r * 0.13, Color(1, 1, 1, 0.8))


## The hive: a stacked dome, bigger bands per size, honey showing how full
## the jar is, and bees flying round (still when calm).
static func draw_hive(ci: CanvasItem, c: Vector2, r: float, level: int, fill_: float, t: float, calm := false) -> void:
	if not (r >= 0.5):   # nothing to draw (also NaN); a zero size makes degenerate polygons
		return
	var bands := 3 + level
	var bh := r * 1.5 / bands
	var base_y := c.y + r * 0.75
	for i in bands:
		var k := float(i) / bands
		var hw := r * (0.95 - 0.55 * k * k)
		var y := base_y - (i + 0.5) * bh
		var col := Color("#E9B10A").lerp(Color("#FFD24A"), k * 0.6)
		var rect := Rect2(Vector2(c.x - hw, y - bh * 0.55), Vector2(hw * 2, bh * 1.1))
		var sb := StyleBoxFlat.new()
		sb.bg_color = col
		sb.set_corner_radius_all(int(bh * 0.55))
		sb.anti_aliasing = true
		ci.draw_style_box(sb, rect)
	# The door, glowing with honey as the jar fills.
	var door := Color("#5B3A0A").lerp(AMBER, clampf(fill_, 0.0, 1.0))
	ci.draw_circle(Vector2(c.x, base_y - bh * 0.55), r * 0.2, door)
	# Bees.
	var n := 2 + level
	for i in n:
		var a := t * 1.6 + i * TAU / n if not calm else i * TAU / n + 0.6
		var p := c + Vector2(cos(a) * r * 1.05, sin(a) * r * 0.55 - r * 0.25)
		draw_bee(ci, p, r * 0.16, a)


static func draw_bee(ci: CanvasItem, p: Vector2, s: float, a: float) -> void:
	if not (s >= 0.5):   # nothing to draw (also NaN); a zero size makes degenerate polygons
		return
	ci.draw_circle(p + Vector2(-s * 0.3, -s * 0.7), s * 0.6, Color(1, 1, 1, 0.75))
	ci.draw_circle(p + Vector2(s * 0.3, -s * 0.7), s * 0.6, Color(1, 1, 1, 0.75))
	ci.draw_circle(p, s, Color("#FFD24A"))
	ci.draw_line(p + Vector2(-s * 0.15, -s * 0.9), p + Vector2(-s * 0.15, s * 0.9), Color("#3B2A05"), maxf(1.0, s * 0.35))
	ci.draw_circle(p + Vector2(s * 0.85 * (1.0 if cos(a) >= 0.0 else -1.0), 0), s * 0.35, Color("#3B2A05"))


## One decoration, standing on the ground at c (c = its base centre), r tall.
static func draw_decor(ci: CanvasItem, id: String, c: Vector2, r: float, t: float, calm := false) -> void:
	if not (r >= 0.5):   # nothing to draw (also NaN); a zero size makes degenerate polygons
		return
	var sway := 0.0 if calm else sin(t * 2.0 + c.x * 0.05)
	match id:
		"mushrooms":
			for m in [[-0.35, 0.75, Color("#E5484D")], [0.4, 0.5, Color("#FF7A3D")]]:
				var x: float = c.x + r * float(m[0])
				var h: float = r * float(m[1])
				ci.draw_rect(Rect2(Vector2(x - r * 0.07, c.y - h), Vector2(r * 0.14, h)), Color("#FFF3E0"))
				var cap := PackedVector2Array()
				for i in 17:
					var a := PI + PI * i / 16.0
					cap.append(Vector2(x, c.y - h) + Vector2(cos(a) * r * 0.3 * float(m[1]) / 0.6, sin(a) * r * 0.22))
				UiKit.poly(ci, cap, m[2])
				ci.draw_circle(Vector2(x - r * 0.08, c.y - h - r * 0.1), r * 0.05, Color.WHITE)
				ci.draw_circle(Vector2(x + r * 0.1, c.y - h - r * 0.06), r * 0.04, Color.WHITE)
		"butterflies":
			for k in 2:
				var p := c + Vector2((k - 0.5) * r * 0.8, -r * (0.55 + 0.25 * k) + sway * r * 0.08)
				var flap := 0.6 + 0.4 * absf(sin(t * 6.0 + k)) if not calm else 1.0
				var col: Color = [Color("#8B5CF6"), Color("#EC4899")][k]
				for sx in [-1.0, 1.0]:
					ci.draw_circle(p + Vector2(sx * r * 0.13 * flap, -r * 0.06), r * 0.13 * flap, col)
					ci.draw_circle(p + Vector2(sx * r * 0.1 * flap, r * 0.08), r * 0.08 * flap, col.lightened(0.3))
				ci.draw_line(p + Vector2(0, -r * 0.12), p + Vector2(0, r * 0.12), Color("#3B2A05"), maxf(1.0, r * 0.04))
		"birdbath":
			ci.draw_rect(Rect2(Vector2(c.x - r * 0.08, c.y - r * 0.55), Vector2(r * 0.16, r * 0.55)), Color("#CBD5E1"))
			ci.draw_rect(Rect2(Vector2(c.x - r * 0.25, c.y - r * 0.08), Vector2(r * 0.5, r * 0.08)), Color("#94A3B8"))
			var bowl := PackedVector2Array()
			for i in 17:
				var a := PI * i / 16.0
				bowl.append(Vector2(c.x, c.y - r * 0.62) + Vector2(cos(a) * r * 0.42, sin(a) * r * 0.16))
			UiKit.poly(ci, bowl, Color("#CBD5E1"))
			ci.draw_line(Vector2(c.x - r * 0.42, c.y - r * 0.62), Vector2(c.x + r * 0.42, c.y - r * 0.62), Color("#38BDF8"), maxf(2.0, r * 0.08))
			# A little bird on the rim.
			var b := Vector2(c.x + r * 0.28, c.y - r * 0.78 + (0.0 if calm else absf(sin(t * 3.0)) * -r * 0.04))
			ci.draw_circle(b, r * 0.11, Color("#0EA5E9"))
			ci.draw_circle(b + Vector2(r * 0.08, -r * 0.08), r * 0.07, Color("#0EA5E9"))
			UiKit.poly(ci, PackedVector2Array([b + Vector2(r * 0.14, -r * 0.1), b + Vector2(r * 0.22, -r * 0.07), b + Vector2(r * 0.14, -r * 0.04)]), Color("#F59E0B"))
		"lanterns":
			ci.draw_line(Vector2(c.x - r * 0.45, c.y - r * 0.9), Vector2(c.x + r * 0.45, c.y - r * 0.8), Color("#7C5A3A"), maxf(1.5, r * 0.04))
			for k in 3:
				var x := c.x + (k - 1) * r * 0.36
				var y := c.y - r * (0.88 - 0.05 * k) + r * 0.2
				var glow := 0.75 + 0.25 * sin(t * 2.5 + k) if not calm else 1.0
				ci.draw_circle(Vector2(x, y), r * 0.2, Color(1.0, 0.78, 0.3, 0.25 * glow))
				ci.draw_rect(Rect2(Vector2(x - r * 0.09, y - r * 0.12), Vector2(r * 0.18, r * 0.24)), Color("#FF7A3D").lerp(Color("#FFD24A"), 0.4 * glow))
			ci.draw_rect(Rect2(Vector2(c.x - r * 0.5, c.y - r * 0.95), Vector2(r * 0.06, r * 0.95)), Color("#7C5A3A"))
			ci.draw_rect(Rect2(Vector2(c.x + r * 0.44, c.y - r * 0.85), Vector2(r * 0.06, r * 0.85)), Color("#7C5A3A"))
		"pond":
			var pond := PackedVector2Array()
			for i in 33:
				var a := TAU * i / 32.0
				pond.append(Vector2(c.x, c.y - r * 0.14) + Vector2(cos(a) * r * 0.62, sin(a) * r * 0.16))
			UiKit.poly(ci, pond, Color("#38BDF8"))
			ci.draw_circle(Vector2(c.x - r * 0.2, c.y - r * 0.15), r * 0.12, Color("#22A06B"))
			UiKit.draw_flower(ci, Vector2(c.x + r * 0.22, c.y - r * 0.2), r * 0.14, Color("#F9A8D4"), 5)
		"rainbow":
			var cols := [Color("#E5484D"), Color("#FF7A3D"), Color("#FFD24A"), Color("#22A06B"), Color("#0EA5E9"), Color("#8B5CF6")]
			var w := r * 0.07
			for i in cols.size():
				ci.draw_arc(Vector2(c.x, c.y), r * 0.7 - i * w, PI, TAU, 28, cols[i], w + 0.5, true)
		_:
			UiKit.draw_flower(ci, c - Vector2(0, r * 0.4), r * 0.3, Color.WHITE, 5)


# ---------------------------------------------------------------- the garden sheet

## Bottom sheet opened by tapping the Home garden: the jar, Collect, the hive
## and the decorations to buy.
static func open_sheet(main) -> void:
	ensure_started()
	var ov: Control = main.overlay
	for c in ov.get_children():
		ov.remove_child(c)
		c.queue_free()
	ov.visible = true
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	ov.add_child(dim)
	var close_sheet := func():
		ov.visible = false
		if is_instance_valid(main) and main.has_method("_refresh_home"):
			main._refresh_home()
	dim.gui_input.connect(func(ev):
		if ev is InputEventMouseButton and ev.pressed:
			close_sheet.call())
	var sheet := PanelContainer.new()
	sheet.name = "GardenSheet"
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(main.pal["panel"])
	sb.corner_radius_top_left = 36
	sb.corner_radius_top_right = 36
	sb.set_content_margin_all(28)
	sb.content_margin_bottom = 36
	sheet.add_theme_stylebox_override("panel", sb)
	sheet.mouse_filter = Control.MOUSE_FILTER_STOP
	ov.add_child(sheet)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	sheet.add_child(v)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	v.add_child(head)
	var title: Label = main._label(TranslationServer.translate("Your garden"), 38)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var bal := PanelContainer.new()
	var bsb := StyleBoxFlat.new()
	bsb.bg_color = Color(AMBER, 0.16)
	bsb.set_corner_radius_all(32)
	bsb.content_margin_left = 14
	bsb.content_margin_right = 20
	bal.add_theme_stylebox_override("panel", bsb)
	bal.name = "NectarPill"
	head.add_child(bal)
	var bh := HBoxContainer.new()
	bh.add_theme_constant_override("separation", 6)
	bal.add_child(bh)
	var drop := Art.new("drop")
	drop.custom_minimum_size = Vector2(40, 56)
	bh.add_child(drop)
	var bl: Label = main._label(str(balance()), 28)
	bl.autowrap_mode = TextServer.AUTOWRAP_OFF
	bh.add_child(bl)
	var close: Button = main._button("", close_sheet, 24)
	close.custom_minimum_size = Vector2(64, 64)
	close.tooltip_text = TranslationServer.translate("Close")
	var ci := UiKit.Icon.new("close", main.pal["button_text"], 30)
	close.add_child(ci)
	UiKit.center_in_parent(ci)
	head.add_child(close)

	var about: Label = main._label(TranslationServer.translate("Bees make nectar from your flowers while you're away. Spend it on your garden."), 22)
	about.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	about.modulate.a = 0.75
	v.add_child(about)

	# The jar: hive art, how much is ready, Collect.
	var jar := PanelContainer.new()
	var jsb := StyleBoxFlat.new()
	jsb.bg_color = Color(AMBER, 0.12)
	jsb.set_corner_radius_all(26)
	jsb.set_content_margin_all(14)
	jar.add_theme_stylebox_override("panel", jsb)
	v.add_child(jar)
	var jh := HBoxContainer.new()
	jh.add_theme_constant_override("separation", 14)
	jar.add_child(jh)
	var hive := Art.new("hive")
	hive.custom_minimum_size = Vector2(120, 120)
	jh.add_child(hive)
	var jv := VBoxContainer.new()
	jv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	jv.alignment = BoxContainer.ALIGNMENT_CENTER
	jh.add_child(jv)
	var p := pending()
	var jt: Label = main._label("", 30)
	jt.name = "JarTitle"
	jt.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	jt.text = TranslationServer.translate("Jar full: %d nectar") % p if full() else TranslationServer.translate("%d nectar ready") % p
	jv.add_child(jt)
	var js: Label = main._label("", 20)
	js.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	js.modulate.a = 0.7
	var rate_txt := TranslationServer.translate("+%d an hour") % rate()
	if full():
		js.text = rate_txt + "  ·  " + TranslationServer.translate("Collect so it can fill again")
	else:
		js.text = rate_txt + "  ·  " + TranslationServer.translate("Full in %s") % duration_text(full_in())
	jv.add_child(js)
	var col: Button = main._button(TranslationServer.translate("Collect"), func():
		var n := collect()
		if n > 0:
			Sfx.play("coin", 1.2)
			Sfx.buzz(12, 0.3)
			main._toast(TranslationServer.translate("+%d nectar") % n)
		open_sheet(main), 26)
	col.name = "Collect"
	col.custom_minimum_size = Vector2(170, 76)
	col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	col.disabled = p <= 0
	main._accent_button(col, AMBER.darkened(0.1))
	jh.add_child(col)

	# The hive: holds more hours.
	v.add_child(_section(main, TranslationServer.translate("Hive")))
	var hrow := HBoxContainer.new()
	hrow.add_theme_constant_override("separation", 14)
	v.add_child(hrow)
	var hl: Label = main._label(TranslationServer.translate("Your hive holds %d hours of nectar.") % cap_hours(), 24)
	hl.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	hl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hrow.add_child(hl)
	var nx := hive_next()
	if nx.is_empty():
		var done: Label = main._label(TranslationServer.translate("Biggest hive"), 22)
		done.modulate.a = 0.7
		hrow.add_child(done)
	else:
		hl.text += "\n" + TranslationServer.translate("Bigger hive: %d hours") % int(nx["hours"])
		var hb: Button = _price_button(main, "", int(nx["cost"]), func():
			if upgrade_hive():
				Sfx.play("bloom", 1.1, -4.0)
				main._toast(TranslationServer.translate("Bigger hive: holds %d hours") % cap_hours())
			open_sheet(main))
		hb.name = "HiveUp"
		hrow.add_child(hb)

	# Decorations: each adds a bee and shows in the garden.
	v.add_child(_section(main, TranslationServer.translate("Decorations: each one adds a bee (+%d an hour)") % decor_bonus()))
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 12)
	v.add_child(grid)
	for d in decor_table():
		var id := str(d.get("id", ""))
		var tile := PanelContainer.new()
		tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var tsb := StyleBoxFlat.new()
		tsb.bg_color = Color(main._ink(), 0.06)
		tsb.set_corner_radius_all(22)
		tsb.set_content_margin_all(10)
		tile.add_theme_stylebox_override("panel", tsb)
		grid.add_child(tile)
		var tv := VBoxContainer.new()
		tv.add_theme_constant_override("separation", 4)
		tile.add_child(tv)
		var art := Art.new("decor:" + id)
		art.custom_minimum_size = Vector2(0, 84)
		tv.add_child(art)
		var nm: Label = main._label(decor_name(id), 20)
		nm.autowrap_mode = TextServer.AUTOWRAP_OFF
		nm.clip_text = true
		tv.add_child(nm)
		if owns(id):
			var have: Label = main._label(TranslationServer.translate("In your garden"), 18)
			have.add_theme_color_override("font_color", UiKit.GREEN)
			have.custom_minimum_size.y = 60
			have.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			tv.add_child(have)
		else:
			var b := _price_button(main, "", int(d.get("cost", 0)), func():
				if buy(id):
					Sfx.play("bloom", 1.2, -4.0)
					Sfx.buzz(14, 0.4)
					main._toast(TranslationServer.translate("%s added to your garden") % decor_name(id))
				open_sheet(main))
			b.name = "Buy_" + id
			tv.add_child(b)

	var fair: Label = main._label(TranslationServer.translate("Nectar is just for your garden. It can't be bought and never turns into coins."), 18)
	fair.modulate.a = 0.55
	v.add_child(fair)

	for l in sheet.find_children("*", "Label", true, false):
		l.add_theme_color_override("font_color", main._ink())

	# Bottom sheet in the centred column. Wrapped text only knows its height
	# once it has a width, so lay out at full width first, then shrink to fit.
	sheet.scale = Vector2.ONE
	sheet.modulate.a = 0.0
	var fit := func():
		var tree: SceneTree = ov.get_tree()
		if tree == null:
			return
		for pass_ in 3:
			if not is_instance_valid(sheet):
				return
			var vs: Vector2 = ov.size
			var w := minf(vs.x, 820.0)
			var k := sheet.scale.x
			sheet.size = Vector2(w / k, 0)
			await tree.process_frame
			if not is_instance_valid(sheet):
				return
			var h := sheet.get_combined_minimum_size().y
			var k2 := minf(1.0, (vs.y * 0.94) / maxf(h, 1.0))
			sheet.scale = Vector2(k2, k2)
			sheet.size = Vector2(w / k2, h)
			sheet.position = Vector2((vs.x - w) / 2.0, vs.y - h * k2)
			if is_equal_approx(k, k2):
				break
		sheet.modulate.a = 1.0
	fit.call_deferred()
	Analytics.track("garden_sheet", {"nectar": balance(), "pending": p})


static func _section(main, text: String) -> Label:
	var l: Label = main._label(text, 22)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	l.modulate.a = 0.6
	return l


## A price button: optional text, a nectar drop and the cost. Disabled when
## there is not enough nectar.
static func _price_button(main, text: String, cost: int, cb: Callable) -> Button:
	var b: Button = main._button("", cb, 22)
	b.custom_minimum_size = Vector2(150, 60)
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_theme_constant_override("separation", 6)
	b.add_child(h)
	if text != "":
		var t := Label.new()
		t.text = text + "  "
		t.add_theme_font_size_override("font_size", 22)
		t.add_theme_color_override("font_color", Color.WHITE)
		t.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.add_child(t)
	var d := Art.new("drop")
	d.custom_minimum_size = Vector2(26, 36)
	h.add_child(d)
	var l := Label.new()
	l.text = str(cost)
	l.add_theme_font_size_override("font_size", 24)
	l.add_theme_color_override("font_color", Color.WHITE)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(l)
	b.custom_minimum_size.x = maxf(b.custom_minimum_size.x, h.get_combined_minimum_size().x + 36)
	main._accent_button(b, UiKit.GREEN)
	b.disabled = balance() < cost
	return b


## Small drawn pieces for the sheet and the welcome card.
class Art extends Control:
	var kind := ""
	var t := 0.0

	func _init(k: String) -> void:
		kind = k
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _process(delta: float) -> void:
		if kind == "drop" or Sfx.reduced_motion or not is_visible_in_tree():
			return
		t += delta
		queue_redraw()

	func _draw() -> void:
		var r := minf(size.x, size.y) * 0.5
		var c := size / 2.0
		if kind == "drop":
			Nectar.draw_drop(self, c, r * 0.9)
		elif kind == "hive":
			Nectar.draw_hive(self, c + Vector2(0, r * 0.05), r * 0.62, Nectar.hive_level(), Nectar.fill(), t, Sfx.reduced_motion)
		elif kind.begins_with("decor:"):
			Nectar.draw_decor(self, kind.substr(6), Vector2(c.x, size.y * 0.92), size.y * 0.85, t, Sfx.reduced_motion)
