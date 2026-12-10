class_name HomeUI
extends RefCounted
## Parts of the Home screen (v2): the album garden, the reward strip, the
## bottom tab bar, wide action cards and the "Get coins" sheet.
##
## Layout rules (Yaser approved 2026-12-08, "focus on what is important to the
## player and us"): one big PLAY, progress to the next reward, streak + daily,
## a labelled place for gifts / pass / events / ONE offer (each only when it
## is live), and everything else one tap away (tab bar, Modes screen).

## Reward strip providers. Other features add themselves here:
##   HomeUI.strip_provide("pass", func(main) -> Dictionary: return {...})
## The callable returns {} to hide, or {label, icon, color, cb, badge?, sponsored?, offer?}.
## Order of ids sets the order on screen. At most one entry may set offer = true
## (fairness rule: one offer at a time).
static var strip_providers := {}
const STRIP_ORDER := ["gift", "pass", "event", "rush", "offer"]


static func strip_provide(id: String, f: Callable) -> void:
	strip_providers[id] = f


## The entries to show now, in order, with no more than one offer.
static func strip_entries(main) -> Array:
	var out := []
	var offer_seen := false
	var ids: Array = STRIP_ORDER.duplicate()
	for k in strip_providers:
		if not k in ids:
			ids.append(k)
	for id in ids:
		if not strip_providers.has(id):
			continue
		var e = strip_providers[id].call(main)
		if not (e is Dictionary) or e.is_empty():
			continue
		if e.get("offer", false):
			if offer_seen:
				continue
			offer_seen = true
		e["id"] = id
		out.append(e)
	return out


# ---------------------------------------------------------------- garden

