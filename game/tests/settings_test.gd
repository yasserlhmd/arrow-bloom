extends Node
## Every Settings control, end to end:
##   godot --headless --path game -- --settings-test
## For each mix of theme (light, dark), language (English, Arabic) and screen
## (phone, wide): open every section, press every button, flip every switch
## twice, try every choice and slider, pick every free theme, and after each
## step check that the screen still shows its list and page (the blank page
## after picking a theme, Dec 2026, is the bug this guards against).

var failures := 0
var steps := 0
var main


func check(ok: bool, what: String) -> void:
	steps += 1
	if not ok:
		failures += 1
		print("FAIL ", what)


func run(m) -> void:
	main = m
	await get_tree().process_frame
	await get_tree().process_frame
	var saved: Dictionary = Save.data.duplicate(true)
	Save.data["coins"] = 50   # too few for a paid theme: that path shows a toast
	for theme in ["light", "dark"]:
		for lang in ["en", "ar"]:
			for screen in ["phone", "wide"]:
				await _config(theme, lang, screen)
	await _regressions()
	Save.data = saved
	Save.save()
	print("SETTINGS steps=%d failures=%d" % [steps, failures])
	get_tree().quit(1 if failures else 0)


func _config(theme: String, lang: String, screen: String) -> void:
	var tag := "%s/%s/%s" % [theme, lang, screen]
	main._pick_theme(theme)
	I18n.set_lang(lang)
	main.layout_direction = Control.LAYOUT_DIRECTION_RTL if I18n.is_rtl() else Control.LAYOUT_DIRECTION_LTR
	Layout.size = Vector2(720, 1280) if screen == "phone" else Vector2(1600, 1000)
	Layout.wide = screen == "wide"
	main._open_settings()
	await _frames(3)
	var ss: SettingsScreen = main.settings_screen
	check(ss != null and is_instance_valid(ss), tag + " settings opens")
	if not ss:
		return
	check(ss._two_pane == (screen == "wide"), tag + " two-pane only on wide")
	check(_renders(tag + " list"), tag + " list renders")
	for s in SettingsScreen.SECTIONS:
		await _section(s[0], tag)
	# Search: something found, nothing found, then Back clears it.
	ss = main.settings_screen
	ss._set_query(tr("Theme"))
	await _frames(2)
	check(_list_box().get_child_count() > 0, tag + " search finds Theme")
	ss._set_query("zzqqxx")
	await _frames(2)
	check(_list_box().get_child_count() > 0, tag + " search shows 'nothing matches'")
	ss.back()
	await _frames(2)
	check(ss._query == "", tag + " Back clears the search")
	# Back walks out.
	for i in 3:
		if main.settings_screen:
			main.settings_screen.back()
			await _frames(1)
	check(main.settings_screen == null, tag + " Back closes Settings")
	I18n.set_lang("en")
	main.layout_direction = Control.LAYOUT_DIRECTION_LTR


## Opens one section and works every control on it.
func _section(id: String, tag: String) -> void:
	var where := "%s %s" % [tag, id]
	_ensure_open(id)
	await _frames(2)
	check(_renders(where), where + " renders")
	var i := 0
	while true:
		_ensure_open(id)
		var ctrls := _controls()
		if i >= ctrls.size():
			break
		var c: Control = ctrls[i]
		var label := _name(c)
		i += 1
		if c.has_meta("test_skip"):
			continue
		await _use(c)
		main.overlay.visible = false
		await _frames(2)
		_ensure_open(id)
		await _frames(1)
		check(_renders(where + " after " + label), where + " still renders after '" + label + "'")
	if i > 200:
		check(false, where + " runaway control loop")


