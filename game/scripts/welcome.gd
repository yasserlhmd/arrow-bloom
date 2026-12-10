class_name Welcome
extends PanelContainer
## The welcome card on the home screen. It is where the play streak lives
## (Yaser, 2026-12-08: no streak button; "a welcome message is good"): the
## day count, this week's days with the chest day, today's gift falling in on
## parachutes, and what tomorrow brings.
##
## Rules:
##  - Once a day, the first time Home shows after training (Save "welcome_day").
##    Settings > Gameplay > Welcome card turns it off; the gift still waits in
##    the reward strip and the Inbox.
##  - It takes the place of the album garden (the hero card), so PLAY and every other
##    button stay where they are and keep working. Tapping PLAY, leaving Home
##    or the close button ends it at once; the gift is claimed either way.
##  - Quick: the show is about 3 s. A tap on the card lands every parachute
##    and jumps to the end, a second tap closes it, and it folds away by
##    itself a few seconds later. Parachutes can be tapped to catch them;
##    missed ones still count (the gift is paid before they fall).
##  - A lost streak that can still be saved shows "Bring back your N-day
##    streak" (video or coins) in place of tomorrow's tile, and the card then
##    stays until closed.
##  - Reduce motion: no movement, the finished card fades in, coins go straight
##    to the wallet.
##  - The name comes from the Profile class when it exists (found by class
##    name, so there is no compile-time dependency on it).

## Show automatically (off in tests, demos and screenshot runs).
static var auto := true

const END := 3.0          # the show is finished
const OPEN := 0.55        # the gift box opens and the parachutes start
const STAY := 6.0         # seconds after END before it folds away
const ICE := Color("#5BC0EB")
const FLAME := Color("#FF7A3D")

var main
var t := 0.0
var showing := false
var _closing := false
var _calm := false
var _gift_ready := false
var _gift: Dictionary = {}      # Streak.gift_today() when the card opened
var _claimed := false
var _coins_before := 0
var _landed := 0                # coins shown in the wallet so far
var _day := 1
var _repair := 0                # length of a streak that can be brought back
var _hidden: Array = []      # the album garden, hidden while the card shows
var _title: Label
var _sub: Label
var _gift_title: Label
var _gift_note: Label
var _next_title: Label
var _next_note: Label
var _gift_art: Art
var _next_art: Art
var _flame_art: Art
var _week_art: Art
var _next_box: VBoxContainer
var _repair_box: VBoxContainer
var _repair_title: Label
var _repair_buttons: HBoxContainer
var shower: GiftShower
var _wait := 0
var _nectar_row: HBoxContainer
var _nectar_label: Label
var _nectar_ready := 0          # nectar waiting in the garden when the card opened
var _nectar_taken := false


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
	_coins_before = Save.coins()
	_landed = 0
	_repair = Streak.repair_offer()
	_day = Streak.day_today()
	_gift = Streak.gift_today() if _gift_ready else main.gift_last
	Nectar.ensure_started()
	_nectar_ready = Nectar.pending() if Nectar.unlocked() else 0
	_nectar_taken = false
	_fill_text()
	# Take the place of the album garden.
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
	if _calm:
		_take_nectar()
	Analytics.track("welcome_shown", {"streak": _day, "gift": _gift_ready, "repair": _repair})
	set_process(true)


