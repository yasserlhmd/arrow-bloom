extends Control
## Screens and game flow: splash, home, level map, play, win/lose, shop.

# Prices and rewards come from res://balance.json (Balance autoload).
var HINT_PRICE: int = Balance.i("prices.hint", 40)
var CONTINUE_PRICE: int = Balance.i("prices.continue", 100)
const MAX_HEARTS := 3
const IDLE_HINT_SECONDS := 9.0
var MAGNET_PRICE: int = Balance.i("prices.magnet", 120)
var XRAY_PRICE: int = Balance.i("prices.xray", 60)
var SLIDE_PRICE: int = Balance.i("prices.slide", 100)
var AD_COINS: int = Balance.i("rewards.rewarded_ad", 50)

var level_no := 1
var mode := "level"      # "level", "daily", "challenge", "training", "zen", "free" or "side"
var side_spot := {}      # the side spot being played in mode "side" (side_spots.gd)
var free_run: FreeRun    # custom free run: setup screen + run rules (free_run.gd)
var academy: Academy     # lessons and practice for advanced techniques (academy.gd)
var train_step := 0
var train_phase := 0
var zen_mistakes := 0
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
var play: Control
var overlay: Control
var board: BoardView
var title_label: Label
var hearts_view: Control
## Time attack and Puzzle rush runs (scripts/challenge_modes.gd).
var cmodes := ChallengeModes.new()
var coins_label: Label
var hint_btn: Button
var toast: Label
var guide: Guide
var tester: Tester   # feedback, what's new, web app updates (tester.gd)
var welcome: Welcome # once-a-day welcome card on Home (welcome.gd)
var undo_btn: Button
var help_btn: Button
var magnet_btn: Button
var aids_used := 0     # hints, boosters, peek top-ups, undos this board (performance bonus)
var combos_hit := 0
var xray_btn: Button
var slide_btn: Button
var _slide_mood_back := -1   # 1 while slide mode's music plays
var can_undo := false
var restart_btn: Button
var undos_used := 0
var tour_pending := false
var UNDO_PRICE: int = Balance.i("prices.undo", 30)

var pal := Palette.get_theme("light")
var ui_theme := Theme.new()


func _ready() -> void:
	# Battery: a puzzle board is still most of the time, so only redraw the
	# screen when something changed (animations ask for frames themselves).
	# Headless test runs keep the plain loop so they run at full speed.
	OS.low_processor_usage_mode = DisplayServer.get_name() != "headless"
	# The Settings screen's Audio section is the full Audio settings page.
	SettingsScreen.provide("audio", AudioPanel.fill)
	var st: Dictionary = Save.data.get("settings", {})
	I18n.setup(str(st.get("lang", "auto")))
	Analytics.track("app_open", {"at_level": int(Save.data.get("level", 1)), "coins": Save.coins()})
	var a0 := OS.get_cmdline_user_args()
	if "--lang" in a0 and a0.size() > a0.find("--lang") + 1:
		I18n.set_lang(a0[a0.find("--lang") + 1])
	if "--colorblind" in a0:
		Palette.colorblind = true
	Palette.colorblind = bool(st.get("colorblind", false))
	Palette.big_arrows = bool(st.get("big_arrows", false))
	SettingsScreen.apply_saved()
	layout_direction = Control.LAYOUT_DIRECTION_RTL if I18n.is_rtl() else Control.LAYOUT_DIRECTION_LTR
	get_tree().node_added.connect(_touch_scroll_fix)
	pal = Palette.get_theme(Save.data.get("theme", "dark" if Save.data.get("dark", false) else "light"))
	bg = ColorRect.new()
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	theme = ui_theme
	_apply_theme()
	_build_home()
	welcome = Welcome.new(self)
	_build_modes()
	_build_map()
	_build_shop()
	_build_play()
	_build_album()
	free_run = FreeRun.new(self)
	academy = Academy.new(self)
	overlay = Control.new()
	overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.visible = false
	add_child(overlay)
	toast = Label.new()
	toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	toast.modulate.a = 0
	toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(toast)
	guide = Guide.new()
	guide.main = self
	add_child(guide)
	tester = Tester.new()
	tester.main = self
	add_child(tester)
	_apply_theme()
	Layout.changed.connect(_on_layout)
	_on_layout()
	_show(home)
	# Cloud save may bring progress or coins from another device.
	Backend.synced.connect(func(ok: bool):
		if ok and home.visible and not overlay.visible:
			_refresh_home())
	Online.invite_received.connect(_on_invite)
	Online.request_received.connect(_on_friend_request)
	var args := OS.get_cmdline_user_args()
	for a in args:
		# Tests, demos and screenshot runs never get the welcome card on their own.
		if a.begins_with("--") and not a in ["--lang", "--colorblind"]:
			Welcome.auto = false
	var jump := false
	# Web: open a page link ending in #level-12 to jump straight to a level.
	if OS.has_feature("web"):
		var h := str(JavaScriptBridge.eval("location.hash", true))
		jump = h.begins_with("#")
		if h.begins_with("#level-") and h.substr(7).is_valid_int():
			_start_level(clampi(int(h.substr(7)), 1, LevelSource.count()))
		elif h == "#daily":
			_start_daily.call_deferred()
		elif h.begins_with(BoardCode.LINK_PREFIX):
			(func(): BoardEditor.open_code(self, free_run, h)).call_deferred()
		elif h.begins_with("#c-") and h.substr(3).is_valid_int():
			_start_challenge.call_deferred(int(h.substr(3)))
		elif h == "#online":
			open_online.call_deferred()
		elif h.begins_with(Replay.LINK_PREFIX):
			_open_replay_link.call_deferred(h)
	_hook_web_back()
	if not jump and not I18n.reloaded and not ("--smoke" in args or "--words-shots" in args or "--mptest" in args or "--tester-test" in args or "--settings-test" in args or "--shots" in args or "--academy-shots" in args or "--shots-free" in args or "--hall-live" in args or "--demo" in args or "--win-demo" in args or "--render-splash" in args or "--layout-shots" in args or "--input-test" in args or "--drops-demo" in args or "--side-test" in args or "--side-shots" in args or "--welcome-test" in args or "--welcome-shots" in args or "--garden-test" in args or "--garden-shots" in args or "--profile-shots" in args or "--home-shots" in args or "--slide-shots" in args or "--combo-shots" in args or "--combo-demo" in args or "--infinite-test" in args or "--expert-shots" in args or "--reminders-test" in args or "--events-test" in args or "--events-shots" in args or "--rush-test" in args or "--rush-shots" in args or "--league-test" in args or "--league-shots" in args):
		_splash()
	if "--input-test" in args:
		var it = load("res://tests/input_test.gd").new()
		add_child(it)
		it.run(self)
	if "--infinite-test" in args:
		var inf = load("res://tests/infinite_test.gd").new()
		add_child(inf)
		inf.run(self)
	if "--settings-test" in args:
		var st2 = load("res://tests/settings_test.gd").new()
		add_child(st2)
		st2.run(self)
	if "--tester-test" in args:
		var tt = load("res://tests/tester_test.gd").new()
		add_child(tt)
		tt.run(self)
	if "--mptest" in args:
		var mt = load("res://tests/mp_test.gd").new()
		add_child(mt)
		mt.run(self, args)
	Sponsors.demo = "--sponsor-demo" in args or "--profile-shots" in args
	if "--profile-shots" in args:
		var psh = load("res://tests/profile_shots.gd").new()
		add_child(psh)
		psh.run(self, args[args.find("--profile-shots") + 1])
	if "--combo-shots" in args or "--combo-demo" in args:
		var cs = load("res://tests/combo_shots.gd").new()
		add_child(cs)
		if "--combo-demo" in args:
			cs.demo(self)
		else:
			cs.run(self, args[args.find("--combo-shots") + 1])
	if "--academy-shots" in args:
		var ash = load("res://tests/academy_shots.gd").new()
		add_child(ash)
		ash.run(self, args[args.find("--academy-shots") + 1])
	if "--words-shots" in args:
		var wsh = load("res://tests/words_shots.gd").new()
		add_child(wsh)
		wsh.run(self, args[args.find("--words-shots") + 1])
	if "--render-splash" in args:
		var r = load("res://tests/render_assets.gd").new()
		add_child(r)
		r.run(self, args[args.find("--render-splash") + 1])
	if "--shots" in args:
		var t2 = load("res://tests/shots.gd").new()
		add_child(t2)
		t2.run(self, args[args.find("--shots") + 1] if args.size() > args.find("--shots") + 1 else "/tmp/shots")
	if "--hall-live" in args:
		var t5 = load("res://tests/hall_live.gd").new()
		add_child(t5)
		t5.run(self)
	if "--expert-shots" in args:
		var es = load("res://tests/expert_shots.gd").new()
		add_child(es)
		es.run(self, args[args.find("--expert-shots") + 1])
	if "--shots-free" in args:
		var t4 = load("res://tests/shots.gd").new()
		add_child(t4)
		t4.free_run(self, args[args.find("--shots-free") + 1])
	if "--demo" in args:
		var t3 = load("res://tests/shots.gd").new()
		add_child(t3)
		t3.demo(self)
	if "--win-demo" in args:
		var t7 = load("res://tests/shots.gd").new()
		add_child(t7)
		t7.win_demo(self, args[args.find("--win-demo") + 1] if args.size() > args.find("--win-demo") + 1 else "")
	if "--layout-shots" in args:
		var t6 = load("res://tests/layout_shots.gd").new()
		add_child(t6)
		t6.run(self, args[args.find("--layout-shots") + 1], "--live" in args)
	if "--slide-shots" in args:
		var t8 = load("res://tests/slide_test.gd").new()
		add_child(t8)
		t8.shots(self, args[args.find("--slide-shots") + 1], args[args.find("--lang") + 1] if "--lang" in args else "en")
	if "--drops-demo" in args:
		var t7 = load("res://tests/drops_test.gd").new()
		add_child(t7)
		t7.demo(self)
	if "--reminders-test" in args:
		var rt = load("res://tests/reminders_test.gd").new()
		add_child(rt)
		(func():
			await get_tree().process_frame
			var nf: int = rt.run(self)
			get_tree().quit(1 if nf > 0 else 0)).call()
	if "--side-test" in args:
		var t8 = load("res://tests/side_spots_test.gd").new()
		add_child(t8)
		(func():
			await get_tree().process_frame
			var nf: int = await t8.run(self)
			get_tree().quit(1 if nf > 0 else 0)).call()
	if "--events-test" in args:
		var et = load("res://tests/events_test.gd").new()
		add_child(et)
		(func():
			await get_tree().process_frame
			var nf: int = await et.run(self)
			get_tree().quit(1 if nf > 0 else 0)).call()
	if "--events-shots" in args:
		var es = load("res://tests/events_test.gd").new()
		add_child(es)
		es.shots(self, args[args.find("--events-shots") + 1])
	if "--side-shots" in args:
		var t9 = load("res://tests/side_spots_test.gd").new()
		add_child(t9)
		t9.shots(self, args[args.find("--side-shots") + 1])
	if "--welcome-test" in args or "--welcome-shots" in args or "--home-shots" in args:
		var wt = load("res://tests/welcome_test.gd").new()
		add_child(wt)
		if "--home-shots" in args:
			wt.home_shots(self, args[args.find("--home-shots") + 1])
		elif "--welcome-shots" in args:
			wt.shots(self, args[args.find("--welcome-shots") + 1])
		else:
			wt.run(self)
	# End-to-end test (tests/e2e_test.gd); on the web, open the page with #e2e.
	if "--e2e" in args or (OS.has_feature("web") and str(JavaScriptBridge.eval("location.hash", true)).begins_with("#e2e")):
		load("res://tests/e2e_test.gd").start(self)
	if "--unit" in args:
		var ut = load("res://tests/unit_test.gd").new()
		add_child(ut)
		ut.run(self)
	if "--garden-test" in args or "--garden-shots" in args:
		var gt = load("res://tests/nectar_test.gd").new()
		add_child(gt)
		if "--garden-shots" in args:
			gt.shots(self, args[args.find("--garden-shots") + 1])
		else:
			gt.run(self)
	if "--rush-test" in args or "--rush-shots" in args:
		var rt = load("res://tests/rush_test.gd").new()
		add_child(rt)
		if "--rush-shots" in args:
			rt.shots(self, args[args.find("--rush-shots") + 1])
		else:
			rt.run(self)
	if "--league-test" in args or "--league-shots" in args:
		var lt = load("res://tests/league_test.gd").new()
		add_child(lt)
		if "--league-shots" in args:
			lt.shots(self, args[args.find("--league-shots") + 1])
		else:
			(func():
				await get_tree().process_frame
				lt.run(self)).call()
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
	var font: FontFile = load("res://fonts/nunito-800.woff2")
	if font.fallbacks.is_empty():
		# Nunito has no Arabic letters; Tajawal covers them.
		font.fallbacks = [load("res://fonts/tajawal-800.ttf")]
	ui_theme.default_font = font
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
	# Pills on screens that were closed and freed (Academy, Hall, ...) drop out.
	pills = pills.filter(func(b): return is_instance_valid(b))
	for b in pills:
		_pill_style(b)
	if welcome:
		welcome.restyle()
	for tb in find_children("TabBar", "PanelContainer", true, false):
		HomeUI.restyle_tab_bar(self, tb)
	if home_garden:
		home_garden.ink = _ink()
		home_garden.dot = Color(_ink(), 0.08)
	if progress_pill:
		progress_pill.ink = _ink()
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


## Online race (game/scripts/mp/): its own full screen on top of the rest.
var online_screen: Control = null
var settings_screen: SettingsScreen = null   # full-screen Settings (settings_screen.gd)

func open_online() -> void:
	if online_screen:
		return
	_show(null)
	online_screen = load("res://scripts/mp/party_screen.gd").new()
	online_screen.main = self
	add_child(online_screen)
	move_child(toast, -1)


## Invites and friend requests can arrive anywhere in the game.
func _on_invite(from: String, who: String, room: String, mode: String) -> void:
	var title: String = RaceRules.MODES.get(mode, RaceRules.MODES["race"])["title"]
	var join := func():
		overlay.visible = false
		if online_screen:
			online_screen._close_popup()
		else:
			_track_quit() if play.visible else null
			open_online()
		online_screen.join(room, from)
	var text := tr("%s invites you to play %s.") % [who, title]
	Inbox.add("friends", "inv:%s:%s" % [from, room], "%s invites you to play %s.", "")["args"] = [who, title]
	if online_screen:
		online_screen.popup(tr("Game invite"), text, [
			["Join", join, UiKit.CORAL, "play"], [tr("Not now"), func(): online_screen._close_popup(), null, "close"]])
	else:
		_panel(tr("Game invite"), text, -1, "", [["Join", join, UiKit.CORAL], [tr("Not now"), func(): overlay.visible = false, null]])


func _on_friend_request(from: String, who: String) -> void:
	var text := tr("%s wants to add you as a friend, so you can invite each other to play.") % who
	Inbox.add("friends", "req:" + from, "%s wants to add you as a friend, so you can invite each other to play.", "")["args"] = [who]
	if online_screen:
		online_screen.popup(tr("Friend request"), text, [
			["Accept", func():
				Online.accept(from)
				online_screen._close_popup(), UiKit.GREEN, "star"],
			[tr("Not now"), func(): online_screen._close_popup(), null, "close"]])
	elif not play.visible:
		_panel(tr("Friend request"), text, -1, "", [
			["Accept", func():
				Online.accept(from)
				overlay.visible = false, UiKit.GREEN],
			[tr("Not now"), func(): overlay.visible = false, null]])


func close_online() -> void:
	if online_screen:
		online_screen.queue_free()
		online_screen = null
	Sfx.set_mood(0)
	_show(home)


func _show(screen: Control) -> void:
	var screens := [home, map_screen, shop, play, album, modes_screen]
	if free_run:
		for extra in [free_run.screen, free_run.hall.screen, free_run.editor.screen if free_run.editor else null, academy.screen if academy else null]:
			if extra and is_instance_valid(extra):
				screens.append(extra)
	if League.screen and is_instance_valid(League.screen):
		screens.append(League.screen)
	if screen != play and board and board.slide_mode:
		_end_slide_mode()
	for s in screens:
		if s.visible and s != screen:
			_clear_toast()
		s.visible = (s == screen)
	overlay.visible = false
	if welcome and screen != home:
		welcome.close(true)
	if screen == home:
		_refresh_home()
		_layout_home.call_deferred()
		if welcome:
			welcome.maybe_show.call_deferred()
	if screen != play:
		guide.clear()


var toast_tween: Tween


## A toast belongs to the screen it was raised on.
func _clear_toast() -> void:
	if toast_tween:
		toast_tween.kill()
	toast.modulate.a = 0.0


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
	var lift := 330.0
	if play.visible:
		lift = 380.0 if coach.visible else 270.0
	toast.position = Vector2((size.x - toast.size.x) / 2, size.y - lift)
	if toast_tween:
		toast_tween.kill()
	var tw := create_tween()
	toast_tween = tw
	tw.tween_property(toast, "modulate:a", 1.0, 0.15)
	tw.tween_interval(1.6)
	tw.tween_property(toast, "modulate:a", 0.0, 0.4)


# ---------------------------------------------------------------- training

func _on_zoomed(z: float) -> void:
	fit_btn.visible = z > 1.01
	if mode == "training" and _gesture_lesson():
		if train_phase == 1 and z > 1.01:
			train_phase = 2
			coach.text = tr("Drag with one finger to look around. Tap the corners button (top right) or double-tap empty space to fit it again.")
		elif train_phase == 2 and z <= 1.01:
			train_phase = 3
			coach.text = tr("That's all the gestures. Now clear the board.")


func _on_peeked(_i: int) -> void:
	Sfx.play("tick", 1.2, -10.0)
	Sfx.buzz(12, 0.3)
	if mode == "training" and _gesture_lesson() and train_phase == 0:
		train_phase = 1
		coach.text = tr("That's its path, and letting go doesn't move it. Now zoom in: pinch with two fingers (or mouse wheel), or double-tap an empty spot.")


## The combo the training combo board asks for (0 on other boards).
func _combo_lesson() -> int:
	return int(Training.board(train_step).get("combo", 0)) if mode == "training" else 0


## Training's combo board: the coach follows the combo as it builds.
func _train_combo(n: int) -> void:
	var want := _combo_lesson()
	if want <= 0:
		return
	if n >= want and train_phase == 0:
		train_phase = 1
		coach.text = tr("x%d! That's a combo. A mis-tap or a pause ends it. Clear the rest.") % n
	elif train_phase == 0 and n >= Combo.START:
		coach.text = tr("x%d combo! Keep going, quick: watch the bar at the top.") % n
	elif train_phase == 0 and n == 2:
		coach.text = tr("x2... the next clear within 1.5 seconds makes it a combo.")


## The training board that teaches peek, zoom and fit.
func _gesture_lesson() -> bool:
	return bool(Training.board(train_step).get("gestures", false))


## Lets a finger drag a list even when it lands on a button or card.
## ScrollContainer only sees the drag if nothing under the finger stops it,
## so controls inside any scroll area pass touches on (buttons still click,
## and a press turns into a scroll once the finger moves).
func _touch_scroll_fix(n: Node) -> void:
	if not (n is Control) or n.mouse_filter != Control.MOUSE_FILTER_STOP:
		return
	if n is Range or n is LineEdit or n is TextEdit or n is ScrollContainer:
		return
	var p := n.get_parent()
	while p:
		if p is ScrollContainer:
			n.mouse_filter = Control.MOUSE_FILTER_PASS
			return
		p = p.get_parent()


func _start_training(step: int) -> void:
	overlay.visible = false
	train_step = clampi(step, 0, Training.count() - 1)
	mode = "training"
	level_no = 1
	var l := Training.board(train_step)
	_start_board(l, _lname(l["name"]))


## Where the hand points and what the coach says, per board and phase.
func _train_begin() -> void:
	train_phase = 0
	var l := Training.board(train_step)
	coach.text = tr(l["coach"])
	match train_step:
		0: board.tutorial_arrow = 1
		1: board.tutorial_arrow = 0      # the blocked one, on purpose
		_: board.tutorial_arrow = -1


func _train_wrong(arrow: int) -> void:
	if _combo_lesson() > 0:
		coach.text = tr("Blocked! A mis-tap ends the combo. Tap only arrows whose path is clear.")
		return
	if train_step == 1 and train_phase == 0 and arrow == 0:
		train_phase = 1
		coach.text = tr("It bounced back. In real levels that costs a heart. Clear the arrow in its way first.")
		board.tutorial_arrow = 1
	else:
		coach.text = tr("Blocked! Look where it points: something is in the way. (Free here, a heart in levels.)")


func _train_escaped(ids: Array) -> void:
	var s := board.state
	if s.remaining == 0:
		board.tutorial_arrow = -1
		return
	match train_step:
		0:
			coach.text = tr("Nice! Clear the other two.")
			board.tutorial_arrow = s.best_hint()
		1:
			if 1 in ids:
				coach.text = tr("The path is clear now. Tap it again.")
				board.tutorial_arrow = 0
			else:
				coach.text = tr("Last one.")
				board.tutorial_arrow = s.best_hint()
		_:
			if _combo_lesson() > 0:
				return
			if not _gesture_lesson() or train_phase >= 3:
				coach.text = tr("Good. Keep going: clear the free arrows first.")


func _train_cleared() -> void:
	board.tutorial_arrow = -1
	if train_step + 1 < Training.count():
		_after_win(func():
			Sfx.play("win")
			_panel(tr("Well done!"), [tr("Arrows leave the way they point."), tr("Clear what's in the way first."), tr("Read the board, then tap in the right order."), tr("Quick clears in a row make a combo. Combos pay extra coins, and your best combo is kept as a record."), ""][train_step], 3, "", [
				["Next", func(): _start_training(train_step + 1), UiKit.CORAL],
			]))
		return
	var first := not bool(Save.data.get("trained", false))
	Save.data["trained"] = true
	var reward := Balance.i("rewards.training_first", 50) if first else 0
	if reward > 0:
		Save.next_key = "trained"
		Save.add_coins(reward)
	Save.save()
	Analytics.track("training_done", {"first": first})
	_after_win(func():
		Sfx.play("win")
		_panel(tr("Training complete!"), tr("You know the rules. Mis-taps now cost a heart, and you have 3 per level."), 3, tr("+%d coins") % reward if reward > 0 else "", [
			[tr("Play level 1"), func():
				if int(Save.data["level"]) <= 1:
					_start_level(1)
				else:
					_open_map(), UiKit.CORAL],
			["Home", func(): _show(home), null],
		]))


# ---------------------------------------------------------------- zen

func _zen_no() -> int:
	return int(Save.data.get("zen_n", 0)) + 1


func _start_zen() -> void:
	overlay.visible = false
	mode = "zen"
	var n := _zen_no()
	var l := LevelSource.get_seeded(900000 + n * 104729, "Zen · board %d" % n)
	_start_board(l, _lname(l["name"]))


func _zen_cleared(combo_r := {}) -> void:
	var stars := 3 if zen_mistakes == 0 else (2 if zen_mistakes <= 2 else 1)
	# Mistakes take from this board's reward only, never from coins you own.
	var full := Balance.i("rewards.zen_full", 12)
	var reward := maxi(Balance.i("rewards.zen_min", 2), full - Balance.i("rewards.zen_per_mistake", 3) * zen_mistakes)
	var lost := full - reward
	earned += reward
	Save.data["zen_n"] = _zen_no()
	Save.add_coins(earned)
	var got := earned
	earned = 0
	_refresh_hud()
	var msg := tr("No mis-taps, full reward.") if zen_mistakes == 0 else tr("Mis-taps: %d. They cost %d coins of this board's reward.") % [zen_mistakes, lost]
	if combo_r.has("best") and Combo.result_line(combo_r) != "":
		msg += "\n" + Combo.result_line(combo_r)
	_after_win(func():
		Sfx.play("win", 1.0, -3.0, 0.0)
		var zb := [
			[tr("Next board"), func(): _win_transition(_start_zen), Color("#14B8A6")],
			["Home", func(): _show(home), null],
		]
		_add_replay_button(zb, 1)
		_win_panel(tr("Bloomed!"), msg, stars, got, zb))


# ---------------------------------------------------------------- pause, back button, splash

