extends Control
## Screens and game flow: home, level select, play, win/lose, shop (stub).

const HINT_PRICE := 40
const CONTINUE_PRICE := 100
const MAX_HEARTS := 3
const IDLE_HINT_SECONDS := 9.0
const MAGNET_PRICE := 120
const XRAY_PRICE := 60

var level_no := 1
var mode := "level"      # "level", "daily" or "challenge"
var challenge_code := 0
var elapsed := 0.0
var tutorial_steps := -1
var album: Control
var album_grid: GridContainer
var album_count: Label
var shapes: Array = []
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

var pal := Palette.get_theme("light")
var ui_theme := Theme.new()


func _ready() -> void:
	pal = Palette.get_theme(Save.data.get("theme", "dark" if Save.data.get("dark", false) else "light"))
	bg = ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	theme = ui_theme
	_apply_theme()
	_build_home()
	_build_select()
	_build_play()
	_build_album()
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
		elif h == "#daily":
			_start_daily.call_deferred()
		elif h.begins_with("#c-") and h.substr(3).is_valid_int():
			_start_challenge.call_deferred(int(h.substr(3)))
	var args := OS.get_cmdline_user_args()
	if "--shots" in args:
		var t2 = load("res://tests/shots.gd").new()
		add_child(t2)
		t2.run(self, args[args.find("--shots") + 1] if args.size() > args.find("--shots") + 1 else "/tmp/shots")
	if "--demo" in args:
		var t3 = load("res://tests/shots.gd").new()
		add_child(t3)
		t3.demo(self)
	if "--smoke" in OS.get_cmdline_user_args():
		var t = load("res://tests/smoke_test.gd").new()
		add_child(t)
		t.run(self)


# ---------------------------------------------------------------- theme

func _ink() -> Color:
	return pal["ink"]


func _apply_theme() -> void:
	var bgc: Color = pal["bg"]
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
		var base: Color = pal["button"]
		match state:
			"hover": sb.bg_color = base.lightened(0.08)
			"pressed": sb.bg_color = base.darkened(0.2)
			"disabled": sb.bg_color = base.lerp(bgc, 0.6)
			"focus": sb.draw_center = false
			_: sb.bg_color = base
		ui_theme.set_stylebox(state, "Button", sb)
	var bt: Color = pal["button_text"]
	ui_theme.set_color("font_color", "Button", bt)
	ui_theme.set_color("font_hover_color", "Button", bt)
	ui_theme.set_color("font_pressed_color", "Button", bt)
	ui_theme.set_color("font_disabled_color", "Button", Color(bt, 0.5))
	var panel := StyleBoxFlat.new()
	panel.bg_color = pal["panel"]
	panel.set_corner_radius_all(32)
	panel.shadow_color = Color(0, 0, 0, 0.25)
	panel.shadow_size = 18
	panel.set_content_margin_all(36)
	ui_theme.set_stylebox("panel", "PanelContainer", panel)
	if board:
		board.set_palette(pal)
	if logo:
		logo.ink = pal["ink"]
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
	b.pressed.connect(func(): Sfx.play("click", 1.0, -6.0, 0.06))
	b.pressed.connect(cb)
	b.focus_mode = Control.FOCUS_NONE
	return b


func _show(screen: Control) -> void:
	for s in [home, select, play, album]:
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
var home_daily: Button
var logo: LogoView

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
	logo = LogoView.new()
	logo.custom_minimum_size = Vector2(520, 200)
	v.add_child(logo)
	v.add_child(_label("ARROW BLOOM", 56))
	home_coins = _label("", 26)
	v.add_child(home_coins)
	home_play = _button("Play", func(): _start_level(int(Save.data["level"])), 40)
	_accent_button(home_play, Color("#FF7A3D"))
	v.add_child(home_play)
	home_daily = _button("Daily puzzle", _start_daily, 30)
	_accent_button(home_daily, Color("#22A06B"))
	v.add_child(home_daily)
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 18)
	g.add_theme_constant_override("v_separation", 18)
	v.add_child(g)
	var items := [
		["Challenge", _open_challenge], ["Album", _open_album],
		["Levels", func(): _refresh_select(); _show(select)], ["Shop", _open_shop],
		["Themes", _open_themes], ["Stats", _open_stats],
		["Settings", _open_settings],
	]
	for it in items:
		var b := _button(it[0], it[1], 28)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		g.add_child(b)
	info_label = _label("", 20)
	info_label.modulate.a = 0.6
	v.add_child(info_label)


