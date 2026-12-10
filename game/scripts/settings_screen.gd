class_name SettingsScreen
extends Control
## The Settings screen: every option in one organised place.
##
## Phones: a list of sections (icon, name, a one-line summary of what is set);
## tap one to open its page, Back returns to the list, Back again closes.
## Wide screens (open foldables, tablets, monitors, TVs): the list stays on the
## left and the open section fills the right.
## Search finds any option by name and jumps to it.
## Controls take effect at once, and "Try it here" boards let the player feel
## gesture and display changes before going back to a level.
##
## Other parts of the game can put their own controls inside a section:
##   SettingsScreen.provide("audio", func(box: VBoxContainer) -> void: ...)
## Ids used today: "audio" (audio panel), "profile" (Account section),
## "drops" (Gameplay section; the switch itself is Drops.enabled()).
## Every option is saved in Save.data["settings"]; read one anywhere with
## SettingsScreen.pref("key", default).

const SECTIONS := [
	# id, title, icon, colour, group
	["audio", "Audio", "sound", "#FF7A3D", 0],
	["gameplay", "Gameplay", "gamepad", "#22A06B", 0],
	["display", "Display", "palette", "#8B5CF6", 0],
	["controls", "Controls", "hand", "#0EA5E9", 0],
	["language", "Language", "globe", "#14B8A6", 0],
	["notify", "Notifications and Inbox", "bell", "#F59E0B", 1],
	["account", "Account and profile", "person", "#EC4899", 1],
	["privacy", "Privacy", "shield", "#2563EB", 1],
	["help", "Help", "question", "#6366F1", 2],
	["about", "About", "info", "#64748B", 2],
	["danger", "Danger zone", "danger", "#E5484D", 3],
]
const PEEK_DELAYS := [0.3, 0.45, 0.7]
const SLOP_SCALES := [0.75, 1.0, 1.5]
const WIDE_MIN := 1000.0      # units of width for the two-pane layout
const SIDEBAR_W := 400.0
const REPO_URL := "https://github.com/yasserlhmd/arrow-bloom"

static var _providers := {}

var main: Node
var _current := ""            # open section ("" = the list on phones)
var _two_pane := false
var _query := ""
var _index: Array = []        # search entries: [section, title, sub]
var _indexing := false
var _sec_building := ""
var _rows := {}               # title -> row on the open page (to jump to)
var _bg: ColorRect
var _col: VBoxContainer
var _title: Label
var _back_ic: Control
var _body: Control
var _search_box: Control
var _search_label: Label
var _search_edit: LineEdit
var _web_search := false
var _try_board: BoardView
var _hold_t := -1.0
var _holding := false
var _hold_btn: Button
var _hold_fill: ColorRect


## Lets another part of the game fill (part of) a section with its own controls.
static func provide(id: String, fill: Callable) -> void:
	_providers[id] = fill


static func pref(key: String, default = null):
	return Save.data.get("settings", {}).get(key, default)


static func set_pref(key: String, value) -> void:
	var st: Dictionary = Save.data.get("settings", {})
	st[key] = value
	Save.data["settings"] = st
	Save.save()


## Applies the options that live outside any one screen. Called at start-up.
static func apply_saved() -> void:
	Engine.max_fps = 30 if bool(pref("battery_saver", false)) else 0
	BoardView.peek_on = bool(pref("peek", true))
	BoardView.peek_hold = PEEK_DELAYS[clampi(int(pref("peek_delay", 1)), 0, 2)]
	BoardView.double_tap_zoom = bool(pref("dbl_zoom", true))
	BoardView.slop_scale = SLOP_SCALES[clampi(int(pref("tap_slop", 1)), 0, 2)]


## A class another thread adds (Profile, Privacy, AudioPanel) or null, so this
## screen works before and after those land.
static func _global(cls: String):
	for c in ProjectSettings.get_global_class_list():
		if c["class"] == cls:
			return load(c["path"])
	return null


static func open(m: Node, section := "") -> SettingsScreen:
	var old = m.get("settings_screen")
	if old and is_instance_valid(old):
		old.queue_free()
	var s := SettingsScreen.new()
	s.main = m
	s.name = "SettingsScreen"
	s.set_anchors_preset(Control.PRESET_FULL_RECT)
	m.add_child(s)
	# Panels (confirmations) and toasts still show on top.
	m.move_child(s, m.overlay.get_index())
	m.settings_screen = s
	s._current = section
	s._build()
	Layout.changed.connect(s._on_layout)
	return s


func close() -> void:
	if _web_search:
		Tester._js("P.closeText()")
	main.settings_screen = null
	if main.has_method("_refresh_home") and main.home.visible:
		main._refresh_home()
	queue_free()


## Back: section -> list (phones), search -> list, list -> close.
func back() -> void:
	if _query != "":
		_set_query("")
	elif _current != "" and not _two_pane:
		_open_section("")
	else:
		close()


func _on_layout() -> void:
	var tp := _wants_two_pane()
	if tp != _two_pane:
		_build()
	else:
		_fit()


## A centred column: one card wide on phones, list + page on wide screens,
## never touching the screen edges.
func _fit() -> void:
	if not _col:
		return
	var w := Layout.size.x
	var max_w: float = 1600.0 if _two_pane else float(main.COLUMN)
	var side := maxf(28.0, (w - max_w) / 2.0) if _two_pane else maxf(24.0, (w - max_w) / 2.0)
	_col.offset_left = side
	_col.offset_right = -side
	var sb = find_child("Side", true, false)
	if sb:
		sb.custom_minimum_size.x = clampf((w - side * 2.0) * 0.38, SIDEBAR_W, 600.0)


func _wants_two_pane() -> bool:
	return Layout.size.x >= WIDE_MIN and Layout.size.x >= Layout.size.y * 0.9


# ---------------------------------------------------------------- frame

func _build() -> void:
	# Take the old nodes out of the tree right away: find_child() below must
	# not find the old (dying) Page or List and fill those instead.
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_rows.clear()
	_try_board = null
	_two_pane = _wants_two_pane()
	if _two_pane and _current == "":
		_current = SECTIONS[0][0]
	_build_index()
	_bg = ColorRect.new()
	_bg.color = main.pal["bg"]
	_bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_bg)
	_col = VBoxContainer.new()
	_col.set_anchors_preset(Control.PRESET_FULL_RECT)
	_col.offset_top = 24
	_col.offset_bottom = -16
	_col.add_theme_constant_override("separation", 16)
	add_child(_col)
	_fit()
	# Header: Back, title.
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 16)
	_col.add_child(top)
	var bb: Button = main._button("", back, 24)
	bb.name = "Back"
	bb.custom_minimum_size = Vector2(76, 72)
	_round(bb, 36)
	_back_ic = Glyph.new("back", main.pal["button_text"], 36)
	bb.add_child(_back_ic)
	UiKit.center_in_parent(_back_ic)
	top.add_child(bb)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 40)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	top.add_child(_title)
	if _two_pane:
		var h := HBoxContainer.new()
		h.size_flags_vertical = Control.SIZE_EXPAND_FILL
		h.add_theme_constant_override("separation", 24)
		_col.add_child(h)
		var side := VBoxContainer.new()
		side.name = "Side"
		side.custom_minimum_size.x = SIDEBAR_W
		side.add_theme_constant_override("separation", 14)
		h.add_child(side)
		_search_box = _search_field()
		side.add_child(_search_box)
		var ss := _scroll()
		side.add_child(ss)
		var lst := VBoxContainer.new()
		lst.name = "List"
		lst.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lst.add_theme_constant_override("separation", 14)
		ss.add_child(lst)
		_body = h
		var ps := _scroll()
		ps.name = "PageScroll"
		ps.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(ps)
		var page := VBoxContainer.new()
		page.name = "Page"
		page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		page.add_theme_constant_override("separation", 16)
		ps.add_child(page)
	else:
		_search_box = _search_field()
		_col.add_child(_search_box)
		var ps2 := _scroll()
		ps2.name = "PageScroll"
		_col.add_child(ps2)
		var page2 := VBoxContainer.new()
		page2.name = "Page"
		page2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		page2.add_theme_constant_override("separation", 16)
		ps2.add_child(page2)
		_body = ps2
	_fit()
	_refresh()


