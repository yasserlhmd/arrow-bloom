extends Node
## Finger gestures, end to end, on every screen that takes touch.
## Run: godot --headless --path game -- --input-test
##
## Touches go in through the real viewport (push_input), the way the engine
## delivers them on a phone: for the first finger down, a mouse event made
## from it comes first (device DEVICE_ID_EMULATION), then the touch event.
## So controls, scroll lists, touch focus and mouse filters all behave as on
## a device. Uses a scratch save: the player's own save is put back after.

var failures := 0
var main
var vp: Viewport
var _mouse_finger := -1
var _pos := {}


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		print("INPUT FAIL: ", what)


# ------------------------------------------------------------ finger helpers

func _push(e: InputEvent) -> void:
	vp.push_input(e, true)


func down(idx: int, p: Vector2) -> void:
	if _mouse_finger == -1:
		_mouse_finger = idx
		var m := InputEventMouseButton.new()
		m.device = InputEvent.DEVICE_ID_EMULATION
		m.button_index = MOUSE_BUTTON_LEFT
		m.button_mask = MOUSE_BUTTON_MASK_LEFT
		m.pressed = true
		m.position = p
		m.global_position = p
		_push(m)
	var t := InputEventScreenTouch.new()
	t.index = idx
	t.pressed = true
	t.position = p
	_push(t)
	_pos[idx] = p


func move(idx: int, p: Vector2) -> void:
	var rel: Vector2 = p - _pos.get(idx, p)
	_pos[idx] = p
	if idx == _mouse_finger:
		var m := InputEventMouseMotion.new()
		m.device = InputEvent.DEVICE_ID_EMULATION
		m.button_mask = MOUSE_BUTTON_MASK_LEFT
		m.position = p
		m.global_position = p
		m.relative = rel
		_push(m)
	var d := InputEventScreenDrag.new()
	d.index = idx
	d.position = p
	d.relative = rel
	_push(d)


func up(idx: int, canceled := false) -> void:
	var p: Vector2 = _pos.get(idx, Vector2.ZERO)
	if idx == _mouse_finger:
		_mouse_finger = -1
		var m := InputEventMouseButton.new()
		m.device = InputEvent.DEVICE_ID_EMULATION
		m.button_index = MOUSE_BUTTON_LEFT
		m.pressed = false
		m.position = p
		m.global_position = p
		m.canceled = canceled
		_push(m)
	var t := InputEventScreenTouch.new()
	t.index = idx
	t.pressed = false
	t.canceled = canceled
	t.position = p
	_push(t)
	_pos.erase(idx)


func tap(p: Vector2) -> void:
	down(0, p)
	await frame()
	up(0)
	await frame()


## A finger slide in small steps, one step per frame, like a real drag.
func slide(idx: int, to: Vector2, steps := 8) -> void:
	var from: Vector2 = _pos[idx]
	for k in steps:
		move(idx, from.lerp(to, float(k + 1) / steps))
		await frame()


func frame() -> void:
	await get_tree().process_frame


func wait(s: float) -> void:
	await get_tree().create_timer(s).timeout


## Viewport position of a point given in a control's own coordinates.
func at(c: Control, local: Vector2) -> Vector2:
	return c.get_global_transform_with_canvas() * local


func centre_of(c: Control) -> Vector2:
	return at(c, c.size / 2.0)


# ------------------------------------------------------------ run

func run(m) -> void:
	main = m
	vp = get_viewport()
	# Lets scroll lists drag with a finger in headless runs, as on a phone.
	Input.emulate_touch_from_mouse = true
	await frame()
	var saved: Dictionary = Save.data.duplicate(true)
	Save.data["trained"] = true
	Save.data["level"] = maxi(int(Save.data.get("level", 1)), 60)
	await _board_tests()
	await _mistake_tests()
	await _buttons_tests()
	await _slide_tests()
	await _map_tests()
	await _list_tests()
	await _editor_tests()
	await _duel_tests()
	Save.data = saved
	Save.save()
	print("INPUT failures=%d" % failures)
	get_tree().quit(1 if failures > 0 else 0)


# ------------------------------------------------------------ play board

func _fresh_board(n := 40) -> BoardView:
	main._start_level(n)
	await frame()
	await frame()
	var b: BoardView = main.board
	b._layout()
	return b


## Viewport position of an arrow's head cell.
func _arrow_pt(b: BoardView, i: int) -> Vector2:
	return at(b, b._center(Vector2(b.state.arrows[i]["cells"][-1])))


## Viewport position of a board point given in cells.
func _board_pt(b: BoardView, q: Vector2) -> Vector2:
	b._layout()
	return at(b, b.origin + q * b.cell)