func _pause() -> void:
	if board.locked and board.state.remaining == 0:
		return
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	box.add_child(_volume_row(tr("Music"), "music_volume"))
	box.add_child(_volume_row(tr("Sounds"), "sound_volume"))
	if mode == "level":
		box.add_child(_drops_toggle())
	var buttons := [
		["Resume", func(): overlay.visible = false, UiKit.CORAL],
		["Restart", func():
			overlay.visible = false
			_restart(), null],
	]
	if mode == "level" or mode == "side":
		buttons.append([tr("Level map"), func(): _leave_play(_open_map), null])
	if mode == "free":
		buttons.append([tr("Change settings"), func():
			_leave_play(free_run.open), null, "custom"])
	buttons.append(["Home", func(): _leave_play(func(): _show(home)), null, "home"])
	buttons.insert(buttons.size() - 1, [tr("Settings"), func(): _open_settings(), null, "gear"])
	buttons.insert(buttons.size() - 1, [tr("Send feedback"), func(): tester.open_feedback(), null, "feedback"])
	if not mode in ["training", "free"] and board.replay and not board.replay.is_empty():
		buttons.insert(1, [tr("Clip this moment"), func(): ReplayStudio.open(self, board.replay, true), null, "restart"])
	_panel(tr("Paused"), "", -1, "", buttons, box)


## On/off switch for surprise drops, in the pause panel and in Settings.
func _drops_toggle() -> CheckButton:
	var cb := CheckButton.new()
	cb.text = tr("Bloom seeds")
	cb.add_theme_font_size_override("font_size", 30)
	cb.focus_mode = Control.FOCUS_NONE
	cb.button_pressed = Drops.enabled()
	cb.toggled.connect(func(on: bool):
		Drops.set_enabled(on)
		if not on:
			drops.clear()
		Sfx.play("click", 1.0, -6.0))
	return cb


## Leave the board for `then` (home, map...). If arrows were already cleared
## and the board isn't finished, ask first, since that progress is lost.
func _leave_play(then: Callable) -> void:
	if _board_at_stake():
		_panel(tr("Leave this board?"), tr("Your progress on this board will be lost."), -1, "", [
			[tr("Keep playing"), func(): overlay.visible = false, UiKit.CORAL],
			[tr("Leave"), func():
				_track_quit()
				overlay.visible = false
				then.call(), null, "home"],
		])
		return
	_track_quit()
	overlay.visible = false
	then.call()


func _board_at_stake() -> bool:
	if not play.visible or board.locked or board.state == null:
		return false
	var s: PuzzleState = board.state
	if ChallengeModes.owns(mode) and cmodes.boards > 0:
		return true   # leaving ends the run
	return s.remaining > 0 and s.remaining < s.arrows.size()


## Android back button.
func _notification(what: int) -> void:
	# Put away or closed: plan the next reminders from where the player is now.
	if what in [NOTIFICATION_APPLICATION_PAUSED, NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_CLOSE_REQUEST]:
		if is_inside_tree() and Save.data.has("level"):
			Reminders.sync(self)
		return
	if what != NOTIFICATION_WM_GO_BACK_REQUEST:
		return
	if get_node_or_null("ReplayStudio"):
		return  # the clip screen closes itself
	_go_back()


## Browser back button / back gesture on the web: the page keeps one extra
## history entry, so "back" lands here first instead of leaving the game.
var _web_back_cb = null


func _hook_web_back() -> void:
	if not OS.has_feature("web") or OS.has_feature("editor"):
		return
	JavaScriptBridge.eval("history.pushState({arrowBloom: 1}, '');", true)
	_web_back_cb = JavaScriptBridge.create_callback(func(_args):
		if home.visible and not overlay.visible and not get_node_or_null("Splash"):
			JavaScriptBridge.eval("history.back();", true)  # really leave
			return
		JavaScriptBridge.eval("history.pushState({arrowBloom: 1}, '');", true)
		var rs := get_node_or_null("ReplayStudio")
		if rs:
			rs.close()
		else:
			_go_back())
	JavaScriptBridge.get_interface("window").addEventListener("popstate", _web_back_cb)


## Back: close, pause or go up a level. Home quits (on Android).
func _go_back() -> void:
	if online_screen:
		online_screen.back()
		return
	if guide and guide.busy():
		guide.clear()
	elif overlay.visible:
		if play.visible and board.locked:
			return  # result panels need a choice
		overlay.visible = false
	elif settings_screen and is_instance_valid(settings_screen):
		settings_screen.back()
	elif play.visible:
		_pause()
	elif not home.visible:
		_show(home)
	elif not OS.has_feature("web"):
		get_tree().quit()


## The loader (one screen, Yaser 2026-12-08): the boot picture (the closed
## bud) comes alive at once. The centre pulses, eight arrows shoot out, the
## bloom lands, the name drops in and the tagline chimes, while a thin bar
## shows loading (the music being made). When both are done a gently pulsing
## "Tap anywhere to start" appears; that tap turns sound on (browsers keep it
## off until a tap, so on the web the show itself is silent) and the loader
## fades straight into the game.
func _splash() -> void:
	var sp := Control.new()
	sp.name = "Splash"
	sp.set_anchors_preset(Control.PRESET_FULL_RECT)
	sp.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(sp)
	var bgc := ColorRect.new()
	bgc.set_anchors_preset(Control.PRESET_FULL_RECT)
	bgc.color = Color("#F5F1EA")
	bgc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sp.add_child(bgc)
	var art := SplashArt.new()
	art.set_anchors_preset(Control.PRESET_FULL_RECT)
	art.font = ui_theme.default_font
	art.full = false
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sp.add_child(art)
	sp.gui_input.connect(func(ev):
		var down: bool = (ev is InputEventMouseButton or ev is InputEventScreenTouch) and ev.pressed
		if not down or not art.ready_to_start or sp.get_meta("closing", false):
			return
		sp.set_meta("closing", true)
		Sfx.unlocked = true
		Sfx.play("sting", 1.0, -3.0, 0.0)
		Sfx.buzz(18, 0.4)
		var tw := create_tween()
		tw.tween_property(sp, "modulate:a", 0.0, 0.35)
		tw.tween_callback(sp.queue_free))
	art.start()


