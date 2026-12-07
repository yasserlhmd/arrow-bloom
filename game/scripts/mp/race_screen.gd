class_name RaceScreen
extends Control
## "Play online" screen: Quick Match lobby, live race view and scoreboards.
## Created by main.gd and freed when the player leaves. All network work is
## in RaceNet; scoring is in RaceRules.

const RACER_COLORS := [Color("#FF7A3D"), Color("#0EA5E9"), Color("#22A06B"), Color("#8B5CF6")]

var main: Node
var net: RaceNet
var pal: Dictionary

var lobby: Control
var race: Control
var result: Control
var name_edit: LineEdit
var find_btn: Button
var cancel_btn: Button
var status_label: Label
var dots: SearchDots

var board: BoardView
var round_label: Label
var timer_label: Label
var rows_box: VBoxContainer
var rows := {}            # racer id -> RacerRow
var count_label: Label
var hint_label: Label

var my_c := 0
var my_m := 0
var my_h := RaceRules.HEARTS
var my_fin := -1
var my_out := false
var _counting := -1.0


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	pal = main.pal
	var bg := ColorRect.new()
	bg.color = pal["bg"]
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	net = RaceNet.new()
	add_child(net)
	net.status.connect(func(t): if status_label: status_label.text = t)
	net.matched.connect(_on_matched)
	net.round_started.connect(_on_round_started)
	net.racer_updated.connect(func(_id): _refresh_rows())
	net.round_finished.connect(_on_round_finished)
	net.match_finished.connect(_on_match_finished)
	_build_lobby()
	_build_race()
	result = Control.new()
	result.set_anchors_preset(Control.PRESET_FULL_RECT)
	result.visible = false
	add_child(result)
	_show_view(lobby)


# ---------------------------------------------------------------- helpers

func _ink() -> Color:
	return pal["ink"]


func _btn(kind: String, text: String, cb: Callable, color = null, font := 30) -> Button:
	var b: Button = main._button(text, cb, font)
	if kind != "":
		var h := HBoxContainer.new()
		b.text = ""
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.set_anchors_preset(Control.PRESET_FULL_RECT)
		h.alignment = BoxContainer.ALIGNMENT_CENTER
		h.add_theme_constant_override("separation", 12)
		b.add_child(h)
		var fg: Color = pal["button_text"] if color == null else Color.WHITE
		var ic := UiKit.Icon.new(kind, fg, font * 1.2)
		ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		h.add_child(ic)
		if text != "":
			var l := Label.new()
			l.text = text
			l.add_theme_font_size_override("font_size", font)
			l.add_theme_color_override("font_color", fg)
			l.mouse_filter = Control.MOUSE_FILTER_IGNORE
			h.add_child(l)
		b.custom_minimum_size.y = font * 2.6
		if text == "":
			b.custom_minimum_size.x = font * 2.6
	if color != null:
		main._accent_button(b, color)
	return b


func _show_view(v: Control) -> void:
	lobby.visible = v == lobby
	race.visible = v == race


func _name() -> String:
	var n := str(Save.data.get("mp_name", ""))
	if n == "":
		n = "Player %d" % (randi() % 900 + 100)
		Save.data["mp_name"] = n
		Save.save()
	return n


# ---------------------------------------------------------------- lobby

