extends Control
## Screens and game flow: home, level select, play, win/lose, shop (stub).

const HINT_PRICE := 40
const CONTINUE_PRICE := 100
const MAX_HEARTS := 3
const IDLE_HINT_SECONDS := 9.0

var level_no := 1
var hearts := MAX_HEARTS
var hearts_lost := 0
var earned := 0
var idle := 0.0
var wrong_streak := 0

var bg: ColorRect
var home: Control
var select: Control
var play: Control
var overlay: Control
var board: BoardView
var title_label: Label
var hearts_view: Control
var coins_label: Label
var hint_btn: Button
var toast: Label
var info_label: Label

var dark := false
var ui_theme := Theme.new()


func _ready() -> void:
	dark = bool(Save.data["dark"])
	bg = ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	theme = ui_theme
	_apply_theme()
	_build_home()
	_build_select()
	_build_play()
	overlay = Control.new()
	overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.visible = false
	add_child(overlay)
	toast = Label.new()
	toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast.modulate.a = 0
	toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(toast)
	_apply_theme()
	_show(home)
	# Web: open a page link ending in #level-12 to jump straight to a level.
	if OS.has_feature("web"):
		var h := str(JavaScriptBridge.eval("location.hash", true))
		if h.begins_with("#level-") and h.substr(7).is_valid_int():
			_start_level(clampi(int(h.substr(7)), 1, LevelSource.count()))
	if "--smoke" in OS.get_cmdline_user_args():
		var t = load("res://tests/smoke_test.gd").new()
		add_child(t)
		t.run(self)


# ---------------------------------------------------------------- theme

func _ink() -> Color:
	return Color("#ECEAF4") if dark else Color("#2B2D42")


func _apply_theme() -> void:
	var bgc := Color("#171925") if dark else Color("#F5F1EA")
	bg.color = bgc
	RenderingServer.set_default_clear_color(bgc)
	ui_theme.default_font_size = 30
	ui_theme.default_font = load("res://fonts/nunito-800.woff2")
	ui_theme.set_color("font_color", "Label", _ink())
	for state in ["normal", "hover", "pressed", "disabled", "focus"]:
		var sb := StyleBoxFlat.new()
		sb.set_corner_radius_all(22)
		sb.content_margin_left = 26
		sb.content_margin_right = 26
		sb.content_margin_top = 16
		sb.content_margin_bottom = 16
		var base := Color("#2B2D42") if not dark else Color("#3A3E5C")
		match state:
			"hover": sb.bg_color = base.lightened(0.08)
			"pressed": sb.bg_color = base.darkened(0.2)
			"disabled": sb.bg_color = base.lerp(bgc, 0.6)
			"focus": sb.draw_center = false
			_: sb.bg_color = base
		ui_theme.set_stylebox(state, "Button", sb)
	ui_theme.set_color("font_color", "Button", Color("#F5F1EA"))
	ui_theme.set_color("font_hover_color", "Button", Color.WHITE)
	ui_theme.set_color("font_pressed_color", "Button", Color.WHITE)
	ui_theme.set_color("font_disabled_color", "Button", Color(1, 1, 1, 0.5))
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color("#23263A") if dark else Color("#FFFDF8")
	panel.set_corner_radius_all(32)
	panel.shadow_color = Color(0, 0, 0, 0.25)
	panel.shadow_size = 18
	panel.set_content_margin_all(36)
	ui_theme.set_stylebox("panel", "PanelContainer", panel)
	if board:
		board.set_theme_colors(dark)
	if hearts_view:
		hearts_view.queue_redraw()


func _accent_button(b: Button, color: Color) -> void:
	for state in ["normal", "hover", "pressed"]:
		var sb: StyleBoxFlat = ui_theme.get_stylebox(state, "Button").duplicate()
		sb.bg_color = color if state == "normal" else (color.lightened(0.1) if state == "hover" else color.darkened(0.15))
		b.add_theme_stylebox_override(state, sb)


func _label(text: String, size: int = 30) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", size)
	return l


func _button(text: String, cb: Callable, size: int = 32) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", size)
	b.pressed.connect(cb)
	b.focus_mode = Control.FOCUS_NONE
	return b