## The splash picture and its timeline. full = true draws the finished frame
## (used to render art/splash.png for the engine's boot screen).
class SplashArt extends Control:
	signal finished
	var full := true
	var font: Font
	var started := false
	var ready_to_start := false   # show done and loading done: tap to start
	var bud := false        # draw only the closed bud (the boot picture)
	var k := 0.0            # seconds since the show started
	var _fired := {}
	var _sparks: Array = []
	const INK := Color("#2B2D42")
	const CORAL := Color("#FF7A3D")
	const TITLE := "ARROW BLOOM"
	const SHOOT := 0.3      # first arrow leaves
	const GAP := 0.09       # between arrows
	const LANDED := 1.35    # bloom complete
	const LETTERS := 1.55
	const TAG := 2.35
	const END := 3.3
	const WAIT_MAX := 3.0   # longest wait for loading after the show

	func start() -> void:
		started = true
		k = 0.0
		Sfx.duck(END + 0.5)

	func _once(key: String) -> bool:
		if _fired.has(key):
			return false
		_fired[key] = true
		return true

	func _process(delta: float) -> void:
		queue_redraw()
		if full or not started:
			return
		k += delta
		if _once("pop"):
			Sfx.play("pop", 0.5, -2.0, 0.0)
			Sfx.buzz(12, 0.3)
		for i in 8:
			if k >= SHOOT + i * GAP and _once("a%d" % i):
				Sfx.play("whoosh", 0.9 + i * 0.06, -5.0)
				Sfx.play("pop", Sfx.step_pitch(i), -4.0, 0.0)
				Sfx.buzz(6, 0.15)
		if k >= LANDED and _once("land"):
			Sfx.play("sting", 1.0, 0.0, 0.0)
			Sfx.play("bloom", 1.0, -6.0, 0.0)
			Sfx.buzz_win()
			var c := _centre()
			var cols := [INK, CORAL, Color("#22A06B"), Color("#E9B10A")]
			for n in 46:
				var a := randf() * TAU
				var v := Vector2(cos(a), sin(a)) * randf_range(180.0, 520.0)
				_sparks.append({"p": c, "v": v, "life": randf_range(0.6, 1.1), "c": cols[n % 4], "r": randf_range(4.0, 9.0)})
		for j in TITLE.length():
			if TITLE[j] != " " and k >= LETTERS + j * 0.06 and _once("l%d" % j):
				Sfx.play("click", 1.4 + j * 0.05, -4.0, 0.0)
		if k >= TAG and _once("tag"):
			Sfx.play("star", 1.5, -4.0, 0.0)
		for s in _sparks:
			s["life"] -= delta
			s["p"] += s["v"] * delta
			s["v"] *= 0.93
			s["v"].y += 220.0 * delta
		_sparks = _sparks.filter(func(s): return s["life"] > 0)
		# Ready once the show is done and loading is done, or at most
		# WAIT_MAX later (slow phones): the music then fades in when made.
		if k >= END and (Sfx.load_progress() >= 1.0 or k >= END + WAIT_MAX) and _once("end"):
			ready_to_start = true
			finished.emit()

	## Text scale: the width of a phone-shaped screen of this height.
	func _w() -> float:
		return minf(size.x, size.y * 0.5625)

	func _centre() -> Vector2:
		return Vector2(size.x / 2, size.y * 0.42)

	func _draw() -> void:
		var c := _centre()
		# Sized like a phone screen even when the window is wide (open
		# foldables, tablets, monitors), so the name and tagline always fit.
		var r := minf(size.x * 0.3, size.y * 0.2)
		var kk := 99.0 if full else k
		if not full and not started:
			return
		# The centre (the bud from the boot picture) pulses first.
		var cp := clampf(kk / 0.25, 0.0, 1.0)
		var ce := 1.0 + 0.35 * sin(PI * cp)
		draw_circle(c, r * 0.17 * ce, CORAL)
		draw_circle(c, r * 0.08 * ce, Color("#FFD24A"))
		if bud:
			return
		# Arrows shoot out; after landing the flower slowly turns and breathes.
		var tb := clampf((kk - SHOOT) / 1.5, 0.0, 1.0)
		var clock := maxf(0.0, kk - LANDED) if not full else 0.0
		UiKit.draw_bloom(self, c, r, tb, INK, clock)
		# Landing shockwave.
		if not full and kk >= LANDED and kk < LANDED + 0.8:
			for n in 2:
				var u := clampf((kk - LANDED - n * 0.15) / 0.6, 0.0, 1.0)
				if u > 0.0 and u < 1.0:
					draw_arc(c, r * (0.3 + u * 1.5), 0, TAU, 64, Color(CORAL, 0.6 * (1.0 - u)), r * 0.06 * (1.0 - u) + 1.0, true)
		for s in _sparks:
			draw_circle(s["p"], s["r"] * clampf(s["life"] / 0.5, 0.0, 1.0), s["c"])
		if not font:
			return
		# Name: letters drop in one by one.
		var fs := maxi(1, int(_w() * 0.095))
		var base_y := c.y + r * 1.55
		var total := font.get_string_size(TITLE, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var x := (size.x - total) / 2
		for j in TITLE.length():
			var ch := TITLE[j]
			var w := font.get_string_size(TITLE.substr(0, j + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x - font.get_string_size(TITLE.substr(0, j), HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			var u := clampf((kk - LETTERS - j * 0.06) / 0.3, 0.0, 1.0)
			if u > 0.0:
				var e := 1.0 + 2.7 * pow(u - 1.0, 3.0) + 1.7 * pow(u - 1.0, 2.0)
				draw_string(font, Vector2(x, base_y - (1.0 - e) * 70.0), ch, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(INK, u))
			x += w
		var ta := clampf((kk - TAG) / 0.4, 0.0, 1.0)
		_centered(tr("Tap. Slide. Bloom."), base_y + fs * 1.1, maxi(1, int(_w() * 0.042)), Color(CORAL, ta))
		if full:
			return
		var low_y := minf(size.y - _w() * 0.12, base_y + fs * 2.6)
		if ready_to_start:
			# Gently pulsing prompt, fading in.
			var pulse := 0.6 + 0.4 * sin(Time.get_ticks_msec() / 380.0)
			var fin := clampf((kk - END) / 0.4, 0.0, 1.0) if kk < END + 0.4 else 1.0
			_centered(tr("Tap anywhere to start"), low_y, maxi(1, int(_w() * 0.05)), Color(INK, pulse * fin))
		else:
			# Loading bar: the slower of the show and the loading.
			var p := minf(clampf(kk / END, 0.0, 1.0), maxf(Sfx.load_progress(), kk / (END + WAIT_MAX)))
			var bw := _w() * 0.42
			var bh := maxf(4.0, _w() * 0.012)
			var r0 := Rect2((size.x - bw) / 2, low_y - bh * 3.0, bw, bh)
			draw_rect(r0, Color(INK, 0.12))
			if p > 0.0:
				draw_rect(Rect2(r0.position, Vector2(bw * p, bh)), CORAL)

	func _centered(t: String, y: float, fs: int, col: Color) -> void:
		var ts := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(font, Vector2((size.x - ts.x) / 2, y), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)


# ---------------------------------------------------------------- shared widgets

## A rounded pill button holding an icon and a value (coins, streak, gift).
func _pill(kind: String, cb: Callable) -> Array:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 64)
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	h.offset_left = 12
	h.offset_right = -18
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_theme_constant_override("separation", 8)
	b.add_child(h)
	var ic: Control = UiKit.CoinIcon.new(40) if kind == "coin" else UiKit.Icon.new(kind, _ink(), 40)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(ic)
	var l := Label.new()
	l.add_theme_font_size_override("font_size", 28)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(l)
	b.pressed.connect(func(): Sfx.play("click", 1.0, -6.0, 0.06))
	b.pressed.connect(cb)
	_pill_style(b)
	pills.append(b)
	return [b, l, ic]


var pills: Array = []


func _pill_style(b: Button) -> void:
	for st in ["normal", "hover", "pressed"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = pal["panel"] if st != "pressed" else Color(pal["panel"]).darkened(0.08)
		sb.border_color = Color(_ink(), 0.1)
		sb.set_border_width_all(2)
		sb.set_corner_radius_all(32)
		b.add_theme_stylebox_override(st, sb)
	for l in b.find_children("*", "Label", true, false):
		l.add_theme_color_override("font_color", _ink())
	for ic in b.find_children("*", "Control", true, false):
		if ic is UiKit.Icon:
			ic.color = _ink()
			ic.queue_redraw()


## Fits a pill button to its content after the label text changes.
func _fit_pill(p: Array) -> void:
	var h: HBoxContainer = p[0].get_child(0)
	p[0].custom_minimum_size.x = h.get_combined_minimum_size().x + 30


## Puts an icon beside a button's label (the label moves into the button).
func _icon_label(b: Button, kind: String, on_accent: bool) -> void:
	var text := b.text
	b.text = ""
	b.custom_minimum_size.y = maxf(b.custom_minimum_size.y, 76)
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_theme_constant_override("separation", 12)
	b.add_child(h)
	var ink: Color = Color.WHITE if on_accent else pal["button_text"]
	var ic := UiKit.Icon.new(kind, ink, 36)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(ic)
	var l := Label.new()
	l.text = text
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", b.get_theme_font_size("font_size"))
	l.add_theme_color_override("font_color", ink)
	h.add_child(l)


## Screen header: back button, title, coin pill.
func _header(title: String, back: Callable) -> Array:
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 14)
	var bb := _button("", back, 26)
	bb.custom_minimum_size = Vector2(76, 64)
	var ic := UiKit.Icon.new("home", pal["button_text"], 36)
	ic.position = Vector2(20, 14)
	ic.size = Vector2(36, 36)
	bb.add_child(ic)
	UiKit.center_in_parent(ic)
	top.add_child(bb)
	var t := _label(title, 40)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(t)
	var cp := _pill("coin", open_coins)
	top.add_child(cp[0])
	return [top, cp]


## The always-visible speaker button: one tap mutes or unmutes everything.
var sound_icons: Array = []

func _sound_button() -> Button:
	var b := _button("", _toggle_mute, 24)
	b.custom_minimum_size = Vector2(64, 64)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var ic := UiKit.Icon.new("mute" if Sfx.muted else "sound", pal["button_text"], 34)
	ic.position = Vector2(15, 15)
	ic.size = Vector2(34, 34)
	b.add_child(ic)
	UiKit.center_in_parent(ic)
	sound_icons.append(ic)
	return b


func _toggle_mute() -> void:
	Sfx.muted = not Sfx.muted
	for ic in sound_icons:
		ic.kind = "mute" if Sfx.muted else "sound"
		ic.queue_redraw()
	if not Sfx.muted:
		Sfx.play("pop")
	_toast(tr("Sound off") if Sfx.muted else tr("Sound on"))


# ---------------------------------------------------------------- home

var home_play: Button
var home_play_sub: Label
var home_play_tag: Label
var home_daily: Array      # HomeUI.card parts: [button, title, sub, icon]
var home_academy: Array
var home_academy_dot: Control
var home_coin: Array
var home_inbox: Button
var home_avatar: Button
var home_strip: HBoxContainer
var home_hero: PanelContainer
var home_garden: HomeUI.Garden
var hero_title: Label
var hero_album: Label
var hero_won: Label
var hero_next: Label
var status_bar: UiKit.ProgressPill
var logo: UiKit.BloomLogo
var greet_sub: Label       # first-time line under the logo
var home_body: BoxContainer
var home_v: VBoxContainer
var home_right: VBoxContainer
var home_tabs: PanelContainer

## Home width: one centred column on phones; on wide screens the two halves
## sit side by side up to HOME_WIDE.
const COLUMN := 820.0
const HOME_WIDE := 1700.0

## Home v2 (Yaser approved 2026-12-08): top bar, reward strip, album garden,
## PLAY with difficulty, Daily + Academy cards, bottom tab bar. Secondary
## modes live on the Modes screen; mute, version and help are in Settings.

var home_inbox_badge: Label = null


func _refresh_inbox_button() -> void:
	if not home_inbox_badge:
		return
	var n := Inbox.badge()
	home_inbox_badge.visible = n > 0
	home_inbox_badge.text = str(mini(n, 9)) + ("+" if n > 9 else "")


func _build_home() -> void:
	home = Control.new()
	home.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(home)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	v.offset_left = 34
	v.offset_right = -34
	v.offset_top = 26
	v.offset_bottom = -20
	v.add_theme_constant_override("separation", 18)
	home.add_child(v)
	home_v = v

	# Top bar: you, streak, coins (+), inbox, settings.
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 12)
	v.add_child(top)
	home_avatar = Button.new()
	home_avatar.flat = true
	home_avatar.focus_mode = Control.FOCUS_NONE
	home_avatar.custom_minimum_size = Vector2(72, 72)
	home_avatar.tooltip_text = tr("Profile")
	var av := AvatarArt.new()
	av.set_anchors_preset(Control.PRESET_FULL_RECT)
	home_avatar.add_child(av)
	home_avatar.pressed.connect(_open_profile)
	top.add_child(home_avatar)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(sp)
	home_coin = _pill("coin", open_coins)
	var plus := UiKit.Icon.new("plus", Color.WHITE, 30)
	var plus_bg := Panel.new()
	var pbs := StyleBoxFlat.new()
	pbs.bg_color = UiKit.GREEN
	pbs.set_corner_radius_all(15)
	plus_bg.add_theme_stylebox_override("panel", pbs)
	plus_bg.custom_minimum_size = Vector2(34, 34)
	plus_bg.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	plus_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plus.position = Vector2(2, 2)
	plus_bg.add_child(plus)
	home_coin[0].get_child(0).add_child(plus_bg)
	top.add_child(home_coin[0])
	home_inbox = _top_icon("mail", func(): Inbox.open(self))
	home_inbox.tooltip_text = tr("Inbox")
	home_inbox_badge = Label.new()
	home_inbox_badge.add_theme_font_size_override("font_size", 16)
	home_inbox_badge.add_theme_color_override("font_color", Color.WHITE)
	home_inbox_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	home_inbox_badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var bsb := StyleBoxFlat.new()
	bsb.bg_color = Color("#E5484D")
	bsb.set_corner_radius_all(12)
	home_inbox_badge.add_theme_stylebox_override("normal", bsb)
	_corner_badge(home_inbox_badge, Vector2(24, 24))
	home_inbox_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	home_inbox.add_child(home_inbox_badge)
	top.add_child(home_inbox)
	top.add_child(_lang_button())
	top.add_child(_top_icon("gear", _open_settings))

	# Reward strip: gift, pass, event, one offer (each only when live).
	home_strip = HBoxContainer.new()
	home_strip.add_theme_constant_override("separation", 12)
	v.add_child(home_strip)

	# Body: hero on one side, actions on the other (stacked on phones).
	home_body = BoxContainer.new()
	home_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	home_body.add_theme_constant_override("separation", 18)
	v.add_child(home_body)
	var left := VBoxContainer.new()
	left.add_theme_constant_override("separation", 18)
	left.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	home_body.add_child(left)
	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 16)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.alignment = BoxContainer.ALIGNMENT_CENTER
	home_body.add_child(right)
	home_right = right

	# Hero: the album as a garden, and what the next reward is.
	home_hero = PanelContainer.new()
	home_hero.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(home_hero)
	var hv := VBoxContainer.new()
	hv.add_theme_constant_override("separation", 10)
	home_hero.add_child(hv)
	var hh := HBoxContainer.new()
	hv.add_child(hh)
	hero_title = _label("", 36)
	hero_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	hero_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hero_title.autowrap_mode = TextServer.AUTOWRAP_OFF
	hero_title.clip_text = true
	hh.add_child(hero_title)
	hero_album = _nowrap(22)
	hero_album.modulate.a = 0.65
	hh.add_child(hero_album)
	home_garden = HomeUI.Garden.new()
	home_garden.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hv.add_child(home_garden)
	logo = UiKit.BloomLogo.new()
	logo.custom_minimum_size = Vector2(0, 230)
	logo.size_flags_vertical = Control.SIZE_EXPAND_FILL
	logo.ink = _ink()
	hv.add_child(logo)
	greet_sub = _label("", 24)
	greet_sub.modulate.a = 0.75
	hv.add_child(greet_sub)
	status_bar = UiKit.ProgressPill.new()
	status_bar.custom_minimum_size = Vector2(0, 18)
	status_bar.fill = UiKit.CORAL
	status_bar.won_style = true
	hv.add_child(status_bar)
	var hr := HBoxContainer.new()
	hv.add_child(hr)
	hero_won = _nowrap(22)
	hero_won.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	hr.add_child(hero_won)
	# One line under the garden: the next reward (a picture, or the next garden).
	hero_next = _nowrap(24)
	hero_next.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hero_next.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hero_next.clip_text = true
	hr.add_child(hero_next)

	# The big Play: level, difficulty and its bonus.
	home_play = _button("", _home_play, 52)
	home_play.custom_minimum_size = Vector2(0, 160)
	_accent_button(home_play, UiKit.CORAL)
	var pv := VBoxContainer.new()
	pv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pv.set_anchors_preset(Control.PRESET_FULL_RECT)
	pv.alignment = BoxContainer.ALIGNMENT_CENTER
	pv.add_theme_constant_override("separation", 2)
	home_play.add_child(pv)
	var pl := _label(tr("PLAY"), 60)
	pl.add_theme_color_override("font_color", Color.WHITE)
	pl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pv.add_child(pl)
	var prow := HBoxContainer.new()
	prow.alignment = BoxContainer.ALIGNMENT_CENTER
	prow.add_theme_constant_override("separation", 10)
	prow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pv.add_child(prow)
	home_play_sub = _nowrap(26)
	home_play_sub.add_theme_color_override("font_color", Color(1, 1, 1, 0.95))
	home_play_sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	prow.add_child(home_play_sub)
	home_play_tag = _nowrap(22)
	home_play_tag.add_theme_color_override("font_color", Color.WHITE)
	var tsb := StyleBoxFlat.new()
	tsb.bg_color = Color(1, 1, 1, 0.22)
	tsb.set_corner_radius_all(12)
	tsb.content_margin_left = 12
	tsb.content_margin_right = 12
	home_play_tag.add_theme_stylebox_override("normal", tsb)
	home_play_tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	prow.add_child(home_play_tag)
	right.add_child(home_play)

	var cards := HBoxContainer.new()
	cards.add_theme_constant_override("separation", 16)
	right.add_child(cards)
	home_daily = HomeUI.card(self, "daily", tr("Daily puzzle"), UiKit.GREEN, _start_daily, 112)
	cards.add_child(home_daily[0])
	home_academy = HomeUI.card(self, "school", tr("Academy"), Academy.ACCENT, func(): academy.open(), 112)
	cards.add_child(home_academy[0])
	home_academy_dot = Panel.new()
	var dot_sb := StyleBoxFlat.new()
	dot_sb.bg_color = UiKit.CORAL
	dot_sb.border_color = Color.WHITE
	dot_sb.set_border_width_all(3)
	dot_sb.set_corner_radius_all(11)
	home_academy_dot.add_theme_stylebox_override("panel", dot_sb)
	home_academy_dot.set_anchors_preset(Control.PRESET_TOP_LEFT)
	home_academy_dot.offset_left = 10
	home_academy_dot.offset_top = 10
	home_academy_dot.offset_right = 32
	home_academy_dot.offset_bottom = 32
	home_academy_dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	home_academy[0].add_child(home_academy_dot)

	home_tabs = HomeUI.tab_bar(self, "home")
	v.add_child(home_tabs)
	_register_home_strip()


## A one-line label (no wrapping), for rows that size to their text.
func _nowrap(size: int) -> Label:
	var l := _label("", size)
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	return l


## A round icon button for the top bar (inbox, settings).
## Home's globe: with two languages one tap switches to the other (the badge
## shows which); with more it opens Settings > Language to pick one.
func _lang_button() -> Button:
	var others: Array = []
	for e in I18n.LANGS:
		if e[0] != I18n.lang:
			others.append(e)
	var b := _top_icon("globe", func():
		if others.size() == 1:
			SettingsScreen.switch_lang(self, others[0][0])
		else:
			_open_settings("language"))
	b.name = "LangButton"
	b.tooltip_text = tr("Language")
	b.set_meta("test_skip", true)   # reloads the whole game
	if others.size() == 1:
		var code: String = others[0][0]
		var tag := Label.new()
		tag.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		tag.text = "ع" if code == "ar" else code.to_upper()
		tag.add_theme_font_size_override("font_size", 17 if code == "ar" else 15)
		tag.add_theme_color_override("font_color", Color.WHITE)
		tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		var tsb := StyleBoxFlat.new()
		tsb.bg_color = Color("#14B8A6")
		tsb.set_corner_radius_all(11)
		tag.add_theme_stylebox_override("normal", tsb)
		_corner_badge(tag, Vector2(32, 24))
		tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(tag)
	return b


## Pins a small badge to a top-bar button's top corner (mirrors in Arabic).
func _corner_badge(l: Control, sz: Vector2) -> void:
	l.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	l.offset_left = -sz.x + 6
	l.offset_right = 6
	l.offset_top = -4
	l.offset_bottom = sz.y - 4


func _top_icon(kind: String, cb: Callable) -> Button:
	var b := _button("", cb, 24)
	b.custom_minimum_size = Vector2(64, 64)
	var gi := UiKit.Icon.new(kind, pal["button_text"], 34)
	b.add_child(gi)
	UiKit.center_in_parent(gi)
	return b


## The player's face in the top bar (Profile's avatar when there is one).
class AvatarArt extends Control:
	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var c := size / 2
		var r := minf(size.x, size.y) / 2 - 2
		draw_circle(c, r, Color(UiKit.CORAL, 0.2))
		var p = Welcome.profile_script()
		if p and p.has_method("draw_face") and p.has_method("avatar"):
			var a = p.call("avatar")
			var id := str(a.get("id", "")) if a is Dictionary else ""
			if id != "":
				p.call("draw_face", self, id, c, r * 0.85)
				return
		var m = get_tree().current_scene if is_inside_tree() else null
		UiKit.draw_bloom(self, c, r * 0.78, 1.0, m._ink() if m and m.has_method("_ink") else Color.WHITE, 0.0)


func _open_profile() -> void:
	var p = Welcome.profile_script()
	if p and p.has_method("open"):
		p.call("open", self)
	else:
		_open_stats()


func _inbox_class():
	for c in ProjectSettings.get_global_class_list():
		if str(c.get("class", "")) == "Inbox":
			return load(str(c["path"]))
	return null


func _open_inbox() -> void:
	var ib = _inbox_class()
	if ib and ib.has_method("open"):
		ib.call("open", self)


## Opens the Get coins sheet (every coin counter does this).
func open_coins() -> void:
	HomeUI.open_coins(self)


## Brings every coin counter up to date.
func _refresh_coin_pills() -> void:
	for p in [home_coin, map_coin, shop_coin, play_coin]:
		if p is Array and p.size() > 1 and is_instance_valid(p[1]):
			p[1].text = str(Save.coins())
			_fit_pill(p)
	if shop and shop.visible:
		_refresh_shop()


## The built-in strip entry: today's free gift. Pass, events and offers add
## themselves with HomeUI.strip_provide when those features exist.
func _register_home_strip() -> void:
	BloomRush.register()
	if not HomeUI.strip_providers.has("gift"):
		HomeUI.strip_provide("gift", func(m) -> Dictionary:
			if not m._gift_ready() or not m._trained():
				return {}
			return {"label": TranslationServer.translate("Free gift"), "icon": "gift", "color": UiKit.CORAL, "badge": true,
				"cb": func(): m._claim_gift()})
	if not HomeUI.strip_providers.has("event"):
		HomeUI.strip_provide("event", func(m) -> Dictionary: return WeeklyEvents.strip_entry(m))
	if not HomeUI.strip_providers.has("league"):
		HomeUI.strip_provide("league", func(m) -> Dictionary: return League.strip_entry(m))


func _exit_tree() -> void:
	# Static callables must not outlive the scene (crash at quit otherwise).
	HomeUI.strip_providers.clear()


func _refresh_strip() -> void:
	for c in home_strip.get_children():
		c.queue_free()
	var entries := HomeUI.strip_entries(self)
	for e in entries:
		home_strip.add_child(HomeUI.chip(self, e))
	home_strip.visible = not entries.is_empty()


func _trained() -> bool:
	return bool(Save.data.get("trained", false)) or int(Save.data["level"]) > 1


func _home_play() -> void:
	if welcome:
		welcome.close(true)
	if not _trained():
		_start_training(0)
	else:
		_start_level(mini(int(Save.data["level"]), LevelSource.count()))


func _greeting() -> String:
	var hr: int = Time.get_time_dict_from_system()["hour"]
	if hr < 5:
		return tr("Good night")
	if hr < 12:
		return tr("Good morning")
	if hr < 17:
		return tr("Good afternoon")
	return tr("Good evening")


func _refresh_home() -> void:
	Inbox.refresh(self)
	Reminders.sync(self)
	_refresh_inbox_button()
	if home_avatar:
		home_avatar.get_child(0).queue_redraw()
	if _trained() and not overlay.visible and Profile.help_card_due():
		Profile.open_help_card.call_deferred(self)
	elif _trained() and not overlay.visible and League.result_due():
		League.show_result.call_deferred(self)
	elif _trained() and not overlay.visible and Offers.due() != "":
		Offers.maybe_show.call_deferred(self)
	var n := mini(int(Save.data["level"]), LevelSource.count())
	var first := not _trained()
	home_academy_dot.visible = academy.has_news() and not first
	home_garden.visible = not first
	# The idle garden: bees make nectar while you're away (nectar.gd).
	if not first:
		Nectar.ensure_started()
	home_garden.set_nectar(not first, func(): Nectar.open_sheet(self))
	logo.visible = first
	greet_sub.visible = first
	# Each fact once (Yaser, 2026-12-08): the garden already shows how many
	# levels are won, so no progress bar or "x won" under it. The level is
	# only on PLAY.
	status_bar.visible = false
	hero_won.visible = false
	hero_won.get_parent().visible = not first
	home_garden.calm = Sfx.reduced_motion
	home_garden.ink = _ink()
	home_garden.dot = Color(_ink(), 0.08)
	status_bar.ink = _ink()
	if first:
		hero_title.text = tr("Welcome!")
		hero_album.text = ""
		greet_sub.text = tr("A calm puzzle about arrows. Let's learn in a minute.")
		home_play_sub.text = tr("Start training")
		home_play_tag.visible = false
	else:
		var a := (n - 1) / LevelSource.ALBUM_SIZE
		var won := clampi((int(Save.data["level"]) - 1) - a * LevelSource.ALBUM_SIZE, 0, LevelSource.ALBUM_SIZE)
		hero_title.text = LevelSource.album_of(n)
		hero_album.text = tr("Album %d") % (a + 1)
		home_garden.album = a
		home_garden.won = won
		var st := []
		for i in LevelSource.ALBUM_SIZE:
			st.append(Save.stars_for(a * LevelSource.ALBUM_SIZE + i + 1))
		home_garden.stars = st
		status_bar.set_progress(won, LevelSource.ALBUM_SIZE)
		hero_won.text = tr("%d won") % won
		var left := LevelSource.ALBUM_SIZE - won
		hero_next.text = tr("Album done!") if left <= 0 else tr("%d to go") % left
		if left > 0 and a + 1 < LevelSource.count() / LevelSource.ALBUM_SIZE:
			hero_next.text = tr("Next garden: %s in %d levels") % [LevelSource.album_of((a + 1) * LevelSource.ALBUM_SIZE + 1), left]
		# The next real reward in this album: a level that gives a picture.
		var album_end := mini((a + 1) * LevelSource.ALBUM_SIZE, LevelSource.count())
		for k in range(n, album_end + 1):
			var lk := LevelSource.get_level(k)
			if str(lk.get("shape", "rect")) != "rect" and not Save.data["pictures"].has(str(lk.get("shape", ""))):
				hero_next.text = tr("New picture next!") if k == n else tr("New picture in %d levels") % (k - n + 1)
				break
		home_play_sub.text = tr("Level %d") % n
		var tags: Array = LevelSource.get_level(n).get("tags", [])
		var peak := "super_hard" if tags.has("super_hard") else ("hard" if tags.has("hard") else "")
		home_play_tag.visible = peak != ""
		if peak != "":
			home_play_tag.text = "%s  ·  +%d" % [_peak_name(peak), SUPER_HARD_BONUS if peak == "super_hard" else HARD_BONUS]
	home_coin[1].text = str(Save.coins())
	_fit_pill(home_coin)
	if Save.daily_done_today():
		home_daily[2].text = tr("Done for today")
	else:
		home_daily[2].text = tr("Win +%d coins today") % Balance.i("rewards.daily_base", 30)
	home_academy[2].text = tr("New lesson ready") if academy.has_news() else tr("Lessons and practice")
	home_daily[0].disabled = first
	home_academy[0].disabled = first
	home_avatar.get_child(0).queue_redraw()
	_refresh_strip()


## The avatar button in the home top bar (Profile calls this after a change).
func _refresh_profile_button() -> void:
	if home_avatar and home_avatar.get_child_count() > 0:
		home_avatar.get_child(0).queue_redraw()


func _process_home(delta: float) -> void:
	# The Play button breathes so the next step is never in doubt.
	var k := 1.0 + (0.0 if Sfx.reduced_motion else 0.02 * sin(Time.get_ticks_msec() / 260.0))
	home_play.pivot_offset = home_play.size / 2
	home_play.scale = Vector2(k, k)


# ---------------------------------------------------------------- modes

var modes_screen: Control
var modes_list: VBoxContainer
var modes_coin: Array

## Every other way to play, one tap from the tab bar.
func _build_modes() -> void:
	modes_screen = Control.new()
	modes_screen.set_anchors_preset(Control.PRESET_FULL_RECT)
	modes_screen.visible = false
	add_child(modes_screen)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	v.offset_left = 34
	v.offset_right = -34
	v.offset_top = 26
	v.offset_bottom = -20
	v.add_theme_constant_override("separation", 16)
	modes_screen.add_child(v)
	var hd := _header(tr("Modes"), func(): _show(home))
	v.add_child(hd[0])
	modes_coin = hd[1]
	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(sc)
	modes_list = VBoxContainer.new()
	modes_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	modes_list.add_theme_constant_override("separation", 16)
	sc.add_child(modes_list)
	var items := [
		["trophy", "Bloom Rush", "Clear 7 new levels in a row. Winners share the coins.", BloomRush.ACCENT, func(): BloomRush.open(self)],
		["flag", "Weekly league", "Climb from Bronze to Diamond by clearing boards.", Color("#E9B10A"), func(): League.open(self)],
		["zen", "Zen mode", "Calm boards, no hearts, no timer.", Color("#14B8A6"), _start_zen],
		["target", "Time attack", "Clear boards before the clock runs out.", ChallengeModes.ACCENT_TIME, func(): cmodes.start(self, "timeattack")],
		["flame", "Puzzle rush", "Quick boards until your third mis-tap.", ChallengeModes.ACCENT_RUSH, func(): cmodes.start(self, "rush")],
		["custom", "Free run", "Pick the size and rules, or play forever.", FreeRun.ACCENT, func(): free_run.open()],
		["friends", "Play with friends", "Race or team up, live.", UiKit.PURPLE, open_online],
		["star", "Puzzle Hall", "Boards made by players. Make your own.", UiKit.GOLD, func(): free_run.hall.open()],
		["challenge", "Friend challenge", "Send a 6-digit board to a friend.", UiKit.SKY, _open_challenge],
		["flag", "Weekly events", "Sprint races, stamp cards and picture pieces.", UiKit.CORAL, func(): WeeklyEvents.open(self)],
		["album", "Sticker book", "Collect sets of 9. Earned in play, never sold.", Color("#E5487A"), func(): Stickers.open(self)],
		["stats", "Your stats", "Levels, stars, best times.", Color("#64748B"), _open_stats],
	]
	for it in items:
		var c := HomeUI.card(self, it[0], tr(it[1]), it[3], it[4], 124)
		c[2].text = tr(it[2])
		c[0].name = "Mode_" + str(it[0])
		modes_list.add_child(c[0])
	v.add_child(HomeUI.tab_bar(self, "modes"))
	Layout.column(modes_screen, COLUMN)


func _open_modes() -> void:
	overlay.visible = false
	modes_coin[1].text = str(Save.coins())
	_fit_pill(modes_coin)
	var first := not _trained()
	for c in modes_list.get_children():
		c.disabled = first and not c.name in ["Mode_stats"]
	modes_list.get_node("Mode_trophy").visible = BloomRush.switched_on()
	_show(modes_screen)


func _gift_ready() -> bool:
	return str(Save.data.get("gift_day", "")) != Time.get_date_string_from_system()


## Today's gift in coins: grows with the play streak (streak.gd).
var GIFT_COINS: int:
	get:
		return int(Streak.gift_today()["coins"])
## What the last claimed gift held (Streak.pay_gift), for the welcome card.
var gift_last: Dictionary = {}

## quiet = the welcome card shows the reward itself (no toast).
func _claim_gift(quiet := false) -> void:
	if not _gift_ready():
		if not quiet:
			_toast(tr("Come back tomorrow for another gift"))
		return
	Save.data["gift_day"] = Time.get_date_string_from_system()
	Save.next_key = "gift:" + Time.get_date_string_from_system()
	gift_last = Streak.pay_gift()
	Sfx.play("coin")
	Sfx.buzz(14, 0.4)
	home_coin[2].pop()
	Analytics.track("gift_claimed", {"from": "welcome" if quiet else "pill", "day": int(gift_last["day"]), "coins": int(gift_last["coins"])})
	if not quiet:
		_toast(tr("Day %d gift: +%d coins") % [int(gift_last["day"]), int(gift_last["coins"])])
	_refresh_home()
	if shop and shop.visible:
		_refresh_shop()


func _open_more() -> void:
	_panel(tr("More"), "", -1, "", [
		[tr("Puzzle Hall"), func(): free_run.hall.open(), null, "star"],
		[tr("Friend challenge"), _open_challenge, null],
		[tr("Play training again"), func(): _start_training(0), null],
		[tr("Words to know"), func(): academy.open_words(func(): _show(home)), null, "hint"],
		[tr("Your stats"), _open_stats, null],
		["Themes", _open_themes, null],
		["Settings", _open_settings, null],
		[tr("Send feedback"), func(): tester.open_feedback(), null, "feedback"],
		[tr("What's new"), func(): tester.show_whats_new(), null, "sparkle"],
	] + ([[tr("Add to Home screen"), func():
		overlay.visible = false
		tester.install(), null, "install"]] if tester.can_install() else []) + [
		["Close", func(): overlay.visible = false, UiKit.CORAL],
	])


# ---------------------------------------------------------------- level map

var map_screen: Control
var map_view: MapView
var map_jump: Button       # scroll back to the current level
var map_over: Button       # overview of every album, and back
var map_coin: Array
var map_play: Button


func _build_map() -> void:
	map_screen = Control.new()
	map_screen.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(map_screen)
	# The map scrolls and zooms itself; it spans the whole screen (also the
	# side margins of the centred column) so a drag works anywhere.
	map_view = MapView.new()
	map_view.font = ui_theme.default_font
	map_view.set_anchors_preset(Control.PRESET_FULL_RECT)
	map_screen.add_child(map_view)
	map_screen.resized.connect(_fit_map_view)
	map_view.overview_changed.connect(_on_map_overview)
	map_view.level_tapped.connect(_map_tap)
	map_view.spot_tapped.connect(_spot_tap)
	map_view.locked_tapped.connect(func(n):
		Sfx.play("tick")
		Sfx.buzz(10, 0.2)
		_toast(tr("Clear level %d to unlock this one") % int(Save.data["level"])))
	# Header over the map, on a soft band so it stays readable.
	var band := ColorRect.new()
	band.set_anchors_preset(Control.PRESET_TOP_WIDE)
	band.offset_bottom = 120
	band.mouse_filter = Control.MOUSE_FILTER_IGNORE
	band.name = "Band"
	map_screen.add_child(band)
	var hd := _header(tr("Level map"), func(): _show(home))
	var top: HBoxContainer = hd[0]
	map_coin = hd[1]
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.offset_left = 28
	top.offset_right = -28
	top.offset_top = 28
	top.offset_bottom = 96
	map_screen.add_child(top)
	map_play = _button("", func(): _start_level(mini(int(Save.data["level"]), LevelSource.count())), 36)
	_accent_button(map_play, UiKit.CORAL)
	map_play.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	map_play.custom_minimum_size = Vector2(440, 100)
	map_play.offset_left = -220
	map_play.offset_right = 220
	map_play.offset_top = -136
	map_play.offset_bottom = -36
	map_screen.add_child(map_play)
	map_jump = _map_icon_button("target", func(): map_view.go_to_current())
	map_over = _map_icon_button("grid", func(): map_view.toggle_overview())
	for i in 2:
		var b: Button = [map_over, map_jump][i]
		b.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
		b.offset_left = -96
		b.offset_right = -20
		b.offset_top = -136 - 92 * (i + 1)
		b.offset_bottom = -136 - 92 * (i + 1) + 76
		map_screen.add_child(b)
	Layout.column(map_screen, COLUMN)


## Round icon button floating on the map.
func _map_icon_button(icon: String, cb: Callable) -> Button:
	var b := _button("", cb, 24)
	b.custom_minimum_size = Vector2(76, 76)
	var ic := UiKit.Icon.new(icon, pal["button_text"], 36)
	ic.size = Vector2(36, 36)
	b.add_child(ic)
	UiKit.center_in_parent(ic)
	b.set_meta("icon", ic)
	return b


## The map covers the full screen, past the column's side margins.
func _fit_map_view() -> void:
	map_view.offset_left = -map_screen.offset_left
	map_view.offset_right = -map_screen.offset_right
	map_view.top_inset = 130.0
	map_view.bottom_inset = 170.0


func _on_map_overview(on: bool) -> void:
	var ic: UiKit.Icon = map_over.get_meta("icon")
	ic.kind = "map" if on else "grid"
	ic.queue_redraw()


func _open_map(just_won := -1) -> void:
	var lv := mini(int(Save.data["level"]), LevelSource.count())
	map_view.ink = _ink()
	map_view.dot = pal["dot"]
	map_view.panel = pal["panel"]
	map_view.just_unlocked = just_won
	map_view.skipped = SideSpots._p()["skipped"]
	# The map shows up to one album past the player's (the path is endless),
	# so only place side spots that far.
	var shown := mini(LevelSource.count(), ((lv - 1) / LevelSource.ALBUM_SIZE + 2) * LevelSource.ALBUM_SIZE)
	map_view.setup(LevelSource.count(), lv, Save.data["stars"], SideSpots.spots(shown, lv))
	(map_screen.get_node("Band") as ColorRect).color = Color(pal["bg"], 0.92)
	map_coin[1].text = str(Save.coins())
	_fit_pill(map_coin)
	map_play.text = tr("Play level %d") % lv
	_show(map_screen)
	await get_tree().process_frame
	_fit_map_view()
	map_view.zoom = 1.0
	map_view._layout()
	map_view.center_on(map_view.node_pos(lv).y)
	_on_map_overview(false)


func _map_tap(n: int) -> void:
	var lv := int(Save.data["level"])
	if n >= lv:
		_start_level(n)
		return
	var s := Save.stars_for(n)
	var sv := StarsView.new()
	sv.stars = s
	sv.radius = 30.0
	sv.custom_minimum_size.y = 80
	var opts := [[tr("Play again"), func(): _start_level(n), UiKit.CORAL]]
	# Share later: the latest replay of this level and its picture, if any.
	var r := _saved_replay(n)
	var shape: String = LevelSource.get_level(n).get("shape", "rect")
	if r != null or shape != "rect":
		opts.append([tr("Share"), func(): _open_share(r, shape if shape != "rect" else "", _map_tap.bind(n)), null, "share"])
	opts.append(["Close", func(): overlay.visible = false, null])
	_panel(tr("Level %d") % n, tr("%s  ·  best: %d of 3 stars") % [LevelSource.album_of(n), s], -1, "", opts, sv)


## Only the latest win of each level is kept, as a compact replay code.
func _store_replay(n: int, r: Replay) -> void:
	if r == null or r.is_empty():
		return
	var all: Dictionary = Save.data.get("replays", {})
	all[str(n)] = r.encode(ReplayStage.DEFAULT_OPTS)
	Save.data["replays"] = all


func _saved_replay(n: int) -> Replay:
	var code := str(Save.data.get("replays", {}).get(str(n), ""))
	return Replay.decode(Replay.LINK_PREFIX + code) if code != "" else null


# ---------------------------------------------------------------- side spots

## A side spot on the map: what it is, its price and what it gives, then one
## button that spends the coins (the confirm step) or plays it.
func _spot_tap(id: String) -> void:
	var lv := mini(int(Save.data["level"]), LevelSource.count())
	var s := SideSpots.spot(id)
	if s.is_empty():
		return
	var st := SideSpots.state(s, lv)
	Sfx.play("tick")
	var kind := str(s["kind"])
	var title := tr(str(s["name"]))
	var body := ""
	var r: Dictionary = s.get("reward", {})
	match kind:
		"treasure":
			body = tr("One special board. Clear it once for +%d coins and %d free hint.") % [int(r.get("coins", 0)), int(r.get("hints", 0))]
		"shortcut":
			title = tr("Skip level %d?") % int(s["anchor"])
			body = tr("Stuck on this tough level? Skip it and play on. It stays on the map, so you can come back for its stars any time.")
		_:
			body = tr("A side garden of %d bloom boards. Finish them all for +%d coins.") % [int(s["boards"]), int(r.get("coins", 0))]
			if int(r.get("hints", 0)) > 0:
				body += " " + tr("Plus %d free hints.") % int(r["hints"])
			if str(r.get("skin", "")) != "" and SideSpots.skins_available():
				body += " " + tr("Plus a new arrow skin.")
	if kind == "event" and str(s.get("end", "")) != "":
		body += "\n" + tr("Here for a limited time, until %s.") % str(s["end"])
	if kind == "sponsored":
		var who := str(s.get("sponsor_name", ""))
		body += "\n" + tr("Sponsored by %s. Turn sponsors off in Settings to hide it; every normal reward stays.") % who
		SideSpots.sponsor_shown(s)
	var art := _spot_art(s, st)
	match st:
		"teaser":
			_panel(title, body + "\n" + tr("Clear level %d to open it.") % int(s["anchor"]), -1, tr("Price: %d coins") % int(s["price"]), [
				[tr("Close"), func(): overlay.visible = false, null],
			], art)
		"locked":
			var price := int(s["price"])
			if SideSpots.can_afford(s):
				var label := tr("Skip for %d coins") % price if kind == "shortcut" else (tr("Open for %d coins") % price if price > 0 else tr("Open free"))
				_panel(title, body, -1, tr("You have %d coins") % Save.coins(), [
					[label, func(): _buy_spot(s), UiKit.CORAL, "coin"],
					[tr("Not now"), func(): overlay.visible = false, null],
				], art)
			else:
				_panel(title, body, -1, tr("You need %d more coins") % (price - Save.coins()), [
					[tr("Get coins"), func():
						overlay.visible = false
						_open_shop(), Color("#E9B10A"), "shop"],
					[tr("Not now"), func(): overlay.visible = false, null],
				], art)
		"open":
			var k := SideSpots.step(id)
			var lead := (tr("Board %d of %d.") % [k + 1, int(s["boards"])] + " ") if int(s["boards"]) > 1 else ""
			_panel(title, lead + body, -1, "", [
				[tr("Play board %d") % (k + 1), func(): _start_side(s), UiKit.CORAL, "play"],
				[tr("Close"), func(): overlay.visible = false, null],
			], art)
		_:
			_panel(title, tr("Treasure found.") if kind == "treasure" else tr("Finished. This garden is in full bloom."), -1, "", [
				[tr("Close"), func(): overlay.visible = false, null],
			], art)


## Spends the coins for a spot and plays it (a shortcut moves the path on).
func _buy_spot(s: Dictionary) -> void:
	var lv := mini(int(Save.data["level"]), LevelSource.count())
	if not SideSpots.unlock(s, lv):
		_toast(tr("Not enough coins"))
		overlay.visible = false
		return
	Sfx.play("unlock")
	Sfx.buzz(18, 0.4)
	overlay.visible = false
	if s["kind"] == "shortcut":
		var n := int(s["anchor"])
		Save.data["fail_streak"] = 0
		Save.save()
		_toast(tr("Level %d skipped. Come back for its stars any time.") % n)
		_open_map(n + 1)
		return
	_start_side(s)


## A spot's picture for its panel: the flower or chest, large.
func _spot_art(s: Dictionary, st: String) -> Control:
	var c := SpotArt.new()
	c.spot = s
	c.state = st
	c.custom_minimum_size = Vector2(0, 130)
	return c


class SpotArt extends Control:
	var spot := {}
	var state := ""
	var _t := 0.0

	func _process(d: float) -> void:
		_t += d
		queue_redraw()

	func _draw() -> void:
		var c := size / 2
		var col := Color(str(spot.get("color", "#F2A900")))
		draw_circle(c, 60, Color(col, 0.16))
		match str(spot.get("kind", "")):
			"treasure": UiKit.draw_icon(self, "chest", c + Vector2(0, 4), 48.0, col.darkened(0.1))
			"shortcut": UiKit.draw_icon(self, "skip", c, 40.0, Color("#22A06B"))
			_:
				var open := 1.0 if state == "done" else 0.45 + 0.1 * sin(_t * 2.0)
				UiKit.draw_flower(self, c, 52.0, col, int(spot.get("petals", 5)), open, sin(_t * 1.4) * 0.1)


func _start_side(s: Dictionary) -> void:
	side_spot = s
	var k := SideSpots.step(str(s["id"]))
	var l := SideSpots.board(s, k)
	if l.is_empty():
		_toast(tr("More levels coming soon"))
		return
	overlay.visible = false
	mode = "side"
	var title := tr(str(s["name"]))
	if int(s["boards"]) > 1:
		title += "  ·  %d/%d" % [k + 1, int(s["boards"])]
	_start_board(l, title)


# ---------------------------------------------------------------- shop

var shop: Control
var shop_list: VBoxContainer
var shop_coin: Array
## Coin-bought items: id, icon, title, desc, price, grants (balance.json "shop_items").
func _i18n_shop_keys() -> Array:
	return [tr("3 hints"), tr("Each shows one arrow that can leave."), tr("10 hints"), tr("Best value for tricky albums."),
		tr("3 magnets"), tr("Pull out every free arrow at once."), tr("3 X-rays"), tr("See every path for 5 seconds."),
		tr("3 slides"), tr("Move one blocked arrow up to the arrow in its way, free of mistakes."),
		tr("Streak freeze"), tr("Covers one missed daily. Hold up to 2.")]


func _build_shop() -> void:
	shop = Control.new()
	shop.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(shop)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	v.offset_left = 28
	v.offset_right = -28
	v.offset_top = 28
	v.offset_bottom = -20
	v.add_theme_constant_override("separation", 18)
	shop.add_child(v)
	var hd := _header(tr("Shop"), func(): _show(home))
	v.add_child(hd[0])
	shop_coin = hd[1]
	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(sc)
	shop_list = VBoxContainer.new()
	shop_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shop_list.add_theme_constant_override("separation", 14)
	sc.add_child(shop_list)
	Layout.column(shop, COLUMN)


func _open_shop() -> void:
	overlay.visible = false
	_refresh_shop()
	_show(shop)


func _shop_section(title: String) -> void:
	var l := _label(title, 30)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	l.custom_minimum_size.y = 56
	l.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	shop_list.add_child(l)


## One shop row: icon, name and description, and a price button.
func _shop_card(icon: String, title: String, desc: String, price_text: String, cb: Callable, price_coins := false, enabled := true, swatch = null) -> void:
	var p := PanelContainer.new()
	var sb: StyleBoxFlat = ui_theme.get_stylebox("panel", "PanelContainer").duplicate()
	sb.set_content_margin_all(18)
	sb.shadow_size = 6
	sb.shadow_color = Color(0, 0, 0, 0.08)
	p.add_theme_stylebox_override("panel", sb)
	shop_list.add_child(p)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 16)
	p.add_child(h)
	var badge := Panel.new()
	badge.custom_minimum_size = Vector2(84, 84)
	var bs := StyleBoxFlat.new()
	bs.bg_color = Color(swatch["bg"]) if swatch is Dictionary else Color(_ink(), 0.07)
	if swatch is Dictionary:
		bs.border_color = Color(swatch["button"])
		bs.set_border_width_all(5)
	bs.set_corner_radius_all(22)
	badge.add_theme_stylebox_override("panel", bs)
	h.add_child(badge)
	var col: Color = {"hint": UiKit.GREEN, "magnet": UiKit.PURPLE, "xray": UiKit.SKY, "slide": BoardView.SLIDE_COLOR, "freeze": Color("#38BDF8"),
		"gift": UiKit.CORAL, "noads": Color("#E5484D"), "coin": UiKit.GOLD, "play": UiKit.GREEN}.get(icon, _ink())
	if swatch is Dictionary:
		col = Color(swatch["ink"])
	var ic := UiKit.Icon.new(icon, col, 56)
	ic.position = Vector2(14, 14)
	badge.add_child(ic)
	UiKit.center_in_parent(ic)
	var tv := VBoxContainer.new()
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_child(tv)
	var tl := _label(title, 28)
	tl.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	tv.add_child(tl)
	var dl := _label(desc, 20)
	dl.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	dl.modulate.a = 0.65
	tv.add_child(dl)
	var b := _button("", cb, 26)
	b.custom_minimum_size = Vector2(150, 72)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.disabled = not enabled
	var bh := HBoxContainer.new()
	bh.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bh.set_anchors_preset(Control.PRESET_FULL_RECT)
	bh.alignment = BoxContainer.ALIGNMENT_CENTER
	bh.add_theme_constant_override("separation", 6)
	b.add_child(bh)
	if price_coins:
		bh.add_child(UiKit.CoinIcon.new(32))
	var bl := Label.new()
	bl.text = price_text
	bl.add_theme_font_size_override("font_size", 26)
	bl.add_theme_color_override("font_color", Color.WHITE)
	bh.add_child(bl)
	_accent_button(b, UiKit.GREEN if not price_coins else Color("#2B2D42") if not Palette.is_dark(pal) else Color("#3A3E5C"))
	h.add_child(b)


