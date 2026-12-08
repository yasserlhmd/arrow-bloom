class_name WhatsNew
extends RefCounted
## "What's new" as short pages: one idea per page (icon, headline, one
## sentence, optional "Show me"), dots, swipe or Next. Wide screens show two
## pages side by side. The full list of changes (fixes included) lives in
## "All updates".
##
## Pages come from each version's optional "highlights" in whats_new.json:
##   {"icon": "slide", "title": "...", "text": "...", "go": "shop"}
## A version without highlights gets one page per note.
## Every page is the same fixed height, so the card never has to shrink.

const MAX_PAGES := 6
const PAGE_H := 440.0          # page area height (units)
const PHONE_W := 600.0
const WIDE_W := 1000.0
const TINTS := [UiKit.CORAL, UiKit.GREEN, UiKit.SKY, UiKit.PURPLE, UiKit.GOLD]
## "go" targets: where "Show me" takes the player.
const GO := ["map", "shop", "modes", "album", "coins", "inbox", "profile", "academy", "settings"]

var main
var tester
var pages: Array = []
var more := 0                  # pages left out (see All updates)
var at := 0
var per_view := 1
var area: HBoxContainer
var dots: HBoxContainer
var next_btn: Button
var pill: Label
var _drag_from := -1.0


func _init(m, t) -> void:
	main = m
	tester = t


## Pages for these versions (newest first).
static func build_pages(list: Array) -> Array:
	var out := []
	for e in list:
		var v := str(e.get("version", ""))
		var hs: Array = e.get("highlights", [])
		if hs.is_empty():
			for n in e.get("notes", []):
				hs.append(_page_from_note(str(n)))
		for h in hs:
			var p: Dictionary = (h as Dictionary).duplicate()
			p["version"] = v
			out.append(p)
	return out


## "Side spots on the map: treasure..." -> headline "Side spots on the map".
static func _page_from_note(note: String) -> Dictionary:
	var i := note.find(": ")
	if i > 0 and i <= 40:
		return {"icon": "sparkle", "title": note.substr(0, i), "text": note.substr(i + 2), "raw": note}
	return {"icon": "sparkle", "title": "", "text": note, "raw": note}


func show(list: Array) -> void:
	pages = build_pages(list)
	more = maxi(0, pages.size() - MAX_PAGES)
	pages = pages.slice(0, MAX_PAGES)
	if pages.is_empty():
		show_all()
		return
	at = 0
	per_view = 2 if Layout.wide and pages.size() > 1 else 1
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 16)
	box.custom_minimum_size.x = WIDE_W if per_view == 2 else PHONE_W
	var top := HBoxContainer.new()
	box.add_child(top)
	pill = main._label("", 24)
	pill.add_theme_color_override("font_color", UiKit.CORAL.darkened(0.15))
	pill.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(pill)
	var x: Button = main._button("", func(): main.overlay.visible = false, 24)
	x.flat = true
	x.custom_minimum_size = Vector2(64, 64)
	var xc := CenterContainer.new()
	xc.set_anchors_preset(Control.PRESET_FULL_RECT)
	xc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	x.add_child(xc)
	var xi := UiKit.Icon.new("close", Color(main._ink(), 0.6), 30)
	xi.custom_minimum_size = Vector2(30, 30)
	xc.add_child(xi)
	top.add_child(x)
	area = HBoxContainer.new()
	area.add_theme_constant_override("separation", 24)
	area.custom_minimum_size.y = PAGE_H
	area.mouse_filter = Control.MOUSE_FILTER_STOP
	area.gui_input.connect(_on_input)
	box.add_child(area)
	dots = HBoxContainer.new()
	dots.alignment = BoxContainer.ALIGNMENT_CENTER
	dots.add_theme_constant_override("separation", 10)
	dots.custom_minimum_size.y = 20
	box.add_child(dots)
	next_btn = main._button("", _next, 30)
	main._accent_button(next_btn, UiKit.CORAL)
	next_btn.custom_minimum_size.y = 76
	box.add_child(next_btn)
	var links := HBoxContainer.new()
	box.add_child(links)
	var all: Button = main._button(main.tr("See all updates"), func(): show_all(true), 24)
	all.flat = true
	links.add_child(all)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	links.add_child(gap)
	var fb: Button = main._button(main.tr("Send feedback"), func(): tester.open_feedback(), 24)
	fb.flat = true
	links.add_child(fb)
	for b in [all, fb]:
		b.add_theme_color_override("font_color", Color(main._ink(), 0.7))
		b.add_theme_color_override("font_hover_color", main._ink())
	main._panel(main.tr("What's new"), "", -1, "", [], box)
	_render()


func _views() -> int:
	return ceili(float(pages.size()) / per_view)


func _render() -> void:
	for c in area.get_children():
		c.queue_free()
	var first := at * per_view
	for k in per_view:
		var i := first + k
		if i < pages.size():
			area.add_child(_page(pages[i], i))
		elif per_view > 1:
			var pad := Control.new()
			pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			area.add_child(pad)
	var vers := {}
	for i in range(first, mini(first + per_view, pages.size())):
		vers[pages[i]["version"]] = true
	pill.text = main.tr("New in %s") % ", ".join(vers.keys())
	for c in dots.get_children():
		c.queue_free()
	dots.visible = _views() > 1
	for v in _views():
		var d := Panel.new()
		var sb := StyleBoxFlat.new()
		sb.set_corner_radius_all(6)
		sb.bg_color = UiKit.CORAL if v == at else Color(main._ink(), 0.18)
		d.add_theme_stylebox_override("panel", sb)
		d.custom_minimum_size = Vector2(34 if v == at else 12, 12)
		d.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		dots.add_child(d)
	next_btn.text = main.tr("Next") if at < _views() - 1 else main.tr("Nice!")