## Board point (in cells) under a viewport position.
func _cells_at(b: BoardView, p: Vector2) -> Vector2:
	b._layout()
	var local: Vector2 = b.get_global_transform_with_canvas().affine_inverse() * p
	return (local - b.origin) / b.cell


## An empty cell (its centre is a full cell from any arrow, so taps there hit
## nothing). Launches arrows until one exists.
func _empty_pt(b: BoardView) -> Vector2:
	for k in 6:
		for y in b.state.h:
			for x in b.state.w:
				if b.state.occupant(Vector2i(x, y)) < 0:
					return _board_pt(b, Vector2(x, y) + Vector2(0.5, 0.5))
		b._tap(b.state.best_hint())
		await wait(0.5)
	return _board_pt(b, Vector2(0.5, 0.5))


## True when the board sits inside its limits (no edge resistance in play),
## so it must follow the fingers exactly.
func _inside(b: BoardView) -> bool:
	b._layout()
	var sl := b._slack(b.zoom)
	return b.zoom >= 1.0 and b.zoom <= BoardView.MAX_ZOOM and absf(b.pan.x) <= sl.x + 0.01 and absf(b.pan.y) <= sl.y + 0.01


func _settle(b: BoardView) -> void:
	for k in 120:
		if not b._settling and b._anim.is_empty():
			return
		await frame()