## The current album as a small garden: one tile per level, a flower on each
## level won (brighter for more stars), the next level outlined and breathing.
class Garden extends Control:
	var album := 0
	var won := 0           # levels won in this album
	var stars: Array = []  # stars per level in this album
	var ink := Color.WHITE
	var dot := Color(1, 1, 1, 0.08)
	var calm := false
	var t := 0.0
	# The idle garden strip under the flowers (nectar.gd): hive, decorations
	# and a "+N" bubble when nectar is waiting. Tap the garden to open it.
	var nectar_on := false
	var on_tap := Callable()
	var _refresh_t := 0.0
	const COLS := 5
	const ROWS := 4

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		custom_minimum_size = Vector2(0, 200)
		gui_input.connect(func(ev):
			if nectar_on and on_tap.is_valid() and ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
				accept_event()
				on_tap.call())

	func set_nectar(on: bool, tap: Callable) -> void:
		nectar_on = on
		on_tap = tap
		mouse_filter = Control.MOUSE_FILTER_STOP if on else Control.MOUSE_FILTER_IGNORE
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if on else Control.CURSOR_ARROW
		queue_redraw()

	func _process(delta: float) -> void:
		if not is_visible_in_tree():
			return
		t += delta
		if calm:
			# Still pictures: redraw now and then so the jar keeps up.
			_refresh_t += delta
			if _refresh_t < 5.0:
				return
			_refresh_t = 0.0
		queue_redraw()

	func _draw() -> void:
		var gap := 10.0
		var strip := 0.0
		if nectar_on:
			strip = clampf(size.y * 0.24, 64.0, 120.0)
			strip += clampf(strip * 0.3, 18.0, 30.0)  # room for the "+N" bubble
		var gh_room := size.y - strip - (gap if strip > 0.0 else 0.0)
		var cell := minf((size.x - gap * (COLS - 1)) / COLS, (gh_room - gap * (ROWS - 1)) / ROWS)
		cell = minf(cell, 150.0)
		var gw := cell * COLS + gap * (COLS - 1)
		var gh := cell * ROWS + gap * (ROWS - 1)
		var o := Vector2((size.x - gw) / 2.0, (gh_room - gh) / 2.0)
		if strip > 0.0:
			_draw_strip(Rect2(Vector2(o.x, size.y - strip), Vector2(gw, strip)))
		var rtl := I18n.is_rtl()
		var colors := [UiKit.CORAL, UiKit.GREEN, Color("#FFD24A"), UiKit.PURPLE, UiKit.SKY]
		for i in COLS * ROWS:
			var cx := i % COLS
			if rtl:
				cx = COLS - 1 - cx
			var r := Rect2(o + Vector2(cx * (cell + gap), (i / COLS) * (cell + gap)), Vector2(cell, cell))
			var c := r.get_center()
			if i < won:
				var s := int(stars[i]) if i < stars.size() else 1
				var base: Color = colors[(album + i + i / COLS * 2) % colors.size()]
				var col := base.lerp(Color.WHITE, 0.0 if s >= 3 else (0.18 if s == 2 else 0.35))
				_round(r, col, cell * 0.22)
				_flower(c, cell * 0.3, s, 0.0 if calm else sin(t * 1.5 + i) * 0.15)
			elif i == won:
				_round(r, dot, cell * 0.22)
				var k := 0.5 + 0.5 * sin(t * 3.0) if not calm else 1.0
				_outline(r.grow(-2), Color(UiKit.CORAL, 0.55 + 0.45 * k), cell * 0.22, 4.0)
				UiKit.draw_icon(self, "play", c, cell * 0.22, Color(UiKit.CORAL, 0.9))
			else:
				_round(r, dot, cell * 0.22)

	## The ground under the flowers: the hive on the start side, then every
	## decoration bought, then a bubble when nectar is waiting.
	func _draw_strip(r: Rect2) -> void:
		var rtl := I18n.is_rtl()
		var ground := Rect2(r.position + Vector2(0, r.size.y * 0.72), Vector2(r.size.x, r.size.y * 0.28))
		_round(ground, Color(UiKit.GREEN, 0.22), ground.size.y * 0.5)
		var h := r.size.y
		var hive_x := r.position.x + h * 0.55
		if rtl:
			hive_x = r.end.x - h * 0.55
		var base_y := ground.position.y + ground.size.y * 0.45
		Nectar.draw_hive(self, Vector2(hive_x, base_y - h * 0.38), h * 0.4, Nectar.hive_level(), Nectar.fill(), t, calm)
		var owned: Array = Nectar.owned()
		var slot := minf(h * 0.95, (r.size.x - h * 1.2) / maxf(1.0, owned.size()))
		for i in owned.size():
			var x := r.position.x + h * 1.15 + slot * (i + 0.5)
			if rtl:
				x = r.end.x - h * 1.15 - slot * (i + 0.5)
			Nectar.draw_decor(self, str(owned[i]), Vector2(x, base_y), minf(h * 0.72, slot * 0.95), t, calm)
		# "+N" bubble over the hive when nectar is waiting.
		var n := Nectar.pending()
		if n > 0:
			var full := Nectar.full()
			var bob := 0.0 if calm else sin(t * 2.4) * 3.0
			var txt := "+%d" % n
			var font := get_theme_default_font()
			var fs := int(clampf(h * 0.3, 18.0, 30.0))
			var tw := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			var bw := tw + fs * 1.6
			var bc := Vector2(hive_x, r.position.y - fs * 0.2 + bob)
			var br := Rect2(bc - Vector2(bw / 2.0, fs * 0.7), Vector2(bw, fs * 1.4))
			var col := UiKit.CORAL if full else Nectar.AMBER
			if full and not calm:
				col = col.lerp(Color.WHITE, 0.15 + 0.15 * sin(t * 5.0))
			_round(br, col, fs * 0.7)
			Nectar.draw_drop(self, br.position + Vector2(fs * 0.62, fs * 0.7), fs * 0.42)
			draw_string(font, br.position + Vector2(fs * 1.15, fs * 0.7 + fs * 0.36), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)

	## A white five-petal flower; more stars = fuller petals.
	func _flower(c: Vector2, r: float, s: int, sway: float) -> void:
		var pr := r * (0.36 + 0.06 * s)
		for k in 5:
			var a := -PI / 2 + k * TAU / 5.0 + sway
			draw_circle(c + Vector2(cos(a), sin(a)) * r * 0.55, pr, Color(1, 1, 1, 0.92))
		draw_circle(c, r * 0.38, Color("#FFD24A"))
		draw_circle(c, r * 0.38, Color(0, 0, 0, 0.12), false, 2.0, true)

	func _round(r: Rect2, col: Color, rad: float) -> void:
		var sb := StyleBoxFlat.new()
		sb.bg_color = col
		sb.set_corner_radius_all(int(rad))
		sb.anti_aliasing = true
		draw_style_box(sb, r)

	func _outline(r: Rect2, col: Color, rad: float, w: float) -> void:
		var sb := StyleBoxFlat.new()
		sb.draw_center = false
		sb.border_color = col
		sb.set_border_width_all(int(w))
		sb.set_corner_radius_all(int(rad))
		sb.anti_aliasing = true
		draw_style_box(sb, r)