## Ends the card. instant = no fade (PLAY was tapped or Home is closing).
func close(instant := false) -> void:
	if not showing or _closing:
		return
	if _gift_ready and not _claimed:
		_claim(false)
	_take_nectar()
	if is_instance_valid(shower):
		shower.finish()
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
	head.add_theme_constant_override("separation", 14)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(head)
	_flame_art = Art.new(self, "flame")
	_flame_art.custom_minimum_size = Vector2(84, 84)
	_flame_art.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(_flame_art)
	var hv := VBoxContainer.new()
	hv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hv.add_theme_constant_override("separation", 2)
	hv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(hv)
	_title = _lbl(38)
	_title.name = "Title"
	hv.add_child(_title)
	_sub = _lbl(21)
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

	# This week of the streak: done days, today, the chest day.
	_week_art = Art.new(self, "week")
	_week_art.name = "Week"
	_week_art.custom_minimum_size = Vector2(0, 96)
	v.add_child(_week_art)

	var tiles := HBoxContainer.new()
	tiles.add_theme_constant_override("separation", 14)
	tiles.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tiles.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(tiles)
	var g := _tile(tiles, FLAME.lerp(Color("#FFD24A"), 0.3))
	_gift_art = Art.new(self, "gift")
	_gift_art.custom_minimum_size = Vector2(0, 116)
	_gift_art.size_flags_vertical = Control.SIZE_EXPAND_FILL
	g.add_child(_gift_art)
	_gift_title = _lbl(28, true)
	g.add_child(_gift_title)
	_gift_note = _lbl(19, true)
	_gift_note.modulate.a = 0.7
	g.add_child(_gift_note)
	_next_box = _tile(tiles, Color("#E9B10A"))
	_next_art = Art.new(self, "next")
	_next_art.custom_minimum_size = Vector2(0, 116)
	_next_art.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_next_box.add_child(_next_art)
	_next_title = _lbl(24, true)
	_next_title.name = "NextTitle"
	_next_box.add_child(_next_title)
	_next_note = _lbl(19, true)
	_next_note.modulate.a = 0.7
	_next_box.add_child(_next_note)
	# Softer falls: bring a lost streak back (shown instead of tomorrow).
	_repair_box = _tile(tiles, ICE)
	_repair_box.name = "Repair"
	_repair_box.alignment = BoxContainer.ALIGNMENT_CENTER
	_repair_box.add_theme_constant_override("separation", 10)
	_repair_title = _lbl(24, true)
	_repair_box.add_child(_repair_title)
	var rn := _lbl(18, true)
	rn.text = tr("Once a month, today only")
	rn.modulate.a = 0.7
	_repair_box.add_child(rn)
	_repair_buttons = HBoxContainer.new()
	_repair_buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	_repair_buttons.add_theme_constant_override("separation", 10)
	_repair_box.add_child(_repair_buttons)
	# The idle garden: what the bees made while you were away, collected here.
	var nrow := HBoxContainer.new()
	nrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(nrow)
	var nt := _tile(nrow, Nectar.AMBER)
	_nectar_row = HBoxContainer.new()
	_nectar_row.name = "Nectar"
	_nectar_row.add_theme_constant_override("separation", 12)
	_nectar_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	nt.add_child(_nectar_row)
	var hive := Nectar.Art.new("hive")
	hive.custom_minimum_size = Vector2(64, 60)
	_nectar_row.add_child(hive)
	_nectar_label = _lbl(22)
	_nectar_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_nectar_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_nectar_row.add_child(_nectar_label)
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


## The greeting: a time-of-day hello after a short break, "Welcome back"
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


## The big line: the streak day once there is a streak, else the greeting.
static func title_text(day: int, greeting: String) -> String:
	if day >= 2:
		return TranslationServer.translate("Day %d in a row!") % day
	return greeting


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


## The line under tomorrow's reward: what to do today to keep or start the
## streak. day = today's streak day, missed = days a freeze covers.
static func streak_note(day: int, played_today: bool, missed: int, ever: bool) -> String:
	if played_today:
		return TranslationServer.translate("Done for today. See you tomorrow!")
	if day <= 1:
		return TranslationServer.translate("Your streak ended. Finish a board today to start again") if ever else TranslationServer.translate("Finish a board today to start a streak")
	if missed > 0:
		return TranslationServer.translate("A freeze saved your streak. Finish a board today!")
	return TranslationServer.translate("Finish one board today to keep it going")


## Tomorrow's tile title.
static func tomorrow_text(r: Dictionary) -> String:
	if r["chest"]:
		return TranslationServer.translate("Tomorrow: %d coins + week chest") % int(r["coins"])
	return TranslationServer.translate("Tomorrow: %d coins") % int(r["coins"])


## Under today's gift: what came with the coins.
static func gift_extra_text(r: Dictionary, n_chutes: int) -> String:
	var parts := []
	if int(r.get("milestone", 0)) > 0:
		parts.append(TranslationServer.translate("Day %d bonus") % int(r["day"]))
	if r.get("chest", false):
		parts.append(TranslationServer.translate("Week chest: %d hint, %d freeze") % [int(r["hints"]), int(r["freezes"])])
	if str(r.get("skin", "")) != "":
		parts.append(TranslationServer.translate("New arrow skin"))
	if parts.is_empty():
		if n_chutes <= 1:
			return TranslationServer.translate("Today's gift")
		return TranslationServer.translate("%d gifts parachuted in") % n_chutes
	return "  ·  ".join(parts)