func _show(screen: Control) -> void:
	for s in [home, select, play]:
		s.visible = (s == screen)
	overlay.visible = false
	if screen == home:
		_refresh_home()


func _toast(text: String) -> void:
	toast.text = text
	toast.add_theme_font_size_override("font_size", 26)
	toast.add_theme_color_override("font_color", Color("#F5F1EA"))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.1, 0.1, 0.16, 0.88)
	sb.set_corner_radius_all(24)
	sb.set_content_margin_all(18)
	toast.add_theme_stylebox_override("normal", sb)
	toast.reset_size()
	toast.position = Vector2((size.x - toast.size.x) / 2, size.y - 300)
	var tw := create_tween()
	tw.tween_property(toast, "modulate:a", 1.0, 0.15)
	tw.tween_interval(1.6)
	tw.tween_property(toast, "modulate:a", 0.0, 0.4)


# ---------------------------------------------------------------- home

var home_play: Button
var home_coins: Label

func _build_home() -> void:
	home = Control.new()
	home.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(home)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_CENTER)
	v.grow_horizontal = Control.GROW_DIRECTION_BOTH
	v.grow_vertical = Control.GROW_DIRECTION_BOTH
	v.custom_minimum_size.x = 520
	v.add_theme_constant_override("separation", 26)
	home.add_child(v)
	var logo := LogoView.new()
	logo.custom_minimum_size = Vector2(520, 260)
	v.add_child(logo)
	v.add_child(_label("ARROW ESCAPE", 58))
	v.add_child(_label("Tap an arrow. Clear the board.", 28))
	home_coins = _label("", 28)
	v.add_child(home_coins)
	home_play = _button("Play", func(): _start_level(int(Save.data["level"])), 40)
	_accent_button(home_play, Color("#FF7A3D"))
	v.add_child(home_play)
	v.add_child(_button("Levels", func(): _refresh_select(); _show(select)))
	v.add_child(_button("Shop", _open_shop))
	v.add_child(_button("Light / dark", func():
		dark = not dark
		Save.data["dark"] = dark
		Save.save()
		_apply_theme()))
	info_label = _label("", 20)
	info_label.modulate.a = 0.6
	v.add_child(info_label)


func _refresh_home() -> void:
	var n := int(Save.data["level"])
	home_play.text = "Play  ·  Level %d" % n
	home_coins.text = "Coins %d   ·   Hints %d" % [Save.coins(), Save.hints()]
	info_label.text = "MVP build · levels from: %s" % LevelSource.backend()


# ---------------------------------------------------------------- level select

var grid: GridContainer

func _build_select() -> void:
	select = Control.new()
	select.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(select)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	v.offset_left = 30
	v.offset_right = -30
	v.offset_top = 40
	v.offset_bottom = -30
	v.add_theme_constant_override("separation", 20)
	select.add_child(v)
	var top := HBoxContainer.new()
	top.add_child(_button("Back", func(): _show(home)))
	var t := _label("Levels", 40)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(t)
	v.add_child(top)
	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(sc)
	grid = GridContainer.new()
	grid.columns = 5
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", 14)
	sc.add_child(grid)


func _refresh_select() -> void:
	for c in grid.get_children():
		c.queue_free()
	var unlocked := int(Save.data["level"])
	var total := mini(LevelSource.count(), maxi(unlocked + 10, 30))
	for n in range(1, total + 1):
		var stars := Save.stars_for(n)
		var b := _button(str(n), func(): _start_level(n), 30)
		b.custom_minimum_size = Vector2(118, 110)
		b.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
		if n < unlocked:
			var sv := StarsView.new()
			sv.stars = stars
			sv.radius = 11.0
			sv.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
			sv.offset_top = -30
			sv.offset_bottom = -8
			sv.mouse_filter = Control.MOUSE_FILTER_IGNORE
			b.add_child(sv)
		b.disabled = n > unlocked
		if n == unlocked:
			_accent_button(b, Color("#FF7A3D"))
		grid.add_child(b)


# ---------------------------------------------------------------- play