# ---------------------------------------------------------------- cards

## A wide action card: icon on the start side, a title and a line under it.
## Returns [button, title label, sub label, icon].
static func card(main, kind: String, title: String, color: Color, cb: Callable, h := 120.0) -> Array:
	var b: Button = main._button("", cb, 24)
	b.custom_minimum_size = Vector2(0, h)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main._accent_button(b, color)
	var m := MarginContainer.new()
	m.set_anchors_preset(Control.PRESET_FULL_RECT)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for s in ["left", "right"]:
		m.add_theme_constant_override("margin_" + s, 18)
	b.add_child(m)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 14)
	m.add_child(row)
	var ic := UiKit.Icon.new(kind, Color.WHITE, 50)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(ic)
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 0)
	row.add_child(v)
	var tl := UiKit.FitLabel.new()
	tl.text = title
	tl.add_theme_font_size_override("font_size", 28)
	tl.add_theme_color_override("font_color", Color.WHITE)
	tl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(tl)
	var sl := UiKit.FitLabel.new()
	sl.add_theme_font_size_override("font_size", 20)
	sl.add_theme_color_override("font_color", Color(1, 1, 1, 0.88))
	sl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(sl)
	return [b, tl, sl, ic]


## A coloured chip for the reward strip.
static func chip(main, e: Dictionary) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 64)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var col: Color = e.get("color", UiKit.CORAL)
	for st in ["normal", "hover", "pressed"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = col if st == "normal" else (col.lightened(0.1) if st == "hover" else col.darkened(0.15))
		sb.set_corner_radius_all(22)
		b.add_theme_stylebox_override(st, sb)
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_theme_constant_override("separation", 8)
	b.add_child(h)
	var ic := UiKit.Icon.new(str(e.get("icon", "gift")), Color.WHITE, 34)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(ic)
	var l := Label.new()
	l.text = str(e.get("label", ""))
	l.add_theme_font_size_override("font_size", 22)
	l.add_theme_color_override("font_color", Color.WHITE)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(l)
	if e.get("sponsored", false):
		var tag := Label.new()
		tag.text = TranslationServer.translate("Sponsored")
		tag.add_theme_font_size_override("font_size", 15)
		tag.add_theme_color_override("font_color", Color.WHITE)
		var ts := StyleBoxFlat.new()
		ts.bg_color = Color(0, 0, 0, 0.45)
		ts.set_corner_radius_all(8)
		ts.content_margin_left = 6
		ts.content_margin_right = 6
		tag.add_theme_stylebox_override("normal", ts)
		tag.position = Vector2(10, -12)
		tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(tag)
	if e.get("badge", false):
		var d := Panel.new()
		var ds := StyleBoxFlat.new()
		ds.bg_color = Color("#E5484D")
		ds.set_corner_radius_all(9)
		d.add_theme_stylebox_override("panel", ds)
		d.size = Vector2(18, 18)
		d.set_anchors_preset(Control.PRESET_TOP_RIGHT)
		d.position = Vector2(-14, -4)
		d.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(d)
	b.pressed.connect(func(): Sfx.play("click", 1.0, -6.0, 0.06))
	b.pressed.connect(e.get("cb", func(): pass))
	return b


# ---------------------------------------------------------------- tabs

## Bottom tab bar: Shop, Map, Home, Modes, Album. Returns the bar.
static func tab_bar(main, on: String) -> PanelContainer:
	var p := PanelContainer.new()
	p.name = "TabBar"
	p.set_meta("on", on)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 4)
	p.add_child(h)
	var tabs := [
		["shop", "Shop", func(): main._open_shop()],
		["map", "Map", func(): main._open_map()],
		["home", "Home", func(): main._show(main.home)],
		["custom", "Modes", func(): main._open_modes()],
		["album", "Album", func(): main._open_album()],
	]
	for t in tabs:
		var b := Button.new()
		b.flat = true
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(0, 92)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.name = "Tab_" + str(t[0])
		var active: bool = t[0] == on or (on == "modes" and t[0] == "custom")
		if active:
			var hs := StyleBoxFlat.new()
			hs.bg_color = Color(UiKit.CORAL, 0.13)
			hs.set_corner_radius_all(20)
			for st in ["normal", "hover", "pressed"]:
				b.add_theme_stylebox_override(st, hs)
		var col := UiKit.CORAL
		var v := VBoxContainer.new()
		v.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.set_anchors_preset(Control.PRESET_FULL_RECT)
		v.alignment = BoxContainer.ALIGNMENT_CENTER
		v.add_theme_constant_override("separation", 2)
		b.add_child(v)
		var ic := UiKit.Icon.new(str(t[0]), col, 40)
		ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		v.add_child(ic)
		var l := UiKit.FitLabel.new()
		l.text = TranslationServer.translate(t[1])
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.add_theme_font_size_override("font_size", 20)
		l.add_theme_color_override("font_color", col)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_child(l)
		b.pressed.connect(func(): Sfx.play("click", 1.0, -6.0, 0.06))
		b.pressed.connect(t[2])
		h.add_child(b)
	restyle_tab_bar(main, p)
	return p