func _fill_text() -> void:
	var now := int(Time.get_unix_time_from_system())
	var played := Save.last_played_at
	var bias: int = Time.get_time_zone_from_system().get("bias", 0)
	var days := 0
	if played > 0:
		days = int(floor((now + bias * 60) / 86400.0)) - int(floor((played + bias * 60) / 86400.0))
	var greet := headline(player_name(), now - played if played > 0 else 0, int(Time.get_time_dict_from_system()["hour"]))
	var last := last_played_text(played, now, days)
	_title.text = title_text(_day, greet)
	if _day >= 2:
		_sub.text = greet + ("  ·  " + last if last != "" else "")
	else:
		_sub.text = last
	_sub.visible = _sub.text != ""
	var n := GiftShower.count_for_day(int(_gift.get("day", _day)))
	if _gift_ready:
		_gift_title.text = tr("Day %d gift") % _day
		_gift_note.text = tr("Opening...")
	else:
		_gift_title.text = tr("Gift claimed")
		_gift_note.text = tr("Next gift tomorrow")
	var next := Streak.reward_for(_day + 1)
	_next_title.text = tomorrow_text(next)
	_next_note.text = streak_note(_day, Streak.played_today(), Streak.missed() if Streak.alive() else 0, int(Save.data.get("streak_best", Save.data.get("streak", 0))) > 0 or not Streak.days().is_empty())
	_nectar_row.get_parent().get_parent().get_parent().visible = _nectar_ready > 0
	if _nectar_ready > 0:
		_nectar_label.text = tr("+%d nectar from your garden") % _nectar_ready if _nectar_taken else tr("Your garden made %d nectar while you were away") % _nectar_ready
	_next_box.get_parent().visible = _repair <= 0
	_repair_box.get_parent().visible = _repair > 0
	if _repair > 0:
		_repair_title.text = tr("Bring back your %d-day streak") % _repair
		for c in _repair_buttons.get_children():
			c.queue_free()
		if Entitlements.rewarded_allowed() and Ads.rewarded_available():
			var vb: Button = main._button(tr("Video"), func(): Ads.show_rewarded(main, "streak_repair", _do_repair), 24)
			main._icon_label(vb, "play", true)
			main._accent_button(vb, Color("#2F80ED"))
			_repair_buttons.add_child(vb)
		var cb: Button = main._button(tr("%d coins") % Streak.repair_coins(), _repair_with_coins, 24)
		main._icon_label(cb, "coin", true)
		main._accent_button(cb, FLAME)
		cb.disabled = Save.coins() < Streak.repair_coins()
		_repair_buttons.add_child(cb)
	restyle()


func _repair_with_coins() -> void:
	if not Save.spend(Streak.repair_coins()):
		main._toast(tr("Not enough coins"))
		return
	_do_repair()


func _do_repair() -> void:
	var top := Streak.repair()
	_repair = 0
	_day = Streak.day_today()
	Sfx.play("bloom", 1.1, -4.0)
	main._toast(tr("Streak saved: day %d today") % _day)
	main._refresh_coin_pills()
	_fill_text()
	if top > 0:
		_gift_title.text = tr("+%d coins") % int(Streak.gift_today()["coins"])
	t = minf(t, 0.6)
	set_process(true)


# ---------------------------------------------------------------- show

func _process(delta: float) -> void:
	if not showing:
		set_process(false)
		return
	var before := t
	t += delta
	if before < OPEN and t >= OPEN and _gift_ready and not _claimed:
		_claim(true)
	if before < OPEN + 0.5 and t >= OPEN + 0.5:
		_take_nectar()
	if before < 0.3 and t >= 0.3 and not _calm:
		Sfx.play("pop", 1.2, -8.0)
	# A saved streak waits for the player; otherwise fold away.
	if t > END + STAY and not _closing and _repair <= 0:
		close()
	for a in [_gift_art, _next_art, _flame_art, _week_art]:
		a.queue_redraw()


func _on_input(ev: InputEvent) -> void:
	if not (ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT):
		return
	accept_event()
	if t < END:
		# Skip to the end of the show: every parachute lands.
		if _gift_ready and not _claimed:
			_claim(false)
		_take_nectar()
		if is_instance_valid(shower):
			shower.finish()
		t = END
	else:
		close()