func _scroll() -> ScrollContainer:
	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	return sc


func _page() -> VBoxContainer:
	return find_child("Page", true, false)


func _list() -> VBoxContainer:
	return find_child("List", true, false) if _two_pane else _page()


## Rebuilds the list and the open page (after any change that alters text).
func _refresh() -> void:
	_rows.clear()
	_try_board = null
	_hold_btn = null
	var page := _page()
	for c in page.get_children():
		page.remove_child(c)
		c.queue_free()
	if _two_pane:
		var lst := _list()
		for c in lst.get_children():
			lst.remove_child(c)
			c.queue_free()
	_search_box.visible = _two_pane or _current == "" or _query != ""
	if _query != "":
		_title.text = tr("Search")
		_build_results(_list())
		if _two_pane:
			_build_section(_current, page)
		return
	if _two_pane:
		_title.text = tr("Settings")
		_build_list(_list())
		_build_section(_current, page)
	elif _current == "":
		_title.text = tr("Settings")
		_build_list(page)
	else:
		_title.text = tr(_sec(_current)[1])
		_build_section(_current, page)
	var ps: ScrollContainer = find_child("PageScroll", true, false)
	if ps:
		ps.scroll_vertical = 0


func _open_section(id: String, focus := "") -> void:
	_current = id
	_query = ""
	if _search_edit:
		_search_edit.text = ""
	if _search_label:
		_search_label.text = tr("Search settings")
		_search_label.modulate.a = 0.5
	_refresh()
	if focus != "" and _rows.has(focus):
		_flash.call_deferred(_rows[focus])


## Scrolls a row into view and pulses it, after a search jump.
func _flash(row: Control) -> void:
	await get_tree().process_frame
	if not is_instance_valid(row):
		return
	var ps: ScrollContainer = find_child("PageScroll", true, false)
	if ps:
		ps.ensure_control_visible(row)
	var tw := create_tween()
	row.modulate = Color(1.4, 1.25, 1.0)
	tw.tween_property(row, "modulate", Color.WHITE, 1.2)


func _sec(id: String) -> Array:
	for s in SECTIONS:
		if s[0] == id:
			return s
	return SECTIONS[0]


# ---------------------------------------------------------------- search

func _search_field() -> Control:
	var p := PanelContainer.new()
	p.name = "Search"
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(main._ink(), 0.07)
	sb.set_corner_radius_all(26)
	sb.content_margin_left = 22
	sb.content_margin_right = 22
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	p.add_theme_stylebox_override("panel", sb)
	p.custom_minimum_size.y = 68
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 14)
	p.add_child(h)
	var ic := Glyph.new("search", Color(main._ink(), 0.55), 32)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(ic)
	if OS.has_feature("web"):
		# Godot text fields get no phone keyboard on the web: use the page's
		# own text box (tools/pwa/pwa.js) and read the answer back.
		var b := Button.new()
		b.flat = true
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(func():
			_web_search = true
			Tester._js("P.askText(%s, %s, %s, %s, %s)" % [JSON.stringify(tr("Search settings")), JSON.stringify(tr("Volume, theme, language...")),
				JSON.stringify(_query), JSON.stringify(tr("Search")), JSON.stringify(tr("Cancel"))]))
		h.add_child(b)
		_search_label = Label.new()
		_search_label.set_anchors_preset(Control.PRESET_FULL_RECT)
		_search_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_search_label.add_theme_font_size_override("font_size", 26)
		_search_label.text = _query if _query != "" else tr("Search settings")
		_search_label.modulate.a = 1.0 if _query != "" else 0.5
		_search_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(_search_label)
	else:
		_search_edit = LineEdit.new()
		_search_edit.placeholder_text = tr("Search settings")
		_search_edit.flat = true
		_search_edit.text = _query
		_search_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_search_edit.add_theme_font_size_override("font_size", 26)
		_search_edit.add_theme_color_override("font_color", main._ink())
		_search_edit.add_theme_color_override("font_placeholder_color", Color(main._ink(), 0.45))
		_search_edit.add_theme_color_override("caret_color", UiKit.CORAL)
		_search_edit.clear_button_enabled = true
		for st in ["normal", "focus", "read_only"]:
			_search_edit.add_theme_stylebox_override(st, StyleBoxEmpty.new())
		_search_edit.text_changed.connect(func(t: String): _set_query(t, false))
		h.add_child(_search_edit)
	return p


func _process(delta: float) -> void:
	if _web_search:
		var t := str(Tester._js("P.textOpen ? 'open' : ('=' + (P.text || ''))", "="))
		if t != "open":
			_web_search = false
			if t.length() > 1:
				_set_query(t.substr(1).strip_edges())
	if _hold_btn and is_instance_valid(_hold_btn) and _hold_t >= 0.0:
		if _holding:
			_hold_t += delta
			_hold_fill.size = Vector2(_hold_btn.size.x * clampf(_hold_t / 2.0, 0.0, 1.0), _hold_btn.size.y)
			if _hold_t >= 2.0:
				_hold_t = -1.0
				_hold_fill.size.x = 0
				Sfx.buzz(60, 1.0)
				_confirm_reset()
		else:
			_hold_t = -1.0
			_hold_fill.size.x = 0


func _set_query(q: String, sync_field := true) -> void:
	var was_empty := _query == ""
	_query = q.strip_edges()
	if sync_field and _search_edit and _search_edit.text != q:
		_search_edit.text = q
	if _search_label:
		_search_label.text = _query if _query != "" else tr("Search settings")
		_search_label.modulate.a = 1.0 if _query != "" else 0.5
	if _two_pane or was_empty != (_query == "") or _query != "":
		_refresh()
	if _search_edit and not _search_edit.has_focus() and _query != "":
		_search_edit.grab_focus.call_deferred()
		_search_edit.caret_column = _search_edit.text.length()


## Records every option's name (and its line of help) by building each
## section once off screen.
func _build_index() -> void:
	_index.clear()
	_indexing = true
	for s in SECTIONS:
		var tmp := VBoxContainer.new()
		_build_section(s[0], tmp)
		tmp.free()
	_indexing = false


func _build_results(box: VBoxContainer) -> void:
	var q := _query.to_lower()
	var hits := []
	for e in _index:
		var sec_title := tr(_sec(e[0])[1])
		if q in str(e[1]).to_lower() or q in str(e[2]).to_lower() or q in sec_title.to_lower():
			hits.append(e)
	if hits.is_empty():
		var l := _text(tr("Nothing matches \"%s\".") % _query, 24)
		l.modulate.a = 0.6
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		box.add_child(l)
		return
	var card := _card(box)
	for e in hits.slice(0, 40):
		var sid: String = e[0]
		var t: String = e[1]
		var s := _sec(sid)
		_nav_row(card, s[2], Color(s[3]), t, tr(s[1]), func(): _open_section(sid, t), false)


