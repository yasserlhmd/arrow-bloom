extends Node
## End-to-end test: explores the whole game through real taps, the way a
## player does, and checks every screen it reaches.
## Run: godot --headless --path game -- --e2e [options]
##   --e2e-only settings,explore,modes   run some parts only
##   --e2e-size 2208x1840                window size (phone 720x1280 default)
##   --e2e-theme dark                    start in another theme
##   --e2e-depth 3                       how many taps deep to explore
##   --e2e-shots /tmp/dir                save a picture of every failure
##
## What it does
##  - explore: starting at Home, taps every button it can see (through the
##    viewport, like a finger), then every button on the screen that opens,
##    and so on, a few taps deep. After every tap it checks: no script error,
##    the screen is not blank, and Back gets you to Home again.
##  - settings: opens every Settings section, taps every row, every option,
##    every theme swatch and both languages, and checks the page still shows
##    its rows afterwards (a blank page after picking Light was a real bug).
##  - modes: plays a board to the end in every mode (level, picture level,
##    daily, challenge, Zen, training, free run, last level, losing) and taps
##    every button on the result card in turn: each must lead somewhere.
##
## The node lives under the root, not under main, so it survives the scene
## reload a language change does. A scratch save is used and the player's
## save is put back at the end.

var failures := 0
var main: Node
var vp: Viewport
var shots := ""
var base_save: Dictionary
var base_theme := "light"
var log_errors: Array = []
var _logger
var _seen := {}          # explore: screen signature -> true
var _taps := 0
var _screens := {}       # screen signature -> taps done there
var _ctx := ""           # what the test is doing (for failure lines)
var coverage := {}       # area -> [ok, fail]
var max_depth := 2


class ErrLog extends Logger:
	var sink: Array
	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _bt: Array) -> void:
		var msg := "%s %s (%s:%d %s)" % [code, rationale, file, line, function]
		# Engine noise that is not a game bug.
		for skip in ["resources still in use", "RID allocations", "ObjectDB instances leaked",
				"Condition \"!is_inside_tree()\"", "shell_open", "Failed to execute",
				"clipboard", "Unable to open file: user://", "audio driver", "AudioDriver"]:
			if skip in msg:
				return
		# Engine-side text errors carry no script line; add where GDScript was.
		if file.ends_with(".cpp") and not _bt.is_empty():
			var where := ""
			for b in _bt:
				if b and b.has_method("format"):
					where += str(b.format()).strip_edges().replace("\n", " | ")
			if where != "":
				msg += " [at " + where.left(400) + "]"
		sink.append(msg)
	func _log_message(_message: String, _error: bool) -> void:
		pass


func check(ok: bool, what: String) -> bool:
	var area := _ctx.get_slice(":", 0)
	if not coverage.has(area):
		coverage[area] = [0, 0]
	if ok:
		coverage[area][0] += 1
		return true
	coverage[area][1] += 1
	failures += 1
	print("E2E FAIL [", _ctx, "] ", what)
	if shots != "":
		_shot("fail-%03d" % failures)
	return false


