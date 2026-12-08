class_name BoardEditor
extends RefCounted
## Level editor: players draw their own board, the editor checks live that it
## can be solved, then they test it and share it as a code or link. A friend
## opens the code from Free run (or the web link) and plays the same board.
##
## Tools: Draw (drag from tail to head; tap an empty cell for a one-cell
## arrow, tap it again to turn it), Flip (swap head and tail), Type (plain,
## two-way, chain, coin), Lock (tap the arrow to lock, then its key), Erase.

const TOOLS := [
	["draw", "Draw", "arrow"], ["flip", "Flip", "restart"], ["type", "Type", "custom"],
	["lock", "Lock", "lock"], ["erase", "Erase", "erase"],
]
const OK_COLOR := Color("#22A06B")
const BAD_COLOR := Color("#E5484D")

var main: Node
var fr: FreeRun
var screen: Control
var _coin: Array          # header coin pill
var view: EditorView
var w := 7
var h := 9
var arrows: Array = []      # level JSON form
var tool := "draw"
var lock_pick := -1         # arrow waiting for its key
var history: Array = []     # JSON snapshots for Undo
var result := {}            # last BoardCode.check
var status: Label
var tool_buttons := {}
var size_labels := {}
var test_btn: Button
var share_btn: Button
var beaten_code := ""       # code of the last version the creator cleared in Test play


func _init(m: Node, free_run: FreeRun) -> void:
	main = m
	fr = free_run
	var draft = Save.data.get("editor_draft", "")
	var l := BoardCode.decode(str(draft)) if str(draft) != "" else {}
	if not l.is_empty():
		w = int(l["width"])
		h = int(l["height"])
		arrows = l["arrows"]
	else:
		w = int(fr.settings["width"])
		h = int(fr.settings["height"])
	beaten_code = str(Save.data.get("editor_beaten", ""))


func level() -> Dictionary:
	return BoardCode.make_level(w, h, arrows, tr("My board"))


# ---------------------------------------------------------------- screen

func open() -> void:
	if screen:
		screen.queue_free()
	screen = _build()
	main.add_child(screen)
	main.move_child(screen, main.play.get_index() + 1)
	main._show(screen)
	_fit_coin.call_deferred()
	_changed(false)


func _build() -> Control:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.name = "BoardEditor"
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	var side := 28.0
	Layout.column(root, main.COLUMN)
	v.offset_left = side
	v.offset_right = -side
	v.offset_top = 30
	v.offset_bottom = -30
	v.add_theme_constant_override("separation", 12)
	root.add_child(v)
	var hdr: Array = main._header(tr("Board editor"), fr.open)
	hdr[1][1].text = str(Save.coins())
	_coin = hdr[1]
	v.add_child(hdr[0])

	# Size.
	var sz := HBoxContainer.new()
	sz.add_theme_constant_override("separation", 8)
	sz.alignment = BoxContainer.ALIGNMENT_CENTER
	for k in [["w", "width"], ["h", "height"]]:
		var ic := UiKit.Icon.new(k[1], main._ink(), 34)
		ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		sz.add_child(ic)
		for d in [-1, 1]:
			var b: Button = main._button("", _resize.bind(k[0], d), 22)
			b.custom_minimum_size = Vector2(64, 58)
			var bi := UiKit.Icon.new("minus" if d < 0 else "plus", main.pal["button_text"], 26)
			bi.position = Vector2(19, 16)
			b.add_child(bi)
			UiKit.center_in_parent(bi)
			if d < 0:
				sz.add_child(b)
				var l: Label = main._label("", 28)
				l.custom_minimum_size.x = 50
				sz.add_child(l)
				size_labels[k[0]] = l
			else:
				sz.add_child(b)
		if k[0] == "w":
			var gap := Control.new()
			gap.custom_minimum_size.x = 24
			sz.add_child(gap)
	v.add_child(sz)

	# Tools.
	var tools := HBoxContainer.new()
	tools.add_theme_constant_override("separation", 8)
	for t in TOOLS:
		var b := _tool_button(t[2], t[1])
		b.pressed.connect(_pick_tool.bind(t[0]))
		tool_buttons[t[0]] = b
		tools.add_child(b)
	v.add_child(tools)

	view = EditorView.new()
	view.editor = self
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	view.custom_minimum_size.y = 400
	v.add_child(view)

	status = main._label("", 24)
	v.add_child(status)

	var row1 := HBoxContainer.new()
	row1.add_theme_constant_override("separation", 10)
	row1.add_child(fr.icon_button("undo", tr("Undo"), undo, null, 22))
	row1.add_child(fr.icon_button("erase", tr("Clear"), clear, null, 22))
	row1.add_child(fr.icon_button("dice", tr("Auto-fill"), autofill, null, 22))
	v.add_child(row1)
	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 10)
	test_btn = fr.icon_button("play", tr("Test play"), test_play, OK_COLOR, 26)
	row2.add_child(test_btn)
	share_btn = fr.icon_button("share", tr("Share"), share, UiKit.CORAL, 26)
	row2.add_child(share_btn)
	v.add_child(row2)
	_pick_tool(tool)
	return root


