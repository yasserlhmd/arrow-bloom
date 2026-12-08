class_name Welcome
extends PanelContainer
## The welcome card on the home screen: greets the player by name, says when
## they last played, opens today's gift and shows the daily streak.
##
## Rules:
##  - Once a day, the first time Home shows after training (Save "welcome_day").
##    Settings > Gameplay > Welcome card turns it off; the gift pill stays.
##  - It takes the place of the album garden (the hero card), so PLAY and every other
##    button stay where they are and keep working. Tapping PLAY, leaving Home
##    or the close button ends it at once; the gift is claimed either way.
##  - Quick: the whole show is about 2.2 s. A tap jumps to the end, a second
##    tap closes it, and it folds away by itself a few seconds later.
##  - Reduce motion: no movement, the finished card fades in, coins go straight
##    to the wallet.
##  - The name comes from the Profile class when it exists (found by class
##    name, so there is no compile-time dependency on it).

## Show automatically (off in tests, demos and screenshot runs).
static var auto := true

const END := 2.2          # the show is finished
const OPEN := 1.25        # the gift box opens
const STAY := 6.0         # seconds after END before it folds away
const COINS_FLYING := 6
const ICE := Color("#5BC0EB")
const FLAME := Color("#FF7A3D")

var main
var t := 0.0
var showing := false
var _closing := false
var _calm := false
var _gift_ready := false
var _gift_coins := 0
var _claimed := false
var _coins_before := 0
var _streak := 0
var _hidden: Array = []      # greeting + logo, hidden while the card shows
var _title: Label
var _sub: Label
var _gift_title: Label
var _gift_note: Label
var _streak_note: Label
var _gift_art: Art
var _streak_art: Art
var _avatar: Art
var _wait := 0


func _init(m) -> void:
	main = m
	name = "Welcome"
	mouse_filter = Control.MOUSE_FILTER_STOP
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	visible = false
	_build()


# ---------------------------------------------------------------- public

## Shows the card if it is due today. Safe to call every time Home shows.
func maybe_show(force := false) -> void:
	if showing or not is_instance_valid(main) or not main.home.visible:
		return
	if not force and (not auto or not due()):
		return
	# Wait for the splash to finish (and for any popup to close).
	if main.has_node("Splash") or main.overlay.visible:
		_wait += 1
		if _wait < 400:
			main.get_tree().create_timer(0.25).timeout.connect(maybe_show.bind(force))
		return
	_wait = 0
	start()


## True when today's card has not been shown yet, training is done and the
## player has not turned it off (Settings > Gameplay > Welcome card).
func due() -> bool:
	return bool(Save.data.get("settings", {}).get("welcome_card", true)) and main._trained() and str(Save.data.get("welcome_day", "")) != Time.get_date_string_from_system()


func start() -> void:
	Save.data["welcome_day"] = Time.get_date_string_from_system()
	Save.save()
	showing = true
	_closing = false
	_claimed = false
	_calm = Sfx.reduced_motion
	t = END if _calm else 0.0
	_gift_ready = main._gift_ready()
	_gift_coins = int(main.GIFT_COINS)
	_coins_before = Save.coins()
	_streak = Save.current_streak()
	_fill_text()
	# Take the place of the greeting and the logo.
	var at: Control = main.home_hero
	var box := at.get_parent()
	if get_parent() != box:
		if get_parent():
			get_parent().remove_child(self)
		box.add_child(self)
	box.move_child(self, at.get_index())
	var h := 0.0
	_hidden = [main.home_hero]
	for c in _hidden:
		if c.visible:
			h += c.size.y
		c.visible = false
	custom_minimum_size.y = h
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	visible = true
	modulate.a = 0.0
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 1.0, 0.25 if _calm else 0.3)
	if _calm and _gift_ready:
		_claim(false)
	Analytics.track("welcome_shown", {"streak": _streak, "gift": _gift_ready})
	set_process(true)


## Ends the card. instant = no fade (PLAY was tapped or Home is closing).
func close(instant := false) -> void:
	if not showing or _closing:
		return
	if _gift_ready and not _claimed:
		_claim(false)
	_closing = true
	if instant:
		_remove()
		return
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 0.0, 0.25)
	tw.tween_callback(_remove)


