class_name AudioPanel
## Audio settings: every sound control in one place, plus test buttons and a
## live diagnostics line, so a player can check and fix sound themselves.
## Built into any VBoxContainer with AudioPanel.fill(box): the Settings screen
## (or the old Settings popup) decides where it shows.

const FONT := 26


static func fill(box: VBoxContainer) -> void:
	box.add_theme_constant_override("separation", 10)
	box.add_child(_heading(TranslationServer.translate("Volume")))
	box.add_child(_slider_row(TranslationServer.translate("All sound"), "master_volume"))
	box.add_child(_slider_row(TranslationServer.translate("Music"), "music_volume"))
	box.add_child(_slider_row(TranslationServer.translate("Sounds"), "sound_volume"))

	box.add_child(_heading(TranslationServer.translate("On and off")))
	box.add_child(_toggle(TranslationServer.translate("Mute everything"), "muted"))
	box.add_child(_toggle(TranslationServer.translate("Music on"), "music_on"))
	box.add_child(_toggle(TranslationServer.translate("Sound effects on"), "enabled"))

	box.add_child(_heading(TranslationServer.translate("Music")))
	box.add_child(_mood_picker())

	box.add_child(_heading(TranslationServer.translate("Vibration")))
	box.add_child(_toggle(TranslationServer.translate("Vibration"), "haptics"))
	box.add_child(_slider_row(TranslationServer.translate("Strength"), "haptic_strength"))

	box.add_child(_heading(TranslationServer.translate("Check")))
	var diag := Label.new()
	diag.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	diag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	diag.add_theme_font_size_override("font_size", 20)
	diag.modulate.a = 0.8
	diag.text = Sfx.diagnostics()
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.add_child(_button(TranslationServer.translate("Test sound"), "sound", func(): Sfx.test_sound()))
	row.add_child(_button(TranslationServer.translate("Test music"), "music", func(): Sfx.test_music()))
	row.add_child(_button(TranslationServer.translate("Test vibration"), "", func():
		if not Sfx.haptics:
			Sfx.haptics = true
		Sfx.buzz_win()))
	box.add_child(row)
	var fix := _button(TranslationServer.translate("Fix audio"), "", func():
		Sfx.fix_audio()
		diag.text = Sfx.diagnostics())
	fix.size_flags_horizontal = Control.SIZE_FILL
	box.add_child(fix)
	box.add_child(diag)
	# Keep the diagnostics line live while the panel is open.
	var t := Timer.new()
	t.wait_time = 0.5
	t.autostart = true
	t.timeout.connect(func(): diag.text = Sfx.diagnostics())
	box.add_child(t)


static func _heading(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 22)
	l.modulate.a = 0.65
	return l


static func _button(text: String, _icon: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 22)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.custom_minimum_size.y = 56
	b.pressed.connect(cb)
	return b


static func _toggle(text: String, prop: String) -> CheckButton:
	var cb := CheckButton.new()
	cb.text = text
	cb.add_theme_font_size_override("font_size", FONT)
	cb.focus_mode = Control.FOCUS_NONE
	cb.button_pressed = bool(Sfx.get(prop))
	cb.toggled.connect(func(on: bool):
		Sfx.set(prop, on)
		if prop == "haptics" and on:
			Sfx.buzz(20, 0.5)
		elif prop != "muted" or not on:
			Sfx.play("click", 1.0, -6.0))
	return cb


static func _slider_row(title: String, prop: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var l := Label.new()
	l.text = title
	l.add_theme_font_size_override("font_size", FONT)
	l.custom_minimum_size.x = 150
	row.add_child(l)
	var sl := HSlider.new()
	sl.min_value = 0
	sl.max_value = 100
	sl.step = 5
	sl.value = float(Sfx.get(prop)) * 100.0
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sl.custom_minimum_size = Vector2(200, 48)
	sl.focus_mode = Control.FOCUS_NONE
	var track := StyleBoxFlat.new()
	track.bg_color = Color(0.5, 0.5, 0.5, 0.3)
	track.set_corner_radius_all(8)
	track.content_margin_top = 8
	track.content_margin_bottom = 8
	sl.add_theme_stylebox_override("slider", track)
	var fill := track.duplicate()
	fill.bg_color = UiKit.CORAL
	sl.add_theme_stylebox_override("grabber_area", fill)
	sl.add_theme_stylebox_override("grabber_area_highlight", fill)
	row.add_child(sl)
	var pct := Label.new()
	pct.add_theme_font_size_override("font_size", 22)
	pct.custom_minimum_size.x = 70
	row.add_child(pct)
	var upd := func(v: float):
		pct.text = TranslationServer.translate("Off") if v <= 0 else "%d%%" % int(v)
	upd.call(sl.value)
	sl.value_changed.connect(func(v: float):
		Sfx.set(prop, v / 100.0)
		upd.call(v)
		if prop == "music_volume" and v > 0 and not Sfx.music_on:
			Sfx.music_on = true)
	sl.drag_ended.connect(func(_c):
		if prop == "sound_volume" or prop == "master_volume":
			Sfx.play("pop")
		elif prop == "haptic_strength":
			Sfx.buzz(40, 0.6))
	return row


## Auto (each album's own music) or one fixed mood.
static func _mood_picker() -> Control:
	var opt := OptionButton.new()
	opt.focus_mode = Control.FOCUS_NONE
	opt.add_theme_font_size_override("font_size", FONT)
	opt.get_popup().add_theme_font_size_override("font_size", FONT)
	opt.add_item(TranslationServer.translate("Auto: each album's own music"), 0)
	for i in Sfx.MOODS.size():
		opt.add_item(TranslationServer.translate(Sfx.MOODS[i]["name"]), i + 1)
	opt.selected = Sfx.music_pick + 1
	opt.item_selected.connect(func(idx: int):
		Sfx.music_pick = idx - 1
		if not Sfx.music_on:
			Sfx.music_on = true)
	return opt