func _tool_button(icon: String, text: String) -> Button:
	var b: Button = main._button("", func(): pass, 18)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.custom_minimum_size.y = 92
	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.set_anchors_preset(Control.PRESET_FULL_RECT)
	vb.alignment = BoxContainer.ALIGNMENT_CENTER
	vb.add_theme_constant_override("separation", 2)
	b.add_child(vb)
	var ic := UiKit.Icon.new(icon, main.pal["button_text"], 36)
	ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	ic.name = "Icon"
	vb.add_child(ic)
	var l := Label.new()
	l.text = text
	l.name = "Text"
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", 18)
	l.add_theme_color_override("font_color", main.pal["button_text"])
	vb.add_child(l)
	return b


func _pick_tool(t: String) -> void:
	tool = t
	lock_pick = -1
	for k in tool_buttons:
		fr._set_selected(tool_buttons[k], k == t, FreeRun.ACCENT)
	var tips := {
		"draw": tr("Drag from the tail to the head to draw an arrow. Tap an empty dot for a one-cell arrow; tap it again to turn it."),
		"flip": tr("Tap an arrow to swap its head and tail."),
		"type": tr("Tap an arrow to change its type: plain, two-way, chain, coin."),
		"lock": tr("Tap the arrow to lock, then tap the arrow that holds its key."),
		"erase": tr("Tap an arrow to remove it."),
	}
	if status and screen and screen.visible:
		main._toast(tips[t])
	if view:
		view.queue_redraw()


# ---------------------------------------------------------------- edits

func _snapshot() -> void:
	history.append(JSON.stringify({"w": w, "h": h, "arrows": arrows}))
	if history.size() > 60:
		history.pop_front()


func undo() -> void:
	if history.is_empty():
		main._toast(tr("Nothing to undo"))
		return
	var s = JSON.parse_string(history.pop_back())
	w = int(s["w"])
	h = int(s["h"])
	arrows = s["arrows"]
	_changed()


func clear() -> void:
	if arrows.is_empty():
		return
	_snapshot()
	arrows = []
	_changed()


func autofill() -> void:
	if not LevelSource.custom_available():
		main._toast(tr("Auto-fill needs the live puzzle engine, which isn't loaded here"))
		return
	_snapshot()
	var p := fr.params()
	p["width"] = w
	p["height"] = h
	p["arrows"] = FreeRun.max_arrows(w, h)
	p["seed"] = randi() % 2000000000 + 1
	var l := LevelSource.custom_board(p)
	if l.is_empty():
		return
	arrows = []
	for a in l["arrows"]:
		arrows.append(FreeRun._clean(a))
	main._toast(tr("A solvable board to start from. Change anything you like"))
	_changed()


func _resize(which: String, d: int) -> void:
	var nw := clampi(w + (d if which == "w" else 0), FreeRun.MIN_SIDE, FreeRun.MAX_SIDE)
	var nh := clampi(h + (d if which == "h" else 0), FreeRun.MIN_SIDE, FreeRun.MAX_SIDE)
	if nw == w and nh == h:
		return
	_snapshot()
	w = nw
	h = nh
	# Arrows that no longer fit are removed.
	for i in range(arrows.size() - 1, -1, -1):
		for c in arrows[i]["cells"]:
			if int(c[0]) >= w or int(c[1]) >= h:
				_remove(i)
				break
	_changed()


func _occupant(c: Vector2i) -> int:
	for i in arrows.size():
		for cc in arrows[i]["cells"]:
			if int(cc[0]) == c.x and int(cc[1]) == c.y:
				return i
	return -1


func _remove(i: int) -> void:
	arrows.remove_at(i)
	for a in arrows:
		var k = a.get("key", null)
		if k == null:
			continue
		if int(k) == i:
			a.erase("key")
		elif int(k) > i:
			a["key"] = int(k) - 1