# ---------------------------------------------------------------- build

func _build() -> void:
	var m := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		m.add_theme_constant_override("margin_" + side, 22)
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(m)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.add_child(v)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 16)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(head)
	_avatar = Art.new(self, "avatar")
	_avatar.custom_minimum_size = Vector2(84, 84)
	_avatar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(_avatar)
	var hv := VBoxContainer.new()
	hv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hv.add_theme_constant_override("separation", 2)
	hv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(hv)
	_title = _lbl(36)
	hv.add_child(_title)
	_sub = _lbl(22)
	_sub.modulate.a = 0.7
	hv.add_child(_sub)
	var x := Button.new()
	x.flat = true
	x.focus_mode = Control.FOCUS_NONE
	x.custom_minimum_size = Vector2(56, 56)
	x.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	x.tooltip_text = tr("Close")
	var xi := Art.new(self, "x")
	xi.set_anchors_preset(Control.PRESET_FULL_RECT)
	x.add_child(xi)
	x.pressed.connect(func():
		Sfx.play("click", 1.0, -6.0, 0.06)
		close())
	head.add_child(x)

	var tiles := HBoxContainer.new()
	tiles.add_theme_constant_override("separation", 14)
	tiles.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(tiles)
	var g := _tile(tiles, FLAME.lerp(Color("#FFD24A"), 0.3))
	_gift_art = Art.new(self, "gift")
	_gift_art.custom_minimum_size = Vector2(0, 116)
	g.add_child(_gift_art)
	_gift_title = _lbl(28, true)
	g.add_child(_gift_title)
	_gift_note = _lbl(19, true)
	_gift_note.modulate.a = 0.7
	g.add_child(_gift_note)
	var s := _tile(tiles, FLAME)
	_streak_art = Art.new(self, "streak")
	_streak_art.custom_minimum_size = Vector2(0, 116)
	s.add_child(_streak_art)
	var st := _lbl(28, true)
	st.text = tr("Day streak")
	st.name = "StreakTitle"
	s.add_child(st)
	_streak_note = _lbl(19, true)
	_streak_note.modulate.a = 0.7
	s.add_child(_streak_note)
	gui_input.connect(_on_input)
	set_process(false)


func _lbl(size: int, center := false) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if center:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return l


func _tile(row: HBoxContainer, tint: Color) -> VBoxContainer:
	var p := PanelContainer.new()
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(tint, 0.13)
	sb.set_corner_radius_all(22)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 10
	sb.content_margin_bottom = 12
	p.add_theme_stylebox_override("panel", sb)
	p.set_meta("tint", tint)
	row.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 2)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(v)
	return v


## Colours follow the current theme (called by main._apply_theme too).
func restyle() -> void:
	var sb := StyleBoxFlat.new()
	sb.bg_color = main.pal["panel"]
	sb.border_color = Color(main._ink(), 0.1)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(30)
	sb.shadow_color = Color(0, 0, 0, 0.08)
	sb.shadow_size = 10
	sb.shadow_offset = Vector2(0, 4)
	add_theme_stylebox_override("panel", sb)
	for l in find_children("*", "Label", true, false):
		l.add_theme_color_override("font_color", main._ink())


# ---------------------------------------------------------------- text

## The player's name from the Profile screen, or "" when there is none yet.
static func player_name() -> String:
	var s = profile_script()
	if s and s.has_method("display_name"):
		return str(s.call("display_name"))
	return ""


## The Profile class script (PR 22) if the game has it, else null.
static func profile_script():
	for c in ProjectSettings.get_global_class_list():
		if str(c.get("class", "")) == "Profile":
			return load(str(c["path"]))
	return null


## The headline: a time-of-day hello after a short break, "Welcome back"
## after half a day or more, "We missed you" after three days.
static func headline(name_: String, gap_s: int, hour: int) -> String:
	if gap_s >= 3 * 86400:
		return TranslationServer.translate("We missed you, %s!") % name_ if name_ != "" else TranslationServer.translate("We missed you!")
	if gap_s >= 12 * 3600 or gap_s <= 0:
		return TranslationServer.translate("Welcome back, %s!") % name_ if name_ != "" else TranslationServer.translate("Welcome back!")
	var part := "night" if hour < 5 else ("morning" if hour < 12 else ("afternoon" if hour < 17 else "evening"))
	if name_ != "":
		return TranslationServer.translate("Good %s, %%s!" % part) % name_
	return TranslationServer.translate("Good %s!" % part)