func _use(c: Control) -> void:
	if c is HSlider:
		var v: float = c.value
		c.value = 0
		c.value = c.max_value
		c.value = v
		c.drag_ended.emit(true)
	elif c is Button and c.toggle_mode:
		if c.disabled:
			return
		var was: bool = c.button_pressed
		c.button_pressed = not was
		await _frames(1)
		if is_instance_valid(c):
			c.button_pressed = was
	elif c is Button:
		if c.disabled:
			return
		if c.name == "Hold":
			# A short hold does nothing; a 2 s hold asks to confirm.
			c.button_down.emit()
			main.settings_screen._process(0.5)
			c.button_up.emit()
			main.settings_screen._process(0.1)
			check(not main.overlay.visible, "short hold does not reset")
			c.button_down.emit()
			main.settings_screen._process(1.0)
			main.settings_screen._process(1.1)
			c.button_up.emit()
			check(main.overlay.visible, "hold to reset asks to confirm")
			return
		c.pressed.emit()


## Every control a player can work on the open page (not the side list).
func _controls() -> Array:
	var ss: SettingsScreen = main.settings_screen
	var out := []
	for n in ss._page().find_children("*", "", true, false):
		if not (n is Button or n is HSlider) or not n.is_visible_in_tree():
			continue
		if n is Button and n.get_parent() is ScrollContainer:
			continue
		out.append(n)
	return out


func _name(c: Control) -> String:
	if c is Button and c.text != "":
		return c.text
	for l in c.find_children("*", "Label", true, false):
		if l.text != "":
			return l.text
	return c.get_class()


## Settings may have closed (Academy, training) or a panel changed screens:
## bring it back on the same section.
func _ensure_open(id: String) -> void:
	if not main.settings_screen or not is_instance_valid(main.settings_screen):
		main._show(main.home)
		main._open_settings(id)
	elif main.settings_screen._current != id or main.settings_screen._query != "":
		main.settings_screen._open_section(id)


func _list_box() -> Control:
	return main.settings_screen._list()


## The screen shows its header, its list (wide) and a filled page.
func _renders(_what: String) -> bool:
	var ss: SettingsScreen = main.settings_screen
	if not ss or not is_instance_valid(ss) or not ss.is_inside_tree():
		return false
	var page: Control = ss._page()
	if not page or not page.is_inside_tree() or page.is_queued_for_deletion():
		return false
	var live := 0
	for c in page.get_children():
		if not c.is_queued_for_deletion():
			live += 1
	if live < 1:
		return false
	if ss._two_pane:
		var lst: Control = ss._list()
		if not lst or not lst.is_inside_tree():
			return false
		var lc := 0
		for c in lst.get_children():
			if not c.is_queued_for_deletion():
				lc += 1
		if lc < 1:
			return false
	return true


## The exact steps from bug reports.
func _regressions() -> void:
	# Picking the Light theme from Display left a blank page (header + search only).
	for screen in ["phone", "wide"]:
		Layout.size = Vector2(720, 1280) if screen == "phone" else Vector2(1600, 1000)
		main._pick_theme("dark")
		main._open_settings("display")
		await _frames(2)
		var ss: SettingsScreen = main.settings_screen
		var light: Button = null
		for b in ss._page().find_children("*", "Button", true, false):
			for l in b.find_children("*", "Label", true, false):
				if l.text == tr("Light"):
					light = b
		check(light != null, screen + " light swatch found")
		if light:
			light.pressed.emit()
			await _frames(3)
			check(Save.data.get("theme") == "light", screen + " light theme picked")
			check(_renders("light"), screen + " page not blank after picking Light")
			if main.settings_screen:
				check(main.settings_screen._current == "display" or not main.settings_screen._two_pane and main.settings_screen._current == "display", screen + " stays on Display")
		# Larger text from Settings re-lays out without blanking.
		if main.settings_screen:
			Layout.set_text_size(2)
			Layout.changed.emit()
			await _frames(2)
			check(_renders("text"), screen + " renders after Larger text")
			Layout.set_text_size(0)
			main.settings_screen._reset_settings()
			await _frames(2)
			check(_renders("reset"), screen + " renders after Reset settings")
			main.settings_screen.close()
	# Settings opened from the pause menu returns to the level.
	main._start_level(3)
	main._pause()
	main._open_settings()
	await _frames(1)
	check(main.settings_screen != null and not main.overlay.visible, "settings opens from pause")
	main.settings_screen.close()
	check(main.play.visible, "back in the level after Settings")


func _frames(n: int) -> void:
	for k in n:
		await get_tree().process_frame