func _refresh_home() -> void:
	var n := int(Save.data["level"])
	home_play.text = "Play  ·  Level %d" % n
	var streak := Save.current_streak()
	if Save.daily_done_today():
		home_daily.text = "Daily done  ·  streak %d" % streak
	else:
		home_daily.text = "Daily puzzle" + ("  ·  streak %d" % streak if streak > 0 else "")
	home_coins.text = "Coins %d   ·   Hints %d" % [Save.coins(), Save.hints()]
	info_label.text = "Version %s" % ProjectSettings.get_setting("application/config/version", "0.5")


# ---------------------------------------------------------------- level select

var grid: VBoxContainer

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
	grid = VBoxContainer.new()
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("separation", 14)
	sc.add_child(grid)


func _refresh_select() -> void:
	for c in grid.get_children():
		c.queue_free()
	var unlocked := int(Save.data["level"])
	var total := mini(LevelSource.count(), maxi(unlocked + 10, 30))
	var section: GridContainer = null
	for n in range(1, total + 1):
		if (n - 1) % LevelSource.ALBUM_SIZE == 0:
			var a := (n - 1) / LevelSource.ALBUM_SIZE
			var first := a * LevelSource.ALBUM_SIZE + 1
			var last := mini(first + LevelSource.ALBUM_SIZE - 1, LevelSource.count())
			var won := 0
			for k in range(first, last + 1):
				if k < unlocked:
					won += 1
			var head := _label("%s  ·  %d/%d" % [LevelSource.album_of(n), won, last - first + 1], 30)
			head.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			if a > 0:
				head.custom_minimum_size = Vector2(0, 70)
				head.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
			grid.add_child(head)
			section = GridContainer.new()
			section.columns = 5
			section.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			section.add_theme_constant_override("h_separation", 14)
			section.add_theme_constant_override("v_separation", 14)
			grid.add_child(section)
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
		section.add_child(b)
	if unlocked == 1:
		return
	# Scroll so the current level is in view.
	await get_tree().process_frame
	var sc := grid.get_parent() as ScrollContainer
	for sec in grid.get_children():
		if sec is GridContainer:
			for b in sec.get_children():
				if b is Button and b.text == str(mini(unlocked, total)):
					sc.scroll_vertical = int(b.global_position.y - sc.global_position.y + sc.scroll_vertical - 200)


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
	var menu_btn := _button("Menu", func():
		_track_quit()
		_show(home), 26)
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
	board.offset_bottom = -250
	play.add_child(board)
	board.wrong_tap.connect(_on_wrong)
	board.escaped.connect(_on_escaped)
	board.cleared.connect(_on_cleared)
	board.touched.connect(func(): idle = 0.0)
	board.locked_tap.connect(func(_i): _toast("Locked: clear the arrow with the key first"))
	board.combo_reached.connect(func(n):
		earned += 1
		Sfx.play("coin")
		_refresh_hud())

	var bottom := HBoxContainer.new()
	bottom.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bottom.offset_left = 40
	bottom.offset_right = -40
	bottom.offset_top = -140
	bottom.offset_bottom = -40
	bottom.alignment = BoxContainer.ALIGNMENT_CENTER
	bottom.add_theme_constant_override("separation", 24)
	play.add_child(bottom)
	var restart := _button("Restart", _restart, 30)
	restart.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(restart)
	hint_btn = _button("Hint", _use_hint, 30)
	hint_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_accent_button(hint_btn, Color("#22A06B"))
	bottom.add_child(hint_btn)

	# Boosters, bought with coins.
	var boosters := HBoxContainer.new()
	boosters.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	boosters.offset_left = 60
	boosters.offset_right = -60
	boosters.offset_top = -232
	boosters.offset_bottom = -158
	boosters.alignment = BoxContainer.ALIGNMENT_CENTER
	boosters.add_theme_constant_override("separation", 18)
	play.add_child(boosters)
	var mag := _button("Magnet · %d" % MAGNET_PRICE, _use_magnet, 24)
	mag.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_accent_button(mag, Color("#8B5CF6"))
	boosters.add_child(mag)
	var xr := _button("X-ray · %d" % XRAY_PRICE, _use_xray, 24)
	xr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_accent_button(xr, Color("#0EA5E9"))
	boosters.add_child(xr)