func _build_play() -> void:
	play = Control.new()
	play.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(play)

	var top := HBoxContainer.new()
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.offset_left = 24
	top.offset_right = -24
	top.offset_top = 28
	top.offset_bottom = 108
	top.add_theme_constant_override("separation", 16)
	play.add_child(top)
	var menu_btn := _button("Menu", func(): _show(home), 26)
	menu_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top.add_child(menu_btn)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(spacer)
	coins_label = _label("", 30)
	coins_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	coins_label.add_theme_color_override("font_color", Color("#C99700"))
	top.add_child(coins_label)

	title_label = _label("", 30)
	title_label.set_anchors_preset(Control.PRESET_TOP_WIDE)
	title_label.offset_top = 118
	title_label.offset_bottom = 162
	title_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	title_label.clip_text = true
	play.add_child(title_label)

	hearts_view = HeartsView.new()
	hearts_view.main = self
	hearts_view.set_anchors_preset(Control.PRESET_TOP_WIDE)
	hearts_view.offset_top = 166
	hearts_view.offset_bottom = 226
	hearts_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	play.add_child(hearts_view)

	board = BoardView.new()
	board.set_anchors_preset(Control.PRESET_FULL_RECT)
	board.offset_top = 236
	board.offset_bottom = -170
	play.add_child(board)
	board.wrong_tap.connect(_on_wrong)
	board.escaped.connect(_on_escaped)
	board.cleared.connect(_on_cleared)
	board.touched.connect(func(): idle = 0.0)

	var bottom := HBoxContainer.new()
	bottom.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bottom.offset_left = 40
	bottom.offset_right = -40
	bottom.offset_top = -140
	bottom.offset_bottom = -40
	bottom.alignment = BoxContainer.ALIGNMENT_CENTER
	bottom.add_theme_constant_override("separation", 24)
	play.add_child(bottom)
	var restart := _button("Restart", func(): _start_level(level_no), 30)
	restart.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(restart)
	hint_btn = _button("Hint", _use_hint, 30)
	hint_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_accent_button(hint_btn, Color("#22A06B"))
	bottom.add_child(hint_btn)


func _start_level(n: int) -> void:
	var l := LevelSource.get_level(n)
	if l.is_empty():
		_toast("More levels coming soon")
		_show(home)
		return
	level_no = n
	hearts = MAX_HEARTS
	hearts_lost = 0
	earned = 0
	idle = 0.0
	wrong_streak = 0
	board.load_level(l, dark)
	title_label.text = "%d · %s" % [n, l["name"]]
	_refresh_hud()
	_show(play)
	hint_btn.scale = Vector2.ONE
	if n == 1:
		_toast("Tap an arrow whose path is clear")
	elif l.get("shape", "rect") != "rect" and n < 20:
		_toast("Picture board! Clear it to reveal the image")
	elif _has_kind(l, "Chain") and not Save.data.get("seen_chain", false):
		Save.data["seen_chain"] = true
		Save.save()
		_toast("Orange chain arrows take their neighbours with them")
	elif _has_kind(l, "Coin") and not Save.data.get("seen_coin", false):
		Save.data["seen_coin"] = true
		Save.save()
		_toast("Gold arrows pay bonus coins")


func _has_kind(l: Dictionary, k: String) -> bool:
	for a in l["arrows"]:
		if a.get("kind", "") == k:
			return true
	return false


func _refresh_hud() -> void:
	coins_label.text = "%d coins" % (Save.coins() + earned)
	hint_btn.text = "Hint (%d)" % Save.hints() if Save.hints() > 0 else "Hint · %d coins" % HINT_PRICE
	hearts_view.queue_redraw()


func _process(delta: float) -> void:
	if not play.visible or overlay.visible or board.locked:
		return
	idle += delta
	# Contextual hint offer: pulse the button when the player stalls.
	if idle > IDLE_HINT_SECONDS or wrong_streak >= 2:
		var k := 1.0 + 0.06 * sin(Time.get_ticks_msec() / 120.0)
		hint_btn.pivot_offset = hint_btn.size / 2
		hint_btn.scale = Vector2(k, k)
	else:
		hint_btn.scale = Vector2.ONE