# ---------------------------------------------------------------- the list

func _build_list(box: VBoxContainer) -> void:
	var group := -1
	var card: VBoxContainer = null
	for s in SECTIONS:
		if s[4] != group:
			group = s[4]
			card = _card(box)
		var id: String = s[0]
		_nav_row(card, s[2], Color(s[3]), tr(s[1]), _summary(id), func(): _open_section(id), _two_pane and id == _current)
	if not _two_pane:
		var v := _text(Tester.version_text(), 18)
		v.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		v.modulate.a = 0.4
		box.add_child(v)


func _summary(id: String) -> String:
	match id:
		"audio":
			if Sfx.muted:
				return tr("Muted")
			return tr("Music %d%% · Sounds %d%%") % [int(round(Sfx.music_volume * 100)) if Sfx.music_on else 0, int(round(Sfx.sound_volume * 100)) if Sfx.enabled else 0]
		"gameplay":
			return tr("Help, peek, timer, next level")
		"display":
			var th: Dictionary = Palette.THEMES.get(Save.data.get("theme", "light"), Palette.THEMES["light"])
			return "%s · %s" % [tr(th["title"]), tr(Layout.TEXT_NAMES[clampi(int(pref("text_size", 0)), 0, 2)])]
		"controls":
			return tr("Gestures, peek delay, tool side")
		"language":
			return I18n.name_of(I18n.lang)
		"notify":
			return tr("Reminders and Inbox messages")
		"account":
			var P = _global("Profile")
			if P:
				return str(P.display_name())
			return tr("Profile and cloud save")
		"privacy":
			return tr("Play stats, ads and age")
		"help":
			return tr("Tour, Academy, feedback")
		"about":
			return tr("Version %s") % Tester.version()
		"danger":
			return tr("Start again from level 1")
	return ""


# ---------------------------------------------------------------- sections

func _build_section(id: String, box: VBoxContainer) -> void:
	_sec_building = id
	if not _indexing:
		_hero(box, id)
	match id:
		"audio": _sec_audio(box)
		"gameplay": _sec_gameplay(box)
		"display": _sec_display(box)
		"controls": _sec_controls(box)
		"language": _sec_language(box)
		"notify": _sec_notify(box)
		"account": _sec_account(box)
		"privacy": _sec_privacy(box)
		"help": _sec_help(box)
		"about": _sec_about(box)
		"danger": _sec_danger(box)


func _hero(box: VBoxContainer, id: String) -> void:
	var s := _sec(id)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 18)
	box.add_child(h)
	h.add_child(_badge(s[2], Color(s[3]), 76))
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 0)
	h.add_child(v)
	if _two_pane:
		v.add_child(_text(tr(s[1]), 34))
	var d := _text(_blurb(id), 20)
	d.modulate.a = 0.65
	v.add_child(d)


func _blurb(id: String) -> String:
	match id:
		"audio": return tr("Music, sound effects and vibration. Changes play as you make them.")
		"gameplay": return tr("How levels help you and what happens between them.")
		"display": return tr("Colours, sizes and motion. The preview shows each change.")
		"controls": return tr("Fine-tune taps and gestures, then try them on the board below.")
		"language": return tr("The game restarts its screens in the language you pick.")
		"notify": return tr("What the game may tell you, and when.")
		"account": return tr("Your player name, avatar and backups.")
		"privacy": return tr("Your choices about data. You can change them any time.")
		"help": return tr("Learn the game, ask for help, see what changed.")
		"about": return tr("The game, the people and the free software behind it.")
		"danger": return tr("Things that can't be undone. Each one asks first.")
	return ""


func _sec_audio(box: VBoxContainer) -> void:
	if _providers.has("audio"):
		var card := _card(box)
		if not _indexing:
			_providers["audio"].call(card)
		else:
			for t in [tr("Music"), tr("Sounds"), tr("Vibration"), tr("Test sound"), tr("Fix audio")]:
				_index.append(["audio", t, ""])
		return
	var c := _card(box)
	_slider(c, tr("Music"), Sfx.music_volume if Sfx.music_on else 0.0, func(v: float):
		Sfx.music_volume = v
		if v > 0 and not Sfx.music_on:
			Sfx.music_on = true)
	_slider(c, tr("Sounds"), Sfx.sound_volume if Sfx.enabled else 0.0, func(v: float):
		Sfx.sound_volume = v
		if v > 0 and not Sfx.enabled:
			Sfx.enabled = true, func(): Sfx.play("pop"))
	_toggle(c, tr("Mute everything"), tr("Same as the speaker button."), func(): return Sfx.muted, func(on: bool):
		if on != Sfx.muted:
			main._toggle_mute())
	_toggle(c, tr("Vibration"), tr("A light buzz on taps, bumps and wins."), func(): return Sfx.haptics, func(on: bool):
		Sfx.haptics = on
		if on:
			Sfx.buzz(30, 0.7))
	var c2 := _card(box)
	_action(c2, "sound", tr("Test sound"), tr("Plays a short win chime."), func():
		Sfx.play("win"), UiKit.CORAL)


func _sec_gameplay(box: VBoxContainer) -> void:
	var c := _card(box)
	_toggle(c, tr("Offer help after a few tries"), tr("A free hint or an easier start when a board keeps beating you."),
		func(): return bool(pref("help_offers", true)), func(on: bool): set_pref("help_offers", on))
	_toggle(c, tr("Hold to peek"), tr("Hold an arrow to see the path it would take."),
		func(): return BoardView.peek_on, func(on: bool):
			BoardView.peek_on = on
			set_pref("peek", on))
	_toggle(c, tr("Welcome card"), tr("Once a day on Home: your gift, your streak and when you last played."),
		func(): return bool(pref("welcome_card", true)), func(on: bool): set_pref("welcome_card", on))
	_toggle(c, tr("Bloom seeds"), tr("Now and then a bloom seed floats past. Tap it for a surprise."),
		func(): return Drops.enabled(), func(on: bool):
			Drops.set_enabled(on)
			if not on and main.get("drops"):
				main.drops.clear())
	if _providers.has("drops") and not _indexing:
		_providers["drops"].call(c)
	_toggle(c, tr("Bloom Rush"), tr("A daily race: clear 7 new levels in a row against 99 computer players. Winners share a coin pot."),
		func(): return BloomRush.switched_on(), func(on: bool):
			set_pref("events", on)
			if main.has_method("_refresh_strip") and main.home_strip:
				main._refresh_strip())
	var c2 := _card(box)
	_toggle(c2, tr("Show the timer"), tr("Seconds on this board, next to the level name."),
		func(): return bool(pref("show_timer", false)), func(on: bool):
			set_pref("show_timer", on)
			if main.has_method("_refresh_timer"):
				main._refresh_timer())
	_toggle(c2, tr("Go to the next level by itself"), tr("After a win, the next level starts in a few seconds unless you tap."),
		func(): return bool(pref("auto_next", false)), func(on: bool): set_pref("auto_next", on))