## "Last played 2 days ago" and friends. played = unix time, now = unix time,
## days = calendar days between them.
static func last_played_text(played: int, now: int, days: int) -> String:
	if played <= 0:
		return ""
	if days <= 0:
		return TranslationServer.translate("Last played a few minutes ago") if now - played < 3600 else TranslationServer.translate("Last played earlier today")
	if days == 1:
		return TranslationServer.translate("Last played yesterday")
	if days == 2:
		return TranslationServer.translate("Last played 2 days ago")
	if days <= 10:
		return TranslationServer.translate("Last played %d days ago") % days
	if days < 30:
		return TranslationServer.translate("It's been %d days since you last played") % days
	return TranslationServer.translate("Last played over a month ago")


## The line under the streak: what to do next to keep or start it.
static func streak_note(streak: int, done_today: bool, missed: int, ever: bool) -> String:
	if done_today:
		return TranslationServer.translate("Done for today. See you tomorrow!")
	if streak <= 0:
		return TranslationServer.translate("Your streak ended. Play the daily to start again") if ever else TranslationServer.translate("Play the daily puzzle to start one")
	if missed > 0:
		return TranslationServer.translate("A freeze saved your streak. Play the daily today!")
	return TranslationServer.translate("Play today's daily to keep it going")


func _fill_text() -> void:
	var now := int(Time.get_unix_time_from_system())
	var played := Save.last_played_at
	var bias: int = Time.get_time_zone_from_system().get("bias", 0)
	var days := 0
	if played > 0:
		days = int(floor((now + bias * 60) / 86400.0)) - int(floor((played + bias * 60) / 86400.0))
	_title.text = headline(player_name(), now - played if played > 0 else 0, int(Time.get_time_dict_from_system()["hour"]))
	_sub.text = last_played_text(played, now, days)
	_sub.visible = _sub.text != ""
	if _gift_ready:
		_gift_title.text = tr("Daily gift")
		_gift_note.text = tr("Opening...")
	else:
		_gift_title.text = tr("Gift claimed")
		_gift_note.text = tr("Next gift tomorrow")
	_streak_note.text = streak_note(_streak, Save.daily_done_today(), Save.missed_days(), not (Save.data.get("daily_done", []) as Array).is_empty())
	restyle()


# ---------------------------------------------------------------- show

func _process(delta: float) -> void:
	if not showing:
		set_process(false)
		return
	var before := t
	t += delta
	if before < OPEN and t >= OPEN and _gift_ready and not _claimed:
		_claim(true)
	if before < 0.7 and t >= 0.7 and not _calm:
		Sfx.play("pop", 1.2, -8.0)
	if t > END + STAY and not _closing:
		close()
	for a in [_gift_art, _streak_art, _avatar]:
		a.queue_redraw()


func _on_input(ev: InputEvent) -> void:
	if not (ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT):
		return
	accept_event()
	if t < END:
		# Skip to the end of the show.
		if _gift_ready and not _claimed:
			_claim(false)
		t = END
	else:
		close()