func _page(p: Dictionary, i: int) -> Control:
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 10)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tint: Color = TINTS[i % TINTS.size()]
	var art := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(tint, 0.16)
	sb.set_corner_radius_all(26)
	art.add_theme_stylebox_override("panel", sb)
	art.custom_minimum_size.y = 170
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var cc := CenterContainer.new()
	cc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art.add_child(cc)
	var ic := UiKit.Icon.new(str(p.get("icon", "sparkle")), tint, 110)
	ic.custom_minimum_size = Vector2(110, 110)
	cc.add_child(ic)
	v.add_child(art)
	var title: String = main.tr(str(p.get("title", ""))) if str(p.get("title", "")) != "" else ""
	var txt: String = main.tr(str(p.get("text", "")))
	if p.has("raw"):
		# Pages made from a note: translate the whole note, then split it.
		var tp := _page_from_note(main.tr(str(p["raw"])))
		title = tp["title"]
		txt = tp["text"]
	if title != "":
		var t: Label = main._label(title, 34)
		t.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_child(t)
	var d: Label = main._label(txt, 28)
	d.modulate.a = 0.75
	d.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(d)
	var go := str(p.get("go", ""))
	if go.split(":")[0] in GO:
		var b: Button = main._button(main.tr("Show me"), func(): _go(go), 26)
		b.flat = true
		b.add_theme_color_override("font_color", UiKit.CORAL.darkened(0.15))
		b.add_theme_color_override("font_hover_color", UiKit.CORAL)
		b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		v.add_child(b)
	return v


func _next() -> void:
	if at < _views() - 1:
		_turn(1)
	else:
		main.overlay.visible = false


func _turn(step: int) -> void:
	var n := clampi(at + step, 0, _views() - 1)
	if n == at:
		return
	at = n
	Sfx.play("click", 1.2, -10.0, 0.05)
	_render()


## Swipe left for the next page (right in Arabic).
func _on_input(ev: InputEvent) -> void:
	var press := false
	var release := false
	var px := 0.0
	if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT:
		press = ev.pressed
		release = not ev.pressed
		px = ev.position.x
	elif ev is InputEventScreenTouch:
		press = ev.pressed
		release = not ev.pressed
		px = ev.position.x
	if press:
		_drag_from = px
	elif release and _drag_from >= 0.0:
		var dx := px - _drag_from
		_drag_from = -1.0
		if absf(dx) > 60.0:
			var fwd := dx < 0.0
			if main.is_layout_rtl():
				fwd = not fwd
			_turn(1 if fwd else -1)


func _go(where: String) -> void:
	main.overlay.visible = false
	var parts := where.split(":")
	match parts[0]:
		"map": main._open_map()
		"shop": main._open_shop()
		"modes": main._open_modes()
		"album": main._open_album()
		"coins": main.open_coins()
		"inbox": main._open_inbox()
		"profile": main._open_profile()
		"academy": main.academy.open()
		"settings": main._open_settings(parts[1] if parts.size() > 1 else "")


## Every version's full notes, newest first, in a scrolling list.
func show_all(back := false) -> void:
	var box := VBoxContainer.new()
	box.custom_minimum_size.x = 860.0 if Layout.wide else PHONE_W
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.custom_minimum_size.y = minf(820.0, Layout.size.y * 0.6)
	box.add_child(sc)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 14)
	sc.add_child(list)
	for e in Tester.notes():
		if Tester._newer(str(e.get("version", "")), Tester.version()):
			continue
		var card := PanelContainer.new()
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(main._ink(), 0.05)
		sb.set_corner_radius_all(20)
		sb.set_content_margin_all(18)
		card.add_theme_stylebox_override("panel", sb)
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 8)
		card.add_child(v)
		var h := HBoxContainer.new()
		v.add_child(h)
		var vl: Label = main._label(main.tr("Version %s") % e.get("version", ""), 30)
		vl.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		vl.autowrap_mode = TextServer.AUTOWRAP_OFF
		vl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(vl)
		var dl: Label = main._label(str(e.get("date", "")), 22)
		dl.autowrap_mode = TextServer.AUTOWRAP_OFF
		dl.modulate.a = 0.5
		h.add_child(dl)
		for n in e.get("notes", []):
			var l: Label = main._label("•  " + main.tr(str(n)), 25)
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			l.modulate.a = 0.82
			v.add_child(l)
		list.add_child(card)
	var buttons := []
	if back:
		var keep := pages.duplicate()
		buttons.append([main.tr("Back"), func(): _reopen(keep), null])
	buttons.append([main.tr("Close"), func(): main.overlay.visible = false, UiKit.CORAL if not back else null])
	main._panel(main.tr("All updates"), "", -1, "", buttons, box)


func _reopen(keep: Array) -> void:
	var at_was := at
	show([{"version": "", "highlights": keep}])
	# show() stamps the pages with version "" -> restore theirs.
	pages = keep
	at = mini(at_was, _views() - 1)
	_render()