## True if an arrow's head points back into its own body.
static func _points_into_itself(cells: Array, dir: String) -> bool:
	var d: Vector2i = BoardCode.STEP[BoardCode.DIRS.find(dir)]
	var head := Vector2i(int(cells[-1][0]), int(cells[-1][1]))
	for k in cells.size() - 1:
		var c := Vector2i(int(cells[k][0]), int(cells[k][1])) - head
		if (d.x == 0 and c.x == 0 and signi(c.y) == d.y) or (d.y == 0 and c.y == 0 and signi(c.x) == d.x):
			return true
	return false


## A finished drag (cells from tail to head).
func add_path(path: Array) -> void:
	if path.size() < 2:
		return
	var cells := []
	for c in path:
		cells.append([c.x, c.y])
	var dir: String = BoardCode.DIRS[BoardCode._dir_index(path[-1] - path[-2])]
	if _points_into_itself(cells, dir):
		main._toast(tr("That arrow would point into its own body"))
		return
	_snapshot()
	arrows.append({"cells": cells, "dir": dir, "kind": "Normal", "two_way": false})
	_changed()


## A tap on a cell with the current tool.
func tap_cell(c: Vector2i) -> void:
	var i := _occupant(c)
	match tool:
		"draw":
			if i < 0:
				_snapshot()
				arrows.append({"cells": [[c.x, c.y]], "dir": "Right", "kind": "Normal", "two_way": false})
			elif arrows[i]["cells"].size() == 1:
				_snapshot()
				var di := BoardCode.DIRS.find(str(arrows[i]["dir"]))
				arrows[i]["dir"] = BoardCode.DIRS[(di + 1) % 4]
			else:
				main._toast(tr("Use Flip, Type or Erase to change this arrow"))
				return
		"flip":
			if i < 0:
				return
			var a: Dictionary = arrows[i]
			var cells: Array = a["cells"].duplicate()
			var dir: String
			if cells.size() == 1:
				dir = BoardCode.DIRS[(BoardCode.DIRS.find(str(a["dir"])) + 2) % 4]
			else:
				cells.reverse()
				var last := Vector2i(int(cells[-1][0]), int(cells[-1][1]))
				var prev := Vector2i(int(cells[-2][0]), int(cells[-2][1]))
				dir = BoardCode.DIRS[BoardCode._dir_index(last - prev)]
				if _points_into_itself(cells, dir):
					main._toast(tr("Flipped, it would point into its own body"))
					return
			_snapshot()
			a["cells"] = cells
			a["dir"] = dir
		"type":
			if i < 0:
				return
			_snapshot()
			var a: Dictionary = arrows[i]
			var order := ["plain", "two_way", "chain", "coin"]
			var cur := "two_way" if a.get("two_way", false) else ("chain" if a["kind"] == "Chain" else ("coin" if a["kind"] == "Coin" else "plain"))
			var nxt: String = order[(order.find(cur) + 1) % order.size()]
			if nxt == "two_way" and (a["cells"].size() < 2 or a.get("key", null) != null):
				nxt = "chain"
			a["two_way"] = nxt == "two_way"
			a["kind"] = {"chain": "Chain", "coin": "Coin"}.get(nxt, "Normal")
			main._toast({"plain": tr("Plain arrow"), "two_way": tr("Two-way: leaves from either end"), "chain": tr("Chain: takes its neighbours along"), "coin": tr("Coin arrow")}[nxt])
		"lock":
			if i < 0:
				lock_pick = -1
			elif lock_pick < 0:
				if arrows[i].get("key", null) != null:
					_snapshot()
					arrows[i].erase("key")
					main._toast(tr("Lock removed"))
				elif arrows[i].get("two_way", false):
					main._toast(tr("Two-way arrows can't be locked"))
					return
				else:
					lock_pick = i
					main._toast(tr("Now tap the arrow that holds the key"))
					view.queue_redraw()
					return
			elif i != lock_pick:
				_snapshot()
				arrows[lock_pick]["key"] = i
				lock_pick = -1
				main._toast(tr("Locked until that arrow leaves"))
			else:
				lock_pick = -1
		"erase":
			if i < 0:
				return
			_snapshot()
			_remove(i)
	_changed()