## Adds today's gift. fly = coins fly from the box to the wallet pill.
func _claim(fly: bool) -> void:
	if _claimed:
		return
	_claimed = true
	if not main._gift_ready():
		return
	main._claim_gift(true)
	_gift_title.text = tr("+%d coins") % _gift_coins
	_gift_note.text = tr("A new gift every day")
	if not fly or _calm or not is_inside_tree():
		return
	# The wallet counts up as the coins land.
	var pill: Array = main.home_coin
	pill[1].text = str(_coins_before)
	var from := _gift_art.get_global_rect().get_center()
	var to: Vector2 = (pill[2] as Control).get_global_rect().get_center()
	var k: float = main.home.scale.x
	for i in COINS_FLYING:
		var c := UiKit.CoinIcon.new(38)
		c.top_level = true
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
		c.scale = Vector2(k, k)
		main.add_child(c)
		var off := Vector2(randf_range(-50, 50), randf_range(-60, -10)) * k
		c.global_position = from - Vector2(19, 19) * k
		c.modulate.a = 0.0
		var tw := c.create_tween()
		tw.tween_interval(i * 0.06)
		tw.tween_property(c, "modulate:a", 1.0, 0.05)
		tw.parallel().tween_property(c, "global_position", from + off - Vector2(19, 19) * k, 0.18).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
		tw.tween_property(c, "global_position", to - Vector2(19, 19) * k, 0.45).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)
		var last := i == COINS_FLYING - 1
		var n := i
		tw.tween_callback(func():
			if is_instance_valid(main) and main.home_coin:
				var shown := _coins_before + int(round(float(_gift_coins) * (n + 1) / COINS_FLYING))
				main.home_coin[1].text = str(Save.coins() if last else shown)
				main.home_coin[2].pop()
				main._fit_pill(main.home_coin)
				Sfx.play("tick", 1.0 + n * 0.08, -10.0)
			c.queue_free())


func _remove() -> void:
	showing = false
	_closing = false
	set_process(false)
	visible = false
	for c in _hidden:
		if is_instance_valid(c):
			c.visible = true
	_hidden = []
	if is_instance_valid(main) and main.home_coin:
		main.home_coin[1].text = str(Save.coins())
		main._fit_pill(main.home_coin)


static func _ease_back(u: float) -> float:
	u = clampf(u, 0.0, 1.0)
	return 1.0 + 2.7 * pow(u - 1.0, 3.0) + 1.7 * pow(u - 1.0, 2.0)


# ---------------------------------------------------------------- art