## Colours a tab bar for the current theme (also after a theme change).
static func restyle_tab_bar(main, p: PanelContainer) -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(main.pal["panel"])
	sb.border_color = Color(main._ink(), 0.08)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(26)
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	sb.content_margin_left = 6
	sb.content_margin_right = 6
	p.add_theme_stylebox_override("panel", sb)
	var on := str(p.get_meta("on", ""))
	for b in p.get_child(0).get_children():
		var active: bool = b.name == "Tab_" + on or (on == "modes" and b.name == "Tab_custom")
		var col: Color = UiKit.CORAL if active else Color(main._ink(), 0.6)
		for ic in b.find_children("*", "Control", true, false):
			if ic is UiKit.Icon:
				ic.color = col
				ic.queue_redraw()
			elif ic is Label:
				ic.add_theme_color_override("font_color", col)


# ---------------------------------------------------------------- coin log

## A plain-words label for a coin log entry.
static func log_label(e: Dictionary) -> String:
	var k := str(e.get("k", ""))
	var r := str(e.get("r", ""))
	var d := int(e.get("d", 0))
	if k.begins_with("gift:"):
		return TranslationServer.translate("Daily gift")
	if k.begins_with("academy"):
		return TranslationServer.translate("Academy")
	if r == "purchase":
		return TranslationServer.translate("Purchase")
	if r == "ad":
		return TranslationServer.translate("Video reward")
	if d < 0:
		return TranslationServer.translate("Spent")
	return TranslationServer.translate("Earned in play")


# ---------------------------------------------------------------- get coins