func _use_hint() -> void:
	if board.locked:
		return
	if Save.hints() > 0:
		Save.data["hints"] = Save.hints() - 1
		Save.save()
	elif Save.coins() + earned >= HINT_PRICE:
		Save.spend(HINT_PRICE) if Save.coins() >= HINT_PRICE else _spend_earned(HINT_PRICE)
	else:
		_offer_ad("Out of hints", "Watch an ad for a free hint?", func():
			Save.data["hints"] = Save.hints() + 1
			Save.save()
			_refresh_hud())
		return
	board.show_hint()
	idle = 0.0
	wrong_streak = 0
	_refresh_hud()


func _spend_earned(n: int) -> void:
	var from_earned := mini(earned, n)
	earned -= from_earned
	Save.spend(n - from_earned)


func _on_wrong(_arrow: int, repeated: bool) -> void:
	wrong_streak += 1
	if repeated:
		_toast("Still blocked: no heart lost")
		return
	hearts -= 1
	hearts_lost += 1
	_refresh_hud()
	if hearts <= 0:
		board.locked = true
		Sfx.play("lose")
		get_tree().create_timer(0.4).timeout.connect(_show_lose)


func _on_escaped(_ids: Array, cells: int, coin_arrows: int, chain: bool) -> void:
	wrong_streak = 0
	# Coins from arrow length: 1 coin per 5 cells, plus coin arrows.
	earned += cells / 5 + coin_arrows * 5
	if coin_arrows > 0:
		Sfx.play("coin")
		_toast("+%d coins" % (coin_arrows * 5))
	elif chain:
		_toast("Chain combo!")
	_refresh_hud()


func _on_cleared() -> void:
	var stars := 3 - mini(hearts_lost, 2)
	var bonus := 10 + (5 if hearts_lost == 0 else 0)
	earned += bonus
	Save.add_coins(earned)
	Save.record_win(level_no, stars)
	Sfx.play("win")
	var picture: bool = board.level.get("shape", "rect") != "rect"
	var shape_title: String = String(board.level["name"]).get_slice("· ", 1) if picture else ""
	var msg := "You revealed the %s!" % shape_title if picture else "Board cleared"
	var earned_now := earned
	earned = 0
	_refresh_hud()
	get_tree().create_timer(0.9).timeout.connect(func():
		_panel("Level %d complete" % level_no, msg, stars, "+%d coins" % earned_now, [
			["Next level", func(): _start_level(level_no + 1), Color("#FF7A3D")],
			["Menu", func(): _show(home), null],
		]))


func _show_lose() -> void:
	var buttons := []
	buttons.append(["Watch ad: +1 heart", func(): _fake_ad(func(): _revive()), Color("#22A06B")])
	if Save.coins() + earned >= CONTINUE_PRICE:
		buttons.append(["+1 heart for %d coins" % CONTINUE_PRICE, func():
			if Save.coins() >= CONTINUE_PRICE:
				Save.spend(CONTINUE_PRICE)
			else:
				_spend_earned(CONTINUE_PRICE)
			_revive(), null])
	buttons.append(["Restart (free)", func(): _start_level(level_no), null])
	_panel("Out of hearts", "That arrow was blocked. Keep going?", -1, "", buttons)


func _revive() -> void:
	overlay.visible = false
	hearts = 1
	board.locked = false
	_refresh_hud()


# ---------------------------------------------------------------- overlays

