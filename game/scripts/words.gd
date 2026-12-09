class_name Words
extends RefCounted
## "Words to know": the game's glossary, one name per idea (approved Dec 2026).
## The words live in res://academy/words/words.json (English; Arabic in
## i18n/ar.json like every other string). Shown as a page in the Academy and
## as a panel from the "?" legend on the play screen.
##
## Each word: {w: name, d: one kid-friendly line, icon, needs}.
##   icon  "lg:<kind>" a Guide.LegendIcon, "ui:<name>" a UiKit.Icon, "bloom" the logo mark.
##   needs ""        always shown
##         "level:N" shown once the player has reached level N, else "Coming up"
##         "drops"   shown when the bloom-seed feature is in this build
## tools/check_i18n.py also fails when a player-facing string uses a word the
## glossary retired (RETIRED_EN / RETIRED_AR there).

const PATH := "res://academy/words/words.json"
static var _data: Array = []


static func data() -> Array:
	if _data.is_empty():
		var f := FileAccess.open(PATH, FileAccess.READ)
		if f:
			var d = JSON.parse_string(f.get_as_text())
			if d is Array:
				_data = d
	return _data


static func count() -> int:
	var n := 0
	for g in data():
		n += (g["words"] as Array).size()
	return n


static func is_open(w: Dictionary) -> bool:
	var needs: String = w.get("needs", "")
	if needs == "":
		return true
	if needs.begins_with("level:"):
		return int(Save.data.get("level", 1)) >= int(needs.substr(6))
	if needs == "drops":
		return ResourceLoader.exists("res://scripts/drops.gd")
	return true


static func icon_for(spec: String, ink: Color) -> Control:
	var c: Control
	if spec.begins_with("lg:"):
		var li := Guide.LegendIcon.new()
		li.kind = spec.substr(3)
		li.ink = ink
		c = li
	elif spec == "bloom":
		var b := UiKit.BloomLogo.new()
		b.idle = false
		b.ink = ink
		c = b
	else:
		c = UiKit.Icon.new(spec.substr(3) if spec.begins_with("ui:") else spec, ink, 40)
	c.custom_minimum_size = Vector2(74, 56)
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


## The whole list in a scroll box. focus = an English group name to scroll to.
static func build_list(ink: Color, rtl: bool, focus := "", min_size := Vector2.ZERO) -> ScrollContainer:
	var scroll := ScrollContainer.new()
	scroll.name = "Words"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = min_size
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	scroll.add_child(box)
	var target: Control = null
	for g in data():
		var head := Label.new()
		head.text = TranslationServer.translate(g["group"])
		head.add_theme_font_size_override("font_size", 28)
		head.add_theme_color_override("font_color", Color(ink, 0.75))
		head.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if rtl else HORIZONTAL_ALIGNMENT_LEFT
		box.add_child(head)
		if g["group"] == focus:
			target = head
		for w in g["words"]:
			box.add_child(_row(w, ink, rtl))
	if target:
		var t := target
		scroll.ready.connect(func():
			await scroll.get_tree().process_frame
			await scroll.get_tree().process_frame
			if is_instance_valid(scroll) and is_instance_valid(t):
				scroll.scroll_vertical = int(t.position.y))
	return scroll


static func _row(w: Dictionary, ink: Color, rtl: bool) -> Control:
	var open := is_open(w)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ic := icon_for(w["icon"], ink if open else Color(ink, 0.35))
	if not open:
		ic.modulate.a = 0.5
	row.add_child(ic)
	var tv := VBoxContainer.new()
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.add_theme_constant_override("separation", 0)
	tv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(tv)
	var n := Label.new()
	n.text = TranslationServer.translate(w["w"])
	n.add_theme_font_size_override("font_size", 25)
	n.add_theme_color_override("font_color", ink if open else Color(ink, 0.5))
	n.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if rtl else HORIZONTAL_ALIGNMENT_LEFT
	tv.add_child(n)
	var d := Label.new()
	d.text = TranslationServer.translate(w["d"]) if open else TranslationServer.translate("Coming up")
	d.add_theme_font_size_override("font_size", 20)
	d.add_theme_color_override("font_color", Color(ink, 0.72 if open else 0.4))
	d.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	d.custom_minimum_size.x = 260
	d.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT if rtl else HORIZONTAL_ALIGNMENT_LEFT
	tv.add_child(d)
	return row