func _board_tests() -> void:
	var b := await _fresh_board()
	var s: PuzzleState = b.state

	# Tap launches a free arrow; a little finger wobble is still a tap.
	var h := s.best_hint()
	await tap(_arrow_pt(b, h))
	check(s.removed[h], "finger tap launches an arrow")
	h = s.best_hint()
	var p := _arrow_pt(b, h)
	down(0, p)
	await frame()
	move(0, p + Vector2(4, 3))
	await frame()
	up(0)
	await frame()
	check(s.removed[h], "a tap with a small wobble still launches")

	# Hold peeks and never launches.
	h = s.best_hint()
	p = _arrow_pt(b, h)
	down(0, p)
	await wait(0.7)
	check(b.peek == h, "holding an arrow peeks it")
	up(0)
	await frame()
	check(not s.removed[h] and b.peek == -1, "letting go after a peek does not launch")

	# A one-finger drag at fit size neither launches nor moves the board.
	var o0 := b.origin
	down(0, p)
	await slide(0, p + Vector2(90, 30))
	up(0)
	await frame()
	b._layout()
	check(not s.removed[h], "a drag from an arrow does not launch it")
	check(b.origin.distance_to(o0) < 0.01, "a drag at fit size leaves the board still")

	# Pinch out, starting on an arrow: zooms around the fingers, no launch.
	var c0 := p + Vector2(0, 0)
	var q0 := _cells_at(b, c0)
	down(0, c0 - Vector2(40, 0))
	await frame()
	down(1, c0 + Vector2(40, 0))
	await frame()
	var last_z := b.zoom
	var worst := 0.0
	var mono := true
	for k in 12:
		var spread := 40.0 + 5.0 * (k + 1)
		move(0, c0 - Vector2(spread, 0))
		move(1, c0 + Vector2(spread, 0))
		await frame()
		mono = mono and b.zoom >= last_z - 0.0001
		last_z = b.zoom
	check(not s.removed[h], "a pinch that starts on an arrow does not launch it")
	check(absf(b.zoom - 100.0 / 40.0) < 0.01, "pinch zoom follows the finger spread (zoom=%.2f)" % b.zoom)
	# Near the edges the board resists, so the point may lag; once the board
	# is big enough to move freely, it sits exactly under the fingers again.
	b._layout()
	if absf(b.pan.x) <= b._slack(b.zoom).x and absf(b.pan.y) <= b._slack(b.zoom).y:
		worst = _cells_at(b, c0).distance_to(q0)
	check(mono, "zoom grows smoothly while the fingers spread")
	check(worst < 0.02, "the board point between the fingers stays under them (off by %.3f cells)" % worst)
	check(main.fit_btn.visible, "fit button shows while zoomed")

	# Finger changes, from a calm start: end this pinch, centre the zoomed
	# board, and pinch again in the middle so moves stay inside the limits.
	up(1)
	up(0)
	await _settle(b)
	b.pan = Vector2.ZERO
	b._layout()
	var cm := centre_of(b)
	down(0, cm - Vector2(50, 0))
	await frame()
	down(1, cm + Vector2(50, 0))
	await frame()
	await slide(1, cm + Vector2(60, 10), 4)
	# Lift one finger: nothing jumps; the other finger keeps moving the board.
	b._layout()
	var o1 := b.origin
	up(1)
	await frame()
	b._layout()
	check(b.origin.distance_to(o1) < 0.01, "lifting one finger of a pinch does not jump (moved %.2f)" % b.origin.distance_to(o1))
	var f0: Vector2 = _pos[0]
	var under := _cells_at(b, f0)
	await slide(0, f0 + Vector2(-30, -20), 5)
	check(_inside(b) and _cells_at(b, _pos[0]).distance_to(under) < 0.02, "the finger left on the board keeps dragging it (off %.3f)" % _cells_at(b, _pos[0]).distance_to(under))
	# A second finger joins again: still no jump. A first-time tip that
	# popped up meanwhile (e.g. "Locked arrow") can sit where the finger
	# lands on some screen sizes and take the touch, so close it first.
	main.guide.clear()
	await frame()
	b._layout()
	o1 = b.origin
	down(1, _pos[0] + Vector2(120, 60))
	await frame()
	b._layout()
	check(b.origin.distance_to(o1) < 0.01, "a finger joining does not jump")
	# The FIRST finger lifts (the one the engine makes mouse events from).
	o1 = b.origin
	up(0)
	await frame()
	b._layout()
	check(b.origin.distance_to(o1) < 0.01, "lifting the first finger does not jump")
	var f1: Vector2 = _pos[1]
	under = _cells_at(b, f1)
	await slide(1, f1 + Vector2(25, 25), 5)
	check(_inside(b) and _cells_at(b, _pos[1]).distance_to(under) < 0.02, "the second finger alone keeps dragging (off %.3f)" % _cells_at(b, _pos[1]).distance_to(under))
	var removed_before := s.remaining
	up(1)
	await _settle(b)
	check(s.remaining == removed_before, "ending a two-finger gesture never taps")
	check(b._touches.is_empty(), "no finger left behind after the gesture")

	# Zoom stays smooth through the limits: resistance, then spring back.
	b.zoom_at(b.size / 2.0, 1.0 / 10.0)
	await frame()
	var mid := centre_of(b)
	down(0, mid - Vector2(150, 0))
	await frame()
	down(1, mid + Vector2(150, 0))
	await frame()
	for k in 10:
		move(0, mid - Vector2(150 - 12 * (k + 1), 0))
		move(1, mid + Vector2(150 - 12 * (k + 1), 0))
		await frame()
	check(b.zoom < 1.0 and b.zoom > 0.6, "pinching in past fit shrinks with resistance (zoom=%.2f)" % b.zoom)
	up(0)
	up(1)
	await _settle(b)
	b._layout()
	check(is_equal_approx(b.zoom, 1.0) and b.pan.length() < 0.5, "board springs back to fit (zoom=%.3f pan=%s)" % [b.zoom, b.pan])
	check(not main.fit_btn.visible, "fit button hides at fit size")
	# Past the zoom-in limit.
	down(0, mid - Vector2(20, 0))
	await frame()
	down(1, mid + Vector2(20, 0))
	await frame()
	await slide(1, mid + Vector2(300, 0), 10)
	check(b.zoom > BoardView.MAX_ZOOM and b.zoom < 15.0 * 1.0, "pinching past the max zoom goes on with resistance (zoom=%.2f)" % b.zoom)
	up(0)
	up(1)
	await _settle(b)
	check(is_equal_approx(b.zoom, BoardView.MAX_ZOOM), "zoom springs back to the max (zoom=%.3f)" % b.zoom)

	# Dragging past an edge resists and springs back inside.
	b._layout()
	var slack := b._slack(b.zoom)
	p = centre_of(b)
	down(0, p)
	await frame()
	await slide(0, p + Vector2(slack.x + 400, 0), 10)
	b._layout()
	check(b.pan.x > slack.x and b.pan.x < slack.x + 400, "dragging past the edge resists (pan.x=%.0f slack=%.0f)" % [b.pan.x, slack.x])
	up(0)
	await _settle(b)
	b._layout()
	check(absf(b.pan.x) <= slack.x + 0.5, "board springs back inside the edge")

	# A flick keeps gliding after the finger lifts, then stops inside.
	b.zoom_at(b.size / 2.0, 0.66)
	b.pan = Vector2.ZERO
	await frame()
	p = centre_of(b)
	down(0, p)
	await frame()
	for k in 6:
		move(0, p + Vector2(-14.0 * (k + 1), 0))
		await wait(0.012)
	up(0)
	b._layout()
	var at_lift := b.pan
	await wait(0.1)
	check(b.pan.x < at_lift.x - 2.0, "a flick keeps the board gliding (%.1f -> %.1f)" % [at_lift.x, b.pan.x])
	await wait(1.5)
	b._layout()
	check(not b._settling and absf(b.pan.x) <= b._slack(b.zoom).x + 0.5, "the glide stops inside the edges")
	# A slow drag that stops before lifting does not glide.
	p = centre_of(b)
	down(0, p)
	await slide(0, p + Vector2(40, 0), 6)
	await wait(0.15)
	b._layout()
	var held := b.pan
	up(0)
	await wait(0.2)
	b._layout()
	check(b.pan.distance_to(held) < 0.5 or b.pan.distance_to(held.clamp(-b._slack(b.zoom), b._slack(b.zoom))) < 0.5, "lifting a still finger does not glide")

	# Double-tap empty space zooms in there; a finger stops the animation;
	# double-tap again fits.
	b = await _fresh_board(41)
	var e: Vector2 = await _empty_pt(b)
	var qe := _cells_at(b, e)
	await tap(e)
	await tap(e)
	await wait(0.35)
	check(b.zoom > 1.9, "double-tap zooms in (zoom=%.2f)" % b.zoom)
	b._layout()
	var sl := b._slack(b.zoom)
	var at_edge := absf(absf(b.pan.x) - sl.x) < 0.5 or absf(absf(b.pan.y) - sl.y) < 0.5
	check(at_edge or _cells_at(b, e).distance_to(qe) < 0.1, "double-tap zooms around the tapped spot (%s vs %s, pan %s slack %s)" % [_cells_at(b, e), qe, b.pan, sl])
	e = _board_pt(b, qe)
	await tap(e)
	await tap(e)
	await wait(0.05)
	down(0, centre_of(b))
	await frame()
	var zstop := b.zoom
	await wait(0.2)
	check(absf(b.zoom - zstop) < 0.001, "a finger landing stops the zoom animation")
	up(0)
	await frame()
	main.fit_btn.pressed.emit()
	await wait(0.4)
	check(b.zoom <= 1.001, "fit button zooms back out")

	# Three fingers, a canceled touch, and the board hiding mid-touch never
	# leave a finger stuck or fire a tap.
	b._layout()
	var left := s.remaining if b.state == s else b.state.remaining
	s = b.state
	left = s.remaining
	var pa := _arrow_pt(b, s.best_hint())
	down(0, pa)
	down(1, pa + Vector2(60, 0))
	down(2, pa + Vector2(0, 60))
	await frame()
	move(2, pa + Vector2(30, 90))
	await frame()
	up(2)
	up(1)
	up(0)
	await _settle(b)
	check(s.remaining == left and b._touches.is_empty(), "three fingers: no tap, nothing stuck")
	down(0, pa)
	await frame()
	up(0, true)
	await frame()
	check(s.remaining == left and b._touches.is_empty(), "a canceled touch does not tap")
	down(0, pa)
	await frame()
	main._show(main.home)
	await frame()
	up(0)
	await frame()
	check(b._touches.is_empty(), "hiding the board mid-touch drops the finger")
	b = await _fresh_board(42)
	s = b.state
	h = s.best_hint()
	await tap(_arrow_pt(b, h))
	check(s.removed[h], "taps work again after an interrupted touch")

	# A real mouse: wheel zooms smoothly, drag pans, click launches.
	var mp := centre_of(b)
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	wheel.position = mp
	wheel.global_position = mp
	for k in 3:
		_push(wheel.duplicate())
	await wait(0.35)
	check(b.zoom > 1.4, "mouse wheel zooms in (zoom=%.2f)" % b.zoom)
	b._layout()
	var pan0 := b.pan
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	mb.pressed = true
	mb.position = mp
	mb.global_position = mp
	_push(mb)
	for k in 5:
		var mm := InputEventMouseMotion.new()
		mm.button_mask = MOUSE_BUTTON_MASK_LEFT
		mm.position = mp + Vector2(10 * (k + 1), 0)
		mm.global_position = mm.position
		mm.relative = Vector2(10, 0)
		_push(mm)
		await frame()
	var dragged := b.pan
	var mr := mb.duplicate()
	mr.pressed = false
	mr.position = mp + Vector2(50, 0)
	_push(mr)
	await _settle(b)
	b._layout()
	check(dragged.x > pan0.x + 5.0, "mouse drag pans a zoomed board (%s -> %s zoom %.2f)" % [pan0, b.pan, b.zoom])
	print("board gestures done")