func _refresh_shop() -> void:
	for c in shop_list.get_children():
		c.queue_free()
	shop_coin[1].text = str(Save.coins())
	_fit_pill(shop_coin)
	_shop_section(tr("Free"))
	var gift := _gift_ready()
	_shop_card("gift", tr("Daily gift"), tr("%d coins today. It grows with your streak.") % GIFT_COINS, tr("Claim") if gift else tr("Tomorrow"), _claim_gift, false, gift)
	if Entitlements.rewarded_allowed():
		var vid_left := Ads.rewarded_available()
		_shop_card("play", tr("Watch a video"), (tr("%d coins for a short ad (placeholder).") if Ads.provider == "stub" else tr("%d coins for a short video.")) % AD_COINS, "+%d" % AD_COINS if vid_left else tr("Tomorrow"), func(): Ads.show_rewarded(self, "shop", func():
			Save.next_reason = "rewarded_ad"
			Save.add_coins(AD_COINS)
			Sfx.play("coin")
			_refresh_shop()), false, vid_left)
	_shop_section(tr("Bloom Plus and the season pass"))
	_shop_card("star", tr("Bloom Plus"), tr("No ads, the premium pass track and a daily gift.") if not Plus.active() else tr("Plus is on"), tr("Open"), func(): Plus.open(self), false)
	_shop_card("trophy", tr("Season pass"), tr("Tier %d of %d · %d days left") % [SeasonPass.tier(), SeasonPass.tiers(), SeasonPass.days_left()], tr("Open"), func(): SeasonPass.open(self), false)
	_shop_section(tr("Looks"))
	_shop_card("custom", tr("Arrow skins"), tr("New looks for your arrows. Earn them, buy them or get them from sponsors."), tr("Open"), func(): Skins.open(self), false)
	_shop_section(tr("Boosters"))
	for it in Balance.list("shop_items"):
		var have := ""
		match str(it["id"]):
			"hint3", "hint10": have = tr("  ·  you have %d") % Save.hints()
			"magnet3": have = tr("  ·  you have %d") % Save.item("magnets")
			"xray3": have = tr("  ·  you have %d") % Save.item("xrays")
			"slide3": have = tr("  ·  you have %d") % Save.item("slides")
			"freeze": have = tr("  ·  you have %d") % Save.freezes()
		var id: String = it["id"]
		var ok := not (id == "freeze" and Save.freezes() >= Save.max_freezes())
		_shop_card(str(it["icon"]), tr(str(it["title"])), tr(str(it["desc"])) + have, str(int(it["price"])), func(): _buy(id), true, ok)
	_shop_section(tr("Themes"))
	var owned: Array = Save.data.get("owned_themes", [])
	for key in Palette.THEMES:
		var t: Dictionary = Palette.THEMES[key]
		var have: bool = _theme_price(key) == 0 or key in owned
		var in_use: bool = Save.data.get("theme", "light") == key
		var k: String = key
		_shop_card("palette", tr(t["title"]), tr("In use") if in_use else (tr("Yours") if have else tr("Colours for the whole game.")),
			tr("Use") if have else str(_theme_price(key)), func(): _pick_theme(k), not have, not in_use, t)
	_shop_section(tr("Coin packs (test build: nothing is charged)"))
	var bought: Array = Save.data.get("bought", [])
	var first_buy := bought.is_empty()
	for pr in Balance.list("products"):
		var pid: String = pr["id"]
		var kind: String = pr.get("kind", "")
		var g: Dictionary = pr.get("grants", {})
		if kind == "consumable":
			var n := int(g.get("coins", 0))
			var desc := tr("%s coins.") % _thousands(n)
			if first_buy:
				desc += " " + tr("First purchase: double coins.")
			_shop_card("coin", tr(str(pr["title"])), desc, Balance.price_text(pid), func(): _buy_product(pid))
		elif pid == "starter" and not pid in bought and level_no >= int(pr.get("show_after_level", 0)):
			_shop_card("coin", tr("Starter pack"), tr("%s coins, %d hints, a theme and no ads.") % [_thousands(int(g.get("coins", 0))), int(g.get("hints", 0))],
				Balance.price_text(pid), func(): _buy_product(pid))
	var no_ads: bool = Entitlements.has("no_ads")
	_shop_card("noads", tr("Remove ads"), tr("No more ads between levels.") if not no_ads else tr("Ads are off."),
		Balance.price_text("remove_ads") if not no_ads else tr("Done"), func(): _buy_product("remove_ads"), false, not no_ads)


func _i18n_product_keys() -> Array:
	return [tr("Bag of coins"), tr("Box of coins"), tr("Chest of coins"), tr("Vault of coins"), tr("Treasury of coins")]


static func _thousands(n: int) -> String:
	var t := str(n)
	var out := ""
	while t.length() > 3:
		out = "," + t.substr(t.length() - 3) + out
		t = t.substr(0, t.length() - 3)
	return t + out


## Buys a product through the Store plug (stub provider in Phase A). Children
## answer a parent check first.
func _buy_product(pid: String, after := Callable()) -> void:
	if not Store.can_buy():
		_toast(tr("Purchases are off in this edition"))
		return
	if Privacy.is_child():
		Privacy.parent_gate(self, func(): _buy_product_now(pid, after))
		return
	_buy_product_now(pid, after)


func _buy_product_now(pid: String, after := Callable()) -> void:
	var pr := Balance.product(pid)
	Store.buy(pid, func(ok: bool, coins: int):
		if after.is_valid():
			after.call()
		if not ok:
			match Store.last_error:
				"cancelled":
					pass
				"no_store":
					_toast(tr("Purchases work in the Android app for now."))
				"not_connected", "unknown_product":
					_toast(tr("The store isn't ready yet. Try again in a moment."))
				_:
					_toast(tr("The purchase didn't go through"))
			return
		var g: Dictionary = pr.get("grants", {})
		if Store.provider == "stub":
			_bought(tr("+%s coins (test only)") % _thousands(coins) if coins > 0 and not g.has("hints") else tr("%s added (test only)") % tr(str(pr["title"])))
		else:
			_bought(tr("+%s coins") % _thousands(coins) if coins > 0 and not g.has("hints") else tr("%s added") % tr(str(pr["title"]))))


func _bought(msg: String) -> void:
	Sfx.play("coin")
	Sfx.buzz(14, 0.4)
	shop_coin[2].pop()
	_toast(msg)
	_refresh_shop()


func _buy(id: String) -> void:
	var price := int(Balance.shop_item(id).get("price", 0))
	if price <= 0 or not Save.spend(price):
		_offer_ad(tr("Not enough coins"), tr("Watch a short ad for %d coins?") % AD_COINS, func():
			Save.add_coins(AD_COINS)
			_refresh_shop())
		return
	match id:
		"hint3": Save.data["hints"] = Save.hints() + 3
		"hint10": Save.data["hints"] = Save.hints() + 10
		"magnet3": Save.add_item("magnets", 3)
		"xray3": Save.add_item("xrays", 3)
		"slide3": Save.add_item("slides", 3)
		"freeze": Save.data["freezes"] = mini(Save.max_freezes(), Save.freezes() + 1)
	Save.save()
	Analytics.track("shop_buy", {"item": id, "price": price})
	_bought(tr("Bought!"))


# ---------------------------------------------------------------- play

func _build_play() -> void:
	play = Control.new()
	play.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(play)

	# Compact header: one slim row of small round buttons with the hearts
	# in the middle, then the level name and progress on a thin line.
	# Everything else goes to the board.
	var top := BoxContainer.new()
	top.add_theme_constant_override("separation", 10)
	play.add_child(top)
	play_top = top
	var btns := HBoxContainer.new()
	btns.add_theme_constant_override("separation", 10)
	btns.alignment = BoxContainer.ALIGNMENT_CENTER
	top.add_child(btns)
	# A house button that is always there, so the way out never hides
	# behind the pause menu.
	var home_btn := _button("", func(): _leave_play(func(): _show(home)), 26)
	home_btn.name = "PlayHome"
	home_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	home_btn.custom_minimum_size = Vector2(60, 56)
	home_btn.tooltip_text = tr("Home")
	var hi := UiKit.Icon.new("home", pal["button_text"], 30)
	hi.size = Vector2(30, 30)
	home_btn.add_child(hi)
	UiKit.center_in_parent(hi)
	btns.add_child(home_btn)
	var menu_btn := _button("", _pause, 26)
	menu_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	menu_btn.custom_minimum_size = Vector2(60, 56)
	var pi := UiKit.Icon.new("pause", pal["button_text"], 30)
	pi.position = Vector2(15, 13)
	pi.size = Vector2(30, 30)
	menu_btn.add_child(pi)
	UiKit.center_in_parent(pi)
	btns.add_child(menu_btn)
	help_btn = _button("?", _open_legend, 26)
	help_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	help_btn.custom_minimum_size = Vector2(56, 56)
	btns.add_child(help_btn)
	var snd := _sound_button()
	snd.custom_minimum_size = Vector2(56, 56)
	for c in snd.get_children():
		c.size = Vector2(32, 32)
		UiKit.center_in_parent(c)
	btns.add_child(snd)

	var mid := HBoxContainer.new()
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid.alignment = BoxContainer.ALIGNMENT_CENTER
	mid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(mid)
	hearts_view = HeartsView.new()
	hearts_view.main = self
	hearts_view.compact = true
	hearts_view.custom_minimum_size = Vector2(150, 56)
	hearts_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mid.add_child(hearts_view)
	mistakes_label = _label("", 22)
	mistakes_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	mistakes_label.custom_minimum_size = Vector2(150, 56)
	mistakes_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	mid.add_child(mistakes_label)

	play_coin = _pill("coin", open_coins)
	play_coin[0].size_flags_vertical = Control.SIZE_SHRINK_CENTER
	play_coin[0].custom_minimum_size.y = 56
	coins_label = play_coin[1]
	top.add_child(play_coin[0])

	var status := BoxContainer.new()
	play_status = status
	status.alignment = BoxContainer.ALIGNMENT_CENTER
	status.add_theme_constant_override("separation", 18)
	status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	play.add_child(status)
	title_label = UiKit.FitLabel.new()
	title_label.text = ""
	title_label.add_theme_font_size_override("font_size", 24)
	title_label.min_size = 16
	title_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	title_label.clip_text = true
	title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	status.add_child(title_label)
	timer_label = Label.new()
	timer_label.add_theme_font_size_override("font_size", 24)
	timer_label.modulate.a = 0.7
	timer_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	timer_label.visible = false
	status.add_child(timer_label)
	progress_pill = UiKit.ProgressPill.new()
	progress_pill.custom_minimum_size = Vector2(230, 34)
	progress_pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	progress_pill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	progress_pill.font = ui_theme.default_font
	progress_pill.ink = _ink()
	progress_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	status.add_child(progress_pill)
	# Peek time left on tough boards; turns into a buy button when empty.
	peek_chip = _button("", _buy_peek, 18)
	peek_chip.custom_minimum_size = Vector2(150, 38)
	peek_chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var pc := Label.new()
	pc.name = "Cap"
	pc.set_anchors_preset(Control.PRESET_FULL_RECT)
	pc.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	pc.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	pc.add_theme_font_size_override("font_size", 18)
	pc.add_theme_color_override("font_color", Color.WHITE)
	pc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	peek_chip.add_child(pc)
	_accent_button(peek_chip, Color("#F59E0B"))
	peek_chip.visible = false
	status.add_child(peek_chip)

	board = BoardView.new()
	play.add_child(board)
	board.clock = func(): return elapsed
	board.wrong_tap.connect(_on_wrong)
	board.slid.connect(_on_slid)
	board.slide_refused.connect(_on_slide_refused)
	board.escaped.connect(_on_escaped)
	board.cleared.connect(_on_cleared)
	board.celebration_skippable.connect(_on_celebration_start)
	board.celebration_handover.connect(_on_win_handover)
	var keeper := Timer.new()
	keeper.wait_time = 0.5
	keeper.autostart = true
	keeper.timeout.connect(_keep_win_card)
	add_child(keeper)
	board.touched.connect(func(): idle = 0.0)
	board.locked_tap.connect(func(_i): _toast(tr("Locked: clear the arrow with the key first")))
	board.auto_escaped.connect(_on_auto_escaped)
	board.combo_reached.connect(func(n):
		combos_hit += 1
		if mode in Combo.PAY_MODES:
			earned += Combo.coins(n)
			Sfx.play("coin")
			_refresh_hud())
	board.combo_step.connect(_on_combo_step)
	board.combo_ended.connect(func(n, why):
		Combo.ended(n)
		if _combo_lesson() > 0 and train_phase == 0 and why == "time" and board.state.remaining > 0:
			coach.text = tr("Too slow: the combo ended at x%d. Start again, and tap the next arrow before the bar runs out.") % n)
	board.zoomed.connect(_on_zoomed)
	board.peeked.connect(_on_peeked)
	board.peek_empty.connect(func():
		_refresh_peek()
		_toast(tr("Out of peek time. Tap the peek button for %d more seconds.") % int(PEEK_REFILL)))

	# Shown only while zoomed in: one tap fits the whole board again.
	fit_btn = _button("", func(): board.reset_zoom(), 20)
	fit_btn.custom_minimum_size = Vector2(60, 60)
	fit_btn.size = Vector2(60, 60)
	var fi := UiKit.Icon.new("fit", pal["button_text"], 32)
	fi.position = Vector2(14, 14)
	fi.size = Vector2(32, 32)
	fi.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fit_btn.add_child(fi)
	fit_btn.visible = false
	play.add_child(fit_btn)

	# One tool row: restart, undo, hint and the two boosters as small
	# icon buttons with a short caption (count or price) under each.
	var bottom := BoxContainer.new()
	bottom.alignment = BoxContainer.ALIGNMENT_CENTER
	bottom.add_theme_constant_override("separation", 10)
	play.add_child(bottom)
	restart_btn = _tool("restart", tr("Restart"), _restart)
	bottom.add_child(restart_btn)
	undo_btn = _tool("undo", tr("Undo"), _undo, Color("#F59E0B"))
	undo_btn.disabled = true
	bottom.add_child(undo_btn)
	hint_btn = _tool("hint", tr("Hint"), _use_hint, Color("#22A06B"))
	bottom.add_child(hint_btn)
	slide_btn = _tool("slide", tr("Slide"), _use_slide, BoardView.SLIDE_COLOR.darkened(0.15))
	bottom.add_child(slide_btn)
	magnet_btn = _tool("magnet", tr("Magnet"), _use_magnet, Color("#8B5CF6"))
	bottom.add_child(magnet_btn)
	xray_btn = _tool("xray", tr("X-ray"), _use_xray, Color("#0EA5E9"))
	bottom.add_child(xray_btn)
	tool_row = bottom

	# Coach line for training and Zen, in the boosters' place.
	coach = Label.new()
	coach.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	coach.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	coach.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	coach.add_theme_font_size_override("font_size", 24)
	coach.add_theme_color_override("font_color", Color("#F5F1EA"))
	var csb := StyleBoxFlat.new()
	csb.bg_color = Color(0.11, 0.11, 0.17, 0.92)
	csb.set_corner_radius_all(24)
	csb.set_content_margin_all(14)
	coach.add_theme_stylebox_override("normal", csb)
	coach.grow_vertical = Control.GROW_DIRECTION_BEGIN
	coach.visible = false
	play.add_child(coach)
	# Surprise drops float through the HUD lane above everything (drops.gd).
	drops = Drops.new(self)
	play.add_child(drops)
	_layout_play()


var play_coin: Array
var drops: Drops
var mistakes_label: Label
var progress_pill: UiKit.ProgressPill
var tool_row: BoxContainer
var play_top: BoxContainer
var play_status: BoxContainer
## Coach line on (training, Zen, free run): the board leaves room for it.
var play_calm := false
var fit_btn: Button
var coach: Label
## Board edges on the play screen. The coach line (training, Zen, free run)
## needs a little more room at the bottom.
const BOARD_TOP := 126.0
const BOARD_BOTTOM := 128.0
const BOARD_BOTTOM_COACH := 236.0
## Wide screens: HUD column on the left, tools column on the right.
const SIDE_LEFT := 300.0
const SIDE_RIGHT := 190.0


func _place(c: Control, preset: int, l: float, t: float, r: float, b: float) -> void:
	c.set_anchors_preset(preset)
	c.offset_left = l
	c.offset_top = t
	c.offset_right = r
	c.offset_bottom = b


## Places the play screen's parts for the current screen shape. Phones and
## tall screens: header on top, tools at the bottom. Wide screens (open
## foldables, tablets on their side, monitors, TVs): the board takes the full
## height in the middle, the header sits in a left column and the tools in a
## right column.
func _layout_play() -> void:
	if not play_top:
		return
	_layout_play_sides()
	# Settings > Controls > Tool buttons: left-handed players can move the
	# tool column (and the HUD with it) to the other side.
	var side := str(SettingsScreen.pref("tools_side", ""))
	if _play_mode() == "top" or side == "":
		return
	var default_left := is_layout_rtl()
	if (side == "left") == default_left:
		return
	for c in [play_top, play_status, board, fit_btn, tool_row, coach]:
		var w: float = c.offset_right - c.offset_left
		var al: float = c.anchor_left
		var ar: float = c.anchor_right
		var ol: float = c.offset_left
		var orr: float = c.offset_right
		# Side.*: main.gd's own SIDE_LEFT / SIDE_RIGHT are column widths.
		c.set_anchor(Side.SIDE_LEFT, 1.0 - ar, true, false)
		c.set_anchor(Side.SIDE_RIGHT, 1.0 - al, true, false)
		c.offset_left = -orr
		c.offset_right = -ol
		if c.scale != Vector2.ONE:
			c.pivot_offset.x = w - c.pivot_offset.x