func _pay(price: int) -> bool:
	if Save.coins() + earned < price:
		_offer_ad("Not enough coins", "Watch an ad for 50 coins?", func():
			Save.add_coins(50)
			_refresh_hud())
		return false
	if Save.coins() >= price:
		Save.spend(price)
	else:
		_spend_earned(price)
	_refresh_hud()
	return true


func _use_magnet() -> void:
	if board.locked or not _pay(MAGNET_PRICE):
		return
	var n := board.magnet()
	Analytics.track("booster_used", {"level": _level_key(), "booster": "magnet", "cleared": n})
	_toast("Magnet pulled out %d arrows" % n)


func _use_xray() -> void:
	if board.locked or not _pay(XRAY_PRICE):
		return
	board.start_xray(5.0)
	Analytics.track("booster_used", {"level": _level_key(), "booster": "xray"})
	_toast("Green paths are clear, red ones are blocked")


func _level_key() -> String:
	match mode:
		"daily": return "daily-%d" % _today_seed()
		"challenge": return "challenge-%d" % challenge_code
	return str(level_no)


func _track_quit() -> void:
	if play.visible and not board.locked and board.state.remaining > 0:
		Analytics.track("level_quit", {"level": _level_key(), "left": board.state.remaining, "time": elapsed})


func _start_level(n: int) -> void:
	var l := LevelSource.get_level(n)
	if l.is_empty():
		_toast("More levels coming soon")
		_show(home)
		return
	level_no = n
	mode = "level"
	_start_board(l, "%d · %s" % [n, l["name"]])


func _today_seed() -> int:
	var d := Time.get_date_dict_from_system()
	return d["year"] * 10000 + d["month"] * 100 + d["day"]


func _start_daily() -> void:
	var d := Time.get_date_dict_from_system()
	const MONTHS := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
	var l := LevelSource.get_seeded(_today_seed(), "Daily · %s %d" % [MONTHS[d["month"] - 1], d["day"]])
	mode = "daily"
	_start_board(l, l["name"])


func _start_challenge(code: int) -> void:
	challenge_code = clampi(code, 100000, 999999)
	var l := LevelSource.get_seeded(challenge_code * 7919 + 13, "Challenge %d" % challenge_code)
	mode = "challenge"
	_start_board(l, l["name"])


func _start_board(l: Dictionary, title: String) -> void:
	var n := level_no
	hearts = MAX_HEARTS
	hearts_lost = 0
	earned = 0
	idle = 0.0
	elapsed = 0.0
	wrong_streak = 0
	Analytics.track("level_start", {"level": "daily-%d" % _today_seed() if mode == "daily" else ("challenge-%d" % challenge_code if mode == "challenge" else str(level_no))})
	board.load_level(l, pal)
	title_label.text = title
	_refresh_hud()
	_show(play)
	hint_btn.scale = Vector2.ONE
	if mode == "level" and n == 1:
		_toast("Tap an arrow whose path is clear")
		board.tutorial_arrow = board.state.best_hint()
		tutorial_steps = 0
	elif _first_time(l, "Lock", "seen_lock"):
		_toast("Purple locks open when their key arrow leaves")
	elif _first_time(l, "TwoWay", "seen_two_way"):
		_toast("Two-headed arrows can leave either way. Tap the end you want")
	elif _first_time(l, "Chain", "seen_chain"):
		_toast("Orange chain arrows take their neighbours with them")
	elif _first_time(l, "Coin", "seen_coin"):
		_toast("Gold arrows pay bonus coins")
	elif l.get("shape", "rect") != "rect" and n < 20 and mode == "level":
		_toast("Picture board! Clear it to add it to your album")


func _first_time(l: Dictionary, k: String, flag: String) -> bool:
	if Save.data.get(flag, false) or not _has_kind(l, k):
		return false
	Save.data[flag] = true
	Save.save()
	return true