# ------------------------------------------------------------ blocked tap

## Plain arrows (not two-way, not locked) whose way out is blocked.
func _blocked(b: BoardView) -> Array[int]:
	var out: Array[int] = []
	for i in b.state.arrows.size():
		var a: Dictionary = b.state.arrows[i]
		if b.state.removed[i] or a["two_way"] or b.state.is_locked(i):
			continue
		if not b.state.blocker(i).is_empty():
			out.append(i)
	return out


## Waits out arrow i's bounce, checking it never slides past the blocker.
## Returns the furthest it slid, in cells.
func _watch_bounce(b: BoardView, i: int) -> float:
	var far := 0.0
	for k in 240:
		if not b.anims.has(i):
			break
		far = maxf(far, b.slide_offset(i))
		await frame()
	return far


## MISTAKE_SHOT=<dir> (with a window, e.g. xvfb-run) saves what the mark looks like.
func _mistake_shot(b: BoardView, tag: String) -> void:
	b.queue_redraw()
	await frame()
	await frame()
	if OS.has_feature("web"):
		# A browser run (--input-test in the page's args): say when to look.
		main.guide.clear()
		print("MISTAKE SHOT ", tag)
		await wait(2.0)
		return
	var dir := OS.get_environment("MISTAKE_SHOT")
	if dir == "" or DisplayServer.get_name() == "headless":
		return
	main.guide.clear()
	await frame()
	get_viewport().get_texture().get_image().save_png(dir.path_join("mistake-%s.png" % tag))
	var old: Dictionary = b.pal
	b.set_palette(Palette.get_theme("dark"))
	await frame()
	get_viewport().get_texture().get_image().save_png(dir.path_join("mistake-%s-dark.png" % tag))
	b.set_palette(old)