func _layout_play_sides() -> void:
	var mode := _play_mode()
	var side := mode == "side"
	var tools_right := mode != "top"
	play_top.vertical = side
	play_status.vertical = side
	tool_row.vertical = tools_right
	play_coin[0].size_flags_horizontal = Control.SIZE_SHRINK_CENTER if side else Control.SIZE_FILL
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if side else HORIZONTAL_ALIGNMENT_RIGHT
	for t in tool_row.get_children():
		if t is Control:
			t.size_flags_vertical = Control.SIZE_FILL
	if not side:
		for c in [play_top, play_status]:
			c.scale = Vector2.ONE
	var vs := Layout.size
	if mode == "top":
		_place(play_top, Control.PRESET_TOP_WIDE, 18, 16, -18, 76)
		_place(play_status, Control.PRESET_TOP_WIDE, 24, 82, -24, 120)
		_place(board, Control.PRESET_FULL_RECT, 0, BOARD_TOP, 0, -(BOARD_BOTTOM_COACH if play_calm else BOARD_BOTTOM))
		_place(fit_btn, Control.PRESET_TOP_RIGHT, -78, BOARD_TOP + 6, -18, BOARD_TOP + 66)
		_place(tool_row, Control.PRESET_BOTTOM_WIDE, 18, -118, -18, -20)
		_place(coach, Control.PRESET_BOTTOM_WIDE, 40, -226, -40, -128)
		return
	var bottom := 128.0 if play_calm else 20.0
	if mode == "mix":
		# Header on top, tools in a right column: for screens a little wider
		# than tall (open foldables), where two side columns would squeeze
		# the board.
		var r := SIDE_RIGHT
		var m := _play_margin(Vector2(vs.x - r, vs.y - BOARD_TOP - bottom), vs.x - r)
		_place(play_top, Control.PRESET_TOP_WIDE, m + 18, 16, -r - m - 8, 76)
		_place(play_status, Control.PRESET_TOP_WIDE, m + 24, 82, -r - m - 8, 120)
		_place(board, Control.PRESET_FULL_RECT, m, BOARD_TOP, -r - m, -bottom)
		_place(fit_btn, Control.PRESET_TOP_RIGHT, -r - m - 66, BOARD_TOP + 6, -r - m - 6, BOARD_TOP + 66)
		_place(tool_row, Control.PRESET_RIGHT_WIDE, -r - m + 16, BOARD_TOP, -20 - m, -20)
		_place(coach, Control.PRESET_BOTTOM_WIDE, m + 40, -118, -r - m - 10, -20)
		return
	# Side columns. Keep HUD, board and tools together: on very wide screens
	# (16:9, 21:9, cinema) the spare width goes to the outer edges.
	var m2 := _play_margin(Vector2(vs.x - SIDE_LEFT - SIDE_RIGHT, vs.y - 20.0 - bottom), vs.x - SIDE_LEFT - SIDE_RIGHT)
	# The HUD column is drawn a bit larger when there's height to spare (TVs,
	# monitors): hearts and coins stay readable from the sofa.
	var k := clampf(vs.y / 1000.0, 1.0, 1.3)
	var col_w := (SIDE_LEFT - 36.0) / k
	for c in [play_top, play_status]:
		c.scale = Vector2(k, k)
		# Grow away from the screen edge (right-to-left puts it on the right).
		c.pivot_offset = Vector2(col_w if is_layout_rtl() else 0.0, 0.0)
	var top_h := play_top.get_combined_minimum_size().y
	_place(play_top, Control.PRESET_TOP_LEFT, m2 + 24, 28, m2 + 24 + col_w, 28 + top_h)
	var st_y := 28 + top_h * k + 24
	_place(play_status, Control.PRESET_TOP_LEFT, m2 + 24, st_y, m2 + 24 + col_w, st_y + play_status.get_combined_minimum_size().y)
	_place(board, Control.PRESET_FULL_RECT, m2 + SIDE_LEFT, 20, -SIDE_RIGHT - m2, -bottom)
	_place(fit_btn, Control.PRESET_TOP_RIGHT, -SIDE_RIGHT - m2 - 66, 26, -SIDE_RIGHT - m2 - 6, 86)
	_place(tool_row, Control.PRESET_RIGHT_WIDE, -SIDE_RIGHT - m2 + 16, 20, -20 - m2, -20)
	_place(coach, Control.PRESET_BOTTOM_WIDE, m2 + SIDE_LEFT + 10, -118, -SIDE_RIGHT - m2 - 10, -20)


## Cell size a board area gets for the current board (same rule as BoardView).
func _cell_for(area: Vector2) -> float:
	var bw := 11.0
	var bh := 14.0
	if board.state and board.state.w > 0:
		bw = board.state.w
		bh = board.state.h
	var a := area - Vector2(16, 24)
	if a.x <= 0 or a.y <= 0:
		return 0.0
	var cap := maxf(96.0, minf(a.x, a.y) / 7.5)
	return minf(minf(a.x / bw, a.y / bh), cap)


## Spare width beside the board, split to the outer edges.
func _play_margin(area: Vector2, width: float) -> float:
	var bw := float(board.state.w) if board.state and board.state.w > 0 else 11.0
	return maxf(0.0, (width - _cell_for(area) * bw - 120.0) / 2.0)


## Picks the play layout that gives this board the biggest cells:
## "top" (header above, tools below: phones), "mix" (header above, tools in a
## right column: open foldables) or "side" (header and tools in side
## columns: tablets on their side, monitors, TVs).
func _play_mode() -> String:
	var vs := Layout.size
	if not Layout.wide:
		return "top"
	var calm_b := 128.0 if play_calm else 20.0
	var top := _cell_for(Vector2(vs.x, vs.y - BOARD_TOP - (BOARD_BOTTOM_COACH if play_calm else BOARD_BOTTOM)))
	var mix := _cell_for(Vector2(vs.x - SIDE_RIGHT, vs.y - BOARD_TOP - calm_b))
	var side := _cell_for(Vector2(vs.x - SIDE_LEFT - SIDE_RIGHT, vs.y - 20.0 - calm_b))
	if side >= mix * 1.04 and side >= top:
		return "side"
	return "mix" if mix >= top else "top"


## Home: one column on phones; greeting and actions side by side when wide.
func _layout_home() -> void:
	if not home_body:
		return
	var w := Layout.wide
	home_body.vertical = not w
	home_body.add_theme_constant_override("separation", 40 if w else 18)
	home_right.size_flags_vertical = Control.SIZE_FILL if w else Control.SIZE_SHRINK_END
	home_right.size_flags_stretch_ratio = 1.05 if w else 1.0
	home_v.offset_left = 56.0 if w else 34.0    # more breathing room at the screen edges
	home_v.offset_right = -home_v.offset_left
	var vs := Layout.size
	# Side by side the home needs about half the height, so draw it larger
	# to fill a wide screen instead of leaving it empty. If it doesn't fit
	# (short screen, Larger text), draw it a little smaller instead.
	var need := home_v.get_combined_minimum_size().y + 60.0
	var k := clampf(vs.y / (need + (100.0 if w else 0.0)), 0.7, 1.45 if w else 1.0)
	var cw := minf(vs.x / k, HOME_WIDE if w else COLUMN)
	home.set_anchors_preset(Control.PRESET_TOP_LEFT)
	home.scale = Vector2(k, k)
	home.position = Vector2((vs.x - cw * k) / 2.0, 0)
	home.size = Vector2(cw, vs.y / k)


## Runs whenever the screen changes size or shape (rotation, a foldable
## opening, a resized browser window, the Text size setting).
func _on_layout() -> void:
	var i := Layout.insets
	offset_left = i.x
	offset_top = i.y
	offset_right = -i.z
	offset_bottom = -i.w
	if bg:
		bg.offset_left = -i.x
		bg.offset_top = -i.y
		bg.offset_right = i.z
		bg.offset_bottom = i.w
	_layout_home()
	_layout_play()
	_layout_home.call_deferred()
	_layout_play.call_deferred()


## A compact tool button: icon on top, short caption below.
func _tool(kind: String, cap: String, cb: Callable, color = null) -> Button:
	var b := _button("", cb, 20)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.custom_minimum_size = Vector2(0, 96)
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 2)
	b.add_child(v)
	var ink: Color = pal["button_text"] if color == null else Color.WHITE
	var ic := UiKit.Icon.new(kind, ink, 38)
	ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(ic)
	var l := UiKit.FitLabel.new()
	l.name = "Cap"
	l.text = cap
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", 19)
	l.add_theme_color_override("font_color", ink)
	l.add_theme_color_override("font_disabled_color", Color(ink, 0.5))
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(l)
	if color != null:
		_accent_button(b, color)
	return b


func _cap(b: Button, text: String) -> void:
	var l: Label = b.find_child("Cap", true, false)
	if l:
		l.text = text


func _pay(price: int) -> bool:
	if Save.coins() + earned < price:
		_offer_ad(tr("Not enough coins"), tr("Watch a short ad for %d coins?") % AD_COINS, func():
			Save.add_coins(AD_COINS)
			_refresh_hud())
		return false
	if Save.coins() >= price:
		Save.spend(price)
	else:
		_spend_earned(price)
	_refresh_hud()
	return true


func _use_magnet() -> void:
	if board.locked:
		return
	if Save.item("magnets") > 0:
		Save.add_item("magnets", -1)
	else:
		_quick_shop("magnet")
		return
	aids_used += 1
	var n := board.magnet()
	Analytics.track("booster_used", {"level": _level_key(), "booster": "magnet", "cleared": n})
	_toast(tr("Magnet pulled out %d arrows") % n)


func _use_xray() -> void:
	if board.locked:
		return
	if Save.item("xrays") > 0:
		Save.add_item("xrays", -1)
	else:
		_quick_shop("xray")
		return
	aids_used += 1
	board.start_xray(5.0)
	Analytics.track("booster_used", {"level": _level_key(), "booster": "xray"})
	_toast(tr("Green paths are clear, red ones are blocked"))


## Slide booster: tap it and every blocked arrow that has room to move glows,
## with its own music. Tap a glowing arrow and it slides up to the arrow in its
## way and stops there: no heart, no mistake. Free arrows don't glow and can't
## be picked. Tapping Slide again cancels for free; one is used only when an
## arrow actually slides. Off in competitive modes (no pay-to-win).
func _slide_allowed() -> bool:
	if mode == "training" or mode == "zen" or mode == "free":
		return false
	return mode != "challenge" or bool(Balance.value("fairness.competitive_boosters", false))


func _use_slide() -> void:
	if board.slide_mode:
		_end_slide_mode()
		_toast(tr("Slide cancelled. Nothing used."))
		return
	if board.locked or not _slide_allowed():
		return
	if Save.item("slides") <= 0:
		_quick_shop("slide")
		return
	var movable := board.start_slide()
	if not board.slide_mode:
		_toast(tr("No arrow is blocked right now. Nothing used."))
		return
	_slide_mood_back = 1
	Sfx.set_mood(Sfx.SLIDE_MOOD, 0.6)
	Sfx.play("whoosh", 1.6, -8.0)
	board.hint_arrow = -1
	if movable == 0:
		_toast(tr("Every blocked arrow already touches the arrow in its way, so nothing can slide right now. Tap Slide to close. Nothing used."))
	else:
		_toast(tr("Tap a bright arrow: it slides up to its blocker."))
	_refresh_hud()


## Leaves slide mode without using anything and brings the music back.
func _end_slide_mode() -> void:
	if board and board.slide_mode:
		board.stop_slide()
	if _slide_mood_back >= 0:
		Sfx.end_slide_mood(0.8)
		_slide_mood_back = -1
	if slide_btn:
		_refresh_hud()


func _on_slide_refused(i: int) -> void:
	match str(board.slide_stuck.get(i, "")):
		"touch": _toast(tr("This one already touches the arrow in its way. Pick a brightly glowing arrow."))
		"trap": _toast(tr("Sliding this one would leave the board impossible to finish. Pick a brightly glowing arrow."))
		_:
			if board.state.is_locked(i):
				_toast(tr("This arrow is locked until its key arrow leaves. Tap Slide again to cancel."))
			else:
				_toast(tr("This arrow is free: it can leave on its own. Slide only moves blocked arrows. Tap Slide again to cancel."))


func _on_slid(arrow: int, dist: int) -> void:
	Save.add_item("slides", -1)
	Save.save()
	aids_used += 1
	Analytics.track("booster_used", {"level": _level_key(), "booster": "slide", "cells": dist})
	_end_slide_mode()
	_toast(tr("Slid %d cells. No heart lost.") % dist if dist != 1 else tr("Slid 1 cell. No heart lost."))


## Out of a booster: the game pauses (the overlay stops the clock) and a small
## shop for that booster opens. Buy and you're back where you were.
const QUICK_SHOP := {
	"hint": {"title": "Get more hints", "items": [["", 1, "hint"], ["hint3", 3, ""], ["hint10", 10, ""]], "one": "1 hint", "many": "%d hints"},
	"magnet": {"title": "Get more magnets", "items": [["", 1, "magnet"], ["magnet3", 3, ""]], "one": "1 magnet", "many": "%d magnets"},
	"xray": {"title": "Get more X-rays", "items": [["", 1, "xray"], ["xray3", 3, ""]], "one": "1 X-ray", "many": "%d X-rays"},
	"slide": {"title": "Get more slides", "items": [["", 1, "slide"], ["slide3", 3, ""]], "one": "1 slide", "many": "%d slides"},
}


func _i18n_quick_shop() -> Array:
	return [tr("Get more hints"), tr("Get more magnets"), tr("Get more X-rays"), tr("1 hint"), tr("%d hints"),
		tr("1 magnet"), tr("%d magnets"), tr("1 X-ray"), tr("%d X-rays"), tr("Get more slides"), tr("1 slide"), tr("%d slides")]


func _quick_shop(kind: String) -> void:
	var q: Dictionary = QUICK_SHOP[kind]
	var have := Save.coins() + earned
	var buttons := []
	for it in q["items"]:
		var shop_id: String = it[0]
		var n: int = it[1]
		var price := int(Balance.shop_item(shop_id).get("price", 0)) if shop_id != "" else int(Balance.i("prices." + str(it[2]), 0))
		var label := (tr(q["one"]) if n == 1 else tr(q["many"]) % n) + "  ·  " + tr("%d coins") % price
		if price > have:
			continue
		buttons.append([label, func():
			if not _pay(price):
				return
			match kind:
				"hint": Save.data["hints"] = Save.hints() + n
				"magnet": Save.add_item("magnets", n)
				"xray": Save.add_item("xrays", n)
				"slide": Save.add_item("slides", n)
			Save.save()
			Analytics.track("quick_buy", {"item": kind, "n": n, "price": price, "level": _level_key()})
			Sfx.play("coin")
			overlay.visible = false
			_refresh_hud()
			_toast(tr("Bought! Tap it again to use it")), Color("#E9B10A")])
	if kind == "hint" and Ads.rewarded_available():
		buttons.append([tr("Watch a video: 1 free hint"), func():
			Ads.show_rewarded(self, "hint", func():
				Save.data["hints"] = Save.hints() + 1
				Save.save()
				_refresh_hud()), Color("#22A06B")])
	if Store.can_buy():
		buttons.append([tr("Get coins"), func(): _coin_offer(func(): _quick_shop(kind)), null])
	buttons.append([tr("Resume"), func(): overlay.visible = false, UiKit.CORAL])
	var body := tr("You have %d coins.") % have
	_panel(tr(q["title"]), body, -1, "", buttons)


func _level_key() -> String:
	match mode:
		"daily": return "daily-%d" % _today_seed()
		"challenge": return "challenge-%d" % challenge_code
		"training": return "training-%d" % (train_step + 1)
		"zen": return "zen-%d" % _zen_no()
		"timeattack", "rush": return "%s-%d" % [mode, cmodes.boards + 1]
		"free": return "free"
		"side": return "side-%s-%d" % [str(side_spot.get("id", "")), SideSpots.step(str(side_spot.get("id", "")))]
	return str(level_no)


func _track_quit() -> void:
	if play.visible and not board.locked and board.state.remaining > 0:
		Analytics.track("level_quit", {"level": _level_key(), "left": board.state.remaining, "time": elapsed})


func _start_level(n: int) -> void:
	var l := LevelSource.get_level(n)
	if l.is_empty():
		_toast(tr("More levels coming soon"))
		_show(home)
		return
	overlay.visible = false
	level_no = n
	mode = "level"
	_start_board(l, "%d · %s" % [n, _lname(l["name"])])
	# Endless path: build the next board while this one is played.
	LevelSource.prefetch(n + 1)


func _today_seed() -> int:
	var d := Time.get_date_dict_from_system()
	return d["year"] * 10000 + d["month"] * 100 + d["day"]


func _start_daily() -> void:
	var d := Time.get_date_dict_from_system()
	const MONTHS := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
	var l := LevelSource.get_seeded(_today_seed(), tr("Daily · %s %d") % [tr(MONTHS[d["month"] - 1]), d["day"]])
	mode = "daily"
	_start_board(l, _lname(l["name"]))


func _start_challenge(code: int) -> void:
	challenge_code = clampi(code, 100000, 999999)
	var l := LevelSource.get_seeded(challenge_code * 7919 + 13, "Challenge %d" % challenge_code)
	mode = "challenge"
	_start_board(l, _lname(l["name"]))


func _start_board(l: Dictionary, title: String) -> void:
	_streak_kept = {}
	var n := level_no
	_win_pending = Callable()
	_win_cb = Callable()
	_win_gen += 1
	Save.mark_played()
	hearts = MAX_HEARTS
	hearts_lost = 0
	earned = 0
	idle = 0.0
	elapsed = 0.0
	_refresh_timer()
	wrong_streak = 0
	can_undo = false
	undos_used = 0
	aids_used = 0
	combos_hit = 0
	board.skin = Skins.current()
	board.skin_on = mode in ["level", "daily", "zen", "challenge", "free", "timeattack", "rush"]
	undo_btn.disabled = true
	guide.clear()
	zen_mistakes = 0
	Combo.begin(str(level_no) if mode == "level" else "", mode in Combo.RECORD_MODES)
	board.combo_pay = mode in Combo.PAY_MODES
	_slide_mood_back = -1
	match mode:
		"level", "training": Sfx.set_mood(Sfx.mood_for_album((n - 1) / LevelSource.ALBUM_SIZE) if mode == "level" else 0)
		"daily": Sfx.set_mood(_today_seed() % Sfx.MOODS.size())
		"zen": Sfx.set_mood(1)
		"free": Sfx.set_mood(2 % Sfx.MOODS.size())
		"side": Sfx.set_mood(absi(hash(str(side_spot.get("id", "")))) % Sfx.MOODS.size())
		_: Sfx.set_mood(challenge_code % Sfx.MOODS.size())
	Analytics.track("level_start", {"level": _level_key(), "mode": mode, "arrows": int(l.get("arrows", []).size()),
		"size": "%dx%d" % [int(l.get("width", 0)), int(l.get("height", 0))], "beat": LevelSource.beat(n) if mode == "level" else ""})
	board.load_level(l, pal)
	board.arm_on_wrong = mode == "zen"
	board.fly_mistakes = not (mode in ["zen", "training", "free"])
	# Replaying a level you've beaten: the same celebration, twice as fast.
	# Free run and editor test plays get the short version too.
	board.celebrate_quick = mode == "free" or (mode == "level" and level_no < int(Save.data["level"])) or (mode == "daily" and Save.daily_done_today())
	if mode != "training" and mode != "free":
		academy.on_board(l, board.state)
	_replay_meta(title)
	level_peak = ""
	if mode == "level":
		var tg: Array = l.get("tags", [])
		level_peak = "super_hard" if tg.has("super_hard") else ("hard" if tg.has("hard") else "")
	title_label.text = title + ("" if level_peak == "" else "  ·  " + _peak_name(level_peak))
	# Time attack and Puzzle rush: no boosters, so every score is fair.
	var calm := mode == "training" or mode == "zen" or mode == "free" or ChallengeModes.owns(mode)
	var free_hearts := (mode == "free" and free_run.has_hearts()) or mode == "rush"
	hearts_view.visible = not calm or free_hearts
	mistakes_label.visible = mode == "zen" or (mode == "free" and not free_hearts)
	magnet_btn.visible = not calm
	xray_btn.visible = not calm
	slide_btn.visible = _slide_allowed()
	undo_btn.visible = not calm
	coach.visible = calm
	play_calm = calm
	_layout_play()
	fit_btn.visible = false
	if mode == "free":
		free_run.setup_play()
	else:
		free_run.hide_play()
	free_hints = 0
	lose_ad_used = false
	board.peek_budget = -1.0
	if level_peak != "":
		board.peek_budget = PEEK_SUPER if level_peak == "super_hard" else PEEK_HARD
	_refresh_peek()
	_refresh_hud()
	_show(play)
	drops.on_board_start()
	hint_btn.scale = Vector2.ONE
	if mode == "level":
		_offer_help()
	if level_peak != "":
		_peak_banner()
	if mode == "level" and (n > 1 or _trained()):
		PassRateChip.maybe_show(self, _level_key(), l)
	if mode == "training":
		_train_begin()
		return
	if mode == "zen":
		coach.text = tr("Zen: no hearts. A mis-tap arms the arrow: it leaves by itself later, for no coins.")
		return
	if ChallengeModes.owns(mode):
		cmodes.on_board_start(self)
		return
	if mode == "free":
		_teach(l, 0)
		return
	if mode == "level" and n == 1 and not _trained():
		_toast(tr("Tap an arrow whose path is clear"))
		board.tutorial_arrow = board.state.best_hint()
		tutorial_steps = 0
		return
	if tour_pending:
		tour_pending = false
		_play_tour()
		return
	_teach(l, n)


## Just-in-time tips: each special piece or button is explained the first time
## it matters, pointing right at it. The "?" button repeats any of them.
func _teach(l: Dictionary, n: int) -> void:
	var s := board.state
	var first := func(pred: Callable) -> int:
		for i in s.arrows.size():
			if pred.call(s.arrows[i]):
				return i
		return -1
	var lock: int = first.call(func(a): return a["key"] >= 0)
	if lock >= 0:
		guide.tip("lock", tr("Locked arrow"), tr("This arrow can't move yet. Clear its key arrow first, and the lock opens."), lock)
		guide.tip("key", tr("Key arrow"), tr("This one holds the key. When it leaves, the matching lock opens."), s.arrows[lock]["key"])
	var two: int = first.call(func(a): return a["two_way"])
	if two >= 0:
		guide.tip("two_way", tr("Two-way arrow"), tr("It has a head at both ends. Tap the end you want it to leave from."), two)
	var chain: int = first.call(func(a): return a["kind"] == "Chain")
	if chain >= 0:
		guide.tip("chain", tr("Chain arrow"), tr("When it leaves, it takes the arrows touching it along."), chain)
	var coin: int = first.call(func(a): return a["kind"] == "Coin")
	if coin >= 0:
		guide.tip("coin", tr("Coin arrow"), tr("Coin arrows pay 5 bonus coins when they leave."), coin)
	if BoardView.is_picture(l.get("shape", "rect")) and mode == "level":
		guide.tip("picture", tr("Picture board"), tr("Clear every arrow to reveal the picture and add it to your album."))
	if s.w >= 11 or s.h >= 12:
		guide.tip("zoom", tr("Big board?"), tr("Pinch (or mouse wheel) to zoom, or double-tap an empty spot. Drag to move. Double-tap again or tap the corners button to fit."), board)
	if mode == "level" and n >= 3:
		guide.tip("peek", tr("Hold to peek"), tr("Not sure where an arrow goes? Hold your finger on it to see its path. Letting go doesn't move it."), board)
	if mode == "level" and n >= 2:
		guide.tip("help", tr("Forgot what something does?"), tr("Tap ? any time for a short guide to the pieces on this board."), help_btn)
	if mode == "level" and n >= 6:
		guide.tip("magnet", tr("Magnet"), tr("Stuck? Magnet pulls out every free arrow at once, for coins."), magnet_btn)
		guide.tip("xray", tr("X-ray"), tr("X-ray shows each arrow's path for 5 seconds: green is clear, red is blocked."), xray_btn)
	if mode == "level" and n >= 8 and _slide_allowed():
		guide.tip("slide", tr("Slide"), tr("Slide nudges one blocked arrow forward until it touches the arrow in its way. No heart lost. Tap Slide, then a glowing arrow."), slide_btn)