## Adds today's gift. fly = it falls in on parachutes, one per share of coins.
func _claim(fly: bool) -> void:
	if _claimed:
		return
	_claimed = true
	if not main._gift_ready():
		return
	main._claim_gift(true)
	_gift = main.gift_last
	var coins := int(_gift.get("coins", 0))
	_gift_title.text = tr("+%d coins") % coins
	var n := GiftShower.count_for_day(int(_gift.get("day", 1)))
	_gift_note.text = gift_extra_text(_gift, n)
	if not fly or _calm or not is_inside_tree():
		return
	# The wallet counts up as each parachute lands.
	var pill: Array = main.home_coin
	pill[1].text = str(_coins_before)
	var amounts := GiftShower.split(int(_gift.get("base", coins)), n)
	if int(_gift.get("milestone", 0)) > 0:
		amounts.append(int(_gift["milestone"]))
	var top := get_global_rect()
	top.position.y = maxf(0.0, top.position.y - 40.0)
	var to := _gift_art.get_global_rect().get_center() + Vector2(0, _gift_art.size.y * 0.12 * main.home.scale.y)
	shower = GiftShower.make(main, amounts, top, to, main.home.scale.x)
	var total := 0
	for a in amounts:
		total += int(a)
	shower.landed.connect(func(_i: int, amount: int, _caught: bool):
		_landed += amount
		if is_instance_valid(main) and main.home_coin:
			main.home_coin[1].text = str(_coins_before + mini(_landed, coins) if _landed < total else Save.coins())
			main.home_coin[2].pop()
			main._fit_pill(main.home_coin))
	shower.done.connect(func():
		if is_instance_valid(main) and main.home_coin:
			main.home_coin[1].text = str(Save.coins())
			main._fit_pill(main.home_coin)
		Analytics.track("gift_shower", {"caught": shower.caught if is_instance_valid(shower) else 0, "n": amounts.size()}))


## Collects what the garden made (once per card).
func _take_nectar() -> void:
	if _nectar_taken or _nectar_ready <= 0:
		return
	_nectar_taken = true
	var n := Nectar.collect()
	if n > 0:
		_nectar_ready = n
		if not _calm:
			Sfx.play("coin", 1.3, -6.0)
	_nectar_label.text = tr("+%d nectar from your garden") % _nectar_ready


func _remove() -> void:
	showing = false
	_closing = false
	set_process(false)
	visible = false
	if is_instance_valid(shower):
		shower.finish()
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