## A wrong (blocked) tap: the arrow slides to the arrow in its way, bounces
## back to exactly its own cells, and stays red (plus outline and cross, so it
## reads in colour-blind mode) until the board changes or the player undoes,
## including through the "Out of hearts" panel.
func _mistake_tests() -> void:
	var b := await _fresh_board(23)
	main.guide.clear()
	var bl := _blocked(b)
	check(bl.size() >= 3, "level 23 has blocked arrows to test (%d)" % bl.size())
	if bl.size() < 3:
		return
	var i: int = bl[0]
	var cells0: Array = b.state.arrows[i]["cells"].duplicate()
	var dist: int = b.state.blocker(i)[1]
	var hearts0: int = main.hearts
	await tap(_arrow_pt(b, i))
	check(b.anims.has(i) and b.anims[i]["type"] == "bounce", "a finger tap on a blocked arrow bounces it")
	var far := await _watch_bounce(b, i)
	check(far > 0.1 and far <= dist + 0.3, "bounce reaches the blocker but not past it (slid %.2f, room %d)" % [far, dist])
	check(b.slide_offset(i) == 0.0 and not b.anims.has(i), "bounced arrow is back at rest")
	check(b.state.arrows[i]["cells"] == cells0 and not b.state.removed[i], "bounced arrow is on its original cells")
	check(main.hearts == hearts0 - 1, "blocked tap costs a heart")
	await wait(0.8)   # the hit flash is long over
	check(b.is_mistake(i), "blocked arrow stays marked as the mistake")
	check(b._arrow_color(i) == b._col("error"), "marked arrow stays red")
	await _mistake_shot(b, "normal")
	Palette.colorblind = true
	check(b._arrow_color(i) == Palette.CB_COLORS["error"], "colour-blind mode keeps the mark in its safe red")
	await _mistake_shot(b, "colorblind")
	Palette.colorblind = false
	b.queue_redraw()
	await frame()   # drawing the mark (outline + cross) must not error

	# Tapping it again is free and keeps the mark.
	b._tap(i)
	await _watch_bounce(b, i)
	check(main.hearts == hearts0 - 1 and b.is_mistake(i), "second tap on the marked arrow is free and stays red")

	# Undo clears the mark and returns the heart.
	main._undo()
	check(not b.is_mistake(i) and main.hearts == hearts0, "undo clears the red mark and returns the heart")

	# Other arrows leaving never clear it: it stays red until it leaves itself.
	b._tap(i)
	await _watch_bounce(b, i)
	check(b.is_mistake(i), "marked again after another blocked tap")
	var j: int = bl[1]
	b._tap(j)
	await _watch_bounce(b, j)
	check(b.is_mistake(i) and b.is_mistake(j), "two blocked arrows are both red")
	main.undos_used = 0   # keep this undo free
	main._undo()
	check(b.is_mistake(i) and not b.is_mistake(j), "undo clears only the undone tap's mark")
	# Clear other arrows (never tapping the red one): it stays red, and once
	# its way is clear it flies away by itself, for no coins and no combo.
	check(b.fly_mistakes, "levels let red arrows fly away by themselves")
	var auto_ids: Array = []
	var on_auto := func(ids: Array, _c: int): auto_ids.append_array(ids)
	b.auto_escaped.connect(on_auto)
	for k in 80:
		if b.state.removed[i]:
			break
		var free := b.state.free_arrows().filter(func(f): return f != i)
		if not free.is_empty():
			b._tap(free[0])
		await wait(0.12)
		if not b.state.removed[i]:
			check(b.is_mistake(i), "a marked arrow stays red while other arrows leave")
			if k == 3:
				await _mistake_shot(b, "after-others-left")
	for k in 60:
		if b.state.removed[i]:
			break
		await frame()
	b.auto_escaped.disconnect(on_auto)
	check(i in auto_ids, "the red arrow flew away by itself once its way was clear (auto: no coins, no combo)")
	check(b.state.removed[i] and not b.is_mistake(i) and not b.mistakes.has(i), "the mark goes when that arrow itself leaves")
	await wait(0.6)

	# Out of hearts: the last blocked arrow is back home and still red behind
	# the panel; Undo there clears it, a revive keeps it.
	b = await _fresh_board(23)
	main.guide.clear()
	bl = _blocked(b)
	var last := -1
	for k in bl.size():
		if main.hearts <= 0:
			break
		last = bl[k]
		cells0 = b.state.arrows[last]["cells"].duplicate()
		b._tap(last)
		await _watch_bounce(b, last)
	await wait(0.6)
	check(main.hearts == 0 and main.overlay.visible, "out of hearts panel shows")
	check(b.is_mistake(last) and b.slide_offset(last) == 0.0 and b.state.arrows[last]["cells"] == cells0,
		"behind Out of hearts the last arrow is home and still red")
	main._undo()
	check(not main.overlay.visible and not b.is_mistake(last) and main.hearts == 1, "Undo on the Out of hearts panel clears the mark")
	b._tap(last)
	await _watch_bounce(b, last)
	await wait(0.6)
	check(main.hearts == 0 and b.is_mistake(last), "out of hearts again, still marked")
	main._revive()
	check(b.is_mistake(last) and b.state.arrows[last]["cells"] == cells0, "after a revive the mistake stays red and in place")
	main.overlay.visible = false
	main.guide.clear()
	print("blocked tap mark done")