func _play_tour() -> void:
	guide.tour([
		["t_board", tr("The goal"), tr("Tap arrows to slide them off the board. Clear them all to win."), board],
		["t_hearts", tr("Hearts"), tr("A blocked arrow bounces back and costs a heart. Tapping the same one again is free."), hearts_view],
		["t_undo", tr("Undo"), tr("Mis-tapped? Undo returns the heart. The first one each level is free."), undo_btn],
		["t_hint", tr("Hint"), tr("Shows a free arrow. You get one free hint every day."), hint_btn],
		["t_restart", tr("Restart"), tr("Start this board again from the beginning."), restart_btn],
		["t_slide", tr("Slide"), tr("Moves one blocked arrow up to the arrow in its way. No heart lost."), slide_btn],
		["t_magnet", tr("Magnet"), tr("Pulls out every free arrow at once, for coins."), magnet_btn],
		["t_xray", tr("X-ray"), tr("Shows each arrow's path for 5 seconds: green is clear, red is blocked."), xray_btn],
		["t_help", tr("The ? guide"), tr("Explains every special piece on the current board, any time."), help_btn],
	])


func _open_legend() -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	for r in Guide.legend_rows(board):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 14)
		var icon := Guide.LegendIcon.new()
		icon.kind = r[0]
		icon.ink = pal["ink"]
		icon.custom_minimum_size = Vector2(74, 50)
		row.add_child(icon)
		var t := Label.new()
		t.text = "%s: %s" % [r[1], r[2]]
		t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		t.add_theme_font_size_override("font_size", 22)
		t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		t.custom_minimum_size.x = 400
		row.add_child(t)
		box.add_child(row)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(520, minf(720.0, size.y - 420.0))
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(box)
	_panel(tr("On this board"), "", -1, "", [
		[tr("Combos"), _open_combos, null],
		[tr("All words"), _open_words_panel, null],
		[tr("Play the tour"), func():
			overlay.visible = false
			_play_tour(), null],
		["Close", func(): overlay.visible = false, Color("#FF7A3D")],
	], scroll)


## Words to know (words.gd) in a panel over the board, opened at the arrow
## types, so the player never leaves the level.
func _open_words_panel() -> void:
	var list := Words.build_list(Color(pal["ink"]), is_layout_rtl(), "Arrow types", Vector2(520, minf(720.0, size.y - 420.0)))
	_panel(tr("Words to know"), "", -1, "", [
		[tr("Back"), _open_legend, null],
		["Close", func(): overlay.visible = false, Color("#FF7A3D")],
	], list)


func _refresh_hud() -> void:
	coins_label.text = str(Save.coins() + earned)
	_fit_pill(play_coin)
	progress_pill.label_override = ""
	if mode == "free" and free_run.infinite():
		progress_pill.label_override = free_run.progress_text()
		progress_pill.set_progress(free_run.cleared % 10, 10)
	else:
		progress_pill.set_progress(board.state.arrows.size() - board.state.remaining, maxi(1, board.state.arrows.size()))
	mistakes_label.text = tr("Mis-taps: %d") % (free_run.mistakes if mode == "free" else zen_mistakes)
	# Boosters show only how many you own; at 0 a tap opens the quick shop.
	_cap(hint_btn, tr("Hint ×%d") % Save.hints())
	if mode == "training" or mode == "free" or free_hints > 0:
		_cap(hint_btn, tr("Hint · free"))
	_cap(magnet_btn, tr("Magnet ×%d") % Save.item("magnets"))
	_cap(xray_btn, tr("X-ray ×%d") % Save.item("xrays"))
	if slide_btn:
		_cap(slide_btn, tr("Cancel") if board.slide_mode else tr("Slide ×%d") % Save.item("slides"))
	_cap(undo_btn, tr("Undo") if undos_used == 0 else tr("Undo · %d") % UNDO_PRICE)
	hearts_view.queue_redraw()


func _process(delta: float) -> void:
	if home.visible:
		_process_home(delta)
	if play.visible and board.peek_budget >= 0.0 and snappedf(board.peek_budget, 0.1) != _peek_shown:
		_refresh_peek()
	if not play.visible or overlay.visible or board.locked or settings_screen:
		_auto_next(delta)
		return
	idle += delta
	elapsed += delta
	if ChallengeModes.owns(mode):
		cmodes.tick(self, delta)
	if timer_label and timer_label.visible and int(elapsed) != _timer_shown:
		_refresh_timer()
	# Contextual hint offer: pulse the button when the player stalls.
	if idle > IDLE_HINT_SECONDS or wrong_streak >= 2:
		if not guide.busy():
			guide.tip("hint", tr("Need a hand?"), tr("Hint shows one arrow that can leave. You get a free hint every day."), hint_btn)
		var k := 1.0 + 0.06 * sin(Time.get_ticks_msec() / 120.0)
		hint_btn.pivot_offset = hint_btn.size / 2
		hint_btn.scale = Vector2(k, k)
	else:
		hint_btn.scale = Vector2.ONE


## "Show the timer" (Settings, Gameplay): seconds on this board beside the title.
var timer_label: Label
var _timer_shown := -1

func _refresh_timer() -> void:
	if not timer_label:
		return
	timer_label.visible = bool(SettingsScreen.pref("show_timer", false)) and mode != "training"
	_timer_shown = int(elapsed)
	timer_label.text = "%d:%02d" % [_timer_shown / 60, _timer_shown % 60]


## "Go to the next level by itself": a tick box on the level result card,
## the same pref as Settings > Gameplay (auto_next), so the two stay in step.
## When it is on, once the card has settled the Next level button counts
## down (3, 2, 1) with a bar draining across it, then moves on. Any tap
## (Share, Level map, the card, the board) stops it for this board.
const AUTO_NEXT_SECONDS := 3.0
var _auto_t := -1.0            # seconds left; < 0 = not counting
var _auto_btn: Button          # the card's Next level button
var _auto_bar: ColorRect       # drains across the bottom of that button
var _auto_box: Button        # the tick box row (toggle button)
var _auto_text := ""
var _auto_stopped_gen := -1    # _win_gen of the board where a tap stopped it
var _win_custom: Control       # the card's tally, if any: the countdown waits for it


## The result card's tick box: a rounded square that fills coral with a
## white tick when on.
class TickBox extends Control:
	var on := false
	var ink := Color("#1F2430")

	func _draw() -> void:
		var r := Rect2(Vector2(2, 2), size - Vector2(4, 4))
		var sb := StyleBoxFlat.new()
		sb.set_corner_radius_all(8)
		if on:
			sb.bg_color = UiKit.CORAL
		else:
			sb.bg_color = Color(0, 0, 0, 0)
			sb.border_color = Color(ink, 0.55)
			sb.set_border_width_all(3)
		draw_style_box(sb, r)
		if on:
			var a := r.position + r.size * Vector2(0.24, 0.52)
			var b := r.position + r.size * Vector2(0.43, 0.72)
			var c := r.position + r.size * Vector2(0.78, 0.30)
			draw_polyline(PackedVector2Array([a, b, c]), Color.WHITE, 4.0, true)


func _auto_next_on() -> bool:
	return bool(SettingsScreen.pref("auto_next", false))


## Adds the tick box under the card's buttons and remembers Next level.
func _add_auto_next_box(v: VBoxContainer, next_btn: Button) -> void:
	_auto_btn = next_btn
	_auto_text = next_btn.text
	_auto_bar = ColorRect.new()
	_auto_bar.color = Color(1, 1, 1, 0.5)
	_auto_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_auto_bar.visible = false
	next_btn.add_child(_auto_bar)
	# A real tick box (drawn, so it reads on every theme) and its words; the
	# whole row is one big toggle so it is easy to hit on a phone.
	var cb := Button.new()
	cb.toggle_mode = true
	cb.focus_mode = Control.FOCUS_NONE
	for st in ["normal", "pressed", "hover", "hover_pressed", "disabled", "focus"]:
		cb.add_theme_stylebox_override(st, StyleBoxEmpty.new())
	cb.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	cb.button_pressed = _auto_next_on()
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tick := TickBox.new()
	tick.on = cb.button_pressed
	tick.ink = _ink()
	tick.custom_minimum_size = Vector2(34, 34)
	tick.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(tick)
	var tl := Label.new()
	tl.text = tr("Go to the next level by itself")
	tl.add_theme_font_size_override("font_size", 24)
	tl.add_theme_color_override("font_color", Color(_ink(), 0.82))
	tl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(tl)
	cb.add_child(row)
	cb.custom_minimum_size = Vector2(0, 52)
	row.resized.connect(func(): cb.custom_minimum_size.x = row.get_combined_minimum_size().x)
	cb.custom_minimum_size.x = 34 + 12 + tl.get_minimum_size().x
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	cb.toggled.connect(func(on: bool): tick.on = on; tick.queue_redraw())
	cb.toggled.connect(func(on: bool):
		SettingsScreen.set_pref("auto_next", on)
		Sfx.play("click", 1.0, -6.0)
		if on:
			_auto_stopped_gen = -1
			_auto_start()
		else:
			_auto_stop())
	v.add_child(cb)
	_auto_box = cb


## Starts the countdown if the box is on and nothing stopped it on this board.
func _auto_start() -> void:
	if not _auto_next_on() or _auto_stopped_gen == _win_gen or not is_instance_valid(_auto_btn) \
			or not _auto_btn.is_inside_tree() or _auto_t >= 0.0:
		return
	_auto_t = AUTO_NEXT_SECONDS
	_auto_bar.visible = true
	_auto_show()


func _auto_stop() -> void:
	_auto_t = -1.0
	if is_instance_valid(_auto_btn):
		_auto_btn.text = _auto_text
		_auto_bar.visible = false


func _auto_show() -> void:
	_auto_btn.text = "%s · %d" % [_auto_text, ceili(_auto_t)]
	# A thin bar inside the button that drains toward the reading start
	# (right to left in English, left to right in Arabic).
	var inset := 24.0
	var full := maxf(0.0, _auto_btn.size.x - 2.0 * inset)
	var w := full * clampf(_auto_t / AUTO_NEXT_SECONDS, 0.0, 1.0)
	_auto_bar.size = Vector2(w, 5.0)
	var x := inset + (full - w if I18n.is_rtl() else 0.0)
	_auto_bar.position = Vector2(x, _auto_btn.size.y - 11.0)


func _auto_next(delta: float) -> void:
	if _auto_t < 0.0:
		return
	var ok := mode == "level" and play.visible and overlay.visible and not settings_screen and not _win_leaving \
		and is_instance_valid(_auto_btn) and _auto_btn.is_inside_tree() and _auto_btn.is_visible_in_tree() \
		and board.state.remaining == 0 and not get_node_or_null("ReplayStudio") and _auto_next_on()
	if not ok:
		_auto_stop()
		return
	if is_instance_valid(_win_custom) and _win_custom.has_method("done") and not _win_custom.done():
		return   # still counting coins
	_auto_t -= delta
	if _auto_t <= 0.0:
		_auto_t = -1.0
		_auto_stopped_gen = _win_gen   # once per board (an ad card may follow)
		Analytics.track("auto_next", {"level": _level_key()})
		_auto_btn.emit_signal("pressed")
		return
	_auto_show()


func _input(event: InputEvent) -> void:
	# Any touch while counting stops the automatic next level for this board.
	# The tick box's own toggle restarts it if the player turns it back on.
	if _auto_t >= 0.0 and (event is InputEventScreenTouch or event is InputEventMouseButton) and event.pressed:
		_auto_stopped_gen = _win_gen
		_auto_stop()


func _use_hint() -> void:
	if board.locked:
		return
	if mode == "training" or mode == "free":
		board.show_hint()
		if mode == "free":
			free_run.on_hint()
		return
	if free_hints > 0:
		free_hints -= 1
		board.show_hint()
		aids_used += 1
		Analytics.track("hint_used", {"level": _level_key(), "free": true})
		idle = 0.0
		wrong_streak = 0
		_refresh_hud()
		return
	if Save.hints() > 0:
		Save.data["hints"] = Save.hints() - 1
		Save.save()
	else:
		_quick_shop("hint")
		return
	board.show_hint()
	aids_used += 1
	Analytics.track("hint_used", {"level": _level_key()})
	idle = 0.0
	wrong_streak = 0
	_refresh_hud()


func _spend_earned(n: int) -> void:
	var from_earned := mini(earned, n)
	earned -= from_earned
	Save.spend(n - from_earned)


func _on_wrong(arrow: int, repeated: bool) -> void:
	wrong_streak += 1
	if mode == "training":
		_train_wrong(arrow)
		return
	if ChallengeModes.owns(mode):
		cmodes.on_wrong(self, repeated)
		return
	if mode == "free" and free_run.on_wrong(repeated):
		if not repeated:
			Sfx.play("heart", 1.2, -6.0)
		_refresh_hud()
		return
	if mode == "zen":
		if not repeated:
			zen_mistakes += 1
			Sfx.play("heart", 1.2, -6.0)
			if zen_mistakes == 1:
				_toast(tr("Armed: it will leave by itself, for no coins"))
		_refresh_hud()
		return
	if repeated:
		_toast(tr("Still blocked: no heart lost"))
		return
	if mode == "level" and drops.absorb_wrong():
		return
	hearts -= 1
	hearts_view.lose(hearts)
	can_undo = true
	undo_btn.disabled = false
	if hearts > 0 and undo_btn.visible:
		guide.tip("undo", tr("Mis-tap?"), tr("Undo gives the heart back. Your first undo in each level is free."), undo_btn)
	get_tree().create_timer(0.18).timeout.connect(func(): Sfx.play("heart", 1.0, -3.0))
	Analytics.track("wrong_tap", {"level": _level_key()})
	hearts_lost += 1
	_refresh_hud()
	if hearts <= 0:
		board.locked = true
		Sfx.play("lose")
		Analytics.track("level_lose", {"level": _level_key(), "left": board.state.remaining, "time": elapsed, "beat": level_peak})
		if mode == "free":
			get_tree().create_timer(0.4).timeout.connect(free_run.finish.bind(true))
			return
		academy.note_fail(_level_key(), arrow, false)
		if mode == "level" and not failed_this_level:
			failed_this_level = true
			Save.data["fail_streak"] = int(Save.data.get("fail_streak", 0)) + 1
			Save.save()
		get_tree().create_timer(0.4).timeout.connect(_show_lose)


func _on_escaped(ids: Array, cells: int, coin_arrows: int, chain: bool) -> void:
	wrong_streak = 0
	can_undo = false
	undo_btn.disabled = true
	if mode == "training":
		_train_escaped(ids)
		_refresh_hud()
		return
	if mode == "free":
		# Free run pays no coins (Infinite would be a coin farm); it scores.
		free_run.on_escaped(ids)
		_refresh_hud()
		return
	if tutorial_steps >= 0 and mode == "level" and level_no == 1:
		tutorial_steps += 1
		if tutorial_steps < 3 and board.state.remaining > 0:
			board.tutorial_arrow = board.state.best_hint()
			if tutorial_steps == 1:
				_toast(tr("Nice! Blocked arrows bounce back and cost a heart"))
		else:
			tutorial_steps = -1
			board.tutorial_arrow = -1
			if board.state.remaining > 0:
				_toast(tr("Now find the free arrows yourself"))
	# Coins from arrow length: 1 coin per 5 cells, plus coin arrows.
	var per_coin_arrow := Balance.i("rewards.coin_arrow", 5)
	earned += cells / maxi(1, Balance.i("rewards.cells_per_coin", 5)) + coin_arrows * per_coin_arrow
	if coin_arrows > 0:
		Sfx.play("coin")
		_toast(tr("+%d coins") % (coin_arrows * per_coin_arrow))
	elif chain:
		_toast(tr("Chain combo!"))
	_refresh_hud()


## Zen: an armed arrow left by itself. It counts toward clearing, pays nothing.
## Every clear that adds to the combo: the "new best" moment, combo medals,
## the training combo board and opening the Academy's combo lesson.
func _on_combo_step(n: int) -> void:
	if mode == "training":
		_train_combo(n)
		return
	var r := Combo.step(n)
	if r["record"]:
		board.shout(tr("New best combo! x%d") % n, Combo.color(n))
		Sfx.play("unlock", 1.2)
		Sfx.buzz(30, 0.5)
	if int(r["medal"]) > 0:
		var need := int(r["medal"])
		_toast(tr("Combo medal: %s (x%d)! See it in Stats.") % [Combo.medal_name(need), need])
		Sfx.play("unlock", 1.4)
	if n == Combo.START and mode in Combo.RECORD_MODES:
		academy.unlock("cmb")


func _on_auto_escaped(_ids: Array, _cells: int) -> void:
	_refresh_hud()


## Interstitial placeholder: every 3rd level from level 15, unless ads removed.
func _next_level() -> void:
	var n := level_no + 1
	if n > LevelSource.count():
		_panel(tr("You reached the end of the path!"), tr("You finished every album. New albums are on the way. Until then, clear a board a day to keep your streak going: the daily puzzle, Zen or a friend's challenge."), -1, "", [
			[tr("Daily puzzle"), _start_daily, Color("#FF7A3D")],
			["Challenge", _open_challenge, null],
			["Menu", func(): _show(home), null],
		])
		return
	if _interstitial_due(n):
		Ads.show_interstitial(self, level_no, func(): _start_level(n))
		return
	_start_level(n)


## Short ads between levels: the rules live in the Ads plug (monet/ads.gd).
func _interstitial_due(_next_level: int) -> bool:
	return Ads.interstitial_due(level_no, mode)


func _restart() -> void:
	_track_quit()
	match mode:
		"daily": _start_daily()
		"challenge": _start_challenge(challenge_code)
		"training": _start_training(train_step)
		"zen": _start_zen()
		"timeattack", "rush": cmodes.start(self, mode)
		"free": free_run.start(false)
		"side": _start_side(side_spot)
		_: _start_level(level_no)


## Hard and Super hard levels (every 5th and 10th, see LevelSource.beat):
## a banner before the board and a bonus on a win.
var CONTINUE_PRICE_HARD: int = Balance.i("prices.continue_hard", 150)
var CONTINUE_PRICE_SUPER: int = Balance.i("prices.continue_super_hard", 250)
## Hold-to-peek on tough boards: seconds of peeking per attempt, and the
## price of 5 more seconds.
const PEEK_HARD := 6.0
const PEEK_SUPER := 4.0
const PEEK_REFILL := 5.0
var PEEK_REFILL_PRICE: int = Balance.i("prices.peek_refill", 20)
var free_hints := 0
var lose_ad_used := false
var failed_this_level := false

var HARD_BONUS: int = Balance.i("rewards.hard_bonus", 25)
var SUPER_HARD_BONUS: int = Balance.i("rewards.super_hard_bonus", 50)
var level_peak := ""
var peek_chip: Button
var _peek_shown := -2.0


## Anti-frustration: a free hint after 2 fails on this board, an easier start
## (free arrows already gone) after 3, and the same easier start when the
## last 2 levels were both lost.
func _offer_help() -> void:
	failed_this_level = false
	if not bool(SettingsScreen.pref("help_offers", true)):
		return
	var fails := academy.fails_for(_level_key())
	var streak := int(Save.data.get("fail_streak", 0))
	if fails >= 3 or streak >= 2:
		get_tree().create_timer(0.9).timeout.connect(func():
			if play.visible and not board.locked:
				board.magnet()
				_toast(tr("Easier start: the free arrows are already out")))
		Analytics.track("help_easier_start", {"level": _level_key(), "fails": fails, "streak": streak})
	elif fails >= 2:
		free_hints = 1
		_toast(tr("A free hint is ready for this board"))
		Analytics.track("help_free_hint", {"level": _level_key()})


func _refresh_peek() -> void:
	if not peek_chip:
		return
	var b := board.peek_budget
	_peek_shown = snappedf(b, 0.1)
	peek_chip.visible = b >= 0.0 and play.visible
	if b < 0.0:
		return
	if b <= 0.05:
		_cap(peek_chip, tr("Peek +%ds · %d") % [int(PEEK_REFILL), PEEK_REFILL_PRICE])
		peek_chip.disabled = false
	else:
		_cap(peek_chip, tr("Peek %.1fs") % b)
		peek_chip.disabled = true


func _buy_peek() -> void:
	if board.peek_budget > 0.05:
		return
	if not _pay(PEEK_REFILL_PRICE):
		return
	aids_used += 1
	board.peek_budget = PEEK_REFILL
	Analytics.track("peek_refill", {"level": _level_key()})
	_refresh_peek()


func _peak_name(peak: String) -> String:
	return tr("Super hard") if peak == "super_hard" else tr("Hard")


func _peak_bonus() -> int:
	match level_peak:
		"hard": return HARD_BONUS
		"super_hard": return SUPER_HARD_BONUS
	return 0


func _peak_banner() -> void:
	var card := PanelContainer.new()
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#E5484D") if level_peak == "super_hard" else Color("#FF7A3D")
	sb.set_corner_radius_all(28)
	sb.set_content_margin_all(22)
	sb.shadow_color = Color(0, 0, 0, 0.25)
	sb.shadow_size = 12
	card.add_theme_stylebox_override("panel", sb)
	var v := VBoxContainer.new()
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 6)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(v)
	var icons := HBoxContainer.new()
	icons.alignment = BoxContainer.ALIGNMENT_CENTER
	icons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for k in (2 if level_peak == "super_hard" else 1):
		var fl := UiKit.Icon.new("flame", Color.WHITE, 56)
		fl.custom_minimum_size = Vector2(56, 56)
		icons.add_child(fl)
	v.add_child(icons)
	var t := _label(tr("Super hard level") if level_peak == "super_hard" else tr("Hard level"), 44)
	t.autowrap_mode = TextServer.AUTOWRAP_OFF
	t.add_theme_color_override("font_color", Color.WHITE)
	v.add_child(t)
	var sub := _label(tr("Take your time. Win for +%d bonus coins.") % _peak_bonus(), 24)
	sub.custom_minimum_size.x = minf(500.0, size.x - 100.0)
	sub.add_theme_color_override("font_color", Color(1, 1, 1, 0.92))
	v.add_child(sub)
	card.custom_minimum_size.x = minf(560.0, size.x - 60.0)
	play.add_child(card)
	card.size = card.get_combined_minimum_size()
	card.position = (size - card.size) / 2.0
	card.pivot_offset = card.size / 2.0
	card.scale = Vector2(0.7, 0.7)
	card.modulate.a = 0.0
	Sfx.play("tick", 0.8, -4.0)
	var tw := create_tween()
	tw.tween_property(card, "modulate:a", 1.0, 0.18)
	tw.parallel().tween_property(card, "scale", Vector2.ONE, 0.28).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_interval(1.5)
	tw.tween_property(card, "modulate:a", 0.0, 0.35)
	tw.tween_callback(card.queue_free)