func _sec_display(box: VBoxContainer) -> void:
	_try_area(box, tr("Preview"))
	var c := _card(box)
	var tv := _row_title(c, tr("Theme"), tr("Light, dark and high contrast are free. Earn coins for the others."))
	tv.add_theme_constant_override("separation", 6)
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 12)
	flow.add_theme_constant_override("v_separation", 12)
	tv.add_child(flow)
	var owned: Array = Save.data.get("owned_themes", [])
	for key in Palette.THEMES:
		var t: Dictionary = Palette.THEMES[key]
		var k: String = key
		var have: bool = t["price"] == 0 or key in owned
		flow.add_child(_swatch(t, k == Save.data.get("theme", "light"), have, func():
			if not have and Save.coins() < int(t["price"]):
				main._toast(tr("Not enough coins yet"))
				return
			main._pick_theme(k)
			_build()))
	var c2 := _card(box)
	_choice(c2, tr("Text size"), tr("Bigger text and buttons, for tablets, TVs and projectors."),
		[tr("Normal"), tr("Large"), tr("Larger")], clampi(int(pref("text_size", 0)), 0, 2), func(i: int):
			Layout.set_text_size(i))
	_toggle(c2, tr("Larger arrows"), tr("Thicker arrows that are easier to see and tap."),
		func(): return Palette.big_arrows, func(on: bool):
			Palette.big_arrows = on
			set_pref("big_arrows", on)
			_redraw_boards())
	_toggle(c2, tr("Colour-blind colours"), tr("Hint, error, lock and special arrows in colours everyone can tell apart."),
		func(): return Palette.colorblind, func(on: bool):
			Palette.colorblind = on
			set_pref("colorblind", on)
			_redraw_boards())
	var c3 := _card(box)
	_toggle(c3, tr("Reduce motion"), tr("No screen shake, shorter animations."),
		func(): return Sfx.reduced_motion, func(on: bool): Sfx.reduced_motion = on)
	_toggle(c3, tr("Battery saver"), tr("Runs at 30 frames a second. Smoothness for longer play."),
		func(): return bool(pref("battery_saver", false)), func(on: bool):
			set_pref("battery_saver", on)
			Engine.max_fps = 30 if on else 0)


func _sec_controls(box: VBoxContainer) -> void:
	var c := _card(box)
	_choice(c, tr("Hold-to-peek delay"), tr("How long to hold an arrow before its path shows."),
		[tr("Short"), tr("Normal"), tr("Long")], clampi(int(pref("peek_delay", 1)), 0, 2), func(i: int):
			set_pref("peek_delay", i)
			BoardView.peek_hold = PEEK_DELAYS[i])
	_choice(c, tr("Tap tolerance"), tr("How far a finger may slide and still count as a tap. More = fewer missed taps, less = quicker panning."),
		[tr("Tight"), tr("Normal"), tr("Relaxed")], clampi(int(pref("tap_slop", 1)), 0, 2), func(i: int):
			set_pref("tap_slop", i)
			BoardView.slop_scale = SLOP_SCALES[i])
	_toggle(c, tr("Double-tap to zoom"), tr("Double-tap an empty spot to zoom in there, again to zoom out."),
		func(): return BoardView.double_tap_zoom, func(on: bool):
			BoardView.double_tap_zoom = on
			set_pref("dbl_zoom", on))
	var default_side := 1 if main.is_layout_rtl() else 0   # 0 right, 1 left
	var side_now: int = {"right": 0, "left": 1}.get(str(pref("tools_side", "")), default_side)
	_choice(c, tr("Tool buttons"), tr("Which side Hint, Undo and boosters sit on, on wide screens and open foldables."),
		[tr("Right"), tr("Left")], side_now, func(i: int):
			set_pref("tools_side", ["right", "left"][i])
			if main.has_method("_layout_play"):
				main._layout_play())
	_try_area(box, tr("Try it here"))


## Saves the language and reloads the game in it (also used by Home's globe).
static func switch_lang(m: Node, code: String) -> void:
	if code == I18n.lang or not I18n.has(code):
		return
	set_pref("lang", code)
	I18n.set_lang(code)
	I18n.reloaded = true
	m.get_tree().reload_current_scene.call_deferred()


func _sec_language(box: VBoxContainer) -> void:
	var c := _card(box)
	for e in I18n.LANGS:
		var code: String = e[0]
		var on: bool = code == I18n.lang
		var r := _nav_row(c, "globe", Color("#14B8A6"), e[1], tr("In use") if on else "", func():
			switch_lang(main, code), on, not on)
		if r:
			r.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			r.set_meta("test_skip", true)   # reloads the whole game
	var n := _text(tr("More languages are on the way: Spanish, Portuguese, French, German, Turkish, Indonesian, Russian and Hindi."), 20)
	n.modulate.a = 0.6
	box.add_child(n)


func _sec_notify(box: VBoxContainer) -> void:
	var c := _card(box)
	_toggle(c, tr("Daily puzzle reminder"), tr("One nudge a day when the new daily board is ready."),
		func(): return bool(pref("notify_daily", true)), func(on: bool):
			set_pref("notify_daily", on)
			Reminders.sync(main))
	_toggle(c, tr("Streak reminder"), tr("A heads-up in the evening if your streak is about to end."),
		func(): return bool(pref("notify_streak", true)), func(on: bool):
			set_pref("notify_streak", on)
			Reminders.sync(main))
	_toggle(c, tr("Events and new albums"), tr("When a weekly event or a new picture album starts."),
		func(): return bool(pref("notify_events", true)), func(on: bool):
			set_pref("notify_events", on)
			Reminders.sync(main))
	match Reminders.permission():
		"default":
			_action(c, "daily", tr("Turn on reminders"), tr("Your phone or browser asks once. Never more than one reminder a day."), func():
				Reminders.request(main), UiKit.CORAL)
		"denied":
			_note(c, tr("Notifications are blocked for Arrow Bloom. Turn them on in your phone or browser settings."))
		"granted":
			_note(c, tr("At most one reminder a day, between 10:00 and 20:30. After three days without playing they stop."))
		_:
			_note(c, tr("Reminders work in the Android app, and on the web in Chrome on Android once the game is added to your Home screen."))
	var c2 := _card(box)
	var P = _global("Privacy")
	_toggle(c2, tr("Sponsor messages in the Inbox"), tr("Always marked Sponsored, always with a real reward, at most one at a time. Never for players under 13. Turning them off keeps every normal reward."),
		func(): return bool(P.sponsors_on()) if P else bool(pref("sponsor_msgs", true)), func(on: bool):
			set_pref("sponsor_msgs", on)
			if P:
				P._p()["sponsors"] = on
				Save.save())
	_toggle(c2, tr("Inbox badge"), tr("A dot on the envelope when gifts or news are waiting."),
		func(): return bool(pref("inbox_badge", true)), func(on: bool): set_pref("inbox_badge", on))


func _sec_account(box: VBoxContainer) -> void:
	var c := _card(box)
	var Pr = _global("Profile")
	if _providers.has("profile") and not _indexing:
		_providers["profile"].call(c)
	elif Pr:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 18)
		if not _indexing:
			var av = Pr.AvatarView.new(Pr.avatar(), 84)
			row.add_child(av)
		var v := VBoxContainer.new()
		v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.alignment = BoxContainer.ALIGNMENT_CENTER
		row.add_child(v)
		v.add_child(_text(str(Pr.display_name()), 30))
		var s := _text(tr("Your player name and avatar"), 20)
		s.modulate.a = 0.6
		v.add_child(s)
		c.add_child(row)
		_action(c, "pencil", tr("Edit profile"), tr("Change your name or pick another avatar."), func(): Pr.open(main), Color("#EC4899"))
	else:
		_info(c, tr("Player name"), tr("A funny name is picked for you"))
		_note(c, tr("Your profile with a silly name and avatars is coming soon."))
	var c2 := _card(box)
	if Backend.enabled():
		_action(c2, "share", tr("Cloud save"), Backend.last_sync_text(), func(): main._open_cloud(), UiKit.SKY)
	else:
		_info(c2, tr("Cloud save"), tr("Coming soon"))
		_note(c2, tr("Your progress is kept on this device. Backups and moving to a new phone arrive with the game server."))