# ------------------------------------------------------------ buttons in play

func _buttons_tests() -> void:
	await _fresh_board(43)
	# The speaker button answers a finger tap (twice: back to how it was).
	var was: bool = Sfx.muted
	var btn: Control = null
	for c in main.play.find_children("*", "Button", true, false):
		for ic in main.sound_icons:
			if ic.get_parent() == c and c.is_visible_in_tree():
				btn = c
	check(btn != null, "speaker button found in play")
	if btn:
		await tap(centre_of(btn))
		check(Sfx.muted != was, "tapping the speaker toggles sound")
		await tap(centre_of(btn))
		check(Sfx.muted == was, "tapping it again puts sound back")


# ------------------------------------------------------------ Slide booster

## Real finger taps: the Slide button, then a glowing arrow. The arrow must
## glide up to its blocker and stay there: no bounce, no heart, no mistake.
func _slide_tests() -> void:
	var n := 30
	var b: BoardView = await _fresh_board(n)
	while b.state.slide_options().is_empty() and n < 80:
		n += 1
		b = await _fresh_board(n)
	Save.data["slides"] = 3
	main._refresh_hud()
	await wait(0.3)
	var hearts0: int = main.hearts
	await tap(centre_of(main.slide_btn))
	await frame()
	check(b.slide_mode, "a finger tap on Slide turns slide mode on (level %d)" % n)
	if not b.slide_mode:
		return
	var i: int = b.slide_opts.keys()[0]
	var tail: bool = int(b.slide_opts[i][0]) == 1
	var target: Array = b.state.slid_cells(i, tail, b.state.slide_distance(i, tail))
	var p := at(b, b._center(Vector2(b.state.arrows[i]["cells"][0 if tail else -1])))
	await tap(p)
	await frame()
	var kind: String = str(b.anims.get(i, {}).get("type", "none"))
	check(kind == "slide", "the tapped arrow slides (anim %s)" % kind)
	await wait(0.8)
	check(b.state.arrows[i]["cells"] == target, "it stays right next to its blocker")
	check(b.state.blocker(i, tail).size() > 0 and int(b.state.blocker(i, tail)[1]) == 0, "touching distance 0, not crossing")
	check(main.hearts == hearts0 and b.last_wrong != i and not b.mistakes.has(i), "no heart lost, no mistake mark")
	check(not b.slide_mode and Save.item("slides") == 2, "back to normal, one slide used")
	# A second tap on it now is a normal tap again (it is still blocked: bounce).


# ------------------------------------------------------------ level map