func _has_kind(l: Dictionary, k: String) -> bool:
	for a in l["arrows"]:
		if k == "Lock" and a.get("key", null) != null:
			return true
		if k == "TwoWay" and a.get("two_way", false):
			return true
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
	elapsed += delta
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
	Analytics.track("hint_used", {"level": _level_key()})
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
	hearts_view.lose(hearts)
	get_tree().create_timer(0.18).timeout.connect(func(): Sfx.play("heart", 1.0, -3.0))
	Analytics.track("wrong_tap", {"level": _level_key()})
	hearts_lost += 1
	_refresh_hud()
	if hearts <= 0:
		board.locked = true
		Sfx.play("lose")
		Analytics.track("level_lose", {"level": _level_key(), "left": board.state.remaining, "time": elapsed})
		get_tree().create_timer(0.4).timeout.connect(_show_lose)


func _on_escaped(_ids: Array, cells: int, coin_arrows: int, chain: bool) -> void:
	wrong_streak = 0
	if tutorial_steps >= 0 and mode == "level" and level_no == 1:
		tutorial_steps += 1
		if tutorial_steps < 3 and board.state.remaining > 0:
			board.tutorial_arrow = board.state.best_hint()
			if tutorial_steps == 1:
				_toast("Nice! Blocked arrows bounce back and cost a heart")
		else:
			tutorial_steps = -1
			board.tutorial_arrow = -1
			if board.state.remaining > 0:
				_toast("Now find the free arrows yourself")
	# Coins from arrow length: 1 coin per 5 cells, plus coin arrows.
	earned += cells / 5 + coin_arrows * 5
	if coin_arrows > 0:
		Sfx.play("coin")
		_toast("+%d coins" % (coin_arrows * 5))
	elif chain:
		_toast("Chain combo!")
	_refresh_hud()


## Interstitial placeholder: every 3rd level from level 15, unless ads removed.
func _next_level() -> void:
	var n := level_no + 1
	if n > LevelSource.count():
		_panel("All %d levels cleared!" % LevelSource.count(), "You finished every album. New albums are on the way. Until then, keep your streak going with the daily puzzle or send a friend a challenge.", -1, "", [
			["Daily puzzle", _start_daily, Color("#FF7A3D")],
			["Challenge", _open_challenge, null],
			["Menu", func(): _show(home), null],
		])
		return
	if level_no >= 15 and level_no % 3 == 0 and not Save.data.get("no_ads", false):
		Analytics.track("ad_interstitial", {"level": str(level_no)})
		_panel("Ad placeholder", "An interstitial ad shows here in the real build. Remove Ads in the shop turns these off.", -1, "", [
			["Continue", func(): _start_level(n), Color("#FF7A3D")],
		])
		return
	_start_level(n)


func _restart() -> void:
	_track_quit()
	match mode:
		"daily": _start_daily()
		"challenge": _start_challenge(challenge_code)
		_: _start_level(level_no)


func _on_cleared() -> void:
	Analytics.track("level_win", {"level": _level_key(), "time": elapsed, "hearts_lost": hearts_lost})
	var stars := 3 - mini(hearts_lost, 2)
	var bonus := 10 + (5 if hearts_lost == 0 else 0)
	var shape: String = board.level.get("shape", "rect")
	var picture := shape != "rect"
	var new_picture: bool = picture and not Save.data["pictures"].has(shape)
	if picture:
		Save.data["pictures"][shape] = true
	var title := "Level %d complete" % level_no
	var msg := "Board cleared"
	if picture:
		msg = "You revealed the %s!" % _shape_title(shape)
		if new_picture:
			msg += " New picture for your album."
	var buttons := []
	match mode:
		"level":
			Save.record_win(level_no, stars)
			buttons = [["Next level", _next_level, Color("#FF7A3D")], ["Menu", func(): _show(home), null]]
			if picture:
				buttons.insert(1, ["Share picture", func(): _share_picture(shape), null])
		"daily":
			title = "Daily puzzle done"
			if not Save.daily_done_today():
				var streak := Save.record_daily()
				bonus += 30 + 5 * mini(streak, 10)
				msg = "Streak: %d day%s. Come back tomorrow for a new board." % [streak, "" if streak == 1 else "s"]
			else:
				msg = "Already counted today. New board tomorrow."
			buttons = [["Menu", func(): _show(home), Color("#FF7A3D")]]
		"challenge":
			title = "Challenge %d cleared" % challenge_code
			var share := "I cleared Arrow Bloom challenge %d in %ds with %d star%s. Can you beat it? Open Challenge and enter %d." % [challenge_code, int(elapsed), stars, "" if stars == 1 else "s", challenge_code]
			msg = "Time %ds. Send your friend this code: %d" % [int(elapsed), challenge_code]
			buttons = [
				["Copy challenge message", func():
					DisplayServer.clipboard_set(share)
					_toast("Copied. Paste it to a friend"), Color("#FF7A3D")],
				["New challenge", func(): _start_challenge(randi_range(100000, 999999)), null],
				["Menu", func(): _show(home), null],
			]
	earned += bonus
	Save.add_coins(earned)
	Save.save()
	var earned_now := earned
	earned = 0
	_refresh_hud()
	get_tree().create_timer(0.9).timeout.connect(func():
		Sfx.play("win")
		_panel(title, msg, stars, "+%d coins" % earned_now, buttons))