func _sec_privacy(box: VBoxContainer) -> void:
	var P = _global("Privacy")
	var c := _card(box)
	_toggle(c, tr("Share anonymous play stats"), tr("Which levels are too hard or too easy, with no name or contact. Helps tune the game."),
		func(): return Analytics.allowed, func(on: bool):
			Analytics.set_allowed(on)
			if P:
				P._p()["analytics"] = on
				Save.save())
	var adult: bool = P != null and bool(P.adult_known())
	var r := _toggle(c, tr("Personalised ads"), tr("Ads picked from your interests. Off until you add a birth month and year below; ads still show, just not personalised.") if not adult else tr("Ads picked from your interests. Off shows ads that are not personalised."),
		func(): return bool(P.personalised_ads()) if P else false, func(on: bool):
			if P:
				P._p()["ads"] = on
				Save.save())
	if r and not adult:
		r.disabled = true
	var c2 := _card(box)
	if P:
		var bt: String = P.birth_text(main)
		var age_sub := (bt + " · " + tr("Tap to change or clear.")) if bt != "" else tr("Optional, never asked in the game. Empty keeps offers off and ads not personalised.")
		_action(c2, "person", tr("Birth month and year"), age_sub, func(): P.open_age_gate(main, func(_a = null): _refresh()), null)
	else:
		_info(c2, tr("Birth month and year"), tr("Optional"))
	_action(c2, "stats", tr("Your stats"), tr("What the game has counted, kept on this device."), func(): main._open_stats(), null)
	if P:
		_action(c2, "erase", tr("Delete my data"), tr("Removes what the game keeps about you."), func(): P.confirm_delete(main), Color("#E5484D"))
	if P:
		_action(c2, "shield", tr("More privacy choices"), "", func(): P.open_settings(main), null)


func _sec_help(box: VBoxContainer) -> void:
	var c := _card(box)
	_action(c, "sparkle", tr("Show tips and tour again"), tr("The tips come back and the tour runs in your next level."), func():
		main.guide.reset()
		main.tour_pending = true
		main._toast(tr("The tour starts in your next level")), null)
	_action(c, "play", tr("Play training again"), tr("The five practice boards from the start."), func():
		close()
		main._start_training(0), null)
	_action(c, "sparkle", tr("How combos work"), tr("The rules, your best combos and your combo medals."), func():
		close()
		main._open_combos(), null)
	_action(c, "school", tr("Academy"), tr("Lessons for the techniques strong players use."), func():
		close()
		main.academy.open(), Academy.ACCENT)
	_action(c, "hint", tr("Words to know"), tr("Every word in the game, with what it means."), func():
		close()
		main.academy.open_words(func(): main._show(main.home)), null)
	var c2 := _card(box)
	_action(c2, "feedback", tr("Send feedback"), tr("Tell us what was fun, confusing or broken."), func(): main.tester.open_feedback(), UiKit.CORAL)
	_action(c2, "sparkle", tr("What's new"), tr("Changes in this version."), func(): main.tester.show_whats_new(), null)
	if main.tester.can_install():
		_action(c2, "install", tr("Add to Home screen"), tr("Play like an app, even offline."), func(): main.tester.install(), null)


func _sec_about(box: VBoxContainer) -> void:
	var c := _card(box)
	_info(c, tr("Version"), Tester.version_text())
	_info(c, tr("Made by"), tr("Yaser, with Claude"))
	var c2 := _card(box)
	_row_title(c2, tr("Free software inside"), tr("Arrow Bloom is open source (MIT) and built with:"))
	for l in [["Godot Engine", "MIT"], ["godot-rust", "MPL 2.0"], ["Nunito", "SIL OFL 1.1"], ["Tajawal", "SIL OFL 1.1"]]:
		_info(c2, l[0], l[1])
	var src := _action(c2, "share", tr("Source code and licences"), REPO_URL.trim_prefix("https://"), func(): OS.shell_open(REPO_URL), null)
	if src:
		src.set_meta("test_skip", true)   # opens the browser


func _sec_danger(box: VBoxContainer) -> void:
	var c := _card(box)
	_action(c, "restart", tr("Reset settings"), tr("Every option on this screen goes back to how it started. Progress stays."), func():
		main._panel(tr("Reset settings?"), tr("Your levels, stars and coins stay. Only the options go back to default."), -1, "", [
			[tr("Reset settings"), func():
				_reset_settings()
				main.overlay.visible = false, Color("#E5484D")],
			[tr("Cancel"), func(): main.overlay.visible = false, null],
		]), null)
	_row_title(c, tr("Reset all progress"), tr("Levels, stars, coins and pictures go back to the start. Hold the button for 2 seconds."))
	if _indexing:
		return
	_hold_btn = main._button(tr("Hold to reset"), func(): pass, 26)
	_hold_btn.name = "Hold"
	_hold_btn.action_mode = BaseButton.ACTION_MODE_BUTTON_RELEASE
	_hold_btn.custom_minimum_size.y = 80
	main._accent_button(_hold_btn, Color("#E5484D"))
	_hold_btn.button_down.connect(func():
		_holding = true
		_hold_t = 0.0)
	_hold_btn.button_up.connect(func(): _holding = false)
	_hold_btn.clip_contents = true
	_hold_fill = ColorRect.new()
	_hold_fill.color = Color(0, 0, 0, 0.28)
	_hold_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hold_fill.size = Vector2(0, 80)
	_hold_btn.add_child(_hold_fill)
	_hold_btn.keep_pressed_outside = true
	c.add_child(_hold_btn)


func _confirm_reset() -> void:
	main._panel(tr("Reset progress?"), tr("Levels, stars, coins and pictures go back to the start. This can't be undone."), -1, "", [
		[tr("Reset"), func():
			Save.reset()
			Save.data["trained"] = false
			Save.save()
			Backend.reset_cloud()
			close()
			main._show(main.home), Color("#E5484D")],
		[tr("Cancel"), func(): main.overlay.visible = false, null],
	])


func _reset_settings() -> void:
	var lang := str(pref("lang", "auto"))
	Save.data["settings"] = {"lang": lang}
	Save.save()
	Sfx.enabled = true
	Sfx.music_on = true
	Sfx.haptics = true
	Sfx.reduced_motion = false
	Sfx.music_volume = 0.8
	Sfx.sound_volume = 1.0
	if Sfx.muted:
		main._toggle_mute()
	Palette.colorblind = false
	Palette.big_arrows = false
	Layout.set_text_size(0)
	apply_saved()
	main._toast(tr("Settings are back to default"))
	_build()


# ---------------------------------------------------------------- try-it board

