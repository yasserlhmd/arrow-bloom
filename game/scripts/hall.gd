class_name PuzzleHall
extends RefCounted
## Puzzle Hall: a place to find boards worth playing again.
##
## - Classics (ours, offline): the last two weeks of daily puzzles and the
##   hardest levels the player has unlocked.
## - Players' boards (online, Nakama: server/modules/hall.lua): boards made
##   in the editor, published after the creator beat them. Sections Trending,
##   Hall of Fame and New are ranked on the device by HallRank.
##
## The online part talks to the `Backend` autoload (game/scripts/net/), or to
## any object set as `backend` with `online` and `hall_rpc(id, dict)` (tests).
## Backend API: `online`, `await call_rpc(id, dict)` -> Dictionary ({error} on failure).

const TABS := [["Trending", "flame"], ["Hall of Fame", "star"], ["New", "plus"], ["Classics", "album"]]
const CLASSIC_DAYS := 14

signal loaded

var main: Node
var fr: FreeRun
var screen: Control
var backend: Object = null
var tab := 0
var items: Array = []        # boards from hall_list
var by_id := {}              # board id -> item
var badges := {}
var now := 0
var loading := false
var _list: VBoxContainer
var _status: Label
var _coin: Array


func _init(m: Node, free_run: FreeRun) -> void:
	main = m
	fr = free_run


func _backend() -> Object:
	if backend:
		return backend
	return main.get_node_or_null("/root/Backend")


func online() -> bool:
	var b := _backend()
	return b != null and bool(b.get("online"))


## One RPC; returns {} with "error" on failure.
func _rpc(id: String, payload: Dictionary) -> Dictionary:
	var b := _backend()
	if b == null:
		return {"error": "offline"}
	var r
	if b.has_method("hall_rpc"):   # test doubles
		r = await b.hall_rpc(id, payload)
	else:
		r = await b.call("call_rpc", id, payload)
	return r if r is Dictionary else {"error": "bad reply"}


func creator_name() -> String:
	var n := str(Save.data.get("mp_name", ""))
	return n if n != "" else tr("Player")


# ---------------------------------------------------------------- data

func refresh() -> void:
	if loading:
		await loaded
		return
	if not online():
		_render()
		return
	loading = true
	_render()
	var all := []
	var cursor = null
	for page in 5:
		var req := {}
		if cursor:
			req["cursor"] = cursor
		var r := await _rpc("hall_list", req)
		if r.has("error"):
			break
		all.append_array(r.get("boards", []))
		now = int(r.get("now", Time.get_unix_time_from_system()))
		cursor = r.get("cursor", null)
		if cursor == null or str(cursor) == "":
			break
	loading = false
	items = all
	by_id.clear()
	for it in items:
		by_id[it["id"]] = it
	badges = HallRank.badges(items)
	_render()
	loaded.emit()


func publish(level: Dictionary, title: String) -> Dictionary:
	var r := await _rpc("hall_publish", {"code": BoardCode.encode(level), "name": title, "by": creator_name()})
	if not r.has("error"):
		Analytics.track("hall_publish", {"arrows": level["arrows"].size()})
	return r


func record(id: String, what: Dictionary) -> void:
	if id == "" or not online():
		return
	var req := what.duplicate()
	req["id"] = id
	await _rpc("hall_stat", req)


# ---------------------------------------------------------------- screen

func open(start_tab := -1) -> void:
	if start_tab >= 0:
		tab = start_tab
	elif not online():
		tab = 3
	if screen:
		screen.queue_free()
	screen = _build()
	main.add_child(screen)
	main.move_child(screen, main.play.get_index() + 1)
	main._show(screen)
	_fit_coin.call_deferred()
	refresh()