## Drawn parts of the card: the avatar, the gift box and the streak flame.
class Art extends Control:
	var w: Welcome
	var kind := ""

	func _init(owner_: Welcome, k: String) -> void:
		w = owner_
		kind = k
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		match kind:
			"gift":
				_draw_gift()
			"streak":
				_draw_streak()
			"avatar":
				_draw_avatar()
			"x":
				var c := size / 2
				var r := 12.0
				var col: Color = Color(w.main._ink(), 0.55) if w.main else Color.GRAY
				draw_line(c - Vector2(r, r), c + Vector2(r, r), col, 4.0, true)
				draw_line(c + Vector2(-r, r), c + Vector2(r, -r), col, 4.0, true)

	func _draw_avatar() -> void:
		var c := size / 2
		var r := minf(size.x, size.y) / 2
		var u := clampf(w.t / 0.35, 0.0, 1.0)
		var e := Welcome._ease_back(u)
		draw_circle(c, r * e, Color(Welcome.FLAME, 0.16))
		for cl in ProjectSettings.get_global_class_list():
			if str(cl.get("class", "")) == "Profile":
				var s = load(str(cl["path"]))
				if s and s.has_method("draw_face") and s.has_method("avatar"):
					var av = s.call("avatar")
					var id := str(av.get("id", "")) if av is Dictionary else ""
					if id != "":
						s.call("draw_face", self, id, c, r * 0.85 * e)
						return
		# No profile yet: the little bloom, waving hello.
		UiKit.draw_bloom(self, c, r * 0.8 * e, 1.0, w.main._ink(), w.t if not w._calm else 0.0)

	func _draw_gift() -> void:
		var c := Vector2(size.x / 2, size.y * 0.58)
		var r := minf(size.y * 0.42, size.x * 0.3)
		var t := w.t
		var gold := Color("#FFD24A")
		var body := Welcome.FLAME
		if not w._gift_ready:
			# Already opened today: an open box with a tick.
			_box(c, r, body, gold, 1.0, 0.0)
			_tick(c + Vector2(r * 0.55, -r * 0.55), r * 0.3)
			return
		var drop := Welcome._ease_back((t - 0.35) / 0.4)
		var alpha := clampf((t - 0.35) / 0.15, 0.0, 1.0)
		if alpha <= 0.0:
			return
		var shake := 0.0
		if t > 0.85 and t < Welcome.OPEN:
			shake = sin(t * 46.0) * 0.12 * clampf((t - 0.85) / 0.2, 0.0, 1.0)
		var p := c + Vector2(0, -(1.0 - drop) * 60.0)
		var open := clampf((t - Welcome.OPEN) / 0.45, 0.0, 1.0)
		# Glow and rays once open.
		if open > 0.0:
			var gl := sin(minf(open, 1.0) * PI * 0.5)
			draw_circle(p + Vector2(0, -r * 0.2), r * (0.9 + 0.5 * gl), Color(gold, 0.18 * gl))
			for i in 10:
				var a := i * TAU / 10.0 + t * 0.6
				var d := Vector2(cos(a), sin(a))
				var r0 := r * (0.7 + 0.2 * open)
				var r1 := r * (0.9 + 0.7 * open)
				draw_line(p + Vector2(0, -r * 0.2) + d * r0, p + Vector2(0, -r * 0.2) + d * r1, Color(gold, 0.6 * (1.0 - open * 0.5)), 3.0, true)
		draw_set_transform(p + Vector2(0, r * 0.75), shake, Vector2.ONE)
		_box(Vector2(0, -r * 0.75), r, Color(body, alpha), Color(gold, alpha), open, t)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		# A big coin settles in the open box.
		if open >= 0.6:
			var cu := Welcome._ease_back((open - 0.6) / 0.4)
			var bob := sin(t * 3.0) * r * 0.04 if not w._calm else 0.0
			UiKit.draw_coin(self, p + Vector2(0, -r * 0.42 + bob), r * 0.36 * cu, 0.0)
		# Coins jump out of the box.
		if open > 0.0 and open < 1.0:
			for i in 5:
				var a := -PI / 2 + (i - 2) * 0.45
				var h := sin(open * PI) * r * (1.2 + 0.25 * (i % 2))
				var q := p + Vector2(cos(a) * r * 1.1 * open, -r * 0.3 - h)
				UiKit.draw_coin(self, q, r * 0.2, t * 6.0 + i)

	## A gift box; open (0..1) lifts and tips the lid away.
	func _box(c: Vector2, r: float, body: Color, ribbon: Color, open: float, t: float) -> void:
		draw_rect(Rect2(c + Vector2(-r * 0.7, -r * 0.2), Vector2(r * 1.4, r * 0.95)), body)
		draw_rect(Rect2(c + Vector2(-r * 0.12, -r * 0.2), Vector2(r * 0.24, r * 0.95)), ribbon)
		var lift := open * r * 0.9
		var tip := open * 0.5
		var lid := c + Vector2(open * r * 0.35, -r * 0.3 - lift)
		var pts := PackedVector2Array()
		for corner in [Vector2(-r * 0.8, -r * 0.15), Vector2(r * 0.8, -r * 0.15), Vector2(r * 0.8, r * 0.15), Vector2(-r * 0.8, r * 0.15)]:
			pts.append(lid + corner.rotated(tip))
		draw_colored_polygon(pts, body.darkened(0.15))
		var rb := PackedVector2Array()
		for corner in [Vector2(-r * 0.12, -r * 0.15), Vector2(r * 0.12, -r * 0.15), Vector2(r * 0.12, r * 0.15), Vector2(-r * 0.12, r * 0.15)]:
			rb.append(lid + corner.rotated(tip))
		draw_colored_polygon(rb, ribbon)
		var bob := sin(t * 4.0) * r * 0.03 if open <= 0.0 else 0.0
		draw_circle(lid + Vector2(-r * 0.25, -r * 0.3 + bob).rotated(tip), r * 0.2, ribbon)
		draw_circle(lid + Vector2(r * 0.25, -r * 0.3 + bob).rotated(tip), r * 0.2, ribbon)

	func _tick(c: Vector2, r: float) -> void:
		draw_circle(c, r, Color("#22A06B"))
		draw_polyline(PackedVector2Array([c + Vector2(-r * 0.45, 0), c + Vector2(-r * 0.1, r * 0.35), c + Vector2(r * 0.5, -r * 0.35)]), Color.WHITE, maxf(2.0, r * 0.22), true)

	func _draw_streak() -> void:
		var t := w.t
		var font := get_theme_default_font()
		var ink: Color = w.main._ink()
		var on := w._streak > 0
		var grow := Welcome._ease_back((t - 0.6) / 0.45)
		var r := minf(size.y * 0.44, size.x * 0.22)
		var fc := Vector2(size.x * 0.32, size.y * 0.48)
		if I18n.is_rtl():
			fc.x = size.x - fc.x
		if grow > 0.0:
			if on:
				var pulse := 1.0 + (0.05 * sin(t * 3.0) if not w._calm else 0.0)
				draw_circle(fc + Vector2(0, r * 0.1), r * 0.95 * grow * pulse, Color(Welcome.FLAME, 0.14))
				var ft := t if not w._calm else 0.0
				_flame(fc, r * 0.9 * grow, Welcome.FLAME, ft, 0.0)
				_flame(fc + Vector2(0, r * 0.22 * grow), r * 0.55 * grow, Color("#FFB23F"), ft, 1.7)
				_flame(fc + Vector2(0, r * 0.38 * grow), r * 0.3 * grow, Color("#FFE27A"), ft, 3.1)
			else:
				_grey_flame(fc, r * 1.1 * grow, ink)
		# The day count ticks up.
		var u := clampf((t - 0.8) / 0.6, 0.0, 1.0)
		var shown := int(round(lerpf(0.0, float(w._streak), u * u * (3.0 - 2.0 * u))))
		var fs := int(r * 1.25)
		var nx := size.x * 0.62 if not I18n.is_rtl() else size.x * 0.38
		var txt := str(shown)
		var ts := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		var na := clampf((t - 0.75) / 0.2, 0.0, 1.0)
		var pop := 1.0
		if t >= 1.4 and t < 1.7 and on and not w._calm:
			pop = 1.0 + 0.18 * sin((t - 1.4) / 0.3 * PI)
		draw_set_transform(Vector2(nx, size.y * 0.42), 0.0, Vector2(pop, pop))
		draw_string(font, Vector2(-ts.x / 2, fs * 0.35), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(Welcome.FLAME if on else ink, na if on else na * 0.5))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		# Freezes held, as snowflakes in their slots.
		var held := Save.freezes()
		var slots := Save.MAX_FREEZES
		var fr := r * 0.3
		var y := size.y * 0.86
		for i in slots:
			var x := nx + (i - (slots - 1) / 2.0) * fr * 2.8
			var pu := Welcome._ease_back((t - 1.3 - i * 0.15) / 0.3)
			if pu <= 0.0:
				continue
			var filled := i < held
			draw_circle(Vector2(x, y), fr * pu, Color(Welcome.ICE, 0.22 if filled else 0.06))
			UiKit.draw_icon(self, "freeze", Vector2(x, y), fr * 0.8 * pu, Color(Welcome.ICE, 1.0) if filled else Color(ink, 0.25))

	## A teardrop flame whose tip sways and flickers. phase offsets inner layers.
	func _flame(c: Vector2, r: float, col: Color, t: float, phase: float) -> void:
		if r <= 0.5:
			return
		var sway := sin(t * 6.3 + phase) * 0.12 + sin(t * 10.7 + phase) * 0.05
		var k := 1.0 + 0.08 * sin(t * 8.9 + phase)
		var pts := PackedVector2Array()
		for i in 36:
			var a := i * TAU / 36.0
			var x := sin(a)
			var y := -cos(a)
			if y < 0.0:
				var f := -y
				x *= 1.0 - pow(f, 1.6) * 0.9
				y = -f * (1.0 + 0.95 * k * f)
				x += sway * f * f
			pts.append(c + Vector2(x, y + 0.35) * r * 0.62)
		draw_colored_polygon(pts, col)

	## The streak flame drawn in one colour (grey when there is no streak).
	func _grey_flame(c: Vector2, r: float, ink: Color) -> void:
		_flame(c, r * 0.82, Color(ink, 0.18), 0.0, 0.0)
		_flame(c + Vector2(0, r * 0.3), r * 0.4, Color(ink, 0.12), 0.0, 0.0)