## Drawn parts of the card: the flame, the week row, the gift box and
## tomorrow's reward.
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
			"next":
				_draw_next()
			"flame":
				_draw_head_flame()
			"week":
				_draw_week()
			"x":
				var c := size / 2
				var r := 12.0
				var col: Color = Color(w.main._ink(), 0.55) if w.main else Color.GRAY
				draw_line(c - Vector2(r, r), c + Vector2(r, r), col, 4.0, true)
				draw_line(c + Vector2(-r, r), c + Vector2(r, -r), col, 4.0, true)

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
		var drop := Welcome._ease_back(t / 0.35)
		var alpha := clampf(t / 0.12, 0.0, 1.0)
		if alpha <= 0.0:
			return
		var shake := 0.0
		if t > Welcome.OPEN - 0.2 and t < Welcome.OPEN:
			shake = sin(t * 46.0) * 0.12 * clampf((t - Welcome.OPEN + 0.2) / 0.15, 0.0, 1.0)
		var p := c + Vector2(0, -(1.0 - drop) * 60.0)
		var open := clampf((t - Welcome.OPEN) / 0.3, 0.0, 1.0)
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

	## The flame beside the headline (grey when there is no streak yet).
	func _draw_head_flame() -> void:
		var t := w.t
		var ink: Color = w.main._ink()
		var r := minf(size.x, size.y) * 0.5
		var c := Vector2(size.x / 2, size.y * 0.52)
		var grow := Welcome._ease_back(t / 0.4)
		if grow <= 0.0:
			return
		if w._day >= 2:
			var pulse := 1.0 + (0.05 * sin(t * 3.0) if not w._calm else 0.0)
			draw_circle(c + Vector2(0, r * 0.1), r * 0.95 * grow * pulse, Color(Welcome.FLAME, 0.14))
			var ft := t if not w._calm else 0.0
			_flame(c, r * 0.9 * grow, Welcome.FLAME, ft, 0.0)
			_flame(c + Vector2(0, r * 0.22 * grow), r * 0.55 * grow, Color("#FFB23F"), ft, 1.7)
			_flame(c + Vector2(0, r * 0.38 * grow), r * 0.3 * grow, Color("#FFE27A"), ft, 3.1)
		else:
			_grey_flame(c, r * 1.1 * grow, ink)

	## Seven rounded slots: done days (tick), today (dashed, day number),
	## days to come, the 7th holding the week chest. Weekday under each.
	func _draw_week() -> void:
		var slots := Streak.week_slots()
		var n := slots.size()
		var ink: Color = w.main._ink()
		var font := get_theme_default_font()
		var gap := 10.0
		var sw := (size.x - gap * (n - 1)) / n
		var sh := minf(size.y * 0.62, sw * 0.9)
		var rtl := I18n.is_rtl()
		for i in n:
			var s: Dictionary = slots[i]
			var x := i * (sw + gap)
			if rtl:
				x = size.x - x - sw
			var u := Welcome._ease_back((w.t - 0.1 - i * 0.05) / 0.3)
			if u <= 0.0:
				continue
			var rect := Rect2(x + sw * (1.0 - u) / 2, sh * (1.0 - u) / 2, sw * u, sh * u)
			var sb := StyleBoxFlat.new()
			sb.set_corner_radius_all(int(sh * 0.3))
			var st := str(s["state"])
			if st == "done":
				sb.bg_color = Welcome.FLAME
			elif st == "today":
				sb.bg_color = Color(Welcome.FLAME, 0.1)
				sb.border_color = Welcome.FLAME
				sb.set_border_width_all(4)
			elif s["chest"]:
				sb.bg_color = Color("#E9B10A", 0.18)
				sb.border_color = Color("#E9B10A")
				sb.set_border_width_all(3)
			else:
				sb.bg_color = Color(ink, 0.07)
			draw_style_box(sb, rect)
			var c := rect.get_center()
			var r := rect.size.y * 0.32
			if st == "done":
				draw_polyline(PackedVector2Array([c + Vector2(-r * 0.6, 0), c + Vector2(-r * 0.15, r * 0.45), c + Vector2(r * 0.65, -r * 0.45)]), Color.WHITE, maxf(3.0, r * 0.28), true)
			elif s["chest"]:
				UiKit.draw_icon(self, "chest", c + Vector2(0, r * 0.1), r * 1.05, Color("#E9B10A"))
			elif st == "today":
				var txt := str(int(s["day"]))
				var fs := int(rect.size.y * 0.5)
				var ts := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
				var pop := 1.0
				if w.t > 0.6 and w.t < 0.95 and not w._calm:
					pop = 1.0 + 0.2 * sin((w.t - 0.6) / 0.35 * PI)
				draw_set_transform(c, 0.0, Vector2(pop, pop))
				draw_string(font, Vector2(-ts.x / 2, fs * 0.36), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Welcome.FLAME)
				draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			# Weekday (or "Today") under the slot.
			var lab: String = TranslationServer.translate("Today") if i == _today_index(slots) else _weekday(str(s["date"]))
			var lfs := int(clampf(sw * 0.24, 13.0, 20.0))
			var ls := font.get_string_size(lab, HORIZONTAL_ALIGNMENT_LEFT, -1, lfs)
			draw_string(font, Vector2(x + sw / 2 - ls.x / 2, sh + lfs + 8), lab, HORIZONTAL_ALIGNMENT_LEFT, -1, lfs, Color(ink, 0.6 * u))

	func _today_index(slots: Array) -> int:
		var td := Streak.today()
		for i in slots.size():
			if str(slots[i]["date"]) == td:
				return i
		return -1

	static func _weekday(date: String) -> String:
		var names := ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
		var wd: int = Time.get_datetime_dict_from_unix_time(Time.get_unix_time_from_datetime_string(date)).get("weekday", 0)
		return TranslationServer.translate(names[wd])

	## Tomorrow's reward: the chest on chest days, else a stack of coins, and
	## the freezes held as snowflakes in their slots.
	func _draw_next() -> void:
		var t := w.t
		var ink: Color = w.main._ink()
		var r := minf(size.y * 0.36, size.x * 0.2)
		var c := Vector2(size.x / 2, size.y * 0.42)
		var u := Welcome._ease_back((t - 0.5) / 0.35)
		if u > 0.0:
			var nxt := Streak.reward_for(w._day + 1)
			var bob := sin(t * 2.6) * r * 0.05 if not w._calm else 0.0
			if nxt["chest"]:
				draw_circle(c, r * 1.05 * u, Color("#E9B10A", 0.15))
				UiKit.draw_icon(self, "chest", c + Vector2(0, bob), r * 0.95 * u, Color("#E9B10A"))
			else:
				for i in 3:
					UiKit.draw_coin(self, c + Vector2((i - 1) * r * 0.55, r * 0.1 - (1 - absi(i - 1)) * r * 0.25 + bob), r * 0.42 * u, 0.0)
		var held := Save.freezes()
		var slots := Save.max_freezes()
		var fr := r * 0.26
		var y := size.y * 0.9
		for i in slots:
			var x := size.x / 2 + (i - (slots - 1) / 2.0) * fr * 2.8
			var pu := Welcome._ease_back((t - 0.9 - i * 0.12) / 0.3)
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