func _map_tests() -> void:
	# Like Yaser's test: level 18 of a fresh map (album 1 plus a preview).
	var saved_level = Save.data["level"]
	Save.data["level"] = 18
	main._show(main.home)
	await main._open_map()
	await frame()
	var mv: MapView = main.map_view
	var lv: int = mv.unlocked
	var started := [0]
	var cb := func(_k): started[0] += 1
	mv.level_tapped.connect(cb)
	# Opens on the current level.
	var me := at(mv, mv.to_screen(mv.node_pos(lv)))
	check(Rect2(at(mv, Vector2.ZERO), mv.size).has_point(me), "the map opens with the current level in view")

	# Drags from a level scroll both ways and never open it.
	var n := maxi(1, lv - 1)
	var p := at(mv, mv.to_screen(mv.node_pos(n)))
	var y0 := mv.cam_y
	down(0, p)
	await slide(0, p + Vector2(0, 300), 10)   # finger down: up the path, to new levels
	up(0)
	await _settle_map(mv)
	check(mv.cam_y < y0 - 50.0, "dragging down moves up the path (%.0f -> %.0f)" % [y0, mv.cam_y])
	y0 = mv.cam_y
	p = centre_of(mv)
	down(0, p)
	await slide(0, p + Vector2(0, -300), 10)  # finger up: back towards level 1
	up(0)
	await _settle_map(mv)
	check(mv.cam_y > y0 + 50.0, "dragging up moves back down the path (%.0f -> %.0f)" % [y0, mv.cam_y])
	check(started[0] == 0, "dragging the map from a level never opens it")

	# At the very bottom (level 1), dragging back up still works (the bug
	# Yaser hit: stuck at album 1, drags opened levels instead).
	var r := mv._cam_range(mv.zoom)
	mv.cam_y = r.y
	await frame()
	p = at(mv, mv.to_screen(mv.node_pos(3)))
	down(0, p)
	await slide(0, p + Vector2(0, -250), 10)
	b_check_stretch(mv, r.y)
	up(0)
	await _settle_map(mv)
	check(absf(mv.cam_y - r.y) < 0.5, "past the bottom end the map springs back")
	down(0, p)
	await slide(0, p + Vector2(0, 400), 12)
	up(0)
	await _settle_map(mv)
	check(mv.cam_y < r.y - 100.0, "from the bottom end a drag goes back up (%.0f -> %.0f)" % [r.y, mv.cam_y])
	check(started[0] == 0, "no level opened while dragging at the end")

	# A flick glides on after the finger lifts.
	p = centre_of(mv)
	down(0, p)
	await frame()
	for k in 6:
		move(0, p + Vector2(0, 20.0 * (k + 1)))
		await wait(0.012)
	up(0)
	var lift := mv.cam_y
	await wait(0.15)
	check(mv.cam_y < lift - 5.0, "a flick keeps the map gliding (%.0f -> %.0f)" % [lift, mv.cam_y])
	await _settle_map(mv)

	# Mouse wheel scrolls.
	y0 = mv.cam_y
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	wheel.position = centre_of(mv)
	wheel.global_position = wheel.position
	_push(wheel)
	await wait(0.3)
	check(mv.cam_y < y0 - 20.0 or y0 <= mv._cam_range(1.0).x + 1.0, "mouse wheel scrolls the map")

	# Jump button brings the current level back.
	mv.cam_y = mv._cam_range(1.0).y
	await frame()
	await tap(centre_of(main.map_jump))
	await wait(0.6)
	me = at(mv, mv.to_screen(mv.node_pos(lv)))
	check(Rect2(at(mv, Vector2(0, 100)), mv.size - Vector2(0, 250)).has_point(me), "jump button scrolls to the current level")

	# A tap on a level opens it.
	p = at(mv, mv.to_screen(mv.node_pos(lv)))
	await tap(p)
	check(started[0] == 1, "tapping a level on the map opens it")
	main.overlay.visible = false
	if not main.map_screen.visible:
		await main._open_map()
		await frame()

	# Pinch in for the overview; tap an album to fly back into it.
	var c := centre_of(mv)
	down(0, c - Vector2(0, 260))
	await frame()
	down(1, c + Vector2(0, 260))
	await frame()
	for k in 10:
		move(0, c - Vector2(0, 260 - 22 * (k + 1)))
		move(1, c + Vector2(0, 260 - 22 * (k + 1)))
		await frame()
	up(1)
	up(0)
	await _settle_map(mv)
	check(mv.is_overview(), "pinching in shows the overview (zoom=%.2f)" % mv.zoom)
	check(started[0] == 1, "the pinch opened no level")
	var a0 := 0
	var ya := at(mv, mv.to_screen(Vector2(0, mv._album_mid(a0))))
	await tap(Vector2(centre_of(mv).x, ya.y))
	await wait(0.6)
	check(not mv.is_overview() and is_equal_approx(mv.zoom, 1.0), "tapping an album card flies back in")
	# It lands on your level in that album (or the album's start).
	var mid1 := at(mv, mv.to_screen(mv.node_pos(clampi(lv, 1, LevelSource.ALBUM_SIZE))))
	check(mid1.y > at(mv, Vector2.ZERO).y and mid1.y < at(mv, mv.size).y, "it lands on that album")
	check(started[0] == 1, "tapping an album card opens no level")
	# Overview button: on and off.
	await tap(centre_of(main.map_over))
	await wait(0.6)
	check(mv.is_overview(), "overview button shows every album")
	await tap(centre_of(main.map_over))
	await wait(0.6)
	check(not mv.is_overview(), "overview button again returns to the map")
	# Album banners show stars, never a level total.
	check(mv.album_stars(0) >= 0, "album stars counted")
	mv.level_tapped.disconnect(cb)
	Save.data["level"] = saved_level
	print("map gestures done")


