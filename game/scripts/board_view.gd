class_name BoardView
extends Control
## Draws the board, handles taps and animates arrows.

signal wrong_tap(arrow: int, repeated: bool)
signal escaped(ids: Array, cells: int, coin_arrows: int, chain: bool)
signal cleared
signal touched
signal locked_tap(arrow: int)
## An armed arrow launched by itself once its path cleared (Zen penalty).
signal auto_escaped(ids: Array, cells: int)

const PICTURE_COLORS := {
	"heart": Color("#E5484D"), "house": Color("#C8553D"), "fish": Color("#0F9D8F"),
	"tree": Color("#2E9E5B"), "cat": Color("#8E6C8A"), "diamond": Color("#12A4B6"),
	"mushroom": Color("#D1495B"), "star": Color("#F2A900"), "cup": Color("#8D6E63"),
	"rocket": Color("#5B6CFF"), "flower": Color("#E8589C"), "umbrella": Color("#7C4DFF"),
	"crown": Color("#D4A017"), "anchor": Color("#1E5A8A"), "butterfly": Color("#F06A3C"),
}
const CHAIN_COLOR := Color("#FF7A3D")
const COIN_COLOR := Color("#E9B10A")
const TWO_WAY_COLOR := Color("#2F80ED")
const HINT_COLOR := Color("#22C08A")
const PEEK_COLOR := Color("#F59E0B")
const ERROR_COLOR := Color("#E5484D")

var level: Dictionary = {}
var state := PuzzleState.new()
var mask: Array[bool] = []
var ink := Color("#2B2D42")
var dot := Color("#E3DDD2")
var accent := Color("#2B2D42")

var cell := 40.0
var origin := Vector2.ZERO

var anims := {}    # arrow -> {type: "escape"/"bounce"/"pop", t, dur, dist}
var flashes := {}  # arrow -> seconds left
var lock_shake := {} # arrow -> seconds left
const LOCK_COLOR := Color("#8B5CF6")
var hint_arrow := -1
var hint_time := 0.0
var shake := 0.0
var reveal := -1.0 # >= 0 after the board is cleared
var xray := 0.0    # seconds of X-ray left
var tutorial_arrow := -1  # arrow the tutorial hand points at
var particles: Array = [] # {p: Vector2, v: Vector2, life: float, max: float, c: Color, r: float}
var combo := 0
var combo_timer := 0.0
var floaters: Array = []  # {text, p, life}
signal combo_reached(n: int)
var last_wrong := -1
var locked := false
## Zen mode: a blocked tap "arms" the arrow instead of costing a heart. It turns
## red and launches by itself as soon as its path is clear, earning nothing.
var arm_on_wrong := false
var armed := {}          # arrow -> seconds its path has been clear (-1 = still blocked)
const ARMED_DELAY := 0.35
var _time := 0.0
var rings: Array = []   # {p, life, max, c, r0, r1, w}: expanding shockwave rings
var bumps := {}         # arrow -> {t, dir}: a blocker recoiling when hit
var intro := 9.0        # seconds since the level appeared (drives the pop-in)
var _off := Vector2.ZERO
var _gen := 0           # bumps after each load, so late timers skip old boards

# Board-cleared celebration (see celebrate()). One clock drives it so it can
# be skipped with a tap, run quickly on replays and calmly with Reduce motion.
signal celebration_skippable
## The board's part of the celebration is done: time for the result card.
signal celebration_handover
var full_celebration := true   # false: academy and multiplayer boards
var celebrate_t := -1.0      # seconds since the board cleared, -1 = not celebrating
var celebrate_quick := false # replaying a beaten level: same beats, half the time
var _fired := {}             # celebration beats already played
var _wave_from := Vector2.ZERO   # cell the bloom wave starts from (last arrow)
var _wave_max := 1.0
var petals: Array = []       # {p, v, rot, spin, life, max, c, r, sway}
const BRAND := [Color("#FF7A3D"), Color("#F2A900"), Color("#22A06B"), Color("#2B2D42")]

# Zoom and pan (pinch, wheel, trackpad). Taps fire on release so a pinch or a
# drag never counts as a tap.
const MAX_ZOOM := 3.0
var zoom := 1.0
var pan := Vector2.ZERO
var base_cell := 40.0
var _touches := {}       # finger index -> position
var _pinch_d := 0.0
var _pinch_mid := Vector2.ZERO
var _press_pos := Vector2.ZERO
var _pressing := false
var _gesture := false    # this press turned into a pinch or a drag
var _last_empty_tap := -10.0
var _last_empty_pos := Vector2.ZERO
var _press_t := 0.0
# Long-press "peek": hold an arrow to see the line it will travel. Letting
# go after a peek never launches it.
const PEEK_HOLD := 0.45
var peek := -1           # arrow being peeked, or -1
var peek_end := 0        # which end of a two-way arrow
var _peek_t := 0.0
var _press_arrow := -1
signal zoomed(z: float)
signal peeked(i: int)
## Seconds of peeking left this attempt (tough boards); -1 = unlimited.
var peek_budget := -1.0
signal peek_empty


var pal := Palette.get_theme("light")

## Gameplay recording (see replay.gd): the play board logs every move so a
## clip can be replayed and shared. Replay boards set recording = false.
var replay: Replay = null
var recording := true
var clock := Callable()   # returns the play time in seconds; defaults to board time


func _rec(kind: int, a := -1, b := -1) -> void:
	if recording and replay:
		replay.add(float(clock.call()) if clock.is_valid() else _time, kind, a, b)


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP


func load_level(l: Dictionary, palette: Dictionary) -> void:
	level = l
	state.setup(l)
	replay = Replay.new(l) if recording else null
	mask.clear()
	for y in state.h:
		var row: String = l["mask"][y] if y < l["mask"].size() else ""
		for x in state.w:
			mask.append(x < row.length() and row[x] == "#")
	set_palette(palette)
	anims.clear()
	flashes.clear()
	particles.clear()
	floaters.clear()
	combo = 0
	rings.clear()
	bumps.clear()
	_gen += 1
	intro = 9.0 if Sfx.reduced_motion else 0.0
	zoom = 1.0
	pan = Vector2.ZERO
	peek = -1
	_touches.clear()
	_pressing = false
	tutorial_arrow = -1
	lock_shake.clear()
	hint_arrow = -1
	reveal = -1.0
	celebrate_t = -1.0
	_fired.clear()
	petals.clear()
	last_wrong = -1
	locked = false
	armed.clear()
	queue_redraw()


func set_palette(p: Dictionary) -> void:
	pal = p
	var dark := Palette.is_dark(p)
	ink = p["ink"]
	dot = p["dot"]
	var shape: String = level.get("shape", "rect")
	accent = PICTURE_COLORS.get(shape, Color("#5B6CFF") if dark else Color("#2B2D42"))
	queue_redraw()


## Magnet booster: every free arrow leaves at once. Returns how many left.
func magnet() -> int:
	var free := state.free_arrows()
	for f in free:
		_tap(f, -1)
	return free.size()