const TRY_BOARD := {
	"name": "Try it", "width": 5, "height": 5, "shape": "rect",
	"mask": ["#####", "#####", "#####", "#####", "#####"],
	"arrows": [
		{"cells": [[0, 0], [1, 0], [2, 0]], "dir": "Right", "kind": "Normal"},
		{"cells": [[3, 0], [3, 1]], "dir": "Down", "kind": "Normal"},
		{"cells": [[4, 0], [4, 1], [4, 2]], "dir": "Up", "kind": "Coin"},
		{"cells": [[0, 1], [0, 2], [0, 3]], "dir": "Down", "kind": "Normal"},
		{"cells": [[1, 1], [2, 1]], "dir": "Left", "kind": "Normal", "two_way": true},
		{"cells": [[1, 2], [2, 2], [3, 2]], "dir": "Right", "kind": "Chain"},
		{"cells": [[1, 3], [1, 4]], "dir": "Up", "kind": "Normal"},
		{"cells": [[2, 3], [3, 3], [4, 3]], "dir": "Left", "kind": "Normal"},
		{"cells": [[4, 4], [3, 4], [2, 4]], "dir": "Left", "kind": "Normal"},
		{"cells": [[0, 4]], "dir": "Down", "kind": "Normal"},
	],
}


## A small live board: tap, hold to peek, pinch and double-tap with the
## current settings. It refills itself when cleared.
func _try_area(box: VBoxContainer, title: String) -> void:
	if _indexing:
		return
	var p := PanelContainer.new()
	var sb: StyleBoxFlat = main.ui_theme.get_stylebox("panel", "PanelContainer").duplicate()
	sb.set_content_margin_all(18)
	sb.shadow_size = 6
	sb.shadow_color = Color(0, 0, 0, 0.08)
	p.add_theme_stylebox_override("panel", sb)
	box.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	p.add_child(v)
	var h := HBoxContainer.new()
	v.add_child(h)
	var tl := _text(title, 26)
	tl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(tl)
	var again: Button = main._button(tr("Again"), func():
		if _try_board:
			_try_board.load_level(TRY_BOARD, main.pal), 20)
	again.custom_minimum_size = Vector2(120, 52)
	h.add_child(again)
	var hint := _text(tr("Tap an arrow, hold one to peek, pinch or double-tap to zoom."), 18)
	hint.modulate.a = 0.6
	v.add_child(hint)
	var area := Control.new()
	area.custom_minimum_size.y = 340
	area.clip_contents = true
	v.add_child(area)
	var b := BoardView.new()
	b.recording = false
	b.set_anchors_preset(Control.PRESET_FULL_RECT)
	area.add_child(b)
	b.cleared.connect(func():
		get_tree().create_timer(0.8).timeout.connect(func():
			if is_instance_valid(b):
				b.load_level(TRY_BOARD, main.pal)))
	b.load_level.call_deferred(TRY_BOARD, main.pal)
	_try_board = b


func _redraw_boards() -> void:
	if _try_board and is_instance_valid(_try_board):
		_try_board.set_palette(main.pal)
		_try_board.queue_redraw()
	if main.board:
		main.board.queue_redraw()


# ---------------------------------------------------------------- building blocks

func _text(t: String, size: int) -> Label:
	var l := Label.new()
	l.text = t
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", size)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


## A rounded card; rows added to the returned box get dividers between them.
func _card(box: VBoxContainer) -> VBoxContainer:
	var p := PanelContainer.new()
	var sb: StyleBoxFlat = main.ui_theme.get_stylebox("panel", "PanelContainer").duplicate()
	sb.content_margin_left = 22
	sb.content_margin_right = 22
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	sb.set_corner_radius_all(26)
	sb.shadow_size = 6
	sb.shadow_color = Color(0, 0, 0, 0.08)
	p.add_theme_stylebox_override("panel", sb)
	box.add_child(p)
	var v := CardBox.new()
	v.line = Color(main._ink(), 0.08)
	p.add_child(v)
	return v


func _register(title: String, sub: String, row: Control) -> void:
	if _indexing:
		_index.append([_sec_building, title, sub])
	else:
		_rows[title] = row


func _badge(icon: String, col: Color, px := 60.0) -> Control:
	var b := Panel.new()
	b.custom_minimum_size = Vector2(px, px)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var s := StyleBoxFlat.new()
	s.bg_color = col
	s.set_corner_radius_all(int(px * 0.3))
	b.add_theme_stylebox_override("panel", s)
	var ic := Glyph.new(icon, Color.WHITE, px * 0.6)
	b.add_child(ic)
	UiKit.center_in_parent(ic)
	return b


func _labels(v: VBoxContainer, title: String, sub: String) -> void:
	var t := _text(title, 26)
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(t)
	if sub != "":
		var s := _text(sub, 19)
		s.modulate.a = 0.62
		s.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_child(s)


## A tappable row: badge, title and summary, chevron. Used for the list,
## search results and actions.
func _nav_row(card: VBoxContainer, icon: String, col: Color, title: String, sub: String, cb: Callable, selected := false, chevron := true) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	b.custom_minimum_size.y = 92
	b.pressed.connect(func(): Sfx.play("click", 1.0, -6.0, 0.06))
	b.pressed.connect(cb)
	var hov := StyleBoxFlat.new()
	hov.bg_color = Color(main._ink(), 0.05)
	hov.set_corner_radius_all(18)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("pressed", hov)
	if selected:
		var sel := hov.duplicate()
		sel.bg_color = Color(col, 0.16)
		b.add_theme_stylebox_override("normal", sel)
		b.add_theme_stylebox_override("hover", sel)
	var h := HBoxContainer.new()
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	h.add_theme_constant_override("separation", 18)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(h)
	h.add_child(_badge(icon, col, 56))
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 0)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(v)
	_labels(v, title, sub)
	if chevron:
		var ch := Glyph.new("chevron", Color(main._ink(), 0.35), 28)
		ch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		h.add_child(ch)
	elif selected:
		var ok := Glyph.new("check", col, 32)
		ok.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		h.add_child(ok)
	# Grow with the text (long Arabic or Larger text wraps).
	b.custom_minimum_size.y = maxf(92, h.get_combined_minimum_size().y + 16)
	h.minimum_size_changed.connect(func(): b.custom_minimum_size.y = maxf(92, h.get_combined_minimum_size().y + 16))
	card.add_child(b)
	if not _indexing:
		_rows[title] = b
	return b


func _action(card: VBoxContainer, icon: String, title: String, sub: String, cb: Callable, col = null) -> Button:
	var c: Color = col if col != null else Color(main._ink(), 0.55)
	if _indexing:
		_register(title, sub, null)
		return null
	return _nav_row(card, icon, c, title, sub, cb)


func _row_title(card: VBoxContainer, title: String, sub: String) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_top", 14)
	m.add_theme_constant_override("margin_bottom", 8)
	m.add_child(v)
	_labels(v, title, sub)
	card.add_child(m)
	_register(title, sub, m)
	return v


func _note(card: VBoxContainer, t: String) -> void:
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_top", 12)
	m.add_theme_constant_override("margin_bottom", 12)
	var l := _text(t, 18)
	l.modulate.a = 0.55
	m.add_child(l)
	card.add_child(m)


func _info(card: VBoxContainer, title: String, value: String) -> void:
	var h := HBoxContainer.new()
	h.custom_minimum_size.y = 72
	h.add_theme_constant_override("separation", 14)
	var t := _text(title, 24)
	t.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(t)
	var v := _text(value, 22)
	v.size_flags_horizontal = Control.SIZE_SHRINK_END
	v.custom_minimum_size.x = 0
	v.autowrap_mode = TextServer.AUTOWRAP_OFF
	v.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	v.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	v.modulate.a = 0.6
	v.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	h.add_child(v)
	card.add_child(h)
	_register(title, value, h)