func _on_cleared() -> void:
	Analytics.track("level_win", {"level": _level_key(), "time": elapsed, "hearts_lost": hearts_lost, "beat": level_peak, "undos": undos_used, "aids": aids_used})
	_streak_day()
	if ChallengeModes.owns(mode):
		cmodes.on_cleared(self)
		return
	_record_time()
	var combo_r := Combo.finish(board.combo)
	if mode == "training":
		_train_cleared()
		return
	if mode == "zen":
		_zen_cleared(combo_r)
		return
	if mode == "free":
		_after_win(free_run.finish)
		return
	var stars := 3 - mini(hearts_lost, 2)
	var bonus := Balance.i("rewards.win_base", 10) + (Balance.i("rewards.win_flawless", 5) if hearts_lost == 0 else 0)
	var peak_bonus := _peak_bonus()
	bonus += peak_bonus
	SeasonPass.earn("level_win" if mode == "level" else ("daily" if mode == "daily" and not Save.daily_done_today() else ""))
	var perf := {}
	if mode == "level" or mode == "daily":
		perf = Perf.score({"arrows": board.state.arrows.size(), "seconds": elapsed, "mistakes": hearts_lost,
			"aids": aids_used, "combos": combos_hit, "peak": level_peak if mode == "level" else ""})
		bonus += int(perf["coins"])
	var shape: String = board.level.get("shape", "rect")
	var picture := BoardView.is_picture(shape)
	var new_picture: bool = picture and not Save.data["pictures"].has(shape)
	if picture:
		Save.data["pictures"][shape] = true
	var title := tr("Level %d cleared") % level_no
	var msg := tr("Bloomed!")
	if peak_bonus > 0:
		title = tr("Super hard level cleared!") if level_peak == "super_hard" else tr("Hard level cleared!")
		msg = tr("Hard level bonus: +%d coins.") % peak_bonus if mode != "level" else ""
	if picture:
		msg = tr("You revealed the %s!") % _shape_title(shape)
		if new_picture:
			msg += tr(" New picture for your album.")
	# Weekly events and the sticker book count new levels and the first daily
	# clear of the day only (replaying an old level never farms them).
	var ev_lines := []
	var fresh_clear := (mode == "level" and level_no == int(Save.data["level"])) or (mode == "daily" and not Save.daily_done_today())
	if fresh_clear:
		var evr := WeeklyEvents.on_clear({"mode": mode, "flawless": hearts_lost == 0, "peak": level_peak if mode == "level" else ""})
		ev_lines = evr["lines"] + Stickers.lines(evr["stickers"])
		if mode == "level":
			ev_lines += Stickers.lines(Stickers.on_level_clear())
	# Weekly league: new levels, the daily puzzle and side spots earn points
	# (replaying a level you already cleared does not).
	var league_pts := League.earn({"mode": mode if (mode != "level" or level_no == int(Save.data["level"])) else "",
		"mistakes": hearts_lost, "aids": aids_used, "peak": level_peak if mode == "level" else "",
		"first_today": mode == "daily" and not Save.daily_done_today()})
	var buttons := []
	var combo_line := Combo.result_line(combo_r)
	var paid_elsewhere := 0
	var rush := {}
	match mode:
		"level":
			Save.data["fail_streak"] = 0
			var was_new := level_no == int(Save.data["level"])
			rush = BloomRush.on_level_cleared(level_no)   # before record_win moves the level on
			if not rush.is_empty():
				paid_elsewhere += int(rush["coins"])
				msg = (msg + "\n" if msg != "" else "") + str(rush["line"])
			SideSpots.on_level_won(level_no)
			Save.record_win(level_no, stars)
			_store_replay(level_no, board.replay)
			var lv := level_no
			buttons = [[tr("Next level"), func(): _win_transition(_next_level), Color("#FF7A3D")], [tr("Level map"), func(): _open_map(lv + 1 if was_new else -1), null]]
		"daily":
			title = tr("Daily puzzle done")
			buttons = [["Menu", func(): _show(home), Color("#FF7A3D")]]
			if not Save.daily_done_today():
				Save.record_daily_full()
				bonus += Balance.i("rewards.daily_base", 30)
				msg = tr("Come back tomorrow for a new board.")
			else:
				msg = tr("Already counted today. New board tomorrow.")
		"side":
			var res := SideSpots.on_clear(side_spot)
			var sname := tr(str(side_spot["name"]))
			var rw: Dictionary = res["reward"]
			if res["finished"] and not rw.is_empty():
				paid_elsewhere = int(rw.get("coins", 0))   # SideSpots paid the spot's reward
				if side_spot["kind"] == "treasure":
					title = tr("Treasure found!")
					msg = tr("+%d coins and %d free hint.") % [int(rw.get("coins", 0)), int(rw.get("hints", 0))]
				else:
					title = tr("%s in full bloom!") % sname
					msg = tr("Garden finished: +%d coins.") % int(rw.get("coins", 0))
					if int(rw.get("hints", 0)) > 0:
						msg += " " + tr("Plus %d free hints.") % int(rw["hints"])
					if str(rw.get("skin", "")) != "":
						msg += " " + tr("New arrow skin unlocked.")
				buttons = [[tr("Level map"), func(): _open_map(), Color("#FF7A3D")], ["Menu", func(): _show(home), null]]
			else:
				var k := SideSpots.step(str(side_spot["id"]))
				title = tr("Board %d of %d cleared") % [k, int(side_spot["boards"])]
				msg = sname
				buttons = [[tr("Next board"), func(): _win_transition(_start_side.bind(side_spot)), Color("#FF7A3D")], [tr("Level map"), func(): _open_map(), null]]
		"challenge":
			title = tr("Challenge %d cleared") % challenge_code
			var share := tr("I cleared Arrow Bloom challenge %d in %d s with %d of 3 stars. Can you beat it? Open Challenge and enter %d.") % [challenge_code, int(elapsed), stars, challenge_code]
			msg = tr("Time %ds. Send your friend this code: %d") % [int(elapsed), challenge_code]
			buttons = [
				[tr("Copy challenge message"), func():
					DisplayServer.clipboard_set(share)
					_toast(tr("Copied. Paste it to a friend")), Color("#FF7A3D")],
				[tr("New challenge"), func(): _start_challenge(randi_range(100000, 999999)), null],
				["Menu", func(): _show(home), null],
			]
	if league_pts > 0:
		msg += ("\n" if msg != "" else "") + tr("+%d league points (#%d)") % [league_pts, League.rank()]
	var make_tally := Callable()
	if not perf.is_empty():
		Analytics.track("perf_bonus", {"level": _level_key(), "score": perf["total"], "coins": perf["coins"], "time": int(elapsed)})
		var rows := []
		if earned > 0:
			rows.append([tr("Arrows and combos"), "+%d" % earned, "coin"])
		var clear := bonus - peak_bonus - int(perf["coins"])
		rows.append([tr("Board cleared") if hearts_lost > 0 else tr("Flawless clear"), "+%d" % clear, "coin"])
		if peak_bonus > 0:
			rows.append([_peak_name(level_peak), "+%d" % peak_bonus, "coin"])
		rows.append([tr("Time %s") % Perf.time_text(elapsed), "%d/%d" % [perf["speed"], int(Balance.f("perf.w_speed", 40))], "pts"])
		rows.append([tr("Mis-taps: %d") % hearts_lost, "%d/%d" % [perf["clean"], int(Balance.f("perf.w_clean", 35))], "pts"])
		rows.append([tr("Help used: %d") % aids_used, "%d/%d" % [perf["solo"], int(Balance.f("perf.w_solo", 15))], "pts"])
		rows.append([tr("Combos: %d") % combos_hit, "%d/%d" % [perf["combo"], int(Balance.f("perf.w_combo", 10))], "pts"])
		rows.append([tr("%s play") % Perf.grade(int(perf["total"])), "+%d" % int(perf["coins"]), "coin"])
		var total := earned + bonus
		if int(rush.get("coins", 0)) > 0:
			rows.append([tr("Bloom Rush share"), "+%d" % int(rush["coins"]), "coin"])
			total += int(rush["coins"])
		make_tally = func() -> Control:
			var t := Perf.Tally.new(rows, total, ui_theme.default_font, _ink())
			t.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			return t
	_add_replay_button(buttons, mini(1, buttons.size()))
	if not ev_lines.is_empty():
		msg += "\n" + "\n".join(ev_lines.slice(0, 4))
	if combo_line != "":
		msg += "\n" + combo_line
	earned += bonus
	Save.add_coins(earned)
	Save.save()
	var earned_now := earned + paid_elsewhere
	earned = 0
	_refresh_hud()
	_after_win(func():
		Sfx.play("win", 1.0, -3.0, 0.0)
		_win_panel(title, msg, stars, earned_now, buttons, "+%d coins", make_tally, mode == "level"))


## The first board finished today counts for the play streak. The result
## card then shows "Day N kept!" once (modes without one get a toast).
var _streak_kept: Dictionary = {}

func _streak_day() -> void:
	_streak_kept = Streak.on_board_finished()
	if not _streak_kept.is_empty() and (mode in ["training", "free"] or ChallengeModes.owns(mode)):
		_toast(streak_kept_text(_streak_kept) + "  ·  " + streak_tomorrow_text(_streak_kept))
		_streak_kept = {}


func streak_kept_text(k: Dictionary) -> String:
	var day := int(k["day"])
	if day <= 1:
		return tr("Day 1 of your streak!")
	return tr("Day %d kept!") % day


func streak_tomorrow_text(k: Dictionary) -> String:
	var t: Dictionary = k["tomorrow"]
	if t["chest"]:
		return tr("Tomorrow: %d coins + week chest") % int(t["coins"])
	return tr("Tomorrow: %d coins") % int(t["coins"])


## The "Day N kept!" pill on the result card.
func _streak_pill(k: Dictionary) -> Control:
	var v := VBoxContainer.new()
	v.name = "StreakKept"
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 4)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pill := PanelContainer.new()
	pill.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(UiKit.CORAL, 0.16)
	sb.set_corner_radius_all(26)
	sb.content_margin_left = 20
	sb.content_margin_right = 22
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	pill.add_theme_stylebox_override("panel", sb)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(UiKit.Icon.new("flame", UiKit.CORAL, 34))
	var l := _label(streak_kept_text(k), 28)
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.add_theme_color_override("font_color", UiKit.CORAL.darkened(0.1))
	row.add_child(l)
	pill.add_child(row)
	v.add_child(pill)
	var t := _label(streak_tomorrow_text(k), 22)
	t.add_theme_color_override("font_color", Color(pal["ink"], 0.6))
	v.add_child(t)
	return v


## Every mode keeps time (stats only for now): last and best seconds per board.
func _record_time() -> void:
	var key := _level_key()
	var times = Save.data.get("times")
	if not times is Dictionary:
		times = {}
		Save.data["times"] = times
	var e: Dictionary = times.get(key, {})
	e["last"] = int(elapsed)
	e["best"] = mini(int(e.get("best", 1 << 30)), int(elapsed))
	e["n"] = int(e.get("n", 0)) + 1
	times[key] = e
	while times.size() > 400:
		times.erase(times.keys()[0])


# ---------------------------------------------------------------- replays (replay*.gd)

## What a replay link needs to rebuild this board.
func _replay_meta(title: String) -> void:
	if not board.replay:
		return
	var r := board.replay
	r.title = title
	r.mode = mode
	r.max_hearts = MAX_HEARTS
	match mode:
		"level":
			r.source = {"kind": "level", "n": level_no}
			if level_no >= LevelSource.FIRST_ENDLESS:
				r.source["v"] = LevelSource.rules_version(level_no)
		"daily": r.source = {"kind": "daily", "seed": _today_seed()}
		"challenge": r.source = {"kind": "challenge", "code": challenge_code}
		"zen": r.source = {"kind": "zen", "n": _zen_no()}
		_: r.source = {}


func _add_replay_button(buttons: Array, at: int, text := "") -> void:
	var r := board.replay
	var has_replay := r != null and not r.is_empty() and not mode in ["training", "free"]
	var shape: String = board.level.get("shape", "rect")
	var has_picture := shape != "rect" and board.state.remaining == 0
	if text != "":
		# A lost board: just the replay, to see what happened.
		if has_replay:
			buttons.insert(clampi(at, 0, buttons.size()), [text, func(): ReplayStudio.open(self, r), null, "restart"])
		return
	if not has_replay and not has_picture:
		return
	# One Share button on the result card; it offers the replay video and
	# the picture together.
	buttons.insert(clampi(at, 0, buttons.size()), [tr("Share"), func(): _open_share(r if has_replay else null, shape if has_picture else ""), null, "share"])


## The share screen behind the result card's Share button: the replay video
## and, on picture levels, the picture. Only one of them: go straight to it.
func _open_share(r: Replay, shape: String, back := Callable()) -> void:
	_auto_stopped_gen = _win_gen   # sharing: no automatic next level on return
	_auto_stop()
	if r != null and shape == "":
		ReplayStudio.open(self, r)
		return
	if r == null and shape != "":
		_share_picture(shape)
		return
	var opts := []
	opts.append([tr("Replay video"), func(): ReplayStudio.open(self, r), UiKit.CORAL, "restart"])
	opts.append([tr("Picture"), func(): _share_picture(shape), null, "album"])
	opts.append([tr("Back"), back if back.is_valid() else _reshow_win_card, null, "close"])
	var pc: Control = null
	for x in _shapes():
		if x["name"] == shape:
			var card := PictureCard.new()
			card.rows = x["rows"]
			card.color = BoardView.PICTURE_COLORS.get(shape, Color("#2B2D42"))
			card.collected = true
			card.title = _shape_title(shape)
			card.ink = pal["ink"]
			card.custom_minimum_size = Vector2(0, 240)
			pc = card
	_panel(tr("Share"), tr("Pick what to share."), -1, "", opts, pc)


## Back from the share screen: the result card again, already settled.
func _reshow_win_card() -> void:
	win_skipped = true
	if not _win_last.is_empty():
		_win_panel.callv(_win_last)
	elif _win_cb.is_valid():
		_win_cb.call()
	else:
		overlay.visible = false


## Card keeper: a cleared board on the play screen must always have its
## result card (or another panel, or the clip screen) on top. If the card
## goes missing after it was shown (a share sheet, the browser's back, a
## resize, anything), it comes back within about a second.
var _keeper_misses := 0
var _win_leaving := false   # "Next level" fade in progress


func _keep_win_card() -> void:
	var cleared := play.visible and board.state.w > 0 and board.state.remaining == 0 and board.locked
	if not cleared or _win_leaving or _win_card_up != _win_gen or not board.handed_over() \
			or get_node_or_null("ReplayStudio") or get_node_or_null("Splash") or _card_ok():
		_keeper_misses = 0
		return
	_keeper_misses += 1
	if _keeper_misses >= 2:
		_keeper_misses = 0
		push_warning("card keeper: result card was missing, showing it again")
		Analytics.track("win_card_restored", {"level": _level_key()})
		_reshow_win_card()


func _open_replay_link(h: String) -> void:
	var r := Replay.decode(h)
	if r == null:
		_toast(tr("That replay link doesn't work"))
		return
	ReplayStudio.open(self, r, false, true)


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
	art.title = tr(sh["title"])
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
	var text := tr("I revealed the %s in Arrow Bloom, a free arrow puzzle. Play: %s") % [title, SHARE_URL]
	Analytics.track("share_picture", {"shape": shape})
	var png := await _render_share_png(shape)
	last_share_png = png
	var file := "arrow-bloom-%s.png" % shape
	if OS.has_feature("web") and not png.is_empty():
		JavaScriptBridge.eval(SHARE_JS, true)
		JavaScriptBridge.eval("window.abShare(%s, %s, %s)" % [JSON.stringify(Marshalls.raw_to_base64(png)), JSON.stringify(file), JSON.stringify(text)], true)
		_toast(tr("Picture ready to share"))
		return
	DisplayServer.clipboard_set(text)
	if not png.is_empty():
		var path := "user://" + file
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f:
			f.store_buffer(png)
			f.close()
			_toast(tr("Picture saved. Share text copied"))
			return
	_toast(tr("Copied. Paste it to a friend"))


func _shape_title(shape: String) -> String:
	for sh in _shapes():
		if sh["name"] == shape:
			return tr(sh["title"])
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
	input.placeholder_text = tr("6-digit code")
	input.max_length = 6
	input.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input.add_theme_font_size_override("font_size", 30)
	input.alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(input)
	var go := _button(tr("Play"), func():
		if input.text.is_valid_int() and input.text.length() == 6:
			_start_challenge(int(input.text))
		else:
			_toast(tr("Enter the 6-digit code your friend sent")), 28)
	box.add_child(go)
	_panel(tr("Friend challenge"), tr("Everyone with the same code gets the same board. Beat your friend's time and stars."), -1, "", [
		[tr("Start a new challenge"), func(): _start_challenge(randi_range(100000, 999999)), Color("#FF7A3D")],
		["Close", func(): overlay.visible = false, null],
	], box)


# ---------------------------------------------------------------- stats

func _open_stats() -> void:
	var lines := Analytics.summary_lines(12)
	var body := tr("Kept on this device only. Nothing is sent.") if lines.is_empty() else "\n".join(lines)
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
	_panel(tr("Your stats"), "", -1, tr("%d boards cleared · streak %d") % [total_wins, Save.current_streak()], [
		[tr("Combos"), _open_combos, Color("#FF7A3D")],
		["Close", func(): overlay.visible = false, null],
	], box)


## Combo rules, records and medals (from Stats and the ? legend).
func _open_combos() -> void:
	var box := ScrollContainer.new()
	box.custom_minimum_size = Vector2(520, minf(720.0, size.y - 420.0))
	box.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var card := Combo.card()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(card)
	var b := Combo.best()
	_panel(tr("Combos"), "", -1, tr("Best combo: x%d") % b if b >= Combo.START else "", [
		["Close", func(): overlay.visible = false, Color("#FF7A3D")],
	], box)


# ---------------------------------------------------------------- themes

## Settings is its own full screen (settings_screen.gd). `section` opens one
## section directly ("audio", "display", ...).
func _open_settings(section := "") -> void:
	overlay.visible = false
	SettingsScreen.open(self, section)


# ---------------------------------------------------------------- cloud save

func _cloud_label(text: String, size := 24) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", size)
	return l


## Cloud save: backup status, link Google, or move to another device by code.
func _open_cloud() -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	box.add_child(_cloud_label(Backend.last_sync_text(), 26))
	var linked := Backend.linked()
	if linked.is_empty():
		box.add_child(_cloud_label(tr("Your progress is backed up to a guest account on this device. Link it to keep it safe on any device: +%d coins.") % Backend.link_reward, 22))
	else:
		box.add_child(_cloud_label(tr("Linked to %s. Your progress follows you to any device.") % ", ".join(linked.map(func(x): return str(x).capitalize())), 22))
	if Backend.google_available() and not "google" in linked:
		box.add_child(_button(tr("Continue with Google"), func():
			_cloud_result(await Backend.sign_in_google()), 26))
	box.add_child(_button(tr("Use on another device"), func():
		var code := await Backend.make_code()
		if code == "":
			_toast(tr("Can't reach the server. Try again when you're online."))
			return
		_panel(tr("Your code"), tr("On the other device open Settings, Cloud save, Enter a code, and type:\n\n%s %s\n\nIt works once, for 15 minutes.") % [code.left(4), code.right(4)], -1, "", [
			["Copy", func():
				DisplayServer.clipboard_set(code)
				_toast(tr("Code copied")), Color("#FF7A3D")],
			["Done", func(): overlay.visible = false, null],
		]), 24))
	box.add_child(_button(tr("Enter a code"), _enter_cloud_code, 24))
	box.add_child(_button(tr("Back up now"), func():
		var ok := await Backend.sync()
		_toast(tr("Backed up") if ok else tr("Offline. It backs up when you're online."))
		_open_cloud(), 22))
	_panel(tr("Cloud save"), "", -1, "", [["Done", func(): overlay.visible = false, Color("#FF7A3D")]], box)


func _enter_cloud_code() -> void:
	var box := VBoxContainer.new()
	var input := LineEdit.new()
	input.placeholder_text = tr("8-letter code")
	input.max_length = 9
	input.alignment = HORIZONTAL_ALIGNMENT_CENTER
	input.add_theme_font_size_override("font_size", 32)
	box.add_child(input)
	box.add_child(_cloud_label(tr("This device joins that account. Progress from both is kept: the furthest level, best stars, and coins from both."), 20))
	_panel(tr("Enter a code"), "", -1, "", [
		["Join", func():
			var r := await Backend.redeem_code(input.text.strip_edges())
			_cloud_result(r), Color("#FF7A3D")],
		["Cancel", func(): overlay.visible = false, null],
	], box)


func _cloud_result(r: Dictionary) -> void:
	if r.has("error"):
		var e := str(r["error"])
		if e == "cancel":
			return
		_toast({"code": tr("That code didn't work. Codes last 15 minutes and work once."), "offline": tr("Can't reach the server. Try again when you're online.")}.get(e, tr("Linking didn't work. Try again.")))
		return
	var reward := int(r.get("reward", 0))
	_refresh_hud()
	_show(home)
	if r.get("switched", false):
		_toast(tr("Done. Progress from both devices is combined.") + (tr(" +%d coins") % reward if reward > 0 else ""))
	else:
		_toast(tr("Linked.") + (tr(" +%d coins") % reward if reward > 0 else ""))
	if reward > 0:
		Sfx.play("coin")


## Level names are "<album> <number>": translate the album part.
func _lname(s: String) -> String:
	if " · " in s:
		return " · ".join(Array(s.split(" · ")).map(func(p): return _lname(p)))
	var rx := RegEx.create_from_string("^Training (\\d+) of (\\d+)$")
	var m := rx.search(s)
	if m:
		return tr("Training %d of %d") % [int(m.get_string(1)), int(m.get_string(2))]
	var i := s.rfind(" ")
	if i > 0 and s.substr(i + 1).is_valid_int():
		return tr(s.substr(0, i)) + " " + s.substr(i + 1)
	return tr(s)