# ---------------------------------------------------------------- share

const SHARE_URL := "https://yasserlhmd.github.io/arrow-bloom/"
const SHARE_JS := """
window.abShare = async function (b64, name, text) {
  const bin = atob(b64); const u = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) u[i] = bin.charCodeAt(i);
  const f = new File([u], name, {type: 'image/png'});
  try {
    if (navigator.canShare && navigator.canShare({files: [f]})) { await navigator.share({files: [f], text}); return 'shared'; }
  } catch (e) { if (e && e.name === 'AbortError') return 'cancelled'; }
  const a = document.createElement('a'); a.href = URL.createObjectURL(f); a.download = name;
  document.body.appendChild(a); a.click(); a.remove();
  try { await navigator.clipboard.writeText(text); } catch (e) {}
  return 'downloaded';
};
"""
var last_share_png := PackedByteArray()


## Renders a picture card off screen and returns it as PNG bytes
## (empty when the renderer can't read pixels back, e.g. headless).
func _render_share_png(shape: String) -> PackedByteArray:
	var sh := {}
	for x in _shapes():
		if x["name"] == shape:
			sh = x
	if sh.is_empty() or DisplayServer.get_name() == "headless":
		return PackedByteArray()
	var vp := SubViewport.new()
	vp.size = Vector2i(720, 900)
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var art := ShareArt.new()
	art.rows = sh["rows"]
	art.title = sh["title"]
	art.color = BoardView.PICTURE_COLORS.get(shape, Color("#5B6CFF"))
	art.font = ui_theme.default_font if ui_theme.default_font else ThemeDB.fallback_font
	art.size = Vector2(vp.size)
	vp.add_child(art)
	add_child(vp)
	var img: Image = null
	for attempt in 3:
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
		img = vp.get_texture().get_image()
		if img and not img.is_empty() and img.get_pixel(360, 4) != Color(0, 0, 0, 1):
			break
		vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	vp.queue_free()
	if img == null or img.is_empty():
		return PackedByteArray()
	return img.save_png_to_buffer()


func _share_picture(shape: String) -> void:
	var title := _shape_title(shape)
	var text := "I revealed the %s in Arrow Bloom, a free arrow puzzle. Play: %s" % [title, SHARE_URL]
	Analytics.track("share_picture", {"shape": shape})
	var png := await _render_share_png(shape)
	last_share_png = png
	var file := "arrow-bloom-%s.png" % shape
	if OS.has_feature("web") and not png.is_empty():
		JavaScriptBridge.eval(SHARE_JS, true)
		JavaScriptBridge.eval("window.abShare(%s, %s, %s)" % [JSON.stringify(Marshalls.raw_to_base64(png)), JSON.stringify(file), JSON.stringify(text)], true)
		_toast("Picture ready to share")
		return
	DisplayServer.clipboard_set(text)
	if not png.is_empty():
		var path := "user://" + file
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f:
			f.store_buffer(png)
			f.close()
			_toast("Picture saved. Share text copied")
			return
	_toast("Copied. Paste it to a friend")


func _shape_title(shape: String) -> String:
	for sh in _shapes():
		if sh["name"] == shape:
			return sh["title"]
	return shape.capitalize()


func _shapes() -> Array:
	if shapes.is_empty():
		var f := FileAccess.open("res://levels/shapes.json", FileAccess.READ)
		if f:
			var parsed = JSON.parse_string(f.get_as_text())
			if parsed is Array:
				shapes = parsed
	return shapes


# ---------------------------------------------------------------- challenge