## A switch row. The whole row is tappable.
func _toggle(card: VBoxContainer, title: String, sub: String, getter: Callable, setter: Callable) -> Button:
	if _indexing:
		_register(title, sub, null)
		return null
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	b.add_theme_stylebox_override("disabled", StyleBoxEmpty.new())
	b.toggle_mode = true
	b.button_pressed = bool(getter.call())
	var hov := StyleBoxFlat.new()
	hov.bg_color = Color(main._ink(), 0.04)
	hov.set_corner_radius_all(18)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("hover_pressed", hov)
	b.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
	var h := HBoxContainer.new()
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	h.add_theme_constant_override("separation", 18)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(h)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 0)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(v)
	_labels(v, title, sub)
	var sw := Switch.new()
	sw.on = b.button_pressed
	sw.k = 1.0 if sw.on else 0.0
	sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(sw)
	b.custom_minimum_size.y = maxf(88, h.get_combined_minimum_size().y + 20)
	h.minimum_size_changed.connect(func(): b.custom_minimum_size.y = maxf(88, h.get_combined_minimum_size().y + 20))
	b.toggled.connect(func(on: bool):
		sw.on = on
		Sfx.play("click", 1.0, -6.0, 0.06)
		setter.call(on))
	b.draw.connect(func(): sw.dim = b.disabled)
	card.add_child(b)
	_rows[title] = b
	return b


## Title, line of help, and a row of options (one is picked).
func _choice(card: VBoxContainer, title: String, sub: String, options: Array, cur: int, on_pick: Callable) -> void:
	if _indexing:
		_register(title, sub, null)
		return
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_top", 14)
	m.add_theme_constant_override("margin_bottom", 16)
	m.add_child(v)
	var tv := VBoxContainer.new()
	tv.add_theme_constant_override("separation", 0)
	v.add_child(tv)
	_labels(tv, title, sub)
	var seg := PanelContainer.new()
	var ss := StyleBoxFlat.new()
	ss.bg_color = Color(main._ink(), 0.07)
	ss.set_corner_radius_all(20)
	ss.set_content_margin_all(5)
	seg.add_theme_stylebox_override("panel", ss)
	v.add_child(seg)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 4)
	seg.add_child(h)
	var btns: Array[Button] = []
	var style := func(sel: int):
		for i in btns.size():
			var on := i == sel
			for st in ["normal", "hover", "pressed"]:
				var s := StyleBoxFlat.new()
				s.set_corner_radius_all(16)
				s.content_margin_top = 10
				s.content_margin_bottom = 10
				s.bg_color = main.pal["panel"] if on else Color(0, 0, 0, 0)
				if on:
					s.shadow_color = Color(0, 0, 0, 0.12)
					s.shadow_size = 4
				btns[i].add_theme_stylebox_override(st, s)
			for fc in ["font_color", "font_hover_color", "font_pressed_color"]:
				btns[i].add_theme_color_override(fc, main._ink() if on else Color(main._ink(), 0.6))
	for i in options.size():
		var ob := Button.new()
		ob.text = options[i]
		ob.focus_mode = Control.FOCUS_NONE
		ob.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ob.clip_text = true
		ob.add_theme_font_size_override("font_size", 22)
		ob.custom_minimum_size.y = 56
		var idx := i
		ob.pressed.connect(func():
			Sfx.play("click", 1.0, -6.0, 0.06)
			style.call(idx)
			on_pick.call(idx))
		btns.append(ob)
		h.add_child(ob)
	style.call(cur)
	card.add_child(m)
	_rows[title] = m


func _slider(card: VBoxContainer, title: String, value: float, on_change: Callable, on_release = null) -> void:
	if _indexing:
		_register(title, "", null)
		return
	var h := HBoxContainer.new()
	h.custom_minimum_size.y = 84
	h.add_theme_constant_override("separation", 16)
	var t := _text(title, 26)
	t.size_flags_horizontal = Control.SIZE_FILL
	t.custom_minimum_size.x = 150
	t.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(t)
	var sl := HSlider.new()
	sl.min_value = 0
	sl.max_value = 100
	sl.step = 5
	sl.value = value * 100.0
	sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	sl.custom_minimum_size = Vector2(200, 48)
	sl.focus_mode = Control.FOCUS_NONE
	var track := StyleBoxFlat.new()
	track.bg_color = Color(main._ink(), 0.12)
	track.set_corner_radius_all(8)
	track.content_margin_top = 7
	track.content_margin_bottom = 7
	sl.add_theme_stylebox_override("slider", track)
	var fill := track.duplicate()
	fill.bg_color = UiKit.CORAL
	sl.add_theme_stylebox_override("grabber_area", fill)
	sl.add_theme_stylebox_override("grabber_area_highlight", fill)
	h.add_child(sl)
	var pct := _text("", 22)
	pct.size_flags_horizontal = Control.SIZE_FILL
	pct.custom_minimum_size.x = 76
	pct.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	pct.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	h.add_child(pct)
	var upd := func(v: float): pct.text = tr("Off") if v <= 0 else "%d%%" % int(v)
	upd.call(sl.value)
	sl.value_changed.connect(func(v: float):
		on_change.call(v / 100.0)
		upd.call(v))
	if on_release is Callable:
		sl.drag_ended.connect(func(_c): on_release.call())
	card.add_child(h)
	_rows[title] = h


func _swatch(t: Dictionary, in_use: bool, have: bool, cb: Callable) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(150, 118)
	b.pressed.connect(func(): Sfx.play("click", 1.0, -6.0, 0.06))
	b.pressed.connect(cb)
	for st in ["normal", "hover", "pressed"]:
		var s := StyleBoxFlat.new()
		s.bg_color = Color(t["bg"])
		s.set_corner_radius_all(20)
		s.border_color = UiKit.CORAL if in_use else Color(t["button"])
		s.set_border_width_all(6 if in_use else 3)
		b.add_theme_stylebox_override(st, s)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 4)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(v)
	var ar := Glyph.new("arrow" if have else "lock", Color(t["ink"]), 38)
	ar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(ar)
	var l := Label.new()
	l.text = tr(t["title"]) if have else "%d" % int(t["price"])
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", 19)
	l.add_theme_color_override("font_color", Color(t["ink"]))
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(l)
	return b


func _round(b: Button, r: int) -> void:
	for st in ["normal", "hover", "pressed"]:
		var sb: StyleBoxFlat = b.get_theme_stylebox(st).duplicate()
		sb.set_corner_radius_all(r)
		b.add_theme_stylebox_override(st, sb)


## A card's row list: thin dividers between rows.
class CardBox extends VBoxContainer:
	var line := Color(0, 0, 0, 0.08)

	func _init() -> void:
		add_theme_constant_override("separation", 2)
		sort_children.connect(queue_redraw)

	func _draw() -> void:
		var first := true
		for c in get_children():
			if not c is Control or not c.visible:
				continue
			if not first:
				draw_line(Vector2(0, c.position.y - 1), Vector2(size.x, c.position.y - 1), line, 2.0)
			first = false


## An on/off switch drawn in code (sharp at any size, follows the theme).
class Switch extends Control:
	var on := false
	var k := 0.0
	var dim := false

	func _init() -> void:
		custom_minimum_size = Vector2(84, 48)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _process(delta: float) -> void:
		var target := 1.0 if on else 0.0
		if absf(k - target) > 0.001:
			k = move_toward(k, target, delta * 7.0)
			queue_redraw()

	func _draw() -> void:
		var ink: Color = get_theme_color("font_color", "Label")
		var r := size.y / 2.0
		var track := Color(ink, 0.18).lerp(UiKit.GREEN, k)
		if dim:
			track.a *= 0.4
		var sb := StyleBoxFlat.new()
		sb.bg_color = track
		sb.set_corner_radius_all(int(r))
		draw_style_box(sb, Rect2(Vector2.ZERO, size))
		var x := lerpf(r, size.x - r, k)
		if is_layout_rtl():
			x = size.x - x
		draw_circle(Vector2(x, r) + Vector2(0, 1.5), r - 5, Color(0, 0, 0, 0.18))
		draw_circle(Vector2(x, r), r - 5, Color.WHITE if not dim else Color(1, 1, 1, 0.6))