func b_check_stretch(mv: MapView, end_y: float) -> void:
	check(mv.cam_y > end_y and mv.cam_y < end_y + 250.0, "dragging past the bottom end stretches with resistance (%.0f, end %.0f)" % [mv.cam_y, end_y])


func _settle_map(mv: MapView) -> void:
	for k in 150:
		if not mv._settling and mv._anim.is_empty() and mv._fingers.is_empty():
			return
		await frame()


# ------------------------------------------------------------ scroll lists

func _list_tests() -> void:
	main._open_shop()
	await frame()
	await frame()
	var sc: ScrollContainer = null
	for c in main.shop.find_children("*", "ScrollContainer", true, false):
		if c.is_visible_in_tree():
			sc = c
	check(sc != null, "shop list found")
	if sc == null:
		return
	var target: BaseButton = null
	for b in sc.find_children("*", "BaseButton", true, false):
		if b.is_visible_in_tree() and Rect2(Vector2.ZERO, sc.size).has_point(sc.get_global_transform_with_canvas().affine_inverse() * centre_of(b)):
			target = b
			break
	check(target != null, "a button inside the list")
	if target == null:
		return
	var fired := [0]
	var cb := func(): fired[0] += 1
	target.pressed.connect(cb)
	# Dragging the list from a button scrolls it and does not press the button.
	var s0 := sc.scroll_vertical
	var p := centre_of(target)
	down(0, p)
	await frame()
	await slide(0, p + Vector2(0, -240), 10)
	up(0)
	await wait(0.4)
	check(sc.scroll_vertical != s0, "dragging a list scrolls it (%d -> %d)" % [s0, sc.scroll_vertical])
	check(fired[0] == 0, "dragging a list from a button does not press it")
	# A tap presses it.
	sc.scroll_vertical = s0
	await wait(0.3)
	await tap(centre_of(target))
	check(fired[0] == 1, "tapping a button in a list presses it")
	if is_instance_valid(target):
		target.pressed.disconnect(cb)
	main.overlay.visible = false
	print("list gestures done")


# ------------------------------------------------------------ level editor

func _editor_tests() -> void:
	main._show(main.home)
	main.free_run.open_editor()
	await frame()
	await frame()
	var ed: BoardEditor = main.free_run.editor
	ed.clear()
	ed._pick_tool("draw")
	await frame()
	var v: BoardView = ed.view
	v._layout()
	var before := ed.arrows.size()
	# Draw a 3-cell arrow with one finger.
	var p0 := at(v, v._center(Vector2(1, 1)))
	var p2 := at(v, v._center(Vector2(3, 1)))
	down(0, p0)
	await frame()
	await slide(0, p2, 8)
	up(0)
	await frame()
	check(ed.arrows.size() == before + 1, "drawing with a finger adds an arrow (%d -> %d)" % [before, ed.arrows.size()])
	main._show(main.home)
	print("editor gestures done")


# ------------------------------------------------------------ multiplayer board

func _duel_tests() -> void:
	Profile._p()["social_asked"] = true   # skip the one-time name prompt
	main.open_online()
	await frame()
	var scr = main.online_screen
	scr._start_local("duel", ["Ali", "Bea"])
	await frame()
	await frame()
	var b: BoardView = scr.board
	b._layout()
	var s: PuzzleState = b.state
	var h := s.best_hint()
	await tap(_arrow_pt(b, h))
	check(s.removed[h], "tap duel: a finger tap launches an arrow")
	# Pinch on the match board zooms, never taps.
	var left := s.remaining
	var c := centre_of(b)
	down(0, c - Vector2(30, 0))
	down(1, c + Vector2(30, 0))
	await frame()
	await slide(1, c + Vector2(150, 0), 8)
	up(1)
	up(0)
	await _settle(b)
	check(b.zoom > 1.5 and s.remaining == left, "tap duel: pinch zooms and does not tap (zoom=%.2f)" % b.zoom)
	main.close_online()
	await frame()
	print("multiplayer board gestures done")