## Rebuild the view, check the board, save the draft.
func _changed(save := true) -> void:
	var l := level()
	if view:
		view.load_level(l, main.pal)
		view.intro = 9.0
	result = BoardCode.check(l)
	if size_labels.has("w"):
		size_labels["w"].text = str(w)
		size_labels["h"].text = str(h)
	if status:
		if arrows.is_empty():
			status.text = tr("Draw some arrows. The editor checks your board can be solved.")
			status.add_theme_color_override("font_color", main._ink())
		elif result["ok"]:
			status.text = tr("Solvable: %d arrows, %d rounds deep") % [arrows.size(), result["waves"]]
			status.add_theme_color_override("font_color", OK_COLOR)
		else:
			status.text = tr("Not solvable: the %d red arrows block each other in a loop") % result["stuck"].size()
			status.add_theme_color_override("font_color", BAD_COLOR)
	var ready: bool = result["ok"] and arrows.size() >= 2
	var code := BoardCode.encode(l) if not arrows.is_empty() else ""
	if test_btn:
		test_btn.disabled = not ready
		share_btn.disabled = not ready or code != beaten_code
		if ready and code != beaten_code:
			status.text += tr(". Beat it in Test play to share it")
	if save:
		Save.data["editor_draft"] = code
		Save.save()


func test_play() -> void:
	if not result.get("ok", false):
		return
	fr.play_board(level(), tr("My board · test"), true)


## The creator cleared this exact board in Test play.
func beaten(l: Dictionary) -> void:
	beaten_code = BoardCode.encode(l)
	Save.data["editor_beaten"] = beaten_code
	Save.save()


func share() -> void:
	var code := BoardCode.encode(level())
	if not result.get("ok", false) or arrows.size() < 2:
		main._toast(tr("Make the board solvable first"))
		return
	if code != beaten_code:
		main._toast(tr("Beat your board in Test play first"))
		return
	var link := "%s%s%s" % [main.SHARE_URL, BoardCode.LINK_PREFIX, code]
	var text := tr("I made an Arrow Bloom board with %d arrows. Can you clear it? %s") % [arrows.size(), link]
	Analytics.track("board_shared", {"arrows": arrows.size(), "w": w, "h": h})
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	var field := LineEdit.new()
	field.text = code
	field.editable = false
	field.select_all_on_focus = true
	field.add_theme_font_size_override("font_size", 20)
	box.add_child(field)
	var name_field := LineEdit.new()
	name_field.placeholder_text = tr("Board name (for the Puzzle Hall)")
	name_field.max_length = 40
	name_field.add_theme_font_size_override("font_size", 22)
	box.add_child(name_field)
	var publisher := func():
		if not Profile._p().get("social_asked", false) and not Profile.has_custom():
			Profile.social_moment(main, func(): main._toast(main.tr("Now tap Publish again")))
			return
		if not fr.hall.online():
			main._toast(tr("The Puzzle Hall needs an internet connection"))
			return
		var title := name_field.text.strip_edges()
		if title == "":
			title = tr("%s's board") % fr.hall.creator_name()
		var r: Dictionary = await fr.hall.publish(level(), title)
		if r.has("error"):
			main._toast(tr("Couldn't publish: %s") % str(r["error"]))
		else:
			main._toast(tr("Already in the Puzzle Hall") if r.get("existed", false) else tr("Published! Find it under New in the Puzzle Hall"))
	var sharer := func():
		if OS.has_feature("web"):
			JavaScriptBridge.eval("""(function(t){ if (navigator.share) { navigator.share({text: t}).catch(function(){}); }
				else if (navigator.clipboard) { navigator.clipboard.writeText(t); } })(%s)""" % JSON.stringify(text), true)
		DisplayServer.clipboard_set(text)
		main._toast(tr("Link copied. Send it to a friend"))
	main._panel(tr("Share your board"), tr("Your friend opens the link, or pastes the code in Free run > Friend's board."), -1, "", [
		[tr("Share link"), sharer, UiKit.CORAL, "share"],
		[tr("Publish to Puzzle Hall"), publisher, null, "star"],
		[tr("Copy code only"), func():
			DisplayServer.clipboard_set(code)
			main._toast(tr("Code copied")), null, "custom"],
		["Close", func(): main.overlay.visible = false, null, "home"],
	], box)


# ---------------------------------------------------------------- open a friend's board