func _open_challenge() -> void:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	var input := LineEdit.new()
	input.placeholder_text = "6-digit code"
	input.max_length = 6
	input.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input.add_theme_font_size_override("font_size", 30)
	input.alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(input)
	var go := _button("Play", func():
		if input.text.is_valid_int() and input.text.length() == 6:
			_start_challenge(int(input.text))
		else:
			_toast("Enter the 6-digit code your friend sent"), 28)
	box.add_child(go)
	_panel("Friend challenge", "Everyone with the same code gets the same board. Beat your friend's time and stars.", -1, "", [
		["Start a new challenge", func(): _start_challenge(randi_range(100000, 999999)), Color("#FF7A3D")],
		["Close", func(): overlay.visible = false, null],
	], box)


# ---------------------------------------------------------------- stats

func _open_stats() -> void:
	var lines := Analytics.summary_lines(12)
	var body := "Kept on this device only. Nothing is sent." if lines.is_empty() else "\n".join(lines)
	var box := ScrollContainer.new()
	box.custom_minimum_size = Vector2(0, 520)
	box.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var l := _label(body, 20)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(l)
	var total_wins := 0
	for k in Analytics.levels:
		total_wins += int(Analytics.levels[k]["wins"])
	_panel("Your stats", "", -1, "%d boards cleared · streak %d" % [total_wins, Save.current_streak()], [
		["Close", func(): overlay.visible = false, null],
	], box)


# ---------------------------------------------------------------- themes

func _open_settings() -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	var rows := [
		["Sound effects", "enabled"], ["Music", "music_on"],
		["Vibration", "haptics"], ["Reduce motion", "reduced_motion"],
	]
	for r in rows:
		var cb := CheckButton.new()
		cb.text = r[0]
		cb.add_theme_font_size_override("font_size", 30)
		cb.focus_mode = Control.FOCUS_NONE
		cb.button_pressed = bool(Sfx.get(r[1]))
		var prop: String = r[1]
		cb.toggled.connect(func(on: bool):
			Sfx.set(prop, on)
			Sfx.play("click", 1.0, -6.0)
			if prop == "haptics" and on:
				Sfx.buzz(20, 0.5))
		box.add_child(cb)
	_panel("Settings", "", -1, "", [["Done", func(): overlay.visible = false, Color("#FF7A3D")]], box)


func _open_themes() -> void:
	var owned: Array = Save.data.get("owned_themes", [])
	var buttons := []
	for key in Palette.THEMES:
		var t: Dictionary = Palette.THEMES[key]
		var have: bool = t["price"] == 0 or key in owned
		var label: String = t["title"]
		if Save.data.get("theme", "light") == key:
			label += "  (in use)"
		elif not have:
			label += "  ·  %d coins" % t["price"]
		var k: String = key
		buttons.append([label, func(): _pick_theme(k), t])
	buttons.append(["Close", func(): overlay.visible = false, null])
	_panel("Themes", "Light, dark and high contrast are free. Earn coins to unlock the others.", -1, "Coins: %d" % Save.coins(), buttons)


func _pick_theme(key: String) -> void:
	var t: Dictionary = Palette.THEMES[key]
	var owned: Array = Save.data.get("owned_themes", [])
	if t["price"] > 0 and not key in owned:
		if not Save.spend(t["price"]):
			_toast("Not enough coins yet")
			return
		owned.append(key)
		Save.data["owned_themes"] = owned
		Analytics.track("theme_bought", {"theme": key})
	Save.data["theme"] = key
	Save.save()
	pal = Palette.get_theme(key)
	_apply_theme()
	_refresh_home()
	overlay.visible = false
	_toast("%s theme on" % t["title"])


# ---------------------------------------------------------------- album

func _build_album() -> void:
	album = Control.new()
	album.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(album)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	v.offset_left = 30
	v.offset_right = -30
	v.offset_top = 40
	v.offset_bottom = -30
	v.add_theme_constant_override("separation", 18)
	album.add_child(v)
	var top := HBoxContainer.new()
	top.add_child(_button("Back", func(): _show(home)))
	var t := _label("Album", 40)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(t)
	v.add_child(top)
	album_count = _label("", 26)
	v.add_child(album_count)
	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(sc)
	album_grid = GridContainer.new()
	album_grid.columns = 2
	album_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	album_grid.add_theme_constant_override("h_separation", 18)
	album_grid.add_theme_constant_override("v_separation", 18)
	sc.add_child(album_grid)