func _build() -> Control:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.name = "PuzzleHall"
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	var side := 28.0
	Layout.column(root, main.COLUMN)
	v.offset_left = side
	v.offset_right = -side
	v.offset_top = 30
	v.offset_bottom = -30
	v.add_theme_constant_override("separation", 14)
	root.add_child(v)
	var hdr: Array = main._header(tr("Puzzle Hall"), func(): main._show(main.home))
	hdr[1][1].text = str(Save.coins())
	_coin = hdr[1]
	v.add_child(hdr[0])
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 8)
	var buttons: Array[Button] = []
	for k in TABS.size():
		var b: Button = main._button("", func(): pass, 18)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size.y = 88
		var vb := VBoxContainer.new()
		vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		vb.set_anchors_preset(Control.PRESET_FULL_RECT)
		vb.alignment = BoxContainer.ALIGNMENT_CENTER
		b.add_child(vb)
		var ic := UiKit.Icon.new(TABS[k][1], main.pal["button_text"], 32)
		ic.name = "Icon"
		ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		vb.add_child(ic)
		var l := Label.new()
		l.name = "Text"
		l.text = TABS[k][0]
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.add_theme_font_size_override("font_size", 18)
		l.add_theme_color_override("font_color", main.pal["button_text"])
		vb.add_child(l)
		buttons.append(b)
		tabs.add_child(b)
	for k in buttons.size():
		buttons[k].pressed.connect(func():
			tab = k
			for j in buttons.size():
				fr._set_selected(buttons[j], j == k, FreeRun.ACCENT)
			_render())
		fr._set_selected(buttons[k], k == tab, FreeRun.ACCENT)
	v.add_child(tabs)
	_status = main._label("", 22)
	_status.modulate.a = 0.75
	v.add_child(_status)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 12)
	scroll.add_child(_list)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.add_child(fr.icon_button("pencil", tr("Make a board"), fr.open_editor, null, 24))
	row.add_child(fr.icon_button("restart", tr("Refresh"), refresh, null, 24))
	v.add_child(row)
	return root


## The ids shown on the current tab, best first.
func section_ids() -> Array:
	match tab:
		0: return HallRank.trending(items, now)
		1: return HallRank.hall_of_fame(items)
		2: return HallRank.newest(items, now)
	return []


func _render() -> void:
	if not _list or not is_instance_valid(_list):
		return
	for c in _list.get_children():
		c.queue_free()
	if tab == 3:
		_status.text = tr("Our picks: recent daily puzzles and the hardest levels you've unlocked. Playing a board again pays no coins.")
		for c in classics():
			_list.add_child(_card(c["level"], c["title"], c["sub"], "", func(): fr.play_board(c["level"], c["title"], false)))
		return
	if not online():
		_status.text = tr("Players' boards need an internet connection. Classics work offline.")
		return
	if loading and items.is_empty():
		_status.text = tr("Loading boards...")
		return
	var ids := section_ids()
	_status.text = [
		tr("Boards players love this week."),
		tr("The best boards of all time (at least %d players).") % HallRank.FAME_MIN_PLAYERS,
		tr("Fresh boards from the last %d days. Be one of the first to try them.") % HallRank.NEW_DAYS,
	][tab]
	if ids.is_empty():
		_status.text += tr("\nNothing here yet. Make a board and publish it!")
	for id in ids:
		var it: Dictionary = by_id.get(id, {})
		if it.is_empty():
			continue
		var l := BoardCode.decode(str(it.get("code", "")))
		if l.is_empty():
			continue
		var a: Dictionary = it.get("agg", {})
		var players := int(a.get("players", 0))
		var finish := 0 if players == 0 else int(round(100.0 * int(a.get("finishers", 0)) / players))
		var sub := tr("%d players  ·  %d%% finish  ·  %d likes") % [players, finish, int(a.get("likes", 0))]
		var by := tr("by %s") % str(it.get("by", tr("Player")))
		var badge := str(badges.get(str(it.get("by_id", "")), ""))
		var title := str(it.get("name", tr("Board")))
		var hid := str(id)
		_list.add_child(_card(l, title, sub, by + ("  ·  " + badge if badge != "" else ""), func(): play_hall(hid)))


func play_hall(id: String) -> void:
	var it: Dictionary = by_id.get(id, {})
	var l := BoardCode.decode(str(it.get("code", "")))
	if l.is_empty():
		return
	fr.play_board(l, str(it.get("name", tr("Board"))), false, id)
	record(id, {"played": true})