func _build_lobby() -> void:
	lobby = Control.new()
	lobby.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(lobby)
	var close := _btn("home", "", leave, null, 26)
	close.position = Vector2(24, 28)
	lobby.add_child(close)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_CENTER)
	v.grow_horizontal = Control.GROW_DIRECTION_BOTH
	v.grow_vertical = Control.GROW_DIRECTION_BOTH
	v.custom_minimum_size.x = 560
	v.add_theme_constant_override("separation", 22)
	lobby.add_child(v)
	var ic := UiKit.Icon.new("friends", _ink(), 120)
	ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	v.add_child(ic)
	v.add_child(main._label("Play online", 52))
	var sub: Label = main._label("Race up to 3 players on the same board. 3 rounds, best total wins.", 24)
	sub.modulate.a = 0.75
	v.add_child(sub)
	var nr := HBoxContainer.new()
	nr.add_theme_constant_override("separation", 12)
	v.add_child(nr)
	var nl: Label = main._label("Your name", 24)
	nl.autowrap_mode = TextServer.AUTOWRAP_OFF
	nr.add_child(nl)
	name_edit = LineEdit.new()
	name_edit.text = _name()
	name_edit.max_length = 14
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_edit.add_theme_font_size_override("font_size", 28)
	name_edit.add_theme_color_override("font_color", _ink())
	var sb := StyleBoxFlat.new()
	sb.bg_color = pal["panel"]
	sb.border_color = Color(_ink(), 0.25)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(18)
	sb.set_content_margin_all(14)
	name_edit.add_theme_stylebox_override("normal", sb)
	name_edit.add_theme_stylebox_override("focus", sb)
	name_edit.text_changed.connect(func(t):
		Save.data["mp_name"] = RaceNet._clean_name(t)
		Save.save())
	nr.add_child(name_edit)
	find_btn = _btn("friends", "Find players", _find, UiKit.CORAL, 34)
	v.add_child(find_btn)
	dots = SearchDots.new()
	dots.ink = _ink()
	dots.custom_minimum_size.y = 40
	dots.visible = false
	v.add_child(dots)
	status_label = main._label("", 26)
	v.add_child(status_label)
	cancel_btn = _btn("close", "Cancel", func():
		net.leave()
		_reset_lobby(), null, 26)
	cancel_btn.visible = false
	v.add_child(cancel_btn)
	var g := HBoxContainer.new()
	g.add_theme_constant_override("separation", 16)
	v.add_child(g)
	var how := _btn("hint", "Scoring", _open_rules, null, 24)
	how.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g.add_child(how)
	var st := _btn("stats", "My stats", _open_stats, null, 24)
	st.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g.add_child(st)


func _find() -> void:
	Save.data["mp_name"] = RaceNet._clean_name(name_edit.text)
	Save.save()
	find_btn.visible = false
	name_edit.editable = false
	cancel_btn.visible = true
	dots.visible = true
	net.find_match(Save.data["mp_name"])


func _reset_lobby() -> void:
	find_btn.visible = true
	name_edit.editable = true
	cancel_btn.visible = false
	dots.visible = false
	status_label.text = ""


func _on_matched() -> void:
	cancel_btn.visible = false


func _open_rules() -> void:
	var t := "Everyone gets the same board at the same time.\n\n" \
		+ "+%d  for every arrow you clear\n" % RaceRules.PER_ARROW \
		+ "%d  for every mis-tap (and a heart)\n" % RaceRules.PER_MISS \
		+ "+50 / 30 / 20 / 10  for finishing 1st / 2nd / 3rd / 4th\n" \
		+ "+1  for every second left on the %d s clock\n" % RaceRules.ROUND_SECONDS \
		+ "+%d  for finishing with no mis-taps\n\n" % RaceRules.CLEAN_BONUS \
		+ "Lose all %d hearts and you're out for the round, but you keep your points. " % RaceRules.HEARTS \
		+ "After %d rounds the highest total wins. Hints and boosters are off so it's fair. " % RaceRules.ROUNDS \
		+ "Empty seats are filled by bots, marked with a robot."
	_popup("Scoring", t, [["Got it", func(): _close_popup(), UiKit.CORAL, "play"]])


func _open_stats() -> void:
	_popup("My online stats", RaceRules.stats_text(), [["Close", func(): _close_popup(), null, "close"]])


# ---------------------------------------------------------------- race view

func _build_race() -> void:
	race = Control.new()
	race.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(race)
	var top := HBoxContainer.new()
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.offset_left = 24
	top.offset_right = -24
	top.offset_top = 28
	top.offset_bottom = 100
	top.add_theme_constant_override("separation", 16)
	race.add_child(top)
	top.add_child(_btn("close", "", _confirm_leave, null, 26))
	round_label = main._label("Round 1 of 3", 30)
	round_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	round_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	top.add_child(round_label)
	timer_label = main._label("2:00", 32)
	timer_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	timer_label.custom_minimum_size.x = 100
	top.add_child(timer_label)
	rows_box = VBoxContainer.new()
	rows_box.set_anchors_preset(Control.PRESET_TOP_WIDE)
	rows_box.offset_left = 24
	rows_box.offset_right = -24
	rows_box.offset_top = 112
	rows_box.offset_bottom = 380
	rows_box.add_theme_constant_override("separation", 6)
	race.add_child(rows_box)
	board = BoardView.new()
	board.set_anchors_preset(Control.PRESET_FULL_RECT)
	board.offset_top = 390
	board.offset_bottom = -90
	race.add_child(board)
	board.escaped.connect(_on_escaped)
	board.wrong_tap.connect(_on_wrong)
	board.locked_tap.connect(func(_i): hint_label.text = "Locked: clear the arrow with the key first")
	hint_label = main._label("", 24)
	hint_label.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	hint_label.offset_top = -80
	hint_label.offset_bottom = -30
	hint_label.modulate.a = 0.8
	race.add_child(hint_label)
	count_label = main._label("", 160)
	count_label.set_anchors_preset(Control.PRESET_FULL_RECT)
	count_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	count_label.offset_top = 390
	count_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	count_label.add_theme_color_override("font_color", UiKit.CORAL)
	count_label.add_theme_constant_override("outline_size", 18)
	count_label.add_theme_color_override("font_outline_color", pal["bg"])
	race.add_child(count_label)