func _open_album() -> void:
	for c in album_grid.get_children():
		c.queue_free()
	var got := 0
	for sh in _shapes():
		var card := PictureCard.new()
		card.rows = sh["rows"]
		card.title = sh["title"]
		card.collected = Save.data["pictures"].has(sh["name"])
		card.color = BoardView.PICTURE_COLORS.get(sh["name"], Color("#5B6CFF"))
		card.ink = _ink()
		card.custom_minimum_size = Vector2(0, 300)
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		album_grid.add_child(card)
		if card.collected:
			got += 1
			var nm: String = sh["name"]
			card.mouse_filter = Control.MOUSE_FILTER_STOP
			card.gui_input.connect(func(ev: InputEvent):
				if (ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT) or (ev is InputEventScreenTouch and ev.pressed):
					_share_picture(nm))
	album_count.text = "%d of %d pictures collected. Tap one to share it." % [got, _shapes().size()]
	_show(album)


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
	buttons.append(["Restart (free)", _restart, null])
	_panel("Out of hearts", "That arrow was blocked. Keep going?", -1, "", buttons)


func _revive() -> void:
	overlay.visible = false
	hearts = 1
	board.locked = false
	_refresh_hud()


# ---------------------------------------------------------------- overlays

func _panel(title: String, body: String, stars: int, extra: String, buttons: Array, custom: Control = null) -> void:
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
	if custom:
		v.add_child(custom)
	for b in buttons:
		var btn := _button(b[0], b[1], 30)
		if b[2] is Dictionary:
			# Theme swatch: the button shows the theme's own colours.
			for st in ["normal", "hover", "pressed"]:
				var sb := StyleBoxFlat.new()
				sb.bg_color = Color(b[2]["bg"])
				sb.border_color = Color(b[2]["button"])
				sb.set_border_width_all(4)
				sb.set_corner_radius_all(22)
				sb.content_margin_top = 16
				sb.content_margin_bottom = 16
				btn.add_theme_stylebox_override(st, sb)
			for fc in ["font_color", "font_hover_color", "font_pressed_color"]:
				btn.add_theme_color_override(fc, Color(b[2]["ink"]))
		elif b[2] != null:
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
		["Starter pack: 1000 coins, 5 hints, no ads (stub)", func():
			Save.add_coins(1000)
			Save.data["hints"] = Save.hints() + 5
			Save.data["no_ads"] = true
			Save.save()
			Analytics.track("purchase_stub", {"item": "starter_pack"})
			_refresh_home()
			overlay.visible = false
			_toast("Starter pack added (test only)"), Color("#FF7A3D")],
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
	var lost := -1
	var lost_t := 1.0

	## Animate the heart at index i breaking away.
	func lose(i: int) -> void:
		lost = i
		lost_t = 0.0

	func _process(delta: float) -> void:
		if lost_t < 1.0:
			lost_t += delta * 2.2
			queue_redraw()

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
			if i == lost and lost_t < 1.0:
				# The lost heart swells, drops and fades over its empty slot.
				var u := lost_t
				var rr := r * (1.0 + u * 0.5)
				var cc := c + Vector2(sin(u * 30.0) * 4.0 * (1.0 - u), u * u * 40.0)
				var hc := Color("#E5484D", 1.0 - u)
				draw_circle(cc + Vector2(-rr * 0.5, -rr * 0.2), rr * 0.58, hc)
				draw_circle(cc + Vector2(rr * 0.5, -rr * 0.2), rr * 0.58, hc)
				draw_colored_polygon(PackedVector2Array([
					cc + Vector2(-rr * 1.06, -rr * 0.05), cc + Vector2(rr * 1.06, -rr * 0.05), cc + Vector2(0, rr * 1.0)
				]), hc)