static func ask_code(m: Node, f: FreeRun) -> void:
	var box := VBoxContainer.new()
	var field := LineEdit.new()
	field.placeholder_text = TranslationServer.translate("Paste a board code or link")
	field.add_theme_font_size_override("font_size", 24)
	field.custom_minimum_size.y = 64
	box.add_child(field)
	m._panel(TranslationServer.translate("Friend's board"), TranslationServer.translate("Paste the code or link your friend sent."), -1, "", [
		["Play", func(): open_code(m, f, field.text), UiKit.CORAL, "play"],
		["Paste", func(): field.text = DisplayServer.clipboard_get(), null, "custom"],
		["Close", func(): m.overlay.visible = false, null, "home"],
	], box)


static func open_code(m: Node, f: FreeRun, text: String) -> bool:
	var l := BoardCode.decode(text)
	if l.is_empty():
		m._toast(TranslationServer.translate("That code doesn't look right. Check it was copied whole"))
		return false
	if not BoardCode.check(l)["ok"]:
		m._toast(TranslationServer.translate("That board can't be solved, so it can't be played"))
		return false
	Analytics.track("board_opened", {"arrows": l["arrows"].size()})
	f.play_board(l, TranslationServer.translate("Friend's board · %d arrows") % l["arrows"].size(), false)
	return true


func _fit_coin() -> void:
	if not _coin.is_empty() and is_instance_valid(_coin[0]):
		main._fit_pill(_coin)


## The editor's board view: draws like the game board, but taps edit it.
class EditorView extends BoardView:
	var editor: BoardEditor
	var path: Array = []        # cells of the arrow being drawn
	var _down := false
	var _down_cell := Vector2i(-1, -1)

	func _cell_at(p: Vector2) -> Vector2i:
		var rel := (p - origin) / cell
		return Vector2i(floori(rel.x), floori(rel.y))

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			var c := _cell_at(event.position)
			if event.pressed:
				_down = true
				_down_cell = c
				path = []
				if editor.tool == "draw" and state.in_bounds(c) and state.occupant(c) < 0:
					path = [c]
			elif _down:
				_down = false
				if path.size() >= 2:
					editor.add_path(path)
				elif state.in_bounds(_down_cell) and c == _down_cell:
					editor.tap_cell(c)
				path = []
			queue_redraw()
			accept_event()
		elif event is InputEventMouseMotion and _down and not path.is_empty():
			var c := _cell_at(event.position)
			if c == path[-1]:
				return
			if path.size() >= 2 and c == path[-2]:
				path.pop_back()
			elif state.in_bounds(c) and state.occupant(c) < 0 and not path.has(c) and absi(c.x - path[-1].x) + absi(c.y - path[-1].y) == 1:
				path.append(c)
			queue_redraw()
			accept_event()

	func _draw() -> void:
		super()
		if state.w == 0:
			return
		# Grid lines so empty cells read as places to draw.
		var gc := Color(ink, 0.08)
		for x in state.w + 1:
			draw_line(origin + Vector2(x, 0) * cell, origin + Vector2(x, state.h) * cell, gc, 1.0)
		for y in state.h + 1:
			draw_line(origin + Vector2(0, y) * cell, origin + Vector2(state.w, y) * cell, gc, 1.0)
		# Arrows stuck in a loop are tinted red.
		for i in editor.result.get("stuck", []):
			if i < state.arrows.size():
				for c in state.arrows[i]["cells"]:
					draw_rect(Rect2(origin + Vector2(c) * cell, Vector2(cell, cell)).grow(-cell * 0.08), Color(BoardEditor.BAD_COLOR, 0.28))
		if editor.lock_pick >= 0 and editor.lock_pick < state.arrows.size():
			for c in state.arrows[editor.lock_pick]["cells"]:
				draw_rect(Rect2(origin + Vector2(c) * cell, Vector2(cell, cell)).grow(-cell * 0.04), Color(BoardView.LOCK_COLOR, 0.35), false, 3.0)
		# The arrow being drawn.
		if path.size() >= 1:
			var col := Color(FreeRun.ACCENT, 0.8)
			var pts := PackedVector2Array()
			for c in path:
				pts.append(_center(Vector2(c)))
			if pts.size() >= 2:
				draw_polyline(pts, col, cell * 0.26, true)
				var d: Vector2 = (pts[-1] - pts[-2]).normalized()
				var tip: Vector2 = pts[-1] + d * cell * 0.35
				draw_colored_polygon(PackedVector2Array([tip, pts[-1] - d * cell * 0.05 + d.orthogonal() * cell * 0.3, pts[-1] - d * cell * 0.05 - d.orthogonal() * cell * 0.3]), col)
			else:
				draw_circle(pts[0], cell * 0.18, col)