func _on_round_started(n: int, level: Dictionary) -> void:
	_close_popup()
	_show_view(race)
	round_label.text = "Round %d of %d" % [n, RaceRules.ROUNDS]
	timer_label.text = "%d:%02d" % [RaceRules.ROUND_SECONDS / 60, RaceRules.ROUND_SECONDS % 60]
	my_c = 0
	my_m = 0
	my_h = RaceRules.HEARTS
	my_fin = -1
	my_out = false
	board.load_level(level, pal)
	board.locked = true
	hint_label.text = "Same board for everyone. Clear it first!"
	Sfx.set_mood((n + int(level.get("seed", 0))) % Sfx.MOODS.size())
	for c in rows_box.get_children():
		c.queue_free()
	rows.clear()
	var ids: Array = net.racers.keys()
	ids.sort_custom(func(a, b): return a == net.my_id or (b != net.my_id and str(a) < str(b)))
	var i := 0
	for id in ids:
		var row := RacerRow.new()
		row.custom_minimum_size.y = 60
		row.ink = _ink()
		row.panel = pal["panel"]
		row.color = RACER_COLORS[i % RACER_COLORS.size()]
		row.me = id == net.my_id
		rows_box.add_child(row)
		rows[id] = row
		i += 1
	_refresh_rows()
	_counting = RaceNet.COUNTDOWN


func _refresh_rows() -> void:
	var data := {}
	for id in net.racers:
		var r: Dictionary = net.racers[id]
		data[id] = {"c": r["c"], "tot": r["tot"], "m": r["m"], "fin": r["fin"]}
	var live := RaceRules.score_round(data)
	var finishers: Array = []
	for id in net.racers:
		if int(net.racers[id]["fin"]) >= 0:
			finishers.append(id)
	finishers.sort_custom(func(a, b): return int(net.racers[a]["fin"]) < int(net.racers[b]["fin"]))
	for row in live:
		var id = row["id"]
		if not rows.has(id):
			continue
		var r: Dictionary = net.racers[id]
		var rr: RacerRow = rows[id]
		rr.label = ("You" if id == net.my_id else str(r["n"]))
		rr.bot = r["bot"]
		rr.frac = 0.0 if int(r["tot"]) == 0 else float(r["c"]) / float(r["tot"])
		rr.hearts = int(r["h"])
		rr.score = int(row["score"])
		var gone: bool = id != net.my_id and not r["bot"] and net._now - float(r["seen"]) > RaceNet.SILENT_OUT
		if int(r["fin"]) >= 0:
			rr.state = _ordinal(finishers.find(id) + 1)
		elif r["out"]:
			rr.state = "Out"
		elif gone:
			rr.state = "Left"
		else:
			rr.state = ""
		rr.queue_redraw()


static func _ordinal(n: int) -> String:
	return ["1st", "2nd", "3rd", "4th"][clampi(n - 1, 0, 3)]


func _report() -> void:
	net.report(my_c, board.state.arrows.size(), my_m, my_h, my_fin, my_out)


func _on_escaped(ids: Array, _cells: int, _coins: int, _chain: bool) -> void:
	my_c += ids.size()
	if board.state.remaining == 0 and my_fin < 0:
		my_fin = int(net.clock * 1000)
		hint_label.text = "Cleared in %.1f s!" % (my_fin / 1000.0)
	_report()


func _on_wrong(_arrow: int, repeated: bool) -> void:
	if repeated:
		hint_label.text = "Still blocked: no heart lost"
		return
	my_m += 1
	my_h -= 1
	Sfx.play("heart", 1.0, -3.0)
	if my_h <= 0:
		my_out = true
		board.locked = true
		Sfx.play("lose")
		hint_label.text = "Out of hearts. Your points still count."
	else:
		hint_label.text = "Blocked! %d heart%s left" % [my_h, "" if my_h == 1 else "s"]
	_report()