class LogoView extends Control:
	var t := 0.0
	var ink := Color("#2B2D42")

	func _process(delta: float) -> void:
		t += delta
		queue_redraw()

	func _draw() -> void:
		var c := size / 2
		var cols := [ink, Color("#FF7A3D"), Color("#22A06B"), Color("#E9B10A")]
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
	var t := 0.0
	var played := 0
	const FIRST := 0.3
	const GAP := 0.24

	func _process(delta: float) -> void:
		if t > FIRST + GAP * 3 + 0.4:
			return
		t += delta
		# Each earned star lands with its own note, one step higher.
		while played < stars and t >= FIRST + played * GAP:
			Sfx.play("star", Sfx.step_pitch(played * 2), -2.0, 0.0)
			Sfx.buzz(12 + played * 6, 0.3 + played * 0.15)
			played += 1
		queue_redraw()

	func _draw() -> void:
		var gap := radius * 2.6
		var start := size.x / 2 - gap
		for i in 3:
			var c := Vector2(start + i * gap, size.y / 2)
			var earned := i < stars
			var k := clampf((t - FIRST - i * GAP) / 0.22, 0.0, 1.0) if earned else 1.0
			var sc := 1.0 + 2.7 * pow(k - 1.0, 3.0) + 1.7 * pow(k - 1.0, 2.0) if earned else 1.0
			if earned and k < 1.0 and k > 0.0:
				draw_arc(c, radius * (1.0 + k * 1.2), 0, TAU, 32, Color("#F2A900", 1.0 - k), 4.0, true)
			var pts := PackedVector2Array()
			for kk in 10:
				var r := (radius if kk % 2 == 0 else radius * 0.45) * sc
				var a := -PI / 2 + kk * PI / 5
				pts.append(c + Vector2(cos(a), sin(a)) * r)
			draw_colored_polygon(pts, Color(0.6, 0.6, 0.65, 0.35))
			if earned and k > 0.0:
				draw_colored_polygon(pts, Color("#F2A900"))


class PictureCard extends Control:
	var rows: Array = []
	var title := ""
	var collected := false
	var color := Color.WHITE
	var ink := Color.BLACK

	func _draw() -> void:
		var bg := Color(color, 0.12) if collected else Color(0.5, 0.5, 0.55, 0.12)
		draw_rect(Rect2(Vector2.ZERO, size), bg)
		var h := rows.size()
		var w := 0
		for r in rows:
			w = maxi(w, String(r).length())
		var area := Rect2(16, 16, size.x - 32, size.y - 80)
		var c := minf(area.size.x / w, area.size.y / h)
		var o := area.position + (area.size - Vector2(w, h) * c) / 2
		for y in h:
			var r: String = rows[y]
			for x in r.length():
				if r[x] == "#":
					var rect := Rect2(o + Vector2(x, y) * c, Vector2(c, c)).grow(-c * 0.08)
					if collected:
						draw_rect(rect, color)
					else:
						draw_rect(rect, Color(0.55, 0.55, 0.6, 0.35), false, 1.5)
		var font := get_theme_default_font()
		var label := title if collected else "Locked: %s" % title
		var ts := font.get_string_size(label, HORIZONTAL_ALIGNMENT_CENTER, -1, 26)
		draw_string(font, Vector2((size.x - ts.x) / 2, size.y - 24), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 26, ink if collected else Color(ink, 0.5))


## The image a player shares: their revealed picture on a card.
class ShareArt extends Control:
	var rows: Array = []
	var title := ""
	var color := Color.WHITE
	var font: Font

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color("#FFFDF8"))
		draw_rect(Rect2(0, 0, size.x, 12), color)
		var ink := Color("#1D1B26")
		_center("Arrow Bloom", 96, 44, ink)
		var h := rows.size()
		var w := 0
		for r in rows:
			w = maxi(w, String(r).length())
		var area := Rect2(60, 140, size.x - 120, size.y - 330)
		var c := minf(area.size.x / w, area.size.y / h)
		var o := area.position + (area.size - Vector2(w, h) * c) / 2
		for y in h:
			var r: String = rows[y]
			for x in r.length():
				if r[x] == "#":
					var rect := Rect2(o + Vector2(x, y) * c, Vector2(c, c)).grow(-c * 0.07)
					draw_rect(rect, color)
					draw_rect(Rect2(rect.position, Vector2(rect.size.x, rect.size.y * 0.22)), Color(1, 1, 1, 0.22))
		_center("I revealed the %s!" % title, size.y - 130, 40, ink)
		_center("Free arrow puzzle · yasserlhmd.github.io/arrow-bloom", size.y - 70, 24, Color(ink, 0.6))

	func _center(t: String, y: float, fs: int, col: Color) -> void:
		var ts := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(font, Vector2((size.x - ts.x) / 2, y), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