## Icons for this screen; anything else falls back to UiKit's set.
class Glyph extends Control:
	var kind := ""
	var color := Color.WHITE

	func _init(k := "", col := Color.WHITE, px := 40.0) -> void:
		kind = k
		color = col
		custom_minimum_size = Vector2(px, px)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var c := size / 2
		var r := minf(size.x, size.y) * 0.5
		var w := maxf(2.0, r * 0.17)
		var col := color
		# Direction-aware icons point the other way in right-to-left layouts.
		var fx := -1.0 if is_layout_rtl() else 1.0
		match kind:
			"back":
				draw_polyline(PackedVector2Array([c + Vector2(fx * r * 0.2, -r * 0.55), c + Vector2(-fx * r * 0.35, 0), c + Vector2(fx * r * 0.2, r * 0.55)]), col, w * 1.3, true)
			"chevron":
				draw_polyline(PackedVector2Array([c + Vector2(-fx * r * 0.2, -r * 0.5), c + Vector2(fx * r * 0.3, 0), c + Vector2(-fx * r * 0.2, r * 0.5)]), col, w * 1.2, true)
			"check":
				draw_polyline(PackedVector2Array([c + Vector2(-r * 0.55, 0), c + Vector2(-r * 0.15, r * 0.4), c + Vector2(r * 0.6, -r * 0.45)]), col, w * 1.3, true)
			"search":
				draw_arc(c + Vector2(-r * 0.12, -r * 0.12), r * 0.45, 0, TAU, 24, col, w, true)
				draw_line(c + Vector2(r * 0.22, r * 0.22), c + Vector2(r * 0.68, r * 0.68), col, w * 1.3)
			"globe":
				draw_arc(c, r * 0.72, 0, TAU, 32, col, w, true)
				draw_line(c + Vector2(-r * 0.72, 0), c + Vector2(r * 0.72, 0), col, w * 0.8)
				var pts := PackedVector2Array()
				for i in 17:
					var a := -PI / 2 + PI * i / 16.0
					pts.append(c + Vector2(cos(a) * r * 0.32, sin(a) * r * 0.72))
				draw_polyline(pts, col, w * 0.8, true)
				for i in pts.size():
					pts[i] = c + (c - pts[i]) * Vector2(1, -1) * -1 + Vector2.ZERO
				pts = PackedVector2Array()
				for i in 17:
					var a2 := PI / 2 + PI * i / 16.0
					pts.append(c + Vector2(cos(a2) * r * 0.32, sin(a2) * r * 0.72))
				draw_polyline(pts, col, w * 0.8, true)
			"bell":
				var body := PackedVector2Array()
				body.append(c + Vector2(-r * 0.62, r * 0.38))
				for i in 13:
					var a := PI + PI * i / 12.0
					body.append(c + Vector2(cos(a) * r * 0.42, -r * 0.12 + sin(a) * r * 0.5))
				body.append(c + Vector2(r * 0.62, r * 0.38))
				draw_colored_polygon(body + PackedVector2Array([c + Vector2(r * 0.42, -r * 0.12), c + Vector2(-r * 0.42, -r * 0.12)]).slice(0, body.size()), col)
				draw_rect(Rect2(c + Vector2(-r * 0.42, -r * 0.14), Vector2(r * 0.84, r * 0.52)), col)
				draw_circle(c + Vector2(0, r * 0.55), r * 0.16, col)
				draw_circle(c + Vector2(0, -r * 0.68), r * 0.1, col)
			"person":
				draw_circle(c + Vector2(0, -r * 0.3), r * 0.32, col)
				var sh := PackedVector2Array()
				for i in 17:
					var a := PI + PI * i / 16.0
					sh.append(c + Vector2(cos(a) * r * 0.62, r * 0.72 + sin(a) * r * 0.62))
				draw_colored_polygon(sh, col)
			"shield":
				draw_colored_polygon(PackedVector2Array([c + Vector2(0, -r * 0.78), c + Vector2(r * 0.62, -r * 0.52), c + Vector2(r * 0.55, r * 0.15),
					c + Vector2(0, r * 0.78), c + Vector2(-r * 0.55, r * 0.15), c + Vector2(-r * 0.62, -r * 0.52)]), col)
				draw_polyline(PackedVector2Array([c + Vector2(-r * 0.26, 0), c + Vector2(-r * 0.04, r * 0.22), c + Vector2(r * 0.3, -r * 0.2)]), Color(0, 0, 0, 0.35), w, true)
			"question":
				draw_arc(c + Vector2(0, -r * 0.25), r * 0.36, PI * 1.05, PI * 2.35, 18, col, w * 1.3, true)
				draw_line(c + Vector2(r * 0.12, -r * 0.0), c + Vector2(0, r * 0.25), col, w * 1.3)
				draw_circle(c + Vector2(0, r * 0.6), w * 0.85, col)
			"info":
				draw_circle(c + Vector2(0, -r * 0.5), w * 0.9, col)
				draw_line(c + Vector2(0, -r * 0.15), c + Vector2(0, r * 0.65), col, w * 1.4)
			"danger":
				draw_colored_polygon(PackedVector2Array([c + Vector2(0, -r * 0.75), c + Vector2(r * 0.8, r * 0.62), c + Vector2(-r * 0.8, r * 0.62)]), col)
				draw_line(c + Vector2(0, -r * 0.25), c + Vector2(0, r * 0.2), Color(0, 0, 0, 0.45), w * 1.2)
				draw_circle(c + Vector2(0, r * 0.42), w * 0.7, Color(0, 0, 0, 0.45))
			"hand":
				# A pointing finger with a tap ring.
				draw_arc(c + Vector2(-r * 0.15, -r * 0.45), r * 0.3, 0, TAU, 20, col, w * 0.8, true)
				draw_line(c + Vector2(-r * 0.15, -r * 0.45), c + Vector2(-r * 0.15, r * 0.2), col, r * 0.26)
				draw_rect(Rect2(c + Vector2(-r * 0.3, r * 0.0), Vector2(r * 0.75, r * 0.7)), col)
				draw_circle(c + Vector2(-r * 0.15, -r * 0.45), r * 0.13, col)
			"gamepad":
				var sb := StyleBoxFlat.new()
				sb.bg_color = col
				sb.set_corner_radius_all(int(r * 0.4))
				draw_style_box(sb, Rect2(c + Vector2(-r * 0.82, -r * 0.42), Vector2(r * 1.64, r * 0.9)))
				var dk := Color(0, 0, 0, 0.35)
				draw_line(c + Vector2(-r * 0.6, 0), c + Vector2(-r * 0.2, 0), dk, w)
				draw_line(c + Vector2(-r * 0.4, -r * 0.2), c + Vector2(-r * 0.4, r * 0.2), dk, w)
				draw_circle(c + Vector2(r * 0.35, -r * 0.1), r * 0.1, dk)
				draw_circle(c + Vector2(r * 0.55, r * 0.12), r * 0.1, dk)
			_:
				UiKit.draw_icon(self, kind, c, r, col)