## Infinite free run: a new arrow grows in after a short delay (so the arrow
## that just left has slid out of the way). Returns its index.
func spawn(a: Dictionary, delay := 0.3) -> int:
	var i := state.add_arrow(a)
	level["arrows"].append(a)
	anims[i] = {"type": "spawn", "t": -delay, "dur": 0.32 + delay, "delay": delay, "dist": 0}
	var gen := _gen
	get_tree().create_timer(delay).timeout.connect(func():
		if gen != _gen or state.removed[i]:
			return
		Sfx.play("pop", 1.5, -10.0, 0.05)
		rings.append({"p": _center(Vector2(state.arrows[i]["cells"][-1])), "life": 0.35, "max": 0.35,
			"c": Color(_arrow_color(i), 0.5), "r0": cell * 0.2, "r1": cell * 0.9, "w": cell * 0.08}))
	queue_redraw()
	return i


## X-ray booster: draw every arrow's path for a few seconds.
func start_xray(seconds := 5.0) -> void:
	xray = seconds
	_rec(Replay.XRAY, int(seconds * 10))


func _burst(i: int, count: int) -> void:
	var a: Dictionary = state.arrows[i]
	var col := _arrow_color(i)
	var head := _center(Vector2(a["cells"][-1]))
	var d := Vector2(a["dir"])
	for k in count:
		var ang := randf_range(-1.2, 1.2)
		var v := d.rotated(ang) * randf_range(2.0, 6.0) * cell
		particles.append({"p": head, "v": v, "life": 0.5, "max": 0.5, "c": col, "r": cell * randf_range(0.05, 0.1)})
	rings.append({"p": head, "life": 0.35, "max": 0.35, "c": col, "r0": cell * 0.2, "r1": cell * (0.9 + count * 0.04), "w": cell * 0.12})


## Confetti that falls, for the board-cleared moment.
func confetti(count := 60) -> void:
	if Sfx.reduced_motion:
		count = count / 4
	var cols := [Color("#FF7A3D"), Color("#22C08A"), Color("#E9B10A"), Color("#5B6CFF"), Color("#E8589C"), accent]
	var top := Vector2(size.x / 2, origin.y)
	for k in count:
		var v := Vector2(randf_range(-1.0, 1.0), randf_range(-1.6, -0.6)) * cell * randf_range(4.0, 9.0)
		particles.append({"p": top + Vector2(randf_range(-0.3, 0.3) * size.x, 0), "v": v, "life": 1.6, "max": 1.6,
			"c": cols[randi() % cols.size()], "r": cell * randf_range(0.07, 0.13), "g": cell * 14.0})


## Sparkles from random picture cells while the picture blooms.
func bloom_sparkles() -> void:
	var cells: Array[Vector2] = []
	for y in state.h:
		for x in state.w:
			if mask[y * state.w + x]:
				cells.append(Vector2(x, y))
	for k in mini(40, cells.size()):
		var c: Vector2 = cells[randi() % cells.size()]
		var p := _center(c)
		particles.append({"p": p, "v": Vector2.from_angle(randf() * TAU) * cell * randf_range(1.0, 3.0),
			"life": 0.9, "max": 0.9, "c": Color(1, 1, 1, 0.9).lerp(accent, 0.3), "r": cell * 0.08})


func show_hint() -> int:
	hint_arrow = state.best_hint()
	hint_time = 0.0
	_rec(Replay.HINT, hint_arrow)
	queue_redraw()
	return hint_arrow


func _layout() -> void:
	if state.w == 0:
		return
	var pad := Vector2(8.0, 12.0)
	var avail := size - pad * 2
	# Cells grow up to 96 units on phones; big screens let small boards
	# (training, tiny custom boards) grow so they don't float in space.
	var cap := maxf(96.0, minf(avail.x, avail.y) / 7.5)
	base_cell = minf(minf(avail.x / state.w, avail.y / state.h), cap)
	cell = base_cell * zoom
	var grid := Vector2(state.w, state.h) * cell
	var slack := ((grid - avail) / 2.0).max(Vector2.ZERO)
	pan = pan.clamp(-slack, slack)
	origin = (size - grid) / 2.0 + pan


## Zoom by factor, keeping the board point under `at` still.
func zoom_at(at: Vector2, factor: float) -> void:
	_layout()
	var q := (at - origin) / cell
	zoom = clampf(zoom * factor, 1.0, MAX_ZOOM)
	var c := base_cell * zoom
	var grid := Vector2(state.w, state.h) * c
	pan = at - q * c - (size - grid) / 2.0
	_layout()
	zoomed.emit(zoom)
	queue_redraw()


func reset_zoom() -> void:
	var tw := create_tween().set_parallel(true)
	tw.tween_property(self, "zoom", 1.0, 0.25).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(self, "pan", Vector2.ZERO, 0.25).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_method(func(_v): queue_redraw(), 0.0, 1.0, 0.25)
	zoomed.emit(1.0)


func _center(c: Vector2) -> Vector2:
	return origin + (c + Vector2(0.5, 0.5)) * cell


func _process(delta: float) -> void:
	_time += delta
	_tick_press()
	if peek >= 0:
		_peek_t += delta
		if peek_budget >= 0.0:
			peek_budget = maxf(0.0, peek_budget - delta)
			if peek_budget <= 0.0:
				_gesture = true
				_end_peek()
				peek_empty.emit()
	var dirty := peek >= 0
	for i in anims.keys():
		var a: Dictionary = anims[i]
		a["t"] += delta
		dirty = true
		if a["t"] >= a["dur"]:
			anims.erase(i)
	for i in lock_shake.keys():
		lock_shake[i] -= delta
		dirty = true
		if lock_shake[i] <= 0:
			lock_shake.erase(i)
	for i in flashes.keys():
		flashes[i] -= delta
		dirty = true
		if flashes[i] <= 0:
			flashes.erase(i)
	if shake > 0:
		shake = maxf(0.0, shake - delta * 3.0)
		dirty = true
	if hint_arrow >= 0:
		hint_time += delta
		dirty = true
	if xray > 0:
		xray = maxf(0.0, xray - delta)
		dirty = true
	if tutorial_arrow >= 0:
		dirty = true
	if combo_timer > 0:
		combo_timer -= delta
		if combo_timer <= 0:
			combo = 0
	if intro < 1.5:
		intro += delta
		dirty = true
	for i in bumps.keys():
		bumps[i]["t"] += delta
		dirty = true
		if bumps[i]["t"] >= 0.22:
			bumps.erase(i)
	for r in rings:
		r["life"] -= delta
	rings = rings.filter(func(r): return r["life"] > 0)
	if not rings.is_empty():
		dirty = true
	for p in particles:
		p["life"] -= delta
		p["p"] += p["v"] * delta
		if p.has("g"):
			p["v"].y += p["g"] * delta
			p["v"] *= 0.985
		else:
			p["v"] *= 0.92
	particles = particles.filter(func(p): return p["life"] > 0)
	for f in floaters:
		f["life"] -= delta
		f["p"].y -= delta * cell * 1.2
	floaters = floaters.filter(func(f): return f["life"] > 0)
	if not particles.is_empty() or not floaters.is_empty():
		dirty = true
	if not armed.is_empty() and not locked:
		dirty = true
		for i in armed.keys():
			if state.removed[i]:
				armed.erase(i)
				continue
			if anims.has(i) or state.is_locked(i):
				continue
			var clear: bool = state.blocker(i).is_empty() or (state.arrows[i]["two_way"] and state.blocker(i, true).is_empty())
			if not clear:
				armed[i] = -1.0
			elif armed[i] < 0.0:
				armed[i] = 0.0
			else:
				armed[i] += delta
				if armed[i] >= ARMED_DELAY:
					armed.erase(i)
					_tap(i, -1, true)
	if reveal >= 0 and reveal < 1.0 and celebrate_t < 0.0:
		reveal = minf(1.0, reveal + delta * 1.6)
		dirty = true
	if celebrate_t >= 0.0:
		_tick_celebration(delta)
		dirty = true
	if dirty:
		queue_redraw()