func _volume_row(title: String, prop: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	var l := _label(title, 26)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	l.custom_minimum_size.x = 150
	row.add_child(l)
	var sl := HSlider.new()
	sl.min_value = 0
	sl.max_value = 100
	sl.step = 5
	sl.value = float(Sfx.get(prop)) * 100.0
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sl.custom_minimum_size = Vector2(240, 48)
	sl.focus_mode = Control.FOCUS_NONE
	var grab := StyleBoxFlat.new()
	grab.bg_color = Color(_ink(), 0.15)
	grab.set_corner_radius_all(8)
	grab.content_margin_top = 8
	grab.content_margin_bottom = 8
	sl.add_theme_stylebox_override("slider", grab)
	var fill := grab.duplicate()
	fill.bg_color = UiKit.CORAL
	sl.add_theme_stylebox_override("grabber_area", fill)
	sl.add_theme_stylebox_override("grabber_area_highlight", fill)
	var pct := _label("", 22)
	pct.custom_minimum_size.x = 70
	row.add_child(sl)
	row.add_child(pct)
	var upd := func(v: float):
		pct.text = tr("Off") if v <= 0 else "%d%%" % int(v)
	upd.call(sl.value)
	sl.value_changed.connect(func(v: float):
		Sfx.set(prop, v / 100.0)
		upd.call(v)
		if prop == "music_volume" and v > 0 and not Sfx.music_on:
			Sfx.music_on = true)
	sl.drag_ended.connect(func(_c): if prop == "sound_volume": Sfx.play("pop"))
	return row


func _open_themes() -> void:
	var owned: Array = Save.data.get("owned_themes", [])
	var buttons := []
	for key in Palette.THEMES:
		var t: Dictionary = Palette.THEMES[key]
		var have: bool = _theme_price(key) == 0 or key in owned
		var label: String = tr(t["title"])
		if Save.data.get("theme", "light") == key:
			label += tr("  (in use)")
		elif not have:
			label += tr("  ·  %d coins") % _theme_price(key)
		var k: String = key
		buttons.append([label, func(): _pick_theme(k), t])
	buttons.append(["Close", func(): overlay.visible = false, null])
	_panel(tr("Themes"), tr("Light, dark and high contrast are free. Earn coins to unlock the others."), -1, tr("Coins: %d") % Save.coins(), buttons)


## Theme price in coins: balance.json "theme_prices" wins over palette.gd.
func _theme_price(key: String) -> int:
	return Balance.i("theme_prices." + key, int(Palette.THEMES.get(key, {}).get("price", 0)))


func _pick_theme(key: String) -> void:
	var t: Dictionary = Palette.THEMES[key]
	var owned: Array = Save.data.get("owned_themes", [])
	if _theme_price(key) > 0 and not key in owned:
		if not Save.spend(_theme_price(key)):
			_toast(tr("Not enough coins yet"))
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
	_toast(tr("%s theme on") % tr(t["title"]))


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
	top.add_child(_button(tr("Back"), func(): _show(home)))
	var t := _label(tr("Album"), 40)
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
	Layout.column(album, COLUMN)


func _open_album() -> void:
	for c in album_grid.get_children():
		c.queue_free()
	var got := 0
	for sh in _shapes():
		var card := PictureCard.new()
		card.rows = sh["rows"]
		card.title = tr(sh["title"])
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
	album_count.text = tr("Pictures collected: %d. Tap one to share it.") % got
	_show(album)


func _show_lose() -> void:
	var rush_line := BloomRush.on_out_of_hearts(level_no) if mode == "level" else ""
	var buttons := []
	var peak := level_peak != "" and mode == "level"
	var price := _continue_price()
	# On Hard levels a mis-tap can't simply be taken back: continue,
	# or the level is lost and starts over.
	if not peak and can_undo and (undos_used == 0 or Save.coins() + earned >= UNDO_PRICE):
		buttons.append([_undo_label() + tr(": take back that tap"), _undo, Color("#F59E0B")])
	if not lose_ad_used and Ads.rewarded_available():
		buttons.append([tr("Watch ad: +1 heart"), func():
			lose_ad_used = true
			_fake_ad(func(): _revive()), Color("#22A06B")])
	if Save.coins() + earned >= price:
		buttons.append([tr("+1 heart for %d coins") % price, func():
			if Save.coins() >= price:
				Save.spend(price)
			else:
				_spend_earned(price)
			Analytics.track("continue", {"level": _level_key(), "coins": price})
			_revive(), Color("#FF7A3D") if peak else null])
	elif peak:
		buttons.append([tr("Get coins to continue"), _coin_offer, Color("#E9B10A")])
	buttons.append([tr("Try again") if peak else tr("Restart (free)"), _restart, null])
	_add_replay_button(buttons, buttons.size(), tr("See what happened"))
	# Always a way out. The board is already lost, so no "leave?" question
	# (its "Keep playing" would drop the player on a dead board).
	buttons.append([tr("Home"), func():
		overlay.visible = false
		_show(home), null, "home"])
	guide.clear()
	if academy.fails_for(_level_key()) >= Academy.FAILS_FOR_HELP:
		buttons.insert(0, [tr("Why did I lose?"), academy.explain_loss, Academy.ACCENT, "school"])
	if peak:
		_panel(tr("Level failed"), tr("Out of hearts on a Hard level. Continue with one more heart, or try again from the start."), -1, rush_line, buttons)
	else:
		_panel(tr("Out of hearts"), tr("That arrow was blocked. Keep going?"), -1, rush_line, buttons)


## Continuing costs more on tough boards.
func _continue_price() -> int:
	match level_peak if mode == "level" else "":
		"hard": return CONTINUE_PRICE_HARD
		"super_hard": return CONTINUE_PRICE_SUPER
	return CONTINUE_PRICE


## Coin packs without leaving the level (test purchases until billing lands).
func _coin_offer(back: Callable = Callable()) -> void:
	if not back.is_valid():
		back = _show_lose
	var buttons := []
	for pid in ["coins_s", "coins_m"]:
		var pr := Balance.product(pid)
		var id: String = pid
		buttons.append([tr("%s coins · %s") % [_thousands(int(pr["grants"]["coins"])), Balance.price_text(pid)], func():
			_buy_product(id, func():
				_refresh_hud()
				back.call()), Color("#E9B10A")])
	buttons.append([tr("Back"), back, null])
	var body := tr("Test purchases: no money is charged in this build.") if Store.provider == "stub" else tr("Coins help you continue this board.")
	_panel(tr("Get coins"), body, -1, "", buttons)


func _undo_label() -> String:
	return tr("Undo (free)") if undos_used == 0 else tr("Undo · %d coins") % UNDO_PRICE


## Take back the last mis-tap: the heart comes back.
func _undo() -> void:
	if not can_undo:
		return
	if undos_used > 0 and not _pay(UNDO_PRICE):
		return
	undos_used += 1
	aids_used += 1
	can_undo = false
	undo_btn.disabled = true
	hearts = mini(MAX_HEARTS, hearts + 1)
	hearts_lost = maxi(0, hearts_lost - 1)
	if board.replay:
		board.replay.add(elapsed, Replay.UNDO)
	board.undo_mistake()   # that tap's red mark goes; earlier marks stay
	board.locked = false
	overlay.visible = false
	Sfx.play("unlock", 0.9)
	Sfx.buzz(14, 0.3)
	Analytics.track("undo", {"level": _level_key()})
	_toast(tr("Heart returned"))
	_refresh_hud()


func _revive() -> void:
	overlay.visible = false
	hearts = 1
	board.locked = false
	if board.replay:
		board.replay.add(elapsed, Replay.REVIVE)
	_refresh_hud()


# ---------------------------------------------------------------- overlays

func _panel(title: String, body: String, stars: int, extra: String, buttons: Array, custom: Control = null) -> void:
	for c in overlay.get_children():
		c.queue_free()
	overlay.modulate.a = 1.0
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
		v.add_child(_panel_button(b))
	overlay.visible = true
	p.scale = Vector2(0.85, 0.85)
	_pop_panel.call_deferred(p)


## One button of a panel: [text, callable, accent colour or theme or null, icon?].
func _panel_button(b: Array) -> Button:
	var btn := _button(b[0], b[1], 30)
	if b.size() > 3:
		_icon_label(btn, b[3], b[2] != null)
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
	return btn


# ---------------------------------------------------------------- win card

## The result card after a cleared board. It arrives in beats instead of
## all at once: the Arrow Bloom mark opens, the title settles, stars land one
## by one up the pentatonic ladder, coins count up, then the buttons. A tap
## anywhere finishes it; replays of beaten levels run at double speed and
## Reduce motion keeps only gentle fades.
var win_skipped := false
var _win_tw: Tween
var _win_items: Array = []
var _win_stars: StarsView
var _win_logo: UiKit.BloomLogo
var _win_coins: Label
var _win_coin_total := 0
var _win_coin_fmt := ""


## Celebration started on the board: a tap anywhere skips to the card.
func _on_celebration_start() -> void:
	win_skipped = false
	guide.clear()
	create_tween().tween_property(toast, "modulate:a", 0.0, 0.2)
	for c in overlay.get_children():
		c.queue_free()
	var catcher := Control.new()
	catcher.set_anchors_preset(Control.PRESET_FULL_RECT)
	catcher.mouse_filter = Control.MOUSE_FILTER_STOP
	catcher.gui_input.connect(func(e):
		if _is_press(e) and board.celebrating():
			win_skipped = true
			board.skip_celebration())
	overlay.add_child(catcher)
	overlay.visible = true


func _is_press(e: InputEvent) -> bool:
	return (e is InputEventMouseButton and e.pressed) or (e is InputEventScreenTouch and e.pressed)


## Seconds between the board's celebration handing over and the card.
func _win_delay() -> float:
	if win_skipped or mode == "free":
		return 0.0
	return 0.12 if board.celebrate_quick else 0.25


## Runs cb once the board's celebration hands over (or right away after a
## skip), plus a short breath.
var _win_pending := Callable()
var _win_cb := Callable()     # what shows the result, kept for the watchdog
var _win_gen := 0             # bumps per board, so an old watchdog stands down
const WIN_WATCHDOG := 4.0     # seconds after the clear by which a card must be up
var _win_card_up := -1        # _win_gen of the board whose card made it on screen


func _after_win(cb: Callable) -> void:
	_win_cb = cb
	_start_win_watchdog()
	if not board.handed_over():
		_win_pending = cb
		return
	_run_after_win(cb)


func _on_win_handover() -> void:
	if _win_pending.is_valid():
		var cb := _win_pending
		_win_pending = Callable()
		_run_after_win(cb)


## Whatever happens (a lost timer, a tween on a freed node, a card measured
## wrong), a cleared board always ends with a readable result card: if none
## is up a few seconds after the clear, skip the celebration and show it.
func _start_win_watchdog() -> void:
	var gen := _win_gen
	get_tree().create_timer(WIN_WATCHDOG, true, false, true).timeout.connect(func():
		if gen != _win_gen or _win_card_up == gen or not play.visible or board.state.remaining != 0:
			return
		if _card_ok():
			return
		push_warning("win watchdog: no result card, showing it now")
		Analytics.track("win_watchdog", {"level": _level_key(), "pending": _win_pending.is_valid()})
		win_skipped = true
		board.skip_celebration()
		var cb := _win_pending if _win_pending.is_valid() else _win_cb
		_win_pending = Callable()
		if not _card_ok() and cb.is_valid():
			cb.call()
		# A card that exists but is invisible or tiny: put it right.
		for c in overlay.get_children():
			if c is PanelContainer:
				c.modulate.a = 1.0
				c.scale = Vector2.ONE * _fit_panel(c)
				for k in c.find_children("*", "Control", true, false):
					k.modulate.a = 1.0
		overlay.visible = true
		overlay.modulate.a = 1.0)


## Is a result card (or any panel) up, visible and a sensible size?
func _card_ok() -> bool:
	if not overlay.visible or overlay.modulate.a < 0.5:
		return false
	for c in overlay.get_children():
		if c is PanelContainer and c.visible and not c.is_queued_for_deletion() and c.modulate.a > 0.5 and c.scale.x >= 0.45:
			var r := Rect2(c.position + c.size * (1.0 - c.scale.x) / 2.0, c.size * c.scale.x)
			if r.intersects(Rect2(Vector2.ZERO, overlay.size)):
				return true
	return false


func _run_after_win(cb: Callable) -> void:
	var d := _win_delay()
	if d <= 0.0:
		cb.call()
	else:
		get_tree().create_timer(d).timeout.connect(cb)


var _win_last: Array = []   # the last result card's arguments, for Back from Share


## make_custom (optional) builds a Control shown in place of the coin row,
## such as the bonus tally; it is a builder so Back from Share can rebuild it.
func _win_panel(title: String, body: String, stars: int, coins: int, buttons: Array, coin_fmt := "+%d coins", make_custom := Callable(), auto_next := false) -> void:
	_win_last = [title, body, stars, coins, buttons, coin_fmt, make_custom, auto_next]
	_auto_stop()
	_auto_btn = null
	_auto_box = null
	_win_custom = null
	guide.clear()   # a first-time tip must never sit on the result card
	for c in overlay.get_children():
		c.queue_free()
	var instant := win_skipped
	var sp := 0.5 if board.celebrate_quick else 1.0
	var calm := Sfx.reduced_motion
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.3)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.gui_input.connect(func(e):
		if _is_press(e):
			_finish_win_card())
	overlay.add_child(dim)
	var p := PanelContainer.new()
	p.set_anchors_preset(Control.PRESET_CENTER)
	p.grow_horizontal = Control.GROW_DIRECTION_BOTH
	p.grow_vertical = Control.GROW_DIRECTION_BOTH
	p.custom_minimum_size.x = 580
	p.gui_input.connect(func(e):
		if _is_press(e):
			_finish_win_card())
	overlay.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 16)
	p.add_child(v)
	_win_items.clear()
	_win_logo = UiKit.BloomLogo.new()
	_win_logo.custom_minimum_size = Vector2(0, 92)
	_win_logo.ink = pal["ink"]
	_win_logo.t = 1.0 if instant else 0.0
	_win_logo.idle = instant
	_win_logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(_win_logo)
	var tl := _label(title, 42)
	v.add_child(tl)
	_win_items.append([tl, 0.08])
	_win_stars = null
	if stars >= 0:
		_win_stars = StarsView.new()
		_win_stars.stars = stars
		_win_stars.radius = 36.0
		_win_stars.speed = 1.0 / sp
		_win_stars.t = -0.25 * sp
		_win_stars.custom_minimum_size.y = 96
		v.add_child(_win_stars)
	_win_coins = null
	_win_coin_total = coins
	_win_coin_fmt = coin_fmt
	var coin_at := (0.35 + 0.24 * maxi(stars, 0) + 0.1) * sp
	if make_custom.is_valid():
		var cu: Control = make_custom.call()
		_win_custom = cu
		v.add_child(cu)
		_win_items.append([cu, coin_at - 0.1 * sp])
		coins = 0
	if coins > 0:
		var row := HBoxContainer.new()
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		row.add_theme_constant_override("separation", 10)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var ic := UiKit.Icon.new("coin", Color.WHITE, 40)
		row.add_child(ic)
		_win_coins = _label(tr(coin_fmt) % (coins if instant else 0), 32)
		_win_coins.autowrap_mode = TextServer.AUTOWRAP_OFF
		_win_coins.add_theme_color_override("font_color", Color("#C99700"))
		row.add_child(_win_coins)
		v.add_child(row)
		_win_items.append([row, coin_at - 0.1 * sp])
	if body != "":
		var bl := _label(body, 27)
		bl.add_theme_color_override("font_color", Color(pal["ink"], 0.78))
		v.add_child(bl)
		_win_items.append([bl, 0.3 * sp])
	if not _streak_kept.is_empty():
		var sk := _streak_pill(_streak_kept)
		v.add_child(sk)
		_win_items.append([sk, coin_at + 0.2 * sp])
		if not instant and not calm:
			# Hold the pill weakly: a lambda that captures a freed node errors
			# when it runs, even behind is_instance_valid().
			var wsk: WeakRef = weakref(sk)
			get_tree().create_timer(coin_at + 0.25 * sp).timeout.connect(func():
				var pill: Control = wsk.get_ref()
				if pill:
					Sfx.play("pop", 1.1, -6.0)
					_pulse(pill))
	var gap := Control.new()
	gap.custom_minimum_size.y = 4
	v.add_child(gap)
	var bt := 0.55 * sp
	for b in buttons:
		var btn := _panel_button(b)
		v.add_child(btn)
		_win_items.append([btn, bt])
		bt += 0.06 * sp
		if auto_next and not is_instance_valid(_auto_btn):
			_add_auto_next_box(v, btn)
	if is_instance_valid(_auto_box):
		v.move_child(_auto_box, -1)   # under all the buttons
		_win_items.append([_auto_box, bt])
	overlay.visible = true
	overlay.modulate.a = 1.0
	# Some boards keep their bloom seed for the result card: a small shower.
	if drops.pending_shower and mode == "level":
		var at := 0.3 if instant else coin_at + 0.5 * sp
		var wp: WeakRef = weakref(p)
		get_tree().create_timer(at).timeout.connect(func():
			var card: Control = wp.get_ref()
			if overlay.visible and card:
				drops.result_shower(card, _win_coins if is_instance_valid(_win_coins) else null))
	if instant:
		if _win_stars:
			_win_stars.skip()
		_win_card_in.call_deferred(p, true, 0.4)
		if auto_next:
			get_tree().create_timer(0.5).timeout.connect(_auto_start)
		return
	for it in _win_items:
		it[0].modulate.a = 0.0
	_win_tw = create_tween().set_parallel(true)
	dim.modulate.a = 0.0
	_win_tw.tween_property(dim, "modulate:a", 1.0, 0.3 * sp)
	_win_tw.tween_property(_win_logo, "t", 1.0, 0.8 * sp).set_delay(0.05 * sp)
	_win_tw.tween_callback(_win_logo.set.bind("idle", true)).set_delay(0.85 * sp)
	for it in _win_items:
		_win_tw.tween_property(it[0], "modulate:a", 1.0, 0.28 * sp).set_delay(it[1])
	if coins > 0:
		var last := [0]
		_win_tw.tween_method(func(x: float):
			var n := roundi(x)
			if not is_instance_valid(_win_coins) or n == last[0]:
				return
			_win_coins.text = tr(coin_fmt) % n
			# A soft coin tick on every few coins, climbing as the total grows.
			var step := maxi(1, coins / 7)
			if n / step != last[0] / step:
				Sfx.play("coin", Sfx.step_pitch(mini(n * 6 / maxi(coins, 1), 8)) * 0.8, -12.0, 0.0)
			last[0] = n
			if n == coins:
				Sfx.buzz(16, 0.35)
				_pulse(_win_coins), 0.0, float(coins), (0.55 if coins > 10 else 0.35) * sp).set_delay(coin_at).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	_win_card_in.call_deferred(p, calm, sp)
	if auto_next:
		# The countdown waits for the whole card: tally, coins and buttons.
		_win_tw.chain().tween_interval(0.25 * sp)
		_win_tw.chain().tween_callback(_auto_start)


## Slides the card up into place once it has its real size.
func _win_card_in(p: Control, calm: bool, sp: float) -> void:
	if not is_instance_valid(p):
		return
	p.modulate.a = 0.0
	# Wrapped labels settle a frame late; measure after that.
	await get_tree().process_frame
	if not is_instance_valid(p):
		return
	var k := _fit_panel(p)
	p.scale = Vector2(k, k)
	_watch_panel_size(p)
	_win_card_up = _win_gen
	var home_y := p.position.y
	var tw := create_tween().set_parallel(true)
	tw.tween_property(p, "modulate:a", 1.0, 0.3 * sp)
	if not calm:
		p.position.y = home_y + 48.0
		p.scale = Vector2(k, k) * 0.97
		tw.tween_property(p, "position:y", home_y, 0.45 * sp).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)
		tw.tween_property(p, "scale", Vector2(k, k), 0.45 * sp).set_trans(Tween.TRANS_QUART).set_ease(Tween.EASE_OUT)


func _pulse(c: Control) -> void:
	if Sfx.reduced_motion or not is_instance_valid(c):
		return
	c.pivot_offset = c.size / 2
	var tw := create_tween()
	tw.tween_property(c, "scale", Vector2(1.12, 1.12), 0.08).set_ease(Tween.EASE_OUT)
	tw.tween_property(c, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## A tap on the card while it is still arriving: show its final state.
func _finish_win_card() -> void:
	if _win_tw and _win_tw.is_valid() and _win_tw.is_running():
		_win_tw.custom_step(60.0)
		_win_tw.kill()
	for it in _win_items:
		if is_instance_valid(it[0]):
			it[0].modulate.a = 1.0
	if is_instance_valid(_win_logo):
		_win_logo.t = 1.0
		_win_logo.idle = true
	if is_instance_valid(_win_stars):
		_win_stars.skip()
	if is_instance_valid(_win_coins):
		_win_coins.text = tr(_win_coin_fmt) % _win_coin_total
	if is_instance_valid(_auto_btn):
		_auto_start.call_deferred()


## "Next level" from the card: the card and board fade out together, then
## the next board fades in while its arrows pop in.
func _win_transition(cb: Callable) -> void:
	_win_leaving = true
	var tw := create_tween().set_parallel(true)
	tw.tween_property(overlay, "modulate:a", 0.0, 0.18)
	tw.tween_property(board, "modulate:a", 0.0, 0.22)
	Sfx.play("whoosh", 1.25, -12.0, 0.0)
	tw.chain().tween_callback(func():
		overlay.visible = false
		overlay.modulate.a = 1.0
		_win_leaving = false
		cb.call()
		board.modulate.a = 0.0
		create_tween().tween_property(board, "modulate:a", 1.0, 0.25))


## Pops a panel in once it has its real size. Short screens (a phone on its
## side, Larger text) get the card shrunk so every button stays on screen.
func _pop_panel(p) -> void:
	if not is_instance_valid(p):
		return
	# Wrapped labels report a far too tall size until the container has laid
	# them out at their real width. Measuring that first size shrank cards to
	# a speck (a "stuck" win screen) or made Settings tiny, so measure a frame
	# later, and refit whenever the card or the screen changes size.
	p.modulate.a = 0.0
	await get_tree().process_frame
	if not is_instance_valid(p):
		return
	var k := _fit_panel(p)
	p.modulate.a = 1.0
	_win_card_up = _win_gen
	_watch_panel_size(p)
	p.scale = Vector2(0.85, 0.85) * k
	create_tween().tween_property(p, "scale", Vector2(k, k), 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## Centres a panel on the overlay and returns the scale that keeps it on
## screen. Uses the overlay's real size, never less than half size.
func _fit_panel(p: Control) -> float:
	p.reset_size()
	var avail := overlay.size.y if overlay.size.y > 100.0 else Layout.size.y
	var k := clampf((avail - 40.0) / maxf(1.0, p.size.y), 0.5, 1.0)
	p.pivot_offset = p.size / 2
	p.position = ((overlay.size - p.size) / 2.0).round()
	return k


func _watch_panel_size(p: Control) -> void:
	var refit := func():
		if is_instance_valid(p) and p.is_inside_tree():
			var k := _fit_panel(p)
			p.scale = Vector2(k, k)
	if not p.resized.is_connected(refit):
		p.resized.connect(refit, CONNECT_DEFERRED)
	if not overlay.resized.is_connected(_refit_overlay_panels):
		overlay.resized.connect(_refit_overlay_panels, CONNECT_DEFERRED)


func _refit_overlay_panels() -> void:
	for c in overlay.get_children():
		if c is PanelContainer and c.is_inside_tree():
			var k := _fit_panel(c)
			c.scale = Vector2(k, k)


## Rewarded ads go through the Ads plug (daily cap, editions, age check).
func _fake_ad(reward: Callable, placement := "game") -> void:
	Ads.show_rewarded(self, placement, reward)


## Placeholder the stub ad provider shows in place of a real ad.
func _stub_ad(rewarded: bool, done: Callable) -> void:
	if rewarded:
		_panel(tr("Ad placeholder"), tr("A rewarded video plays here in the real build."), -1, "", [
			[tr("Finish ad"), func():
				overlay.visible = false
				done.call(), Color("#22A06B")],
		])
	else:
		_panel(tr("Ad placeholder"), tr("An interstitial ad shows here in the real build. Remove Ads in the shop turns these off."), -1, "", [
			[tr("Continue"), func():
				overlay.visible = false
				done.call(), Color("#FF7A3D")],
		])


func _offer_ad(title: String, body: String, reward: Callable) -> void:
	if not Ads.rewarded_available():
		_panel(title, tr("Earn coins by winning levels and the daily puzzle."), -1, "", [[tr("OK"), func(): overlay.visible = false, null]])
		return
	_panel(title, body, -1, "", [
		[tr("Watch ad"), func(): _fake_ad(reward), Color("#22A06B")],
		[tr("Not now"), func(): overlay.visible = false, null],
	])


# ---------------------------------------------------------------- small views

class HeartsView extends Control:
	var main: Node
	var compact := false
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
		var r := 16.0 if compact else 22.0
		var gap := 46.0 if compact else 70.0
		var start := size.x / 2 - gap * (n - 1) / 2
		for i in n:
			var c := Vector2(start + i * gap, size.y / 2)
			var full: bool = i < main.hearts
			var col := Color("#E5484D") if full else Color(0.6, 0.6, 0.65, 0.35)
			draw_circle(c + Vector2(-r * 0.5, -r * 0.2), r * 0.58, col)
			draw_circle(c + Vector2(r * 0.5, -r * 0.2), r * 0.58, col)
			UiKit.poly(self, PackedVector2Array([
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
				UiKit.poly(self, PackedVector2Array([
					cc + Vector2(-rr * 1.06, -rr * 0.05), cc + Vector2(rr * 1.06, -rr * 0.05), cc + Vector2(0, rr * 1.0)
				]), hc)


class StarsView extends Control:
	var stars := 0
	var radius := 20.0
	var t := 0.0
	var speed := 1.0
	var played := 0
	const FIRST := 0.3
	const GAP := 0.24
	const LAND := 0.26

	## Jump to the end: every star in place, no sounds.
	func skip() -> void:
		t = FIRST + GAP * 3 + 1.2
		played = stars
		queue_redraw()

	func _process(delta: float) -> void:
		if t > FIRST + GAP * 3 + 1.2:
			return
		t += delta * speed
		# Each earned star lands with its own note, one step higher; a full
		# set resolves on the octave with a fuller buzz.
		while played < stars and t >= FIRST + played * GAP + LAND * 0.7:
			Sfx.play("star", Sfx.step_pitch(played * 2 + (1 if played == 2 else 0)), -2.0, 0.0)
			Sfx.buzz(12 + played * 6, 0.3 + played * 0.15)
			played += 1
		queue_redraw()

	func _star(c: Vector2, r: float) -> PackedVector2Array:
		var pts := PackedVector2Array()
		for kk in 10:
			var rr := (r if kk % 2 == 0 else r * 0.46)
			var a := -PI / 2 + kk * PI / 5
			pts.append(c + Vector2(cos(a), sin(a)) * rr)
		return pts

	func _draw() -> void:
		var gold := Color("#F2A900")
		var gap := radius * 2.7
		var calm := Sfx.reduced_motion
		for i in 3:
			# Left to right in reading order (right to left in Arabic).
			var slot := i if not is_layout_rtl() else 2 - i
			var c := Vector2(size.x / 2 + (slot - 1) * gap, size.y / 2 + (6.0 if i != 1 else -4.0))
			var r := radius * (1.12 if i == 1 else 1.0)
			UiKit.poly(self, _star(c, r), Color(0.6, 0.6, 0.65, 0.28))
			if i >= stars:
				continue
			var k := clampf((t - FIRST - i * GAP) / LAND, 0.0, 1.0)
			if k <= 0.0:
				continue
			var after := t - FIRST - i * GAP - LAND
			if calm:
				var cc := gold
				cc.a = k
				UiKit.poly(self, _star(c, r), cc)
				continue
			# Drops in from above, a little big, and settles with a soft overshoot.
			var e := 1.0 + 2.2 * pow(k - 1.0, 3.0) + 1.2 * pow(k - 1.0, 2.0)
			var pos := c + Vector2(0, -radius * 0.9 * (1.0 - k) * (1.0 - k))
			var sc := lerpf(1.6, 1.0, e)
			# Soft halo after landing, then it fades to a faint glow.
			if after > 0.0:
				var ha := 0.22 * exp(-after * 3.0) + 0.05
				draw_circle(c, r * 1.4, Color(gold, ha * 0.5))
				draw_circle(c, r * 1.15, Color(gold, ha))
				# A ring of tiny sparks on landing.
				if after < 0.45:
					var u := after / 0.45
					for s in 8:
						var d := Vector2.from_angle(s * TAU / 8.0 + i)
						var p0 := c + d * r * (1.1 + u * 0.9)
						draw_line(p0, p0 + d * r * 0.3 * (1.0 - u), Color(gold, 1.0 - u), 3.0, true)
			var col := gold.lerp(Color.WHITE, 0.45 * (1.0 - k))
			UiKit.poly(self, _star(pos, r * sc), col)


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
		var label := title if collected else tr("Locked: %s") % title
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
		_center(tr("Arrow Bloom"), 96, 44, ink)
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
		_center(tr("I revealed the %s!") % title, size.y - 130, 40, ink)
		_center(tr("Free arrow puzzle · yasserlhmd.github.io/arrow-bloom"), size.y - 70, 24, Color(ink, 0.6))

	func _center(t: String, y: float, fs: int, col: Color) -> void:
		var ts := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(font, Vector2((size.x - ts.x) / 2, y), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