## The "Get coins" sheet: free coins first, then coin packs, then the recent
## coin history, and a link to the full Shop. Opens from every coin counter.
static func open_coins(main) -> void:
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
	dim.gui_input.connect(func(ev):
		if ev is InputEventMouseButton and ev.pressed:
			ov.visible = false)
	var sheet := PanelContainer.new()
	sheet.name = "CoinSheet"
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
	v.add_child(head)
	var title: Label = main._label(TranslationServer.translate("Get coins"), 38)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var bal: Array = main._pill("coin", func(): pass)
	bal[1].text = str(Save.coins())
	head.add_child(bal[0])
	main._fit_pill(bal)
	(func(): if is_instance_valid(bal[0]): main._fit_pill(bal)).call_deferred()
	var close: Button = main._button("", func(): ov.visible = false, 24)
	close.custom_minimum_size = Vector2(64, 64)
	var ci := UiKit.Icon.new("close", main.pal["button_text"], 30)
	close.add_child(ci)
	UiKit.center_in_parent(ci)
	head.add_child(close)

	v.add_child(_section(main, "Free"))
	var free := HBoxContainer.new()
	free.add_theme_constant_override("separation", 14)
	v.add_child(free)
	var gift_ready: bool = main._gift_ready()
	var g := card(main, "gift", "+%d" % int(main.GIFT_COINS), UiKit.CORAL, func():
		main._claim_gift()
		open_coins(main), 120)
	g[2].text = TranslationServer.translate("Daily gift") if gift_ready else TranslationServer.translate("Next gift tomorrow")
	g[0].disabled = not gift_ready
	free.add_child(g[0])
	var a := card(main, "play", "+50", UiKit.PURPLE, func():
		main._fake_ad(func():
			Save.next_reason = "ad"
			Save.add_coins(50)
			Sfx.play("coin")
			main._refresh_coin_pills()
			open_coins(main)), 120)
	if Ads.provider == "none":
		a[2].text = TranslationServer.translate("Videos work in the Android app for now.")
		a[0].disabled = true
	elif not Ads.rewarded_available():
		a[2].text = TranslationServer.translate("Tomorrow")
		a[0].disabled = true
	else:
		a[2].text = TranslationServer.translate("Watch a short video")
	free.add_child(a[0])

	v.add_child(_section(main, "Coin packs (test build: nothing is charged)" if Store.provider == "stub" else "Coin packs"))
	var packs := HBoxContainer.new()
	packs.add_theme_constant_override("separation", 14)
	v.add_child(packs)
	for p in [["coins_s", ""], ["coins_m", "Most popular"], ["coins_l", "Best value"]]:
		packs.add_child(_pack(main, str(p[0]), str(p[1])))

	var log: Array = Save.data.get("coin_log", [])
	if not log.is_empty():
		v.add_child(_section(main, "Recent"))
		var n := 0
		for i in range(log.size() - 1, -1, -1):
			if n >= 4:
				break
			n += 1
			var e: Dictionary = log[i]
			var row := HBoxContainer.new()
			var l: Label = main._label(log_label(e), 22)
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			l.modulate.a = 0.85
			row.add_child(l)
			var d := int(e.get("d", 0))
			l.autowrap_mode = TextServer.AUTOWRAP_OFF
			var dl: Label = main._label(("+%d" % d) if d > 0 else str(d), 22)
			dl.autowrap_mode = TextServer.AUTOWRAP_OFF
			dl.add_theme_color_override("font_color", UiKit.GREEN if d > 0 else Color("#E5484D"))
			row.add_child(dl)
			v.add_child(row)

	var shop: Button = main._button(TranslationServer.translate("Open the full Shop"), func():
		ov.visible = false
		main._open_shop(), 26)
	shop.custom_minimum_size.y = 76
	v.add_child(shop)

	# Bottom sheet in the centred column.
	var fit := func():
		if not is_instance_valid(sheet):
			return
		var vs: Vector2 = ov.size
		var w := minf(vs.x, 820.0)
		sheet.size = Vector2(w, 0)
		sheet.reset_size()
		var h := sheet.get_combined_minimum_size().y
		var k := minf(1.0, (vs.y * 0.92) / maxf(h, 1.0))
		sheet.scale = Vector2(k, k)
		sheet.size = Vector2(w / k, h)
		sheet.position = Vector2((vs.x - w) / 2.0, vs.y - h * k)
	fit.call_deferred()
	Analytics.track("coins_sheet", {"coins": Save.coins()})


static func _section(main, text: String) -> Label:
	var l: Label = main._label(TranslationServer.translate(text), 22)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	l.modulate.a = 0.6
	return l


## One coin pack. Buying goes through the Store plug (Play in the app, test
## tokens in debug builds; the web says purchases work in the app).
static func _pack(main, pid: String, tag: String) -> Control:
	var coins := int(Balance.product(pid).get("grants", {}).get("coins", 0))
	var price: String = Balance.price_text(pid)
	var p := PanelContainer.new()
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(main._ink(), 0.06)
	sb.set_corner_radius_all(24)
	sb.set_content_margin_all(14)
	p.add_theme_stylebox_override("panel", sb)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	p.add_child(v)
	var t: Label = main._label(TranslationServer.translate(tag) if tag != "" else " ", 16)
	t.add_theme_color_override("font_color", UiKit.CORAL)
	v.add_child(t)
	var ic := UiKit.CoinIcon.new(54)
	ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(ic)
	var n: Label = main._label(str(coins), 30)
	v.add_child(n)
	var b: Button = main._button(price, func():
		main._buy_product(pid, func():
			main._refresh_coin_pills()
			open_coins(main)), 24)
	main._accent_button(b, UiKit.GREEN)
	b.custom_minimum_size.y = 64
	v.add_child(b)
	return p