## Recent daily puzzles and the hardest unlocked levels.
func classics() -> Array:
	var out := []
	var today := int(Time.get_unix_time_from_datetime_string(Time.get_date_string_from_system()))
	for d in range(1, CLASSIC_DAYS + 1):
		var date := Time.get_date_dict_from_unix_time(today - d * 86400)
		var day_seed: int = date["year"] * 10000 + date["month"] * 100 + date["day"]
		var title := tr("Daily · %s") % Time.get_date_string_from_unix_time(today - d * 86400)
		var l := LevelSource.get_seeded(day_seed, title)
		if not l.is_empty():
			out.append({"level": l, "title": title, "sub": tr("%d arrows") % l["arrows"].size()})
	var unlocked := mini(int(Save.data.get("level", 1)), LevelSource.count())
	var levels := []
	for n in range(1, unlocked + 1):
		var l := LevelSource.get_level(n) if n <= LevelSource._pack.size() else {}
		if not l.is_empty():
			levels.append([float(l.get("difficulty", 0.0)), n, l])
	levels.sort_custom(func(a, b): return a[0] > b[0])
	for e in levels.slice(0, 10):
		var stars := int(Save.data["stars"].get(str(e[1]), 0))
		out.append({"level": e[2], "title": tr("Level %d · %s") % [e[1], e[2].get("name", "")], "sub": tr("Hard level  ·  your best: %d of 3 stars") % stars})
	return out


func _card(level: Dictionary, title: String, sub: String, by: String, play_cb: Callable) -> Control:
	var card := PanelContainer.new()
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 14)
	card.add_child(h)
	var th := Thumb.new()
	th.level = level
	th.ink = main._ink()
	th.custom_minimum_size = Vector2(110, 110)
	h.add_child(th)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_child(info)
	for t in [[title, 26, 1.0], [by, 20, 0.8], [sub, 20, 0.7]]:
		if t[0] == "":
			continue
		var l: Label = main._label(t[0], t[1])
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		l.modulate.a = t[2]
		info.add_child(l)
	var b := fr.icon_button("play", tr("Play"), play_cb, UiKit.CORAL, 22)
	b.size_flags_horizontal = Control.SIZE_SHRINK_END
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	b.custom_minimum_size = Vector2(130, 70)
	h.add_child(b)
	return card


func _fit_coin() -> void:
	if not _coin.is_empty() and is_instance_valid(_coin[0]):
		main._fit_pill(_coin)


## Small picture of a board for the list.
class Thumb extends Control:
	var level: Dictionary
	var ink := Color.BLACK

	func _draw() -> void:
		if level.is_empty():
			return
		var w := float(level["width"])
		var h := float(level["height"])
		var c := minf(size.x / w, size.y / h)
		var o := (size - Vector2(w, h) * c) / 2.0
		draw_rect(Rect2(o, Vector2(w, h) * c), Color(ink, 0.06))
		for a in level["arrows"]:
			var col := ink
			match str(a.get("kind", "Normal")):
				"Chain": col = BoardView.CHAIN_COLOR
				"Coin": col = BoardView.COIN_COLOR
			if a.get("two_way", false):
				col = BoardView.TWO_WAY_COLOR
			var pts := PackedVector2Array()
			for cell in a["cells"]:
				pts.append(o + (Vector2(float(cell[0]), float(cell[1])) + Vector2(0.5, 0.5)) * c)
			if pts.size() >= 2:
				draw_polyline(pts, col, maxf(1.0, c * 0.3))
			var dv: Vector2 = Vector2(BoardCode.STEP[BoardCode.DIRS.find(str(a["dir"]))])
			var tip: Vector2 = pts[-1] + dv * c * 0.45
			draw_colored_polygon(PackedVector2Array([tip, pts[-1] + dv.orthogonal() * c * 0.32, pts[-1] - dv.orthogonal() * c * 0.32]), col)