func _process(delta: float) -> void:
	if _counting > -1.0:
		var before := ceili(_counting)
		_counting -= delta
		var now := ceili(_counting)
		if _counting > 0.0:
			count_label.text = str(now)
			if now != before:
				Sfx.play("tick")
		elif _counting > -0.7:
			if count_label.text != "GO!":
				count_label.text = "GO!"
				board.locked = false
				Sfx.play("unlock")
				net.go()
		else:
			count_label.text = ""
			_counting = -1.0
	if race.visible and net.phase == "racing":
		var left := maxf(0.0, RaceRules.ROUND_SECONDS - net.clock)
		timer_label.text = "%d:%02d" % [int(ceil(left)) / 60, int(ceil(left)) % 60]
		timer_label.add_theme_color_override("font_color", Color("#E5484D") if left < 15.0 else _ink())
		if left <= 0.0 and my_fin < 0 and not my_out:
			my_out = true
			board.locked = true
			hint_label.text = "Time's up!"
			_report()


# ---------------------------------------------------------------- results

func _on_round_finished(n: int, rows_data: Array) -> void:
	board.locked = true
	if n >= RaceRules.ROUNDS:
		return # match_finished shows the final board
	var box := _table(rows_data, false)
	_popup("Round %d results" % n, "", [], box)
	var next: Label = main._label("Next round starting…", 24)
	next.modulate.a = 0.7
	box.add_child(next)


func _on_match_finished(rows_data: Array) -> void:
	var my_place := 0
	for r in rows_data:
		if r["id"] == net.my_id:
			my_place = int(r["place"])
	var title := "You won!" if my_place == 1 else "%s place" % _ordinal(my_place)
	if my_place == 1:
		Sfx.play("bloom")
		board.confetti(80)
	var box := _table(rows_data, true)
	_popup(title, "", [
		["Rematch", func():
			net.rematch()
			status_label.text = "Waiting for others…", UiKit.CORAL, "again"],
		["Leave", leave, null, "home"],
	], box)


## Scoreboard rows. Final board shows totals and round wins; a round board
## shows how each score was made.
func _table(data: Array, final: bool) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	for r in data:
		var id = r["id"]
		var info: Dictionary = net.racers.get(id, {"n": "Player", "bot": false})
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 12)
		box.add_child(line)
		var place: Label = main._label(str(r["place"]), 34)
		place.custom_minimum_size.x = 44
		place.add_theme_color_override("font_color", UiKit.GOLD if int(r["place"]) == 1 else _ink())
		line.add_child(place)
		if int(r["place"]) == 1:
			line.add_child(UiKit.Icon.new("trophy", UiKit.GOLD, 34))
		elif info["bot"]:
			line.add_child(UiKit.Icon.new("bot", Color(_ink(), 0.6), 34))
		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_theme_constant_override("separation", 0)
		line.add_child(col)
		var nm: Label = main._label(("You" if id == net.my_id else str(info["n"])) + ("  (bot)" if info["bot"] else ""), 28)
		nm.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		col.add_child(nm)
		var detail := ""
		if final:
			detail = "%d round win%s · %d mis-tap%s" % [r["wins"], "" if r["wins"] == 1 else "s", r["misses"], "" if r["misses"] == 1 else "s"]
		else:
			var parts := ["%d arrows +%d" % [r["arrows"], r["arrows"] * RaceRules.PER_ARROW]]
			if r["misses"] > 0:
				parts.append("mis-taps %d" % (r["misses"] * RaceRules.PER_MISS))
			if r["place_bonus"] > 0:
				parts.append("finish +%d" % r["place_bonus"])
			if r["speed"] > 0:
				parts.append("speed +%d" % r["speed"])
			if r["clean"] > 0:
				parts.append("clean +%d" % r["clean"])
			detail = " · ".join(parts)
		var dl: Label = main._label(detail, 19)
		dl.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		dl.modulate.a = 0.7
		col.add_child(dl)
		var sc: Label = main._label(str(r["total"] if final else r["score"]), 36)
		sc.autowrap_mode = TextServer.AUTOWRAP_OFF
		line.add_child(sc)
	return box