func _shot(name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	if img:
		img.save_png(shots.path_join(name + ".png"))


## Script errors since the last call become failures.
func check_errors(what: String) -> void:
	if log_errors.is_empty():
		return
	var uniq := {}
	for e in log_errors:
		uniq[e] = true
	log_errors.clear()
	for e in uniq:
		if "p_size" in str(e):
			_dump_zero_fonts()
		check(false, "%s: error: %s" % [what, e])


## Text drawn at font size 0 or less: which controls (for the p_size error).
func _dump_zero_fonts() -> void:
	for c in get_tree().root.find_children("*", "Control", true, false):
		var ctl := c as Control
		if not ctl.is_visible_in_tree():
			continue
		var fs := ctl.get_theme_font_size("font_size")
		if fs <= 0 and (c is Label or c is Button or c is LineEdit or c is RichTextLabel):
			print("E2E zero font: ", ctl.get_path(), " class=", ctl.get_class(), " size=", fs, " text='", str(ctl.get("text")).left(40), "'")


# ------------------------------------------------------------ start

static func start(m: Node) -> void:
	var tree := m.get_tree()
	if tree.root.has_node("E2E"):
		return
	var t = load("res://tests/e2e_test.gd").new()
	t.name = "E2E"
	tree.root.add_child.call_deferred(t)
	t.run.call_deferred()


func run() -> void:
	vp = get_viewport()
	Input.emulate_touch_from_mouse = true
	Engine.time_scale = float(_arg(OS.get_cmdline_user_args(), "--e2e-speed", "3"))
	_logger = ErrLog.new()
	_logger.sink = log_errors
	OS.add_logger(_logger)
	var args := OS.get_cmdline_user_args()
	if OS.has_feature("web"):
		args = _web_args()
	var only := _arg(args, "--e2e-only", "settings,explore,modes,sizes").split(",")
	shots = _arg(args, "--e2e-shots", "")
	if shots != "":
		DirAccess.make_dir_recursive_absolute(shots)
	max_depth = int(_arg(args, "--e2e-depth", "2"))
	var sz := _arg(args, "--e2e-size", "720x1280")  # headless starts at 64x64
	if sz != "":
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	await frames(3)
	main = get_tree().current_scene
	var player_save: Dictionary = Save.data.duplicate(true)
	# --e2e-lang ar: play in that language, the way a player picks it (saved
	# setting + reload), so switching language inside the game still works.
	var want_lang := _arg(args, "--e2e-lang", I18n.lang)
	if want_lang != I18n.lang:
		I18n.set_lang(want_lang)
		I18n.reloaded = true
		get_tree().reload_current_scene()
		await frames(4)
		main = get_tree().current_scene
	_prepare_save(_arg(args, "--e2e-theme", ""))
	base_save = Save.data.duplicate(true)
	await reset()
	check_errors("start-up")
	var t0 := Time.get_ticks_msec()
	if "settings" in only:
		await settings_all()
	if "explore" in only:
		await explore()
	if "modes" in only:
		await modes()
	if "sizes" in only:
		await sizes()
	Save.data = player_save
	Save.save()
	print("E2E coverage:")
	var keys := coverage.keys()
	keys.sort()
	for k in keys:
		print("  %-28s checks %4d  failed %d" % [k, coverage[k][0] + coverage[k][1], coverage[k][1]])
	print("E2E screens reached: ", _screens.size(), "  taps: ", _taps, "  time: ", (Time.get_ticks_msec() - t0) / 1000, " s")
	var sl := _screens.keys()
	sl.sort()
	for s in sl:
		print("  screen ", s, "  (", _screens[s], " taps)")
	for id in known_hits:
		print("E2E known bug still there: ", id, " (seen ", known_hits[id], " times)")
	print("E2E failures=%d" % failures)
	if not OS.has_feature("web"):
		get_tree().quit(1 if failures > 0 else 0)


## On the web the options come from the page link:
## #e2e:<parts>:<depth>, e.g. #e2e:explore,modes:1
func _web_args() -> PackedStringArray:
	var h := str(JavaScriptBridge.eval("location.hash", true))
	var parts := h.split(":")
	var out := PackedStringArray(["--e2e", "--e2e-size", ""])
	if parts.size() > 1 and parts[1] != "":
		out.append_array(["--e2e-only", parts[1]])
	if parts.size() > 2 and parts[2] != "":
		out.append_array(["--e2e-depth", parts[2]])
	return out


func _arg(args: PackedStringArray, key: String, def: String) -> String:
	var i := args.find(key)
	return args[i + 1] if i >= 0 and args.size() > i + 1 else def


func _prepare_save(theme: String) -> void:
	Save.data["trained"] = true
	Save.data["level"] = 60
	Save.data["coins"] = 5000
	Save.data["hints"] = 5
	for n in range(1, 60):
		Save.data["stars"][str(n)] = 3
	var tips := {}
	for k in ["tour", "legend", "undo", "zoom", "magnet", "xray", "hint", "lock", "two_way"]:
		tips[k] = true
	Save.data["tips"] = tips
	Save.data["news_seen"] = Tester.version()
	if theme != "":
		Save.data["theme"] = theme
	base_theme = str(Save.data.get("theme", "light"))
	Save.data["settings"] = Save.data.get("settings", {})
	Save.data["settings"]["lang"] = I18n.lang
	Save.save()


# ------------------------------------------------------------ input

func frames(n := 1) -> void:
	for i in n:
		await get_tree().process_frame


func wait(s: float) -> void:
	await get_tree().create_timer(s, true, false, false).timeout


func _push(e: InputEvent) -> void:
	vp.push_input(e, true)


## A finger tap at a viewport point: the emulated mouse event first, then the
## touch, as on a phone.
func tap_at(p: Vector2) -> void:
	var mm := InputEventMouseMotion.new()
	mm.position = p
	mm.global_position = p
	_push(mm)
	for pressed in [true, false]:
		var m := InputEventMouseButton.new()
		m.device = InputEvent.DEVICE_ID_EMULATION
		m.button_index = MOUSE_BUTTON_LEFT
		m.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
		m.pressed = pressed
		m.position = p
		m.global_position = p
		_push(m)
		var t := InputEventScreenTouch.new()
		t.index = 0
		t.pressed = pressed
		t.position = p
		_push(t)
		await frames(1)
	_taps += 1


func centre(c: Control) -> Vector2:
	return c.get_global_transform_with_canvas() * (c.size / 2.0)


## Scrolls a control into view if it sits in a scroll list.
func bring_into_view(c: Control) -> void:
	var p := c.get_parent()
	while p:
		if p is ScrollContainer:
			(p as ScrollContainer).ensure_control_visible(c)
			await frames(2)
			return
		p = p.get_parent()


## True when a finger at the control's centre would really reach it: it is
## on screen and nothing covers it.
func reachable(c: Control) -> bool:
	if not is_instance_valid(c) or not c.is_visible_in_tree():
		return false
	var p := centre(c)
	var r := vp.get_visible_rect()
	if not r.has_point(p):
		return false
	for q in [p + Vector2(3, 2), p]:
		var mm := InputEventMouseMotion.new()
		mm.position = q
		mm.global_position = q
		mm.relative = Vector2(1, 1)
		_push(mm)
	var h := vp.gui_get_hovered_control()
	var ok := h != null and (h == c or c.is_ancestor_of(h))
	if not ok and OS.get_environment("E2E_DEBUG") != "":
		print("  unreachable '", label_of(c), "' at ", p, ", covered by ", h.get_path() if h else "nothing")
	return ok


func tap(c: Control) -> bool:
	if not main.guide.is_ancestor_of(c):
		await dismiss_tip()
	await bring_into_view(c)
	if not reachable(c) and main.guide.busy() and not main.guide.is_ancestor_of(c):
		await dismiss_tip()  # a tip popped up meanwhile
	if not reachable(c):
		return false
	if c is Slider:
		# A slider: tap near its left end and near its right end.
		var s := c as Slider
		var g := s.get_global_transform_with_canvas()
		await tap_at(g * Vector2(s.size.x * 0.15, s.size.y / 2))
		await tap_at(g * Vector2(s.size.x * 0.85, s.size.y / 2))
		return true
	await tap_at(centre(c))
	return true


## A first-time tip sits on top of everything: tap its button, as a player
## would. A tip over a result card is a bug (it hides the card's buttons).
func dismiss_tip() -> void:
	for k in 4:
		if not main.guide.busy():
			return
		if main.overlay.visible and main.play.visible and main.board.locked and main.board.state.remaining == 0:
			known("tip-over-card", false, "a first-time tip covers the result card's buttons")
		var got: Control = null
		for b in main.guide.find_children("*", "BaseButton", true, false):
			if b.is_visible_in_tree() and not _dying(b, main.guide):
				got = b
		if got == null:
			return
		await bring_into_view(got)
		await tap_at(centre(got))
		await frames(2)


## Bugs another branch fixes: reported, but they don't fail the run until
## that fix is on main (then the id moves out of KNOWN and fails for real).
const KNOWN: Array[String] = []
var known_hits := {}


func known(id: String, ok: bool, what: String) -> void:
	if ok:
		return
	if id in KNOWN:
		if not known_hits.has(id):
			print("E2E KNOWN BUG [", _ctx, "] ", what, " (", id, ")")
		known_hits[id] = int(known_hits.get(id, 0)) + 1
	else:
		check(false, what)


# ------------------------------------------------------------ screens

## The layer a finger would touch now, and a short name for it.
func top_layer() -> Array:
	main = get_tree().current_scene
	if main == null or not main.has_method("_show"):
		return [get_tree().root, "none"]
	var rs := main.get_node_or_null("ReplayStudio")
	if rs and rs.visible:
		return [rs, "clip"]
	if main.overlay.visible:
		return [main.overlay, "panel " + _panel_title()]
	if main.settings_screen and is_instance_valid(main.settings_screen):
		var st: SettingsScreen = main.settings_screen
		return [st, "settings " + (st._current if st._current != "" else "list")]
	var on = main.get("online_screen")
	if on and is_instance_valid(on) and on.visible:
		return [on, "online " + _first_text(on)]
	for n in _screen_list():
		if n[0] and is_instance_valid(n[0]) and n[0].is_visible_in_tree():
			return n
	return [main, "none"]


func _screen_list() -> Array:
	var l := [[main.home, "home"], [main.map_screen, "map"], [main.shop, "shop"], [main.play, "play " + main.mode],
		[main.album, "album"], [main.get("modes_screen"), "modes"]]
	var fr = main.free_run
	if fr:
		l.append([fr.screen, "free run setup"])
		l.append([fr.hall.screen if fr.hall else null, "hall"])
		l.append([fr.editor.screen if fr.editor else null, "editor"])
	if main.academy:
		l.append([main.academy.screen, "academy"])
	l.append([League.screen, "league"])
	return l


func _panel_title() -> String:
	for c in main.overlay.find_children("*", "Label", true, false):
		if c.is_visible_in_tree() and c.text.strip_edges() != "":
			return '"%s"' % c.text.left(30)
	return "?"


func _first_text(n: Node) -> String:
	for c in n.find_children("*", "Label", true, false):
		if c.is_visible_in_tree() and c.text.strip_edges() != "":
			return c.text.left(24)
	return ""


func signature() -> String:
	return top_layer()[1]


## Buttons a finger can tap on the top layer (scroll lists included).
func buttons() -> Array:
	var layer: Node = top_layer()[0]
	var out: Array = []
	var r := vp.get_visible_rect()
	for c in layer.find_children("*", "", true, false):
		if not (c is BaseButton or c is Slider):
			continue
		var ctl := c as Control
		if not ctl.is_visible_in_tree() or (c is BaseButton and c.disabled):
			continue
		if ctl.mouse_filter == Control.MOUSE_FILTER_IGNORE or ctl.size.x < 4 or ctl.size.y < 4:
			continue
		if _dying(ctl, layer):
			continue
		if _in_scroll(ctl) or r.has_point(centre(ctl)):
			out.append(ctl)
	return out


## Inside a node that is waiting to be freed (an old card still in the tree
## for the rest of the frame).
func _dying(c: Node, stop: Node) -> bool:
	var p := c
	while p and p != stop:
		if p.is_queued_for_deletion():
			return true
		p = p.get_parent()
	return false


func _in_scroll(c: Node) -> bool:
	var p := c.get_parent()
	while p and p != main:
		if p is ScrollContainer:
			return true
		p = p.get_parent()
	return false


## A name for a button that stays the same when the screen is built again.
func label_of(b: Control) -> String:
	var t := ""
	if b is Button and b.text != "":
		t = b.text
	else:
		for l in b.find_children("*", "Label", true, false):
			if l.text != "":
				t = l.text
				break
	if t == "" and b.tooltip_text != "":
		t = b.tooltip_text
	if t == "":
		t = "<%s>" % b.get_class()
	return t.replace("\n", " ").left(40)


func keyed(list: Array) -> Array:
	var seen := {}
	var out: Array = []
	for b in list:
		var l := label_of(b)
		var k: int = seen.get(l, 0)
		seen[l] = k + 1
		out.append(["%s#%d" % [l, k], b])
	return out


func find_key(key: String) -> Control:
	for e in keyed(buttons()):
		if e[0] == key:
			return e[1]
	return null


## Counts what a player would see on the top layer: text, buttons and drawn
## pictures inside the screen. A blank page has almost nothing.
func content_count(layer: Node) -> int:
	var r := vp.get_visible_rect()
	var n := 0
	for c in layer.find_children("*", "Control", true, false):
		var ctl := c as Control
		if not ctl.is_visible_in_tree() or ctl.size.x < 2 or ctl.size.y < 2:
			continue
		if ctl.modulate.a < 0.05:
			continue
		var g := Rect2(ctl.get_global_transform_with_canvas() * Vector2.ZERO, ctl.size * ctl.get_global_transform_with_canvas().get_scale())
		if not r.intersects(g):
			continue
		if (c is Label and c.text.strip_edges() != "") or c is BaseButton or c is TextureRect or c is BoardView or c is Range:
			n += 1
	return n


func check_screen(what: String) -> void:
	var tl := top_layer()
	var layer: Node = tl[0]
	if tl[1] == "none":
		check(false, "%s: no screen is showing" % what)
		return
	var n := content_count(layer)
	check(n >= 3, "%s: screen '%s' looks blank (%d things on it)" % [what, tl[1], n])
	if layer is SettingsScreen:
		var st: SettingsScreen = layer
		var page = st._page()
		var rows := 0
		if page and is_instance_valid(page) and not page.is_queued_for_deletion():
			for c in page.get_children():
				if not c.is_queued_for_deletion() and c is Control and c.visible:
					rows += 1
		check(rows > 0, "%s: Settings page '%s' is empty (blank screen)" % [what, st._current])
		var stale := 0
		for c in st.get_children():
			if c.is_queued_for_deletion():
				stale += 1
		check(stale == 0 or rows > 0, "%s: Settings content was built into a page being deleted" % what)


## Waits for tweens, timers and celebrations to settle.
func settle(s := 0.45) -> void:
	await wait(s)
	await frames(2)
	main = get_tree().current_scene  # a language change reloads the scene


## Puts the game back on Home with the scratch save, in the starting
## language and theme.
func reset() -> void:
	main = get_tree().current_scene
	Save.data = base_save.duplicate(true)
	if I18n.lang != str(base_save["settings"].get("lang", "en")):
		I18n.set_lang(str(base_save["settings"].get("lang", "en")))
		I18n.reloaded = true
		get_tree().reload_current_scene()
		await frames(4)
		main = get_tree().current_scene
	var sp := main.get_node_or_null("Splash")
	if sp:
		sp.queue_free()
	var rs := main.get_node_or_null("ReplayStudio")
	if rs:
		rs.queue_free()
	if main.settings_screen and is_instance_valid(main.settings_screen):
		main.settings_screen.queue_free()
		main.settings_screen = null
	var on = main.get("online_screen")
	if on and is_instance_valid(on) and on.has_method("back"):
		for i in 4:
			if main.get("online_screen"):
				main.online_screen.back()
				await frames(1)
	if main.welcome:
		main.welcome.close(true)
	Palette.colorblind = bool(base_save["settings"].get("colorblind", false))
	Palette.big_arrows = bool(base_save["settings"].get("big_arrows", false))
	SettingsScreen.apply_saved()
	Layout._update()
	main.pal = Palette.get_theme(base_theme)
	main._apply_theme()
	main.board.locked = false
	main.layout_direction = Control.LAYOUT_DIRECTION_RTL if I18n.is_rtl() else Control.LAYOUT_DIRECTION_LTR
	main._show(main.home)
	main.overlay.visible = false
	for c in main.overlay.get_children():  # no old card left to be found later
		main.overlay.remove_child(c)
		c.queue_free()
	main.guide.clear()
	await settle(0.25)
	if main.welcome:
		main.welcome.close(true)


func at_home() -> bool:
	return signature() == "home"


## Back (phone back button / browser back) until Home. Result cards need a
## choice, so a card with a locked board counts as "needs a tap".
func back_to_home(what: String) -> bool:
	for i in 12:
		await settle(0.2)
		if at_home():
			return true
		var rs := main.get_node_or_null("ReplayStudio")
		if rs:
			rs.close()
			continue
		if main.overlay.visible and main.play.visible:
			# A one-time question or the stand-in ad (age, consent, Finish ad): answer it the
			# quick way, then look again.
			var step := _button_named(["Skip", "No, thanks", "Finish ad"])
			if step:
				await tap(step)
				continue
			if main.board.locked and main.board.state.remaining > 0 and _button_named(["Leave", "Home", "Menu", "Level map"]) == null:
				known("lose-card-no-exit", false, "the '%s' card has no Home or map button, and Back does nothing there" % signature())
				return true
			if main.board.locked and main.board.state.remaining == 0:
				# A result card: Back does nothing by design, so it must have
				# a button that leaves (checked in modes()).
				return true
			# Pause or "Leave this board?": take Home / Leave, as a player would.
			var out := _button_named(["Leave", "Home", "Menu"])
			if out:
				await tap(out)
				continue
		main._go_back()
	check(false, "%s: Back does not lead to Home (stuck on '%s')" % [what, signature()])
	return false


func _button_named(names: Array) -> Control:
	for n in names:
		for b in buttons():
			var l := label_of(b)
			if l == tr(n) or l == n:
				return b
	return null


# ------------------------------------------------------------ explore

## Taps every button on every screen reachable from Home, a few taps deep.
func explore() -> void:
	_seen.clear()
	await _explore_from([], 0)


func _skip(label: String) -> bool:
	# Buttons that leave the app or never end on their own.
	for s in ["Open GitHub", "Privacy policy", "Rate", "Contact", "Delete everything", "Reset all progress", "Erase"]:
		if s in label:
			return true
	return false


func _goto(path: Array) -> bool:
	await reset()
	for k in path:
		var b := find_key(k)
		if b == null or not await tap(b):
			return false
		await settle()
	return true


func _explore_from(path: Array, depth: int) -> void:
	if not await _goto(path):
		check(false, "explore: could not replay %s" % [path])
		return
	var sig := signature()
	if _seen.has(sig) and depth > 0:
		return
	_seen[sig] = true
	var keys: Array = []
	for e in keyed(buttons()):
		keys.append(e[0])
	_screens[sig] = keys.size()
	var next: Array = []
	for k in keys:
		if _skip(k):
			continue
		_ctx = "explore: " + " > ".join(path + [k])
		if not await _goto(path):
			continue
		var b := find_key(k)
		if b == null:
			check(false, "button '%s' vanished from %s" % [k, sig])
			continue
		var tapped := await tap(b)
		if not tapped:
			continue  # covered or off screen: a finger can't reach it either
		await settle()
		check_errors("tap")
		check_screen("after tap")
		var now := signature()
		if now != sig and not _seen.has(now) and depth + 1 < max_depth:
			next.append(path + [k])
		await back_to_home("back")
		check_errors("back")
	for p in next:
		await _explore_from(p, depth + 1)


# ------------------------------------------------------------ settings

## Every Settings section, every row, option, swatch and slider.
func settings_all() -> void:
	for sec in SettingsScreen.SECTIONS:
		var id: String = sec[0]
		_ctx = "settings %s: open" % id
		await reset()
		main._open_settings(id)
		await settle()
		check_errors("open")
		check_screen("open")
		_screens["settings " + id] = 0
		var keys: Array = []
		for e in keyed(buttons()):
			keys.append(e[0])
		_screens["settings " + id] = keys.size()
		for k in keys:
			if _skip(k):
				continue
			_ctx = "settings %s: %s" % [id, k]
			await reset()
			main._open_settings(id)
			await settle(0.3)
			var b := find_key(k)
			if b == null:
				check(false, "row vanished")
				continue
			if not await tap(b):
				continue
			await settle(0.5)
			check_errors("tap")
			check_screen("after tap")
			# A second tap on toggles puts them back and must work too.
			if is_instance_valid(b) and b is BaseButton and b.toggle_mode and reachable(b):
				await tap(b)
				await settle(0.3)
				check_errors("second tap")
				check_screen("after second tap")
			await back_to_home("back")
			check_errors("back")
	await _settings_themes()
	await _settings_search()
	await _settings_language()


## Every theme swatch, picked from the Display page, at least twice in a row
## (picking a theme rebuilds the page under the finger).
func _settings_themes() -> void:
	for key in Palette.THEMES:
		_ctx = "settings themes: " + str(key)
		await reset()
		Save.data["coins"] = 99999
		main._open_settings("display")
		await settle(0.3)
		var st: SettingsScreen = main.settings_screen
		var sw := _swatch_for(st, str(key))
		if not check(sw != null, "no swatch for theme %s" % key):
			continue
		await tap(sw)
		await settle(0.5)
		check_errors("pick")
		check_screen("after picking")
		check(str(Save.data.get("theme", "")) == str(key), "theme %s not saved (got %s)" % [key, Save.data.get("theme")])
		check(main.settings_screen != null and is_instance_valid(main.settings_screen), "Settings closed after picking a theme")
		# Pick another one straight after, on the rebuilt page.
		var other := "dark" if str(key) != "dark" else "light"
		st = main.settings_screen
		if st:
			var sw2 := _swatch_for(st, other)
			if sw2:
				await tap(sw2)
				await settle(0.5)
				check_errors("pick again")
				check_screen("after picking again")
		# Every other screen must still draw in this theme.
		main.pal = Palette.get_theme(str(key))
		main._apply_theme()
		for s in ["_refresh_home", "_open_map", "_open_shop", "_open_album"]:
			if main.settings_screen:
				main.settings_screen.close()
			if s == "_refresh_home":
				main._show(main.home)
			else:
				main.call(s)
			await settle(0.2)
			check_errors("screen in theme")
			check_screen("screen in theme")


func _swatch_for(st: SettingsScreen, key: String) -> Control:
	if st == null or not is_instance_valid(st):
		return null
	var title := tr(str(Palette.THEMES[key]["title"]))
	for b in st.find_children("*", "BaseButton", true, false):
		if b.is_queued_for_deletion() or not b.is_visible_in_tree():
			continue
		var p = b.get_parent()
		if not (p is HFlowContainer):
			continue
		if label_of(b) == title or str(b.tooltip_text) == title or b.get_meta("theme", "") == key:
			return b
	# Swatches in order of Palette.THEMES.
	var i := Palette.THEMES.keys().find(key)
	var flow: Array = []
	for b in st.find_children("*", "BaseButton", true, false):
		if not b.is_queued_for_deletion() and b.is_visible_in_tree() and b.get_parent() is HFlowContainer:
			flow.append(b)
	return flow[i] if i >= 0 and i < flow.size() else null


func _settings_search() -> void:
	_ctx = "settings search: "
	await reset()
	main._open_settings()
	await settle(0.3)
	var st: SettingsScreen = main.settings_screen
	for q in ["theme", "music", "language", "zzzz", ""]:
		_ctx = "settings search: " + q
		st._set_query(q)
		await settle(0.2)
		check_errors("search")
		if q != "zzzz":
			check_screen("search")
	# Jump from a result to its row.
	st._set_query("theme")
	await settle(0.2)
	var res := buttons()
	for b in res:
		if "Theme" in label_of(b):
			await tap(b)
			await settle(0.4)
			check_errors("jump")
			check_screen("jump to result")
			break


## Both languages through the Language page (the game reloads), and back.
func _settings_language() -> void:
	for e in I18n.LANGS:
		var code: String = e[0]
		_ctx = "settings language: " + code
		await reset()
		main._open_settings("language")
		await settle(0.3)
		var hit: Control = null
		for b in buttons():
			if label_of(b).begins_with(str(e[1])):
				hit = b
		if not check(hit != null, "no row for %s" % code):
			continue
		await tap(hit)
		await frames(6)
		await settle(0.5)
		main = get_tree().current_scene
		check_errors("switch")
		check(I18n.lang == code, "language is %s, wanted %s" % [I18n.lang, code])
		check_screen("after switching")
		# Explore Home and Settings in this language: no errors, nothing blank.
		for id in ["", "display", "audio", "gameplay"]:
			if main.settings_screen:
				main.settings_screen.close()
			main._open_settings(id)
			await settle(0.3)
			check_errors("settings in " + code)
			check_screen("settings %s in %s" % [id, code])
		if main.settings_screen:
			main.settings_screen.close()
		main._show(main.home)
		await settle(0.3)
		check_screen("home in " + code)
		Save.data["settings"]["lang"] = base_save["settings"]["lang"]


# ------------------------------------------------------------ modes

## Plays a board to the end in every mode and taps each result-card button.
func modes() -> void:
	var starts := {
		"level": func(): main._start_level(12),
		"picture level": func(): main._start_level(_picture_level()),
		"hard level": func(): main._start_level(_peak_level()),
		"daily": func(): main._start_daily(),
		"challenge": func(): main._start_challenge(424242),
		"zen": func(): main._start_zen(),
		"last level": func(): main._start_level(mini(LevelSource.count(), LevelSource.MAIN_LEVELS)),
	}
	for m in starts:
		await _mode_result(m, starts[m])
	await _training()
	await _free_run()
	await _lose_card()
	await _pause_menu()


func _picture_level() -> int:
	for n in range(1, 60):
		if str(LevelSource.get_level(n).get("shape", "rect")) != "rect":
			return n
	return 2


func _peak_level() -> int:
	for n in range(1, mini(LevelSource.count(), LevelSource.MAIN_LEVELS) + 1):
		if str(LevelSource.get_level(n).get("peak", "")) != "":
			return n
	return 40


## Clears the board through real taps on the hinted arrows.
func play_out() -> bool:
	var b: BoardView = main.board
	var s: PuzzleState = b.state
	var guard := 0
	while s.remaining > 0 and guard < 600:
		guard += 1
		var h := s.best_hint()
		if h < 0:
			return false
		var p := _arrow_point(b, h)
		var before := s.remaining
		if p != Vector2.INF and vp.get_visible_rect().has_point(p):
			await tap_at(p)
		if s.remaining == before and not s.removed[h]:
			b.anims.erase(h)
			b._tap(h)  # off screen on a zoomed board: tap it directly
		if guard % 6 == 0:
			await frames(1)
	return s.remaining == 0


func _arrow_point(b: BoardView, i: int) -> Vector2:
	var cells: Array = b.state.arrows[i].get("cells", [])
	if cells.is_empty():
		return Vector2.INF
	return b.get_global_transform_with_canvas() * b._center(Vector2(cells[-1]))


## Waits for the result card (celebration included).
func wait_card(max_s := 12.0) -> bool:
	var t := 0.0
	while t < max_s:
		await wait(0.25)
		t += 0.25
		if main.overlay.visible and buttons().size() > 0:
			await settle(0.6)
			return true
		# A celebration screen with a skip / continue tap.
		var cel := main.get_node_or_null("Celebration")
		if cel and t > 3.0:
			await tap_at(vp.get_visible_rect().size / 2)
	return false


func _mode_result(m: String, start: Callable) -> void:
	_ctx = "result %s: play" % m
	await reset()
	start.call()
	await settle(0.4)
	check_errors("start")
	check_screen("board")
	var won := await play_out()
	check(won, "board could not be cleared")
	if not await wait_card():
		check(false, "no result card after clearing (stuck)")
		check(await _escape(), "no way out after clearing")
		return
	check_errors("card")
	var keys: Array = []
	for e in keyed(buttons()):
		keys.append(e[0])
	_screens["result " + m] = keys.size()
	check(keys.size() > 0, "result card has no buttons")
	for k in keys:
		_ctx = "result %s: %s" % [m, k]
		await reset()
		start.call()
		await settle(0.3)
		await play_out()
		if not await wait_card():
			check(false, "result card did not come back")
			continue
		var before := signature()
		var b := find_key(k)
		if not check(b != null, "button gone"):
			continue
		var was_on: bool = b is BaseButton and b.toggle_mode and b.button_pressed
		if not check(await tap(b), "button can't be tapped (covered or off screen)"):
			continue
		await settle(0.7)
		check_errors("tap")
		check_screen("after tap")
		var after := signature()
		# Every button does something: leaves the card, opens another, or
		# shows a toast (copy). A card that stays the same is stuck.
		var toast_on: bool = main.toast.modulate.a > 0.1
		# A tick box only flips: it counts as working when its state changed.
		var flipped: bool = is_instance_valid(b) and b is BaseButton and b.toggle_mode and b.button_pressed != was_on
		check(after != before or toast_on or flipped or k.begins_with("Share") or k.begins_with("Copy"),
			"tapping does nothing (still '%s')" % after)
		await back_to_home("leave")
		if main.overlay.visible and main.board.locked:
			check(await _escape(), "card has no button that leaves")
		check_errors("leave")


## From a result card, a button that leads off the card must exist.
func _escape() -> bool:
	for e in keyed(buttons()):
		var l: String = e[0]
		for w in ["Menu", "Home", "Level map", "Next", "Close", "Continue", "Done", "Back"]:
			if l.begins_with(tr(w)) or l.begins_with(w):
				await tap(e[1])
				await settle(0.6)
				return await back_to_home("escape")
	return false


func _training() -> void:
	_ctx = "training: play"
	await reset()
	main._start_training(0)
	await settle(0.4)
	check_errors("start")
	for step in 4:
		if not main.play.visible or main.mode != "training":
			break
		await play_out()
		var card := await wait_card(8.0)
		check_errors("step %d" % step)
		if main.overlay.visible:
			var bs := buttons()
			check(card and bs.size() > 0, "training card with no button")
			if bs.size() > 0:
				await tap(bs[0])
				await settle(0.6)
	check_errors("end")
	check_screen("after training")
	await back_to_home("training back")


func _free_run() -> void:
	var fr = main.free_run
	for kind in ["finite", "infinite"]:
		_ctx = "free run %s: setup" % kind
		await reset()
		fr.open()
		await settle(0.4)
		check_errors("open")
		check_screen("setup")
		_screens["free run setup"] = buttons().size()
		# Pick the kind, then Start.
		for b in buttons():
			var l := label_of(b).to_lower()
			if (kind == "infinite" and "infinite" in l) or (kind == "finite" and "finite" in l and not "infinite" in l):
				await tap(b)
				await settle(0.2)
				break
		var started := false
		for b in buttons():
			var l := label_of(b)
			if l.begins_with(tr("Start")) or l.begins_with("Start") or l.begins_with(tr("Play")):
				await tap(b)
				started = true
				break
		await settle(0.6)
		check(started, "no Start button on the free run setup")
		check_errors("start")
		if not main.play.visible:
			check(false, "free run did not start a board")
			continue
		_ctx = "free run %s: play" % kind
		if kind == "finite":
			check(await play_out(), "board could not be cleared")
		else:
			# Infinite: every cleared arrow brings a new one. Clear 30, then
			# tap Finish. A board with no free arrow left strands the player.
			var stranded := false
			for k in 30:
				var h: int = main.board.state.best_hint()
				if h < 0:
					stranded = true
					break
				main.board.anims.erase(h)
				main.board._tap(h)
				if k % 5 == 0:
					await settle(0.2)
			known("infinite-stranded", not stranded, "infinite run left no arrow that can leave")
			await settle(0.3)
			var fin: Control = fr.finish_btn
			check(fin != null and fin.is_visible_in_tree(), "no Finish button in an infinite run")
			if fin:
				check(await tap(fin), "Finish can't be tapped")
		var card := await wait_card(8.0)
		check(card, "no end card after the run (stuck)")
		check_errors("end")
		check_screen("end")
		if card:
			var keys: Array = []
			for e in keyed(buttons()):
				keys.append(e[0])
			_screens["free run %s end" % kind] = keys.size()
			check(keys.size() > 0, "end card has no buttons")
			# Each end-card button, from a fresh run.
			for key in keys:
				_ctx = "free run %s: end > %s" % [kind, key]
				await reset()
				fr.open()
				await settle(0.3)
				for b in buttons():
					var l := label_of(b).to_lower()
					if (kind == "infinite" and "infinite" in l) or (kind == "finite" and "finite" in l and not "infinite" in l):
						await tap(b)
						await settle(0.2)
						break
				for b in buttons():
					var l := label_of(b)
					if l.begins_with(tr("Start")) or l.begins_with("Start") or l.begins_with(tr("Play")):
						await tap(b)
						break
				await settle(0.5)
				if kind == "finite":
					await play_out()
				else:
					for k in 5:
						var h: int = main.board.state.best_hint()
						if h >= 0:
							main.board._tap(h)
					await settle(0.3)
					if fr.finish_btn:
						await tap(fr.finish_btn)
				if not await wait_card(8.0):
					check(false, "end card did not come back")
					continue
				var bb := find_key(key)
				if not check(bb != null, "button gone"):
					continue
				check(await tap(bb), "button can't be tapped")
				await settle(0.6)
				check_errors("tap")
				check_screen("after tap")
				await back_to_home("leave")
				if main.overlay.visible and main.board.locked:
					check(await _escape(), "end card has no button that leaves")
				check_errors("leave")


## Running out of hearts: every button on the lose card.
func _lose_card() -> void:
	for lvl in [12, _peak_level()]:
		_ctx = "lose card L%d: lose" % lvl
		await reset()
		main._start_level(lvl)
		await settle(0.3)
		if not await _lose():
			check(false, "could not run out of hearts")
			continue
		var keys: Array = []
		for e in keyed(buttons()):
			keys.append(e[0])
		_screens["lose L%d" % lvl] = keys.size()
		for k in keys:
			_ctx = "lose card L%d: %s" % [lvl, k]
			await reset()
			main._start_level(lvl)
			await settle(0.3)
			if not await _lose():
				continue
			var b := find_key(k)
			if not check(b != null, "button gone"):
				continue
			check(await tap(b), "button can't be tapped")
			await settle(0.6)
			check_errors("tap")
			check_screen("after tap")
			# Finish an ad placeholder if one opened.
			for e in keyed(buttons()):
				if e[0].begins_with(tr("Finish ad")):
					await tap(e[1])
					await settle(0.4)
			check(not (main.overlay.visible and main.board.locked and signature() == "panel " + '"%s"' % tr("Out of hearts").left(30)) or k.begins_with(tr("Get coins")),
				"still on the lose card after tapping")
			await back_to_home("leave")
			if main.overlay.visible and main.board.locked:
				main._show(main.home)
			check_errors("leave")


func _lose() -> bool:
	var s: PuzzleState = main.board.state
	var used := {}
	for k in 12:
		if main.overlay.visible:
			break
		await dismiss_tip()
		var hit := -1
		for i in s.arrows.size():
			if not used.has(i) and not s.removed[i] and not s.is_free(i) and not s.is_locked(i):
				hit = i
				break
		if hit < 0:
			return false
		used[hit] = true  # the same blocked arrow again costs no heart
		var p := _arrow_point(main.board, hit)
		if p != Vector2.INF and vp.get_visible_rect().has_point(p):
			await tap_at(p)
		else:
			main.board._tap(hit)
		await settle(0.5)
	await settle(0.8)
	return main.overlay.visible


func _pause_menu() -> void:
	for m in ["level", "zen", "daily"]:
		_ctx = "pause %s: open" % m
		await reset()
		match m:
			"level": main._start_level(15)
			"zen": main._start_zen()
			"daily": main._start_daily()
		await settle(0.3)
		var s: PuzzleState = main.board.state
		var h := s.best_hint()
		if h >= 0:
			main.board._tap(h)  # something at stake, so leaving asks first
		await settle(0.3)
		await dismiss_tip()
		main._go_back()
		await settle(0.3)
		check(main.overlay.visible, "Back on a board does not pause")
		var keys: Array = []
		for e in keyed(buttons()):
			keys.append(e[0])
		_screens["pause " + m] = keys.size()
		for k in keys:
			_ctx = "pause %s: %s" % [m, k]
			await reset()
			match m:
				"level": main._start_level(15)
				"zen": main._start_zen()
				"daily": main._start_daily()
			await settle(0.3)
			h = main.board.state.best_hint()
			if h >= 0:
				main.board._tap(h)
			await settle(0.3)
			await dismiss_tip()
			main._go_back()
			await settle(0.3)
			var b := find_key(k)
			if b == null or not await tap(b):
				continue
			await settle(0.5)
			check_errors("tap")
			check_screen("after tap")
			# "Leave this board?" confirmations: take the leaving option.
			await back_to_home("leave")
			check_errors("leave")


# ------------------------------------------------------------ sizes

## Main screens and Settings at phone, landscape, foldable, tablet and TV
## sizes, in every free theme: nothing blank, no errors.
func sizes() -> void:
	var start_size := get_window().size
	for sz in [Vector2i(720, 1280), Vector2i(1280, 720), Vector2i(2208, 1840), Vector2i(1600, 2560), Vector2i(1920, 1080), Vector2i(540, 1200)]:
		get_window().size = sz
		await frames(3)
		for th in ["light", "dark", "contrast"]:
			if not Palette.THEMES.has(th):
				continue
			_ctx = "sizes %dx%d %s: " % [sz.x, sz.y, th]
			base_theme = th
			await reset()
			for s in ["home", "map", "shop", "album"]:
				match s:
					"home": main._show(main.home)
					"map": main._open_map()
					"shop": main._open_shop()
					"album": main._open_album()
				await settle(0.2)
				check_errors(s)
				check_screen(s)
			for id in ["", "display", "audio", "controls", "about"]:
				if main.settings_screen:
					main.settings_screen.close()
				main._show(main.home)
				main._open_settings(id)
				await settle(0.3)
				check_errors("settings " + id)
				check_screen("settings " + id)
				var sw := _swatch_for(main.settings_screen, "light") if id == "display" else null
				if sw:
					await tap(sw)
					await settle(0.4)
					check_errors("pick light")
					check_screen("settings after picking light")
			if main.settings_screen:
				main.settings_screen.close()
			main._start_level(20)
			await settle(0.3)
			check_screen("play")
			check_errors("play")
	base_theme = str(base_save.get("theme", "light"))
	get_window().size = start_size
	await frames(3)