func _panel(title: String, body: String, stars: int, extra: String, buttons: Array) -> void:
	for c in overlay.get_children():
		c.queue_free()
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.45)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(dim)
	var p := PanelContainer.new()
	p.set_anchors_preset(Control.PRESET_CENTER)
	p.grow_horizontal = Control.GROW_DIRECTION_BOTH
	p.grow_vertical = Control.GROW_DIRECTION_BOTH
	p.custom_minimum_size.x = 580
	overlay.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 20)
	p.add_child(v)
	v.add_child(_label(title, 42))
	if stars >= 0:
		var s := StarsView.new()
		s.stars = stars
		s.radius = 34.0
		s.custom_minimum_size.y = 90
		v.add_child(s)
	if body != "":
		v.add_child(_label(body, 28))
	if extra != "":
		var e := _label(extra, 30)
		e.add_theme_color_override("font_color", Color("#C99700"))
		v.add_child(e)
	for b in buttons:
		var btn := _button(b[0], b[1], 30)
		if b[2] != null:
			_accent_button(btn, b[2])
		v.add_child(btn)
	overlay.visible = true
	p.pivot_offset = p.size / 2
	p.scale = Vector2(0.85, 0.85)
	create_tween().tween_property(p, "scale", Vector2.ONE, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## Stub for a rewarded ad (AppLovin MAX comes later).
func _fake_ad(reward: Callable) -> void:
	_panel("Ad placeholder", "A rewarded video plays here in the real build.", -1, "", [
		["Finish ad", func():
			overlay.visible = false
			reward.call(), Color("#22A06B")],
	])


func _offer_ad(title: String, body: String, reward: Callable) -> void:
	_panel(title, body, -1, "", [
		["Watch ad", func(): _fake_ad(reward), Color("#22A06B")],
		["Not now", func(): overlay.visible = false, null],
	])


func _open_shop() -> void:
	_panel("Shop", "Purchases are placeholders in this build. Nothing is charged.", -1, "Coins: %d" % Save.coins(), [
		["Remove ads (stub)", func():
			Save.data["no_ads"] = true
			Save.save()
			_toast("Ads removed (test only)")
			overlay.visible = false, null],
		["+500 coins pack (stub)", func():
			Save.add_coins(500)
			_refresh_home()
			overlay.visible = false
			_toast("+500 test coins"), Color("#E9B10A")],
		["Reset progress", func():
			Save.reset()
			_refresh_home()
			overlay.visible = false, null],
		["Close", func(): overlay.visible = false, null],
	])


# ---------------------------------------------------------------- small views

class HeartsView extends Control:
	var main: Node

	func _draw() -> void:
		var n: int = main.MAX_HEARTS
		var r := 22.0
		var gap := 70.0
		var start := size.x / 2 - gap * (n - 1) / 2
		for i in n:
			var c := Vector2(start + i * gap, size.y / 2)
			var full: bool = i < main.hearts
			var col := Color("#E5484D") if full else Color(0.6, 0.6, 0.65, 0.35)
			draw_circle(c + Vector2(-r * 0.5, -r * 0.2), r * 0.58, col)
			draw_circle(c + Vector2(r * 0.5, -r * 0.2), r * 0.58, col)
			draw_colored_polygon(PackedVector2Array([
				c + Vector2(-r * 1.06, -r * 0.05), c + Vector2(r * 1.06, -r * 0.05), c + Vector2(0, r * 1.0)
			]), col)


class LogoView extends Control:
	var t := 0.0

	func _process(delta: float) -> void:
		t += delta
		queue_redraw()

	func _draw() -> void:
		var c := size / 2
		var cols := [Color("#2B2D42"), Color("#FF7A3D"), Color("#22A06B"), Color("#E9B10A")]
		for i in 4:
			var y := c.y - 90 + i * 60
			var x := c.x - 150 + fposmod(t * 90.0 + i * 70.0, 300.0)
			var col: Color = cols[i]
			draw_line(Vector2(x - 90, y), Vector2(x, y), col, 18.0, true)
			draw_circle(Vector2(x - 90, y), 9, col)
			draw_colored_polygon(PackedVector2Array([Vector2(x + 26, y), Vector2(x - 4, y - 22), Vector2(x - 4, y + 22)]), col)


class StarsView extends Control:
	var stars := 0
	var radius := 20.0

	func _draw() -> void:
		var gap := radius * 2.6
		var start := size.x / 2 - gap
		for i in 3:
			var c := Vector2(start + i * gap, size.y / 2)
			var pts := PackedVector2Array()
			for k in 10:
				var r := radius if k % 2 == 0 else radius * 0.45
				var a := -PI / 2 + k * PI / 5
				pts.append(c + Vector2(cos(a), sin(a)) * r)
			draw_colored_polygon(pts, Color("#F2A900") if i < stars else Color(0.6, 0.6, 0.65, 0.35))