func _popup(title: String, body: String, buttons: Array, custom: Control = null) -> void:
	_close_popup()
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.45)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	result.add_child(dim)
	var p := PanelContainer.new()
	p.set_anchors_preset(Control.PRESET_CENTER)
	p.grow_horizontal = Control.GROW_DIRECTION_BOTH
	p.grow_vertical = Control.GROW_DIRECTION_BOTH
	p.custom_minimum_size.x = 620
	result.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 20)
	p.add_child(v)
	v.add_child(main._label(title, 42))
	if body != "":
		var bl: Label = main._label(body, 24)
		bl.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		v.add_child(bl)
	if custom:
		v.add_child(custom)
	for b in buttons:
		v.add_child(_btn(b[3], b[0], b[1], b[2], 30))
	result.visible = true


func _close_popup() -> void:
	for c in result.get_children():
		c.queue_free()
	result.visible = false


func _confirm_leave() -> void:
	_popup("Leave the race?", "Your score for this match won't count.", [
		["Keep racing", func(): _close_popup(), UiKit.GREEN, "play"],
		["Leave", leave, null, "home"],
	])


## Android back button.
func back() -> void:
	if result.visible and net.phase not in ["round_over", "match_over"]:
		_close_popup()
	elif race.visible and net.phase in ["countdown", "racing"]:
		_confirm_leave()
	else:
		leave()


func leave() -> void:
	net.leave()
	main.close_online()


# ---------------------------------------------------------------- widgets

class RacerRow extends Control:
	var label := ""
	var bot := false
	var me := false
	var frac := 0.0
	var hearts := 3
	var score := 0
	var state := ""
	var color := Color.ORANGE
	var ink := Color.BLACK
	var panel := Color.WHITE
	var _shown := 0.0

	func _process(delta: float) -> void:
		if absf(_shown - frac) > 0.001:
			_shown = move_toward(_shown, frac, delta * 1.5)
			queue_redraw()

	func _draw() -> void:
		var f := get_theme_default_font()
		var r := Rect2(Vector2.ZERO, size)
		draw_style_box(_box(Color(panel, 1.0) if me else Color(panel, 0.6), Color(color, 0.9) if me else Color(0, 0, 0, 0)), r)
		var x := 16.0
		if bot:
			UiKit.draw_icon(self, "bot", Vector2(x + 14, size.y / 2), 14, Color(ink, 0.6))
			x += 36
		draw_string(f, Vector2(x, size.y / 2 + 9), label, HORIZONTAL_ALIGNMENT_LEFT, 150, 24, ink)
		# Progress bar.
		var bar := Rect2(Vector2(200, size.y / 2 - 9), Vector2(size.x - 200 - 210, 18))
		draw_style_box(_box(Color(ink, 0.12), Color(0, 0, 0, 0), 9), bar)
		if _shown > 0.0:
			draw_style_box(_box(color, Color(0, 0, 0, 0), 9), Rect2(bar.position, Vector2(maxf(18, bar.size.x * _shown), bar.size.y)))
		# Hearts.
		for i in 3:
			var c := Vector2(size.x - 196 + i * 22, size.y / 2)
			var col := Color("#E5484D") if i < hearts else Color(ink, 0.2)
			draw_circle(c + Vector2(-3.5, -2), 4.5, col)
			draw_circle(c + Vector2(3.5, -2), 4.5, col)
			draw_colored_polygon(PackedVector2Array([c + Vector2(-8, -0.5), c + Vector2(8, -0.5), c + Vector2(0, 8)]), col)
		var txt := state if state != "" else str(score)
		var col2 := UiKit.GREEN if state.ends_with("st") or state.ends_with("nd") or state.ends_with("rd") or state.ends_with("th") else ink
		if state in ["Out", "Left"]:
			col2 = Color(ink, 0.5)
		draw_string(f, Vector2(size.x - 120, size.y / 2 + 10), txt, HORIZONTAL_ALIGNMENT_RIGHT, 104, 26, col2)

	func _box(bg: Color, border: Color, radius := 16) -> StyleBoxFlat:
		var sb := StyleBoxFlat.new()
		sb.bg_color = bg
		sb.border_color = border
		sb.set_border_width_all(3 if border.a > 0 else 0)
		sb.set_corner_radius_all(radius)
		return sb


class SearchDots extends Control:
	var ink := Color.BLACK
	var t := 0.0

	func _process(delta: float) -> void:
		t += delta
		queue_redraw()

	func _draw() -> void:
		for i in 4:
			var u := sin(t * 5.0 - i * 0.7) * 0.5 + 0.5
			draw_circle(Vector2(size.x / 2 - 60 + i * 40, size.y / 2 - u * 8), 8 + u * 3, Color(RACER_COLORS[i], 0.5 + u * 0.5))