func _gui_input(event: InputEvent) -> void:
	# Two-finger pinch: zoom around the fingers' midpoint and pan with it.
	if event is InputEventScreenTouch:
		if event.pressed:
			_touches[event.index] = event.position
		else:
			_touches.erase(event.index)
		if _touches.size() >= 2:
			_cancel_press()
			var ps: Array = _touches.values()
			_pinch_d = ps[0].distance_to(ps[1])
			_pinch_mid = (ps[0] + ps[1]) / 2.0
		accept_event()
		return
	if event is InputEventScreenDrag:
		_touches[event.index] = event.position
		if _touches.size() >= 2:
			var ps: Array = _touches.values()
			var d: float = ps[0].distance_to(ps[1])
			var mid: Vector2 = (ps[0] + ps[1]) / 2.0
			if _pinch_d > 1.0:
				zoom_at(mid, d / _pinch_d)
			pan += mid - _pinch_mid
			_pinch_d = d
			_pinch_mid = mid
			queue_redraw()
		elif event.index != 0 and _gesture and zoom > 1.01:
			# The first finger lifted after a pinch: the one still down keeps
			# panning (finger 0 already pans through the mouse events).
			pan += event.relative
			queue_redraw()
		accept_event()
		return
	if event is InputEventMagnifyGesture:
		_cancel_press()
		zoom_at(event.position, event.factor)
		accept_event()
		return
	if event is InputEventPanGesture:
		if zoom > 1.01:
			pan -= event.delta * 12.0
			queue_redraw()
		accept_event()
		return
	if event is InputEventMouseButton:
		if event.pressed and (event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			zoom_at(event.position, 1.12 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.12)
			accept_event()
			return
		if event.button_index != MOUSE_BUTTON_LEFT:
			return
		if event.pressed:
			touched.emit()
			_pressing = true
			_press_pos = event.position
			_press_t = _time
			_gesture = _touches.size() >= 2
			_press_arrow = -1 if _gesture or locked else _pick(event.position)
		elif _pressing:
			_pressing = false
			var was_peek := peek >= 0
			_end_peek()
			# A long hold is a peek (or a refused one), never a tap.
			var held := _time - _press_t >= PEEK_HOLD and _press_arrow >= 0
			if not _gesture and not was_peek and not held and event.position.distance_to(_press_pos) < TAP_SLOP:
				_release_tap(_press_pos)
		accept_event()
		return
	# One-finger (or mouse) drag pans a zoomed board.
	if event is InputEventMouseMotion and _pressing and _touches.size() < 2:
		if event.position.distance_to(_press_pos) >= TAP_SLOP:
			_end_peek()
			_press_arrow = -1
			if zoom > 1.01:
				_gesture = true
		if _gesture and zoom > 1.01:
			pan += event.relative
			queue_redraw()
		accept_event()


## Finger movement (in board pixels) that still counts as a tap.
const TAP_SLOP := 18.0


## A second finger or a pinch turns the current press into a gesture: it
## will never fire a tap or a peek.
func _cancel_press() -> void:
	_gesture = true
	_press_arrow = -1
	_end_peek()


## Test hook: fire the peek signal as a held arrow would.
func _on_peek_for_test() -> void:
	peeked.emit(0)


func _end_peek() -> void:
	if peek >= 0:
		peek = -1
		queue_redraw()


## Called every frame: a still finger on an arrow turns into a peek.
func _tick_press() -> void:
	if not _pressing or _gesture or _press_arrow < 0 or peek >= 0 or locked:
		return
	if _time - _press_t < PEEK_HOLD:
		return
	if peek_budget >= 0.0 and peek_budget <= 0.05:
		_gesture = true
		_press_arrow = -1
		peek_empty.emit()
		return
	if state.removed[_press_arrow] or anims.has(_press_arrow):
		_press_arrow = -1
		return
	peek = _press_arrow
	var e := _end_for(peek, _press_pos)
	peek_end = 1 if e == 1 else 0
	_peek_t = 0.0
	peeked.emit(peek)
	queue_redraw()


func _release_tap(p: Vector2) -> void:
	if locked:
		return
	var i := _pick(p)
	if i >= 0:
		_tap(i, _end_for(i, p))
		_last_empty_tap = -10.0
		return
	# Double-tap an empty spot: zoom in there, or back out to fit.
	if _time - _last_empty_tap < 0.35 and p.distance_to(_last_empty_pos) < 60.0:
		_last_empty_tap = -10.0
		if zoom > 1.01:
			reset_zoom()
		else:
			zoom_smooth(p, 2.0)
		return
	_last_empty_tap = _time
	_last_empty_pos = p


## Animated zoom to `target` around point `at` (double-tap).
func zoom_smooth(at: Vector2, target: float) -> void:
	_zoom_anchor = at
	var tw := create_tween()
	tw.tween_method(_zoom_step, zoom, clampf(target, 1.0, MAX_ZOOM), 0.22).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


var _zoom_anchor := Vector2.ZERO

func _zoom_step(z: float) -> void:
	zoom_at(_zoom_anchor, z / zoom)


## Tapped cell, or the nearest arrow cell within reach (generous hit area).
func _pick(p: Vector2) -> int:
	var rel := (p - origin) / cell
	var c := Vector2i(floori(rel.x), floori(rel.y))
	var o := state.occupant(c)
	if o >= 0:
		return o
	var best := -1
	var best_d := 0.8
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var n := c + Vector2i(dx, dy)
			var on := state.occupant(n)
			if on >= 0:
				var d := rel.distance_to(Vector2(n) + Vector2(0.5, 0.5))
				if d < best_d:
					best_d = d
					best = on
	return best


## end: 0 = head, 1 = tail, -1 = pick a free end automatically.
## For two-way arrows: tapping on the head or tail cell picks that end.
func _end_for(i: int, p: Vector2) -> int:
	var a: Dictionary = state.arrows[i]
	if not a["two_way"]:
		return 0
	var rel := (p - origin) / cell
	var c := Vector2i(floori(rel.x), floori(rel.y))
	if c == a["cells"][-1]:
		return 0
	if c == a["cells"][0]:
		return 1
	return -1


func _tap(i: int, end := -1, auto := false) -> void:
	if anims.has(i) or state.removed[i]:
		return
	_rec(Replay.AUTO if auto else Replay.TAP, i, end)
	var a: Dictionary = state.arrows[i]
	if state.is_locked(i):
		flashes[a["key"]] = 0.8
		lock_shake[i] = 0.4
		Sfx.play("tick")
		Sfx.buzz(10, 0.2)
		locked_tap.emit(i)
		return
	var tail := false
	if a["two_way"]:
		if end == -1:
			tail = state.blocker(i).size() > 0 and state.blocker(i, true).is_empty()
		else:
			tail = end == 1
	var b := state.blocker(i, tail)
	if not b.is_empty():
		var dist: int = b[1]
		var dur := 0.22 + dist * 0.04
		anims[i] = {"type": "bounce", "t": 0.0, "dur": dur, "dist": dist, "tail": tail}
		flashes[b[0]] = 0.45
		flashes[i] = 0.45
		combo = 0
		var repeated := (last_wrong == i)
		last_wrong = i
		if arm_on_wrong:
			repeated = repeated or armed.has(i)
			armed[i] = -1.0
		# The knock, recoil and shake land when the arrow actually hits the
		# blocker, so cause and effect read as one physical event.
		var blocker: int = b[0]
		var hit_dir := Vector2(a["tail_dir"]) if tail else Vector2(a["dir"])
		var gen := _gen
		get_tree().create_timer(dur * 0.5).timeout.connect(func():
			if gen != _gen:
				return
			bumps[blocker] = {"t": 0.0, "dir": hit_dir}
			shake = 0.0 if Sfx.reduced_motion else 0.3
			Sfx.play("thud", 1.0, -2.0, 0.05)
			Sfx.buzz(16, 0.3))
		wrong_tap.emit(i, repeated)
		return
	last_wrong = -1
	_escape(i, tail, [], auto)


## Shared-board multiplayer: another player cleared these arrows. Removes
## exactly the given ids (the tapper's chain result) with the usual effects.
## escaped fires with remote = true while this runs.
var remote := false

func force_escape(ids: Array, tail := false) -> void:
	var left: Array[int] = []
	for g in ids:
		if int(g) >= 0 and int(g) < state.arrows.size() and not state.removed[int(g)]:
			left.append(int(g))
	if left.is_empty():
		return
	anims.erase(left[0])
	remote = true
	_escape(left[0], tail, left)
	remote = false


var last_tail := false

func _escape(i: int, tail: bool, only: Array[int] = [], auto := false) -> void:
	last_tail = tail
	var unlocks_before := _locked_count()
	var gone: Array[int] = [i]
	var chain: bool = state.arrows[i]["kind"] == "Chain"
	if not only.is_empty():
		gone = only
	elif chain:
		for n in state.neighbours(i):
			gone.append(n)
	var cells := 0
	var coins := 0
	var exit_d := state.exit_distance(i, tail)
	for g in gone:
		state.remove(g)
		cells += int(state.arrows[g]["len"])
		if state.arrows[g]["kind"] == "Coin":
			coins += 1
		if g == i:
			var total := float(state.arrows[g]["len"] + exit_d + state.w + state.h)
			anims[g] = {"type": "escape", "t": 0.0, "dur": 0.28 + total * 0.012, "dist": total, "tail": tail}
		else:
			# Pulled along by a chain: each neighbour flies out its own way, one
			# after another, with its own note, instead of just vanishing.
			var k := gone.find(g)
			var delay := 0.08 + 0.07 * k
			var td := float(state.arrows[g]["len"] + state.exit_distance(g) + state.w + state.h)
			anims[g] = {"type": "escape", "t": -delay, "dur": 0.32 + td * 0.012 + delay, "dist": td, "tail": false, "spin": true}
			var gen := _gen
			var gg := g
			get_tree().create_timer(delay).timeout.connect(func():
				if gen != _gen:
					return
				Sfx.play("pop", Sfx.step_pitch(k + 1), -3.0)
				Sfx.buzz(8, 0.2)
				_burst(gg, 8))
	if hint_arrow in gone:
		hint_arrow = -1
	if tutorial_arrow in gone:
		tutorial_arrow = -1
	# Graded juice: longer arrows throw more sparks, ring wider and sound
	# fuller, so effort and reward line up.
	var mult := 0.4 if Sfx.reduced_motion else 1.0
	for g in gone:
		var len_g: int = state.arrows[g]["len"]
		if g == i:
			_burst(g, int(mini(6 + len_g * 2, 22) * mult))
	for g in gone:
		armed.erase(g)
	if auto:
		# Self-launch: its own sound and a red streak, but no combo and no coins.
		Sfx.play("whoosh", 0.8, 0.0)
		Sfx.play("pop", 0.75, -4.0)
		Sfx.buzz(10, 0.25)
		floaters.append({"text": "auto", "p": _center(Vector2(state.arrows[i]["cells"][-1])), "life": 0.7})
		auto_escaped.emit(gone, cells)
		_check_cleared()
		return
	combo += 1
	combo_timer = 1.4
	if combo >= 3:
		floaters.append({"text": tr("Combo x%d") % combo, "p": _center(Vector2(state.arrows[i]["cells"][-1])), "life": 0.9})
		combo_reached.emit(combo)
	if state.remaining == 0 and full_celebration:
		_last_arrow(i, tail)
	else:
		Sfx.escape(combo - 1, cells, chain)
		Sfx.buzz(8 + mini(cells, 8) * 2, 0.2 + minf(cells, 8.0) * 0.04)
	if _locked_count() < unlocks_before:
		get_tree().create_timer(0.12).timeout.connect(func(): Sfx.play("unlock"))
	if chain:
		shake = 0.0 if Sfx.reduced_motion else 0.5
		Sfx.buzz(30, 0.6)
	escaped.emit(gone, cells, coins, chain)
	_check_cleared()


func _check_cleared() -> void:
	if state.remaining != 0 or celebrate_t >= 0.0:
		return
	locked = true
	if full_celebration:
		celebrate()
		return
	# Academy and multiplayer boards: a short bloom, their screens do the rest.
	var gen := _gen
	get_tree().create_timer(0.55).timeout.connect(func():
		if gen != _gen:
			return
		reveal = 0.0
		bloom_sparkles()
		Sfx.play("bloom")
		Sfx.buzz_win()
		cleared.emit())


# ---------------------------------------------------------------- celebration
#
# The win moment, in beats (seconds, full speed; quick replays run at half):
#   0.00  the last arrow leaves in slight slow motion on the tonic note
#   0.30  hush: the music ducks, the board takes a breath
#   0.42  bloom: eight brand-coloured arrows burst from where it left, and a
#         wave of colour fills the board outward, one pentatonic note per ring
#   1.15  shine: a soft sheen sweeps the picture, petals drift, the win chord
#   1.25  `celebration_handover`: the result card comes in on top
# `cleared` itself fires right away, so the win is saved even if the app
# closes mid-celebration.
# Reduce motion swaps the wave for a calm cross-fade with no petals or sheen.

const C_HUSH := 0.30
const C_WAVE := 0.42
const C_WAVE_LEN := 0.95
const C_SHINE := 1.15
const C_EMIT := 1.25
const C_END := 2.4
const WAVE_NOTES := 6


func _speed() -> float:
	return 2.0 if celebrate_quick else 1.0


func celebrate() -> void:
	celebrate_t = 0.0
	_fired.clear()
	reveal = 0.0
	var cells: Array[Vector2] = []
	for y in state.h:
		for x in state.w:
			if mask[y * state.w + x]:
				cells.append(Vector2(x, y))
	_wave_max = 1.0
	for c in cells:
		_wave_max = maxf(_wave_max, c.distance_to(_wave_from))
	celebration_skippable.emit()
	cleared.emit()


## The last arrow: slower, brighter, and it resolves on the home note.
func _last_arrow(i: int, tail: bool) -> void:
	var a: Dictionary = state.arrows[i]
	_wave_from = Vector2(a["cells"][0] if tail else a["cells"][-1])
	if anims.has(i):
		anims[i]["dur"] *= 1.0 if Sfx.reduced_motion else 1.35
	var head := _center(_wave_from)
	rings.append({"p": head, "life": 0.55, "max": 0.55, "c": Color(BRAND[0], 0.8), "r0": cell * 0.3, "r1": cell * 2.6, "w": cell * 0.16})
	Sfx.play("pop", 2.0, 1.0, 0.0)
	Sfx.play("pop", 1.0, -6.0, 0.0)
	Sfx.play("whoosh", 0.85, -6.0, 0.0)
	Sfx.buzz(28, 0.6)


## Jump to the settled end state (a tap during the celebration).
func skip_celebration() -> void:
	if celebrate_t < 0.0 or celebrate_t >= C_END:
		return
	var was_hush := Sfx.hush
	Sfx.hush = true       # beats that were skipped stay silent
	celebrate_t = C_END
	_run_beats()
	Sfx.hush = was_hush
	petals.clear()
	particles.clear()
	rings.clear()
	for i in anims.keys():
		if anims[i]["type"] == "escape":
			anims.erase(i)
	reveal = 1.0
	queue_redraw()


func handed_over() -> bool:
	return celebrate_t < 0.0 or _fired.has("handover")


func celebrating() -> bool:
	return celebrate_t >= 0.0 and celebrate_t < C_END


func _tick_celebration(delta: float) -> void:
	if celebrate_t < C_END:
		celebrate_t = minf(C_END, celebrate_t + delta * _speed())
		reveal = clampf((celebrate_t - C_WAVE) / C_WAVE_LEN, 0.0, 1.0)
		_run_beats()
	for p in petals:
		p["life"] -= delta
		p["p"] += p["v"] * delta + Vector2(sin(p["life"] * 3.0 + p["sway"]) * cell * 0.6, 0) * delta
		p["v"] = p["v"] * 0.96 + Vector2(0, cell * 1.6) * delta
		p["rot"] += p["spin"] * delta
	petals = petals.filter(func(p): return p["life"] > 0)


func _beat(name: String, at: float) -> bool:
	if _fired.has(name) or celebrate_t < at:
		return false
	_fired[name] = true
	return true


func _run_beats() -> void:
	var calm := Sfx.reduced_motion
	if _beat("hush", C_HUSH):
		Sfx.duck(2.6 / _speed())
	if _beat("bloom", C_WAVE):
		floaters.clear()   # combo labels make way for the picture
		if not calm:
			_arrow_bloom()
	# One note per ring of the wave, climbing the pentatonic ladder.
	for n in WAVE_NOTES:
		if _beat("note%d" % n, C_WAVE + C_WAVE_LEN * 0.8 * n / float(WAVE_NOTES)):
			Sfx.play("pop", Sfx.step_pitch(5 + n), lerpf(-10.0, -5.0, n / float(WAVE_NOTES)), 0.0)
			Sfx.buzz(6, 0.12 + n * 0.03)
	if _beat("shine", C_SHINE):
		Sfx.play("bloom", 1.0, -3.0, 0.0)
		Sfx.buzz_win()
		if not calm:
			_spawn_petals(10 if celebrate_quick else 22)
			var mid := origin + Vector2(state.w, state.h) * cell / 2
			rings.append({"p": mid, "life": 0.9, "max": 0.9, "c": Color(Color.WHITE, 0.55),
				"r0": cell, "r1": maxf(state.w, state.h) * cell * 0.85, "w": cell * 0.1})
	if _beat("handover", C_EMIT):
		celebration_handover.emit()


## The logo moment: eight short arrows burst from the last arrow's cell in
## the brand colours, then fade.
func _arrow_bloom() -> void:
	var c := _center(_wave_from)
	for k in 8:
		var d := Vector2.from_angle(-PI / 2 + k * TAU / 8.0)
		particles.append({"p": c + d * cell * 0.3, "v": d * cell * 5.5, "life": 0.6, "max": 0.6,
			"c": BRAND[k % 4] if BRAND[k % 4] != BRAND[3] else ink, "r": cell * 0.11, "arrow": d})


func _spawn_petals(n: int) -> void:
	var cols: Array = [BRAND[0], BRAND[1], BRAND[2], accent.lightened(0.25)]
	for k in n:
		var x := randf_range(0.05, 0.95) * size.x
		var y := origin.y + randf_range(-0.1, 0.5) * state.h * cell
		petals.append({"p": Vector2(x, y), "v": Vector2(randf_range(-1.0, 1.0), randf_range(-2.4, -0.8)) * cell,
			"rot": randf() * TAU, "spin": randf_range(-3.0, 3.0), "life": randf_range(1.4, 2.2), "max": 2.2,
			"c": cols[k % cols.size()], "r": cell * randf_range(0.14, 0.22), "sway": randf() * TAU})


## Fill colour of a revealed cell: the picture's colour with a little depth,
## or the brand's orange -> yellow -> green across plain boards.
func _fill_color(x: int, y: int, dist: float) -> Color:
	var shape: String = level.get("shape", "rect")
	if shape != "rect":
		return accent.lightened(0.18 * (1.0 - dist)).darkened(0.08 * dist)
	var u := clampf(dist, 0.0, 1.0)
	var c := BRAND[0].lerp(BRAND[1], u * 2.0) if u < 0.5 else BRAND[1].lerp(BRAND[2], (u - 0.5) * 2.0)
	return c.lerp(dot, 0.12)


## 0..1: how far the wave has filled this cell.
func _cell_k(x: int, y: int) -> float:
	if celebrate_t < 0.0:
		return clampf(reveal * 1.8 - float(x + y) / float(state.w + state.h), 0.0, 1.0)
	if Sfx.reduced_motion:
		return clampf((celebrate_t - C_WAVE) / 0.45, 0.0, 1.0)
	var d := Vector2(x, y).distance_to(_wave_from) / _wave_max
	return clampf((celebrate_t - C_WAVE - d * C_WAVE_LEN * 0.75) / (C_WAVE_LEN * 0.32), 0.0, 1.0)


func _draw_revealed_cell(x: int, y: int, r: Rect2) -> void:
	var k := _cell_k(x, y)
	var dist := Vector2(x, y).distance_to(_wave_from) / _wave_max if celebrate_t >= 0.0 else float(x + y) / float(state.w + state.h)
	var fill := _fill_color(x, y, dist)
	if celebrate_t < 0.0 or Sfx.reduced_motion:
		draw_rect(r, dot.lerp(fill, k))
		return
	if k < 1.0:
		draw_circle(r.get_center(), cell * 0.07 * (1.0 - k), dot)
	if k <= 0.0:
		return
	# Each cell grows in with a soft overshoot, lit at the wave front.
	var e := 1.0 + 2.2 * pow(k - 1.0, 3.0) + 1.2 * pow(k - 1.0, 2.0)
	var front := 1.0 - absf(k - 0.5) * 2.0
	var col := fill.lerp(Color.WHITE, 0.5 * maxf(front, 0.0))
	# The sheen: a soft diagonal band of light that crosses once.
	var sh := (celebrate_t - C_SHINE) / 0.75
	if sh > -0.2 and sh < 1.2:
		var diag := (float(x) / state.w + float(y) / state.h) * 0.5
		var band := exp(-pow((diag - sh) / 0.09, 2.0))
		col = col.lerp(Color.WHITE, 0.38 * band)
	draw_rect(Rect2(r.get_center() - r.size * e / 2.0, r.size * e), col)


func _draw_petals() -> void:
	for p in petals:
		var c: Color = p["c"]
		c.a *= clampf(p["life"] / 0.6, 0.0, 1.0) * 0.9
		var pts := PackedVector2Array()
		var r: float = p["r"]
		for k in 12:
			var a := k * TAU / 12.0
			# A petal: pointed at both ends, wide in the middle.
			var v := Vector2(cos(a) * r, sin(a) * r * 0.45 * (0.6 + 0.4 * absf(cos(a))))
			pts.append(p["p"] + v.rotated(p["rot"]))
		draw_colored_polygon(pts, c)


# ---------------------------------------------------------------- drawing

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_layout()
		queue_redraw()


func _draw() -> void:
	if state.w == 0:
		return
	_layout()
	var off := Vector2.ZERO
	if shake > 0:
		off = Vector2(sin(_time * 70.0), cos(_time * 53.0)) * shake * cell * 0.12
	_off = off
	draw_set_transform(off)
	# The board takes one slow breath as the wave lands.
	var breath := 0.0
	if celebrate_t > C_HUSH and celebrate_t < C_END and not Sfx.reduced_motion:
		var u := (celebrate_t - C_HUSH) / (C_SHINE + 0.5 - C_HUSH)
		if u < 1.0:
			breath = sin(u * PI) * (-0.012 if u < 0.25 else 0.018)
	if breath != 0.0:
		var mid := origin + Vector2(state.w, state.h) * cell / 2
		draw_set_transform(off + mid * -breath, 0.0, Vector2.ONE * (1.0 + breath))

	# Board cells: dots, or the revealed picture once cleared.
	for y in state.h:
		for x in state.w:
			if not mask[y * state.w + x]:
				continue
			var r := Rect2(origin + Vector2(x, y) * cell, Vector2(cell, cell)).grow(-cell * 0.06)
			if reveal >= 0:
				_draw_revealed_cell(x, y, r)
			else:
				draw_circle(r.get_center(), cell * 0.07, dot)

	if xray > 0:
		_draw_xray()
	for i in state.arrows.size():
		if state.removed[i] and not anims.has(i):
			continue
		_draw_arrow(i)
	if peek >= 0:
		_draw_peek()
	for r in rings:
		var u: float = 1.0 - r["life"] / r["max"]
		var e := 1.0 - pow(1.0 - u, 3.0)  # ease out
		var rc: Color = r["c"]
		rc.a *= (1.0 - u)
		draw_arc(r["p"], lerpf(r["r0"], r["r1"], e), 0, TAU, 40, rc, maxf(1.0, r["w"] * (1.0 - u)), true)
	for p in particles:
		var c: Color = p["c"]
		c.a *= minf(1.0, p["life"] / p["max"] * 1.5)
		if p.has("arrow"):
			var d: Vector2 = p["arrow"]
			var w: float = p["r"]
			draw_line(p["p"] - d * cell * 0.45, p["p"], c, w, true)
			_draw_head(p["p"] + d * w, d, c, 0.55)
		else:
			draw_circle(p["p"], p["r"], c)
	_draw_petals()
	draw_set_transform(off)
	var font := get_theme_default_font()
	for f in floaters:
		var c := Color("#FF7A3D")
		c.a = clampf(f["life"] / 0.5, 0.0, 1.0)
		# Pop in big, settle, then drift up and fade.
		var pop := 1.0 + 0.5 * clampf((f["life"] - 0.75) / 0.15, 0.0, 1.0)
		var fs := int((cell * 0.45 + 14) * pop)
		var tsz := font.get_string_size(f["text"], HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		var fp: Vector2 = f["p"]
		fp.x = clampf(fp.x, tsz.x / 2 + 30, maxf(tsz.x / 2 + 30, size.x - tsz.x / 2 - 30))
		f["p"] = fp
		draw_string_outline(font, f["p"] - Vector2(tsz.x / 2, 0), f["text"], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 6, Color(1, 1, 1, c.a))
		draw_string(font, f["p"] - Vector2(tsz.x / 2, 0), f["text"], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, c)
	if tutorial_arrow >= 0 and not state.removed[tutorial_arrow]:
		_draw_hand(_center(Vector2(state.arrows[tutorial_arrow]["cells"][-1])))
	draw_set_transform(Vector2.ZERO)


## A simple pointing hand that taps up and down over the target.
func _draw_hand(target: Vector2) -> void:
	var bob := absf(sin(_time * 4.0)) * cell * 0.25
	var tip := target + Vector2(cell * 0.1, cell * 0.15 + bob)
	var skin := Color("#FFD9B8", 0.85)
	var line := Color("#2B2D42", 0.85)
	var w := cell * 0.22
	# ring at the tap point
	var ring := fmod(_time * 1.2, 1.0)
	draw_arc(target, cell * (0.3 + ring * 0.4), 0, TAU, 24, Color(_col("hint"), 1.0 - ring), 4.0)
	# finger
	draw_line(tip, tip + Vector2(0, cell * 0.55), line, w + 6, true)
	draw_line(tip, tip + Vector2(0, cell * 0.55), skin, w, true)
	draw_circle(tip, w / 2 + 3, line)
	draw_circle(tip, w / 2, skin)
	# palm
	var palm := Rect2(tip + Vector2(-w * 0.9, cell * 0.45), Vector2(w * 2.6, cell * 0.55))
	draw_rect(palm.grow(3), line)
	draw_rect(palm, skin)


## The held arrow's path: a dotted line from its head to the board edge,
## with a ring where something is in the way. Neutral colour on purpose:
## the player still reads the board; X-ray is the booster that judges it.
func _draw_peek() -> void:
	if peek < 0 or state.removed[peek]:
		return
	var a: Dictionary = state.arrows[peek]
	var tail := peek_end == 1
	var d := Vector2(a["tail_dir"] if tail else a["dir"])
	var start := _center(Vector2(a["cells"][0] if tail else a["cells"][-1]))
	var b := state.blocker(peek, tail)
	var steps: int = state.exit_distance(peek, tail)
	var free_steps: int = (b[1] + 1) if not b.is_empty() else steps + 1
	var grow := clampf(_peek_t / 0.25, 0.0, 1.0)
	var reach := steps + 0.5
	var end := start + d * cell * reach * grow
	# Clear stretch bold, the part past a blocker faint and dashed.
	var stop := start + d * cell * minf(free_steps, reach * grow)
	draw_line(start + d * cell * 0.45, stop, Color(PEEK_COLOR, 0.85), maxf(4.0, cell * 0.12), true)
	if not b.is_empty() and grow >= 1.0:
		draw_dashed_line(stop, end, Color(PEEK_COLOR, 0.45), maxf(3.0, cell * 0.07), cell * 0.25, true)
		var pulse := 0.5 + 0.5 * sin(_peek_t * 8.0)
		draw_arc(stop, cell * (0.34 + 0.05 * pulse), 0, TAU, 28, PEEK_COLOR, maxf(3.0, cell * 0.08), true)
	elif grow >= 1.0:
		# Clear to the edge: a small chevron where it leaves.
		var perp := Vector2(-d.y, d.x)
		var tip := start + d * cell * reach
		draw_polyline(PackedVector2Array([tip - d * cell * 0.25 + perp * cell * 0.22, tip, tip - d * cell * 0.25 - perp * cell * 0.22]), PEEK_COLOR, maxf(4.0, cell * 0.1), true)


func _draw_xray() -> void:
	var fade := clampf(xray, 0.0, 1.0)
	for i in state.arrows.size():
		if state.removed[i] or anims.has(i):
			continue
		var a: Dictionary = state.arrows[i]
		var b := state.blocker(i)
		var col := Color(_col("hint"), 0.55 * fade) if b.is_empty() else Color(_col("error"), 0.45 * fade)
		var d := Vector2(a["dir"])
		var start := _center(Vector2(a["cells"][-1]))
		var steps: int = (b[1] + 1) if not b.is_empty() else state.exit_distance(i) + 1
		var k := 1
		while k <= steps:
			var at := start + d * cell * k
			if Palette.colorblind and not b.is_empty():
				var r := cell * 0.1
				draw_line(at - Vector2(r, r), at + Vector2(r, r), col, cell * 0.05)
				draw_line(at - Vector2(r, -r), at + Vector2(r, -r), col, cell * 0.05)
			else:
				draw_circle(at, cell * 0.11, col)
			k += 1


## Board colours, swapped for the colour-blind safe set (Okabe-Ito) when that
## setting is on. Special arrows also keep their white markers, so colour is
## never the only cue.
func _col(key: String) -> Color:
	if Palette.colorblind:
		return Palette.CB_COLORS[key]
	match key:
		"hint": return HINT_COLOR
		"error": return ERROR_COLOR
		"lock": return LOCK_COLOR
		"two_way": return TWO_WAY_COLOR
		"chain": return CHAIN_COLOR
		"coin": return COIN_COLOR
	return ink


func _arrow_color(i: int) -> Color:
	var kind: String = state.arrows[i]["kind"]
	var c := ink
	if level.get("shape", "rect") != "rect":
		c = accent.lerp(ink, 0.25)
	if state.arrows[i]["two_way"]:
		c = _col("two_way")
	if kind == "Chain":
		c = _col("chain")
	elif kind == "Coin":
		c = _col("coin")
	if flashes.has(i):
		c = c.lerp(_col("error"), clampf(flashes[i] / 0.45, 0.0, 1.0))
	if anims.has(i) and anims[i].get("spin", false):
		c = c.lerp(_col("chain"), 0.7)
	if armed.has(i):
		c = c.lerp(UiKit.ARMED, 0.8 + 0.2 * sin(_time * 8.0))
	if i == hint_arrow:
		c = c.lerp(_col("hint"), 0.55 + 0.45 * sin(hint_time * 6.0))
	return c


## Point at distance u along the arrow's path (cells, then the head's ray).
func _path_pos(cells: Array, d: Vector2, u: float) -> Vector2:
	var n := cells.size()
	if u <= 0.0:
		var first := Vector2(cells[0])
		var second: Vector2 = Vector2(cells[1]) if n > 1 else first + d
		return first + (first - second) * (-u)
	if u >= n - 1:
		return Vector2(cells[n - 1]) + d * (u - (n - 1))
	var k := floori(u)
	return Vector2(cells[k]).lerp(Vector2(cells[k + 1]), u - k)


func _draw_head(at: Vector2, d: Vector2, col: Color, scale: float) -> void:
	var perp := Vector2(-d.y, d.x)
	var tip := at + d * cell * 0.36 * scale
	var base := at - d * cell * 0.06
	draw_colored_polygon(PackedVector2Array([tip, base + perp * cell * 0.3 * scale, base - perp * cell * 0.3 * scale]), col)


func _draw_lock(at: Vector2, col: Color, open: bool) -> void:
	var r := cell * 0.2
	draw_rect(Rect2(at - Vector2(r, r * 0.55), Vector2(r * 2, r * 1.5)), col)
	var lift := r * 0.5 if open else 0.0
	draw_arc(at - Vector2(0, r * 0.55 + lift), r * 0.7, PI, TAU, 12, col, r * 0.35)
	draw_circle(at + Vector2(0, r * 0.15), r * 0.25, Color(1, 1, 1, col.a))


func _draw_key(at: Vector2, col: Color) -> void:
	var r := cell * 0.13
	draw_circle(at - Vector2(r * 1.2, 0), r * 1.1, col)
	draw_circle(at - Vector2(r * 1.2, 0), r * 0.45, Color(1, 1, 1, col.a))
	draw_line(at - Vector2(r * 0.2, 0), at + Vector2(r * 2.2, 0), col, r * 0.7)
	draw_line(at + Vector2(r * 1.6, 0), at + Vector2(r * 1.6, r * 1.0), col, r * 0.6)


func _draw_arrow(i: int) -> void:
	var a: Dictionary = state.arrows[i]
	var cells: Array = a["cells"]
	var d := Vector2(a["dir"])
	var n := cells.size()
	var s := 0.0
	var alpha := 1.0
	var scale := 1.0
	if anims.has(i):
		var an: Dictionary = anims[i]
		if an.get("tail", false):
			cells = cells.duplicate()
			cells.reverse()
			d = Vector2(a["tail_dir"])
		var t: float = maxf(0.0, an["t"]) / an["dur"]
		match an["type"]:
			"escape":
				# Anticipation: a tiny pull back, then accelerate away.
				const K := 0.1
				if t < K:
					s = -0.14 * sin(PI * t / K)
				else:
					var tt := (t - K) / (1.0 - K)
					s = an["dist"] * tt * tt
				alpha = 1.0 - clampf((t - 0.55) / 0.45, 0.0, 1.0)
			"bounce":
				var peak: float = an["dist"] + 0.28
				s = peak * (1.0 - absf(1.0 - 2.0 * t))
			"pop":
				alpha = 1.0 - t
				scale = 1.0 + t * 0.6
			"spawn":
				var k := clampf((an["t"]) / (an["dur"] - an["delay"]), 0.0, 1.0)
				scale = 1.0 + 2.7 * pow(k - 1.0, 3.0) + 1.7 * pow(k - 1.0, 2.0)
				alpha = k
	# Level intro: arrows pop in one after another with a little overshoot.
	if intro < 1.5:
		var delay := 0.35 * float(i) / maxf(1.0, state.arrows.size() - 1)
		var k := clampf((intro - delay) / 0.28, 0.0, 1.0)
		var back := 1.0 + 2.7 * pow(k - 1.0, 3.0) + 1.7 * pow(k - 1.0, 2.0)  # ease-out-back
		scale *= back
		alpha *= k
	var restore := false
	if bumps.has(i):
		var bt: float = bumps[i]["t"] / 0.22
		var push: Vector2 = bumps[i]["dir"] * cell * 0.13 * sin(PI * bt) * (1.0 - bt * 0.5)
		draw_set_transform(_off + push)
		restore = true
	var col := _arrow_color(i)
	var locked_now := state.is_locked(i)
	if locked_now:
		col = col.lerp(dot, 0.45)
	col.a *= alpha
	var width := cell * (0.32 if pal.get("thick", false) else 0.26) * scale * (Palette.ARROW_SCALE if Palette.big_arrows else 1.0)
	if alpha <= 0.01 or width <= 0.5:
		if restore:
			draw_set_transform(_off)
		return

	var u0 := s - (0.42 if n == 1 else 0.0)
	var u1 := (n - 1) + s
	var pts := PackedVector2Array()
	pts.append(_center(_path_pos(cells, d, u0)))
	var k := floori(u0) + 1
	while k < u1:
		pts.append(_center(_path_pos(cells, d, float(k))))
		k += 1
	var head := _center(_path_pos(cells, d, u1))
	pts.append(head)

	if pts.size() >= 2:
		draw_polyline(pts, col, width, true)
	for p in pts:
		draw_circle(p, width * 0.5, col)
	_draw_head(head, d, col, scale)
	if armed.has(i) and pts.size() >= 2:
		# A dashed white core marks an armed arrow on any colour of board.
		for q in range(pts.size() - 1):
			var m := pts[q].lerp(pts[q + 1], 0.5)
			draw_line(pts[q].lerp(m, 0.3), m, Color(1, 1, 1, 0.85 * alpha), width * 0.3, true)
	if armed.has(i) and not anims.has(i):
		# Armed: a pulsing ring at the head says "I will go by myself".
		var rt := fposmod(_time * 1.6, 1.0)
		draw_arc(head, cell * (0.3 + rt * 0.35), 0, TAU, 24, Color(UiKit.ARMED, 0.7 * (1.0 - rt)), cell * 0.06, true)
	if a["two_way"]:
		# Second head at the tail end, pointing away from the body.
		var tail_p := pts[0]
		var back := (pts[0] - pts[1]).normalized() if pts.size() >= 2 else -d
		_draw_head(tail_p, back, col, scale)
		# A white stripe along the body marks it as one two-headed arrow.
		if pts.size() >= 2:
			draw_polyline(pts, Color(1, 1, 1, 0.55 * alpha), width * 0.22, true)

	# Markers for special arrows.
	var kind: String = a["kind"]
	var mid := _center(_path_pos(cells, d, s + (n - 1) * 0.5 if n > 1 else s - 0.15))
	if kind == "Coin":
		draw_circle(mid, width * 0.85, col)
		draw_circle(mid, width * 0.5, Color(1, 1, 1, alpha * 0.9))
	elif kind == "Chain":
		for p in pts:
			draw_circle(p, width * 0.22, Color(1, 1, 1, alpha * 0.85))
	if a["key"] >= 0 and (locked_now or anims.has(i)):
		var wob := 0.0
		if lock_shake.has(i):
			wob = sin(lock_shake[i] * 60.0) * cell * 0.06
		var lc := _col("lock")
		lc.a = alpha
		draw_circle(mid + Vector2(wob, 0), cell * 0.32, Color(1, 1, 1, alpha * 0.95))
		_draw_lock(mid + Vector2(wob, 0), lc, not locked_now)
	if _is_key(i):
		var kc := _col("lock")
		kc.a = alpha
		draw_circle(mid, cell * 0.3, Color(1, 1, 1, alpha * 0.95))
		_draw_key(mid, kc)
	if restore:
		draw_set_transform(_off)


## Thin bar above the board that fills as arrows leave. Progress you can see
## pulls players toward the finish (goal-gradient effect), and it glows near
## the end.
func _draw_progress() -> void:
	var total := state.arrows.size()
	if total == 0:
		return
	var done := float(total - state.remaining) / total
	# Fixed above the board area, so it stays put while zoomed.
	var w := state.w * base_cell
	var top := (size.y - state.h * base_cell) / 2.0
	var r := Rect2((size.x - w) / 2.0, maxf(2.0, top - 12.0), w, 6.0)
	draw_rect(r, Color(dot, 0.9))
	if done > 0.0:
		var c := accent
		if done >= 0.8:
			c = c.lerp(Color.WHITE, 0.25 + 0.25 * sin(_time * 8.0))
		draw_rect(Rect2(r.position, Vector2(w * done, r.size.y)), c)


func _locked_count() -> int:
	var n := 0
	for j in state.arrows.size():
		if not state.removed[j] and state.is_locked(j):
			n += 1
	return n


func _is_key(i: int) -> bool:
	for j in state.arrows.size():
		if state.arrows[j]["key"] == i and not state.removed[j]:
			return true
	return false
