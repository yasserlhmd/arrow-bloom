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
## Slide booster: an arrow slid up to its blocker, or a tap missed the glow.
signal slid(arrow: int, dist: int)
signal slide_refused(arrow: int)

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
const SLIDE_COLOR := Color("#14B8A6")

var level: Dictionary = {}
var state := PuzzleState.new()
var mask: Array[bool] = []
var ink := Color("#2B2D42")
var dot := Color("#E3DDD2")
var accent := Color("#2B2D42")
var skin: Dictionary = {}
var skin_on := false   # the player's arrow skin applies (levels, daily, zen; not training or multiplayer)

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
var floaters: Array = []  # {text, p, life, [big, c]}
## A clear that reaches x3 or more (pays coins). See Combo for the rules.
signal combo_reached(n: int)
## Every clear that adds to the combo, with the count after it (1, 2, 3...).
signal combo_step(n: int)
## The combo ended: why is "time" (too slow) or "blocked" (a mis-tap).
signal combo_ended(n: int, why: String)
## Show "+coins" on combo pop-ups (off where combos pay nothing).
var combo_pay := true
## Draw the combo counter and its time bar at the top of the board.
var combo_meter := true
var _meter_n := 0        # what the counter shows (stays while it fades out)
var _meter_fade := 0.0   # 1 = fully shown
var _meter_break := 0.0  # seconds left of the red "ended" flash
var _meter_pop := 0.0    # seconds left of the pop on each step
## The last blocked arrow tapped (tapping it again straight away is free).
var last_wrong := -1
## Every arrow tapped while blocked. It bounces back to its own cells and then
## stays red for good (with an outline and a cross badge so it reads without
## colour too) until that arrow itself leaves the board, the player undoes that
## tap, or the level reloads. Other arrows leaving do not clear it.
var mistakes := {}
## Levels: a red (mistake) arrow flies away by itself once its way is clear,
## like Zen's armed arrows: it still clears the board but earns no coins and
## no combo. Off in training, Zen (has its own), replays and multiplayer.
var fly_mistakes := false
var _mistake_clear := {}  # arrow -> seconds its path has been clear
var locked := false
var slide_mode := false   # Slide booster armed: glowing arrows slide instead of leaving
var slide_opts := {}      # arrow -> [ends] it may slide from (PuzzleState.slide_options)
var slide_stuck := {}     # arrow -> why a blocked arrow can't slide: "touch" or "trap"
var _slide_t := 0.0
## Zen mode: a mis-tap "arms" the arrow instead of costing a heart. It turns
## red and launches by itself as soon as its path is clear, earning nothing.
var arm_on_wrong := false
var armed := {}          # arrow -> seconds its path has been clear (-1 = still blocked)
const ARMED_DELAY := 0.35
var _time := 0.0
var rings: Array = []   # {p, life, max, c, r0, r1, w}: expanding shockwave rings
## Bloom: every arrow that leaves drops a faint petal where it sat (cells, so
## zoom and pan keep them in place). When the board is cleared the petals
## gather in the middle as the celebration's bloom opens: "Bloomed!".
var petals: Array = []  # {c: Vector2 cell, col: Color, a: float angle, t: float age}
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
const BRAND := [Color("#FF7A3D"), Color("#F2A900"), Color("#22A06B"), Color("#2B2D42")]

# Zoom and pan (pinch, drag, double-tap, wheel, trackpad). Taps fire on
# release, so a pinch or a drag never counts as a tap.
#
# How touch gestures stay smooth:
# - Anchored, not added up: when a finger goes down or up, the board point
#   under the fingers' centre and the finger spread are remembered. Every move
#   puts that same board point back under the centre, at
#   zoom = start zoom x spread / start spread. Nothing accumulates from event
#   to event, so there is no drift, and a finger joining or leaving re-anchors
#   where things are: no jump.
# - Only real touches drive touch gestures. The mouse events the engine makes
#   from the first finger are ignored, so a finger is never counted twice.
# - Past a limit (zoomed out below fit, in past MAX_ZOOM, dragged past an
#   edge) the board follows with resistance and springs back on release.
# - A flick keeps the board gliding and slowing down.
# - Double-tap, the fit button and the wheel animate. A finger landing stops
#   any animation or glide, so they never fight the fingers.
# - Tap slop and double-tap reach are in millimetres on the real screen, so
#   they feel the same folded, unfolded or on a tablet.
const MAX_ZOOM := 3.0
const RUBBER := 0.35          # share of a finger's move past an edge the board follows
const ZOOM_RUBBER := 0.2      # the same for zooming past the limits (in log scale)
const FLING_MIN := 150.0      # units/s: slower lifts just stop
const FLING_FRICTION := 4.0   # 1/s: higher stops a flick sooner
const SPRING := 18.0          # 1/s: how fast the board settles back in bounds
const MOUSE_FINGER := 100     # finger index used for a real mouse
var zoom := 1.0
var pan := Vector2.ZERO
var base_cell := 40.0
var _touches := {}            # finger index -> position (board units)
var _zoom_raw := 1.0          # zoom before limit resistance
var _pan_raw := Vector2.ZERO  # pan before limit resistance
var _anchor_q := Vector2.ZERO # board point (cells) under the fingers' centre
var _anchor_d := 0.0          # finger spread when anchored
var _anchor_zoom := 1.0
var _panning := false         # the fingers move the board (pinch, or drag while zoomed)
var _focus := Vector2.ZERO    # last centre of the fingers: spring-back pivot
var _track: Array = []        # [usec, centre] samples for the flick speed
var _vel := Vector2.ZERO      # glide after a flick, units/s
var _settling := false        # gliding or springing back after release
var _anim := {}               # running zoom animation
var _press_pos := Vector2.ZERO
var _pressing := false
var _gesture := false         # this press turned into a pinch or a drag
var _last_empty_tap := -10.0
var _last_empty_pos := Vector2.ZERO
var _press_t := 0.0
# Long-press "peek": hold an arrow to see the line it will travel. Letting
# go after a peek never launches it.
const PEEK_HOLD := 0.45
## Settings (Controls): hold delay, peek on/off, double-tap zoom, tap slop scale.
static var peek_hold := PEEK_HOLD
static var peek_on := true
static var double_tap_zoom := true
static var slop_scale := 1.0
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
	combo_timer = 0.0
	_meter_n = 0
	_meter_fade = 0.0
	_meter_break = 0.0
	rings.clear()
	petals.clear()
	bumps.clear()
	_gen += 1
	intro = 9.0 if Sfx.reduced_motion else 0.0
	zoom = 1.0
	pan = Vector2.ZERO
	_zoom_raw = 1.0
	_pan_raw = Vector2.ZERO
	_anim = {}
	_vel = Vector2.ZERO
	_settling = false
	_panning = false
	peek = -1
	_touches.clear()
	_pressing = false
	tutorial_arrow = -1
	lock_shake.clear()
	hint_arrow = -1
	reveal = -1.0
	celebrate_t = -1.0
	_fired.clear()
	last_wrong = -1
	mistakes.clear()
	_mistake_clear.clear()
	locked = false
	armed.clear()
	slide_mode = false
	slide_opts = {}
	slide_stuck = {}
	queue_redraw()


func set_palette(p: Dictionary) -> void:
	pal = p
	var dark := Palette.is_dark(p)
	ink = p["ink"]
	dot = p["dot"]
	var shape: String = level.get("shape", "rect")
	accent = PICTURE_COLORS.get(shape, Color("#5B6CFF") if dark else Color("#2B2D42"))
	queue_redraw()


## A collectable hand-drawn picture (not a plain board or a generated outline).
static func is_picture(shape: String) -> bool:
	return shape != "rect" and shape != "outline" and shape != ""


## Magnet booster: every free arrow leaves at once. Returns how many left.
func magnet() -> int:
	slide_mode = false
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


## Slide booster: light up every arrow that can slide (blocked, with room to
## move, and the board stays solvable). Returns how many glow; 0 = nothing to
## slide and the mode stays off.
func start_slide() -> int:
	slide_opts = state.slide_options()
	# Every other arrow that would hit another one glows too, fainter, so the
	# player sees all the blocked arrows; tapping one says why it can't move.
	slide_stuck = {}
	for i in state.arrows.size():
		if slide_opts.has(i) or state.removed[i] or state.is_locked(i) or state.is_free(i):
			continue
		var b := state.blocker(i)
		if b.is_empty():
			continue
		if int(b[0]) == i:
			slide_stuck[i] = "touch"
			continue
		slide_stuck[i] = "touch" if int(b[1]) == 0 and (not state.arrows[i]["two_way"] or state.slide_distance(i, true) == 0) else "trap"
	# Slide mode is on whenever some arrow is blocked, so a tap never turns
	# into a normal (bouncing) tap while the player thinks Slide is armed.
	slide_mode = not (slide_opts.is_empty() and slide_stuck.is_empty())
	_slide_t = 0.0
	queue_redraw()
	return slide_opts.size()


func stop_slide() -> void:
	slide_mode = false
	slide_opts = {}
	slide_stuck = {}
	queue_redraw()


## Slides arrow i up to its blocker with a snake-like glide. end: 0 head,
## 1 tail, -1 the first end on offer. Returns the cells travelled.
func slide_arrow(i: int, end := -1) -> int:
	var ends: Array = slide_opts.get(i, [])
	if not slide_mode:
		ends = []
		for e in [0, 1]:
			if state.slide_distance(i, e == 1) > 0:
				ends.append(e)
	if ends.is_empty():
		return 0
	if not ends.has(end):
		end = int(ends[0])
	var tail := end == 1
	var a: Dictionary = state.arrows[i]
	var from: Array = a["cells"].duplicate()
	var from_dir: Vector2i = a["dir"]
	var from_tail: Vector2i = a["tail_dir"]
	var b := state.blocker(i, tail)
	var dist := state.slide(i, tail)
	if dist <= 0:
		return 0
	_rec(Replay.SLIDE, i, end)
	slide_mode = false
	slide_opts = {}
	slide_stuck = {}
	var dur := 0.2 + dist * 0.05
	anims[i] = {"type": "slide", "t": 0.0, "dur": dur, "dist": dist, "tail": tail,
		"from": from, "from_dir": from_dir, "from_tail": from_tail}
	if last_wrong == i:
		last_wrong = -1
	hint_arrow = -1
	armed.erase(i)
	Sfx.play("whoosh", 1.25, -6.0)
	var gen := _gen
	var hit_dir := Vector2(from_tail if tail else from_dir)
	var blk: int = b[0] if not b.is_empty() else -1
	get_tree().create_timer(dur * 0.9).timeout.connect(func():
		if gen != _gen:
			return
		if blk >= 0:
			bumps[blk] = {"t": 0.0, "dir": hit_dir * 0.5}
		Sfx.play("tick", 0.8, -4.0)
		Sfx.buzz(8, 0.15))
	slid.emit(i, dist)
	queue_redraw()
	return dist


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
	# While fingers are down or the board is settling, it may sit past the
	# limits (resistance and spring-back); otherwise keep it inside.
	if _touches.is_empty() and not _settling:
		var slack := ((grid - avail) / 2.0).max(Vector2.ZERO)
		pan = pan.clamp(-slack, slack)
	origin = (size - grid) / 2.0 + pan


## Zoom by factor, keeping the board point under `at` still (trackpad pinch,
## tests). Clamped to the limits at once.
func zoom_at(at: Vector2, factor: float) -> void:
	_anim = {}
	_layout()
	var q := (at - origin) / cell
	zoom = clampf(zoom * factor, 1.0, MAX_ZOOM)
	pan = _pan_for(at, q, zoom)
	_layout()
	zoomed.emit(zoom)
	queue_redraw()


## Animated zoom back to fit (the fit button, double-tap while zoomed).
func reset_zoom() -> void:
	_start_anim(size / 2.0, 1.0, true)
	zoomed.emit(1.0)


## Animated zoom to `target` around point `at` (double-tap, wheel).
func zoom_smooth(at: Vector2, target: float) -> void:
	_start_anim(at, clampf(target, 1.0, MAX_ZOOM), false)


func _start_anim(at: Vector2, target: float, to_center: bool) -> void:
	_layout()
	_vel = Vector2.ZERO
	_settling = false
	_anim = {"at": at, "q": (at - origin) / cell, "from": zoom, "to": target,
		"pan0": pan, "center": to_center, "t": 0.0, "dur": 0.25 if to_center else 0.22}
	set_process(true)


## Pan that puts board point q (in cells) under screen point p at zoom z.
func _pan_for(p: Vector2, q: Vector2, z: float) -> Vector2:
	var c := base_cell * z
	return p - q * c - (size - Vector2(state.w, state.h) * c) / 2.0


## How far the board may be panned from centre at zoom z.
func _slack(z: float) -> Vector2:
	var avail := size - Vector2(16.0, 24.0)
	return ((Vector2(state.w, state.h) * base_cell * z - avail) / 2.0).max(Vector2.ZERO)


## Limit resistance: inside [lo, hi] values pass; past them only RUBBER of the
## overshoot shows. _unrubber is the exact inverse, used to re-anchor.
static func _rubber(v: float, lo: float, hi: float, r := RUBBER) -> float:
	if v < lo:
		return lo - (lo - v) * r
	if v > hi:
		return hi + (v - hi) * r
	return v


static func _unrubber(v: float, lo: float, hi: float, r := RUBBER) -> float:
	if v < lo:
		return lo - (lo - v) / r
	if v > hi:
		return hi + (v - hi) / r
	return v


func _rubber_zoom(z: float) -> float:
	return exp(_rubber(log(maxf(z, 0.05)), 0.0, log(MAX_ZOOM), ZOOM_RUBBER))


func _rubber_pan(p: Vector2, z: float) -> Vector2:
	var s := _slack(z)
	return Vector2(_rubber(p.x, -s.x, s.x), _rubber(p.y, -s.y, s.y))


## Board units per millimetre of real screen.
func _mm(v: float) -> float:
	var dpi := float(DisplayServer.screen_get_dpi())
	if dpi < 50.0:
		dpi = 160.0
	var px_per_unit := 1.0
	if is_inside_tree():
		px_per_unit = (get_viewport().get_final_transform() * get_global_transform_with_canvas()).get_scale().x
		if px_per_unit < 0.25 or px_per_unit > 8.0:
			px_per_unit = 1.0   # no real window (headless tests)
	return v * dpi / 25.4 / px_per_unit


## Finger movement (in board units) that still counts as a tap.
func _slop() -> float:
	return clampf(_mm(2.0), TAP_SLOP, 40.0) * slop_scale


## Centre and spread of the fingers down (spread 0 for one finger).
func _centre() -> Array:
	var ps: Array = _touches.values()
	if ps.size() >= 2:
		var a: Vector2 = ps[0]
		var b: Vector2 = ps[1]
		return [(a + b) / 2.0, a.distance_to(b)]
	return [ps[0] if ps.size() == 1 else Vector2.ZERO, 0.0]


## Remember the board point under the fingers, the spread and the zoom, so
## following moves are measured from here.
func _reanchor() -> void:
	_track.clear()
	if _touches.is_empty():
		return
	var cs := _centre()
	var c: Vector2 = cs[0]
	var cl := base_cell * zoom
	var raw_origin := (size - Vector2(state.w, state.h) * cl) / 2.0 + _pan_raw
	_anchor_q = (c - raw_origin) / cl
	_anchor_d = cs[1]
	_anchor_zoom = _zoom_raw
	_focus = c


## Moves the board to follow the fingers from the anchor.
func _follow() -> void:
	var cs := _centre()
	var c: Vector2 = cs[0]
	var d: float = cs[1]
	if _anchor_d > 1.0 and d > 1.0:
		_zoom_raw = _anchor_zoom * d / _anchor_d
	var z := _rubber_zoom(_zoom_raw)
	_pan_raw = _pan_for(c, _anchor_q, z)
	var changed := not is_equal_approx(z, zoom)
	zoom = z
	pan = _rubber_pan(_pan_raw, z)
	_focus = c
	var now := Time.get_ticks_usec()
	_track.append([now, c])
	while _track.size() > 2 and now - int(_track[0][0]) > 100000:
		_track.pop_front()
	if changed:
		zoomed.emit(zoom)
	queue_redraw()


## Speed of the fingers over the last tenth of a second (zero if they stopped).
func _fling_speed() -> Vector2:
	if _track.size() < 2:
		return Vector2.ZERO
	var now := Time.get_ticks_usec()
	var last: Array = _track[-1]
	if now - int(last[0]) > 60000:
		return Vector2.ZERO   # held still before lifting
	var first: Array = _track[0]
	var dt := float(int(last[0]) - int(first[0])) / 1e6
	if dt < 0.012:
		return Vector2.ZERO
	return (last[1] - first[1]) / dt


func _finger_down(idx: int, p: Vector2) -> void:
	var first := _touches.is_empty()
	if first:
		# Catch the board where it is, mid-animation or mid-glide.
		_anim = {}
		_vel = Vector2.ZERO
		_settling = false
		_layout()
		_zoom_raw = exp(_unrubber(log(zoom), 0.0, log(MAX_ZOOM), ZOOM_RUBBER))
		var s := _slack(zoom)
		_pan_raw = Vector2(_unrubber(pan.x, -s.x, s.x), _unrubber(pan.y, -s.y, s.y))
		_panning = false
		touched.emit()
		_pressing = true
		_press_pos = p
		_press_t = _time
		_gesture = false
		_press_arrow = -1 if locked else _pick(p)
	_touches[idx] = p
	if _touches.size() >= 2:
		_cancel_press()
		_panning = true
	_reanchor()


func _finger_move(idx: int, p: Vector2) -> void:
	if not _touches.has(idx):
		return
	_touches[idx] = p
	if _touches.size() == 1 and not _panning:
		var off := p - _press_pos
		if off.length() >= _slop():
			_end_peek()
			_press_arrow = -1
			if zoom > 1.001 or _gesture:
				# Start panning from the edge of the slop circle, so the
				# board picks up smoothly instead of jumping by the slop.
				_gesture = true
				_panning = true
				_touches[idx] = _press_pos + off.normalized() * _slop()
				_reanchor()
				_touches[idx] = p
				_follow()
		return
	if _panning:
		_follow()


func _finger_up(idx: int, p: Vector2, canceled := false) -> void:
	if not _touches.has(idx):
		return
	_touches.erase(idx)
	if not _touches.is_empty():
		_reanchor()
		return
	var fling := _fling_speed() if _panning else Vector2.ZERO
	_panning = false
	if _pressing:
		_pressing = false
		var was_peek := peek >= 0
		_end_peek()
		# A long hold is a peek (or a refused one), never a tap.
		var held := peek_on and _time - _press_t >= peek_hold and _press_arrow >= 0
		if not canceled and not _gesture and not was_peek and not held and p.distance_to(_press_pos) < _slop():
			_release_tap(_press_pos)
	_vel = fling if fling.length() > FLING_MIN and zoom > 1.001 else Vector2.ZERO
	# A double-tap just started a zoom animation: that keeps the board in
	# bounds itself. Otherwise glide and settle.
	_settling = _anim.is_empty()
	set_process(true)


## Drops every finger without a tap (the board was hidden, the app lost focus
## or the system took the touch).
func cancel_touches() -> void:
	for idx in _touches.keys():
		_finger_up(idx, _press_pos, true)
	_touches.clear()


## After release: glide, then spring back inside the limits. Also runs the
## zoom animations. Called every frame from _process.
func _tick_view(delta: float) -> void:
	if not _anim.is_empty():
		_anim["t"] += delta
		var u := clampf(_anim["t"] / _anim["dur"], 0.0, 1.0)
		var e := 1.0 - pow(1.0 - u, 3.0)
		zoom = lerpf(_anim["from"], _anim["to"], e)
		if _anim["center"]:
			pan = (_anim["pan0"] as Vector2).lerp(Vector2.ZERO, e)
		else:
			_layout()
			pan = _pan_for(_anim["at"], _anim["q"], zoom)
		_layout()
		zoomed.emit(zoom)
		queue_redraw()
		if u >= 1.0:
			_anim = {}
		return
	if not _settling or not _touches.is_empty():
		return
	var k := 1.0 - exp(-SPRING * delta)
	# Zoom back inside the limits around the last finger centre.
	var zt := clampf(zoom, 1.0, MAX_ZOOM)
	if not is_equal_approx(zt, zoom):
		var cl := base_cell * zoom
		var q := (_focus - ((size - Vector2(state.w, state.h) * cl) / 2.0 + pan)) / cl
		zoom = zt if absf(zt - zoom) < 0.002 else lerpf(zoom, zt, k)
		pan = _pan_for(_focus, q, zoom)
		zoomed.emit(zoom)
	# Glide, slowing down; much faster past an edge.
	var s := _slack(zoom)
	pan += _vel * delta
	var out := Vector2(absf(pan.x) > s.x, absf(pan.y) > s.y)
	_vel *= exp(-FLING_FRICTION * delta)
	if out.x:
		_vel.x *= exp(-25.0 * delta)
	if out.y:
		_vel.y *= exp(-25.0 * delta)
	if _vel.length() < 20.0:
		_vel = Vector2.ZERO
	# Spring back inside the edges.
	var pt := pan.clamp(-s, s)
	pan = pan.lerp(pt, k) if pan.distance_to(pt) > 0.5 else pt
	queue_redraw()
	if _vel == Vector2.ZERO and pan == pt and is_equal_approx(zoom, zt):
		_settling = false


func _center(c: Vector2) -> Vector2:
	return origin + (c + Vector2(0.5, 0.5)) * cell


func _process(delta: float) -> void:
	_time += delta
	_tick_view(delta)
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
	if slide_mode:
		_slide_t += delta
		dirty = true
	if combo_timer > 0:
		combo_timer -= delta
		dirty = true
		if combo_timer <= 0:
			_end_combo("time")
	if _meter_fade > 0.0 and combo < 2:
		_meter_fade = maxf(0.0, _meter_fade - delta * (1.2 if _meter_break > 0 else 2.0))
		dirty = true
	if _meter_break > 0.0:
		_meter_break = maxf(0.0, _meter_break - delta)
		dirty = true
	if _meter_pop > 0.0:
		_meter_pop = maxf(0.0, _meter_pop - delta)
		dirty = true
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
		f["p"].y -= delta * (24.0 if f.get("big", false) else cell * 1.2)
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
	if fly_mistakes and not mistakes.is_empty() and not locked:
		_tick_mistakes(delta)
	if reveal >= 0 and reveal < 1.0 and celebrate_t < 0.0:
		reveal = minf(1.0, reveal + delta * 1.6)
		dirty = true
	for pt in petals:
		if pt["t"] < 1.0:
			pt["t"] += delta
			dirty = true
	if celebrate_t >= 0.0:
		_tick_celebration(delta)
		dirty = true
	if dirty:
		queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.pressed:
			_finger_down(event.index, event.position)
		else:
			_finger_up(event.index, event.position, event.canceled)
		accept_event()
		return
	if event is InputEventScreenDrag:
		_finger_move(event.index, event.position)
		accept_event()
		return
	if event is InputEventMagnifyGesture:
		_cancel_press()
		zoom_at(event.position, event.factor)
		accept_event()
		return
	if event is InputEventPanGesture:
		if zoom > 1.001:
			_anim = {}
			pan -= event.delta * 12.0
			queue_redraw()
		accept_event()
		return
	# Mouse events made from a finger are ignored: the touch events above
	# already handle that finger. A real mouse acts as one more finger.
	if event is InputEventMouse and (event.device == InputEvent.DEVICE_ID_EMULATION or (not _touches.is_empty() and not _touches.has(MOUSE_FINGER))):
		accept_event()
		return
	if event is InputEventMouseButton:
		if event.pressed and (event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN):
			var f := 1.15 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 1.15
			var target: float = (_anim["to"] if not _anim.is_empty() and not _anim["center"] else zoom) * f
			zoom_smooth(event.position, target)
			accept_event()
			return
		if event.button_index != MOUSE_BUTTON_LEFT:
			return
		if event.pressed:
			_finger_down(MOUSE_FINGER, event.position)
		else:
			_finger_up(MOUSE_FINGER, event.position)
		accept_event()
		return
	if event is InputEventMouseMotion and _touches.has(MOUSE_FINGER):
		_finger_move(MOUSE_FINGER, event.position)
		accept_event()


## Minimum finger movement (in board units) that is no longer a tap. The real
## slop also covers 2 mm of screen, see _slop().
const TAP_SLOP := 14.0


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
	if not _pressing or _gesture or _press_arrow < 0 or peek >= 0 or locked or not peek_on:
		return
	if _time - _press_t < peek_hold:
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
	if double_tap_zoom and _time - _last_empty_tap < 0.35 and p.distance_to(_last_empty_pos) < maxf(60.0, _mm(9.0)):
		_last_empty_tap = -10.0
		if zoom > 1.01:
			reset_zoom()
		else:
			zoom_smooth(p, 2.0)
		return
	_last_empty_tap = _time
	_last_empty_pos = p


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
	if slide_mode and not auto:
		if slide_opts.has(i):
			slide_arrow(i, end)
		else:
			lock_shake[i] = 0.3
			Sfx.play("tick", 1.3, -6.0)
			slide_refused.emit(i)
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
		_end_combo("blocked")
		var repeated := (last_wrong == i)
		last_wrong = i
		mistakes[i] = true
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
	last_wrong = -1   # the board changed: the next mis-tap costs a heart again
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
		mistakes.erase(g)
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
		_drop_petal(g)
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
	combo_timer = Combo.WINDOW
	if combo >= 2:
		_meter_n = combo
		_meter_fade = 1.0
		_meter_break = 0.0
		_meter_pop = 0.25
	if combo >= Combo.START:
		var big := Combo.tier_up(combo)
		floaters.append({"text": Combo.floater(combo, combo_pay), "p": _center(Vector2(state.arrows[i]["cells"][-1])), "life": 1.1 if big else 0.9, "c": Combo.color(combo) if big else null})
		if big and combo > Combo.START:
			rings.append({"p": _center(Vector2(state.arrows[i]["cells"][-1])), "life": 0.5, "max": 0.5, "c": Color(Combo.color(combo), 0.7),
				"r0": cell * 0.4, "r1": cell * 2.6, "w": cell * 0.12})
		combo_reached.emit(combo)
	combo_step.emit(combo)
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


## Ends the running combo (if any): the counter flashes red on a mis-tap
## and fades out either way.
func _end_combo(why: String) -> void:
	var n := combo
	combo = 0
	combo_timer = 0.0
	if n <= 0:
		return
	if n >= 2 and why == "blocked":
		_meter_break = 0.6
	combo_ended.emit(n, why)


## A big moment over the board, e.g. "New best combo! x9": large text in
## the middle, rings and sparks.
func shout(text: String, col: Color) -> void:
	var mid := Vector2(size.x / 2, size.y * 0.32)
	floaters.append({"text": text, "p": mid, "life": 1.8, "big": true, "c": col})
	if not Sfx.reduced_motion:
		for k in 2:
			rings.append({"p": mid, "life": 0.5 + k * 0.25, "max": 0.5 + k * 0.25, "c": Color(col, 0.6),
				"r0": 20.0, "r1": minf(size.x, size.y) * (0.35 + k * 0.15), "w": 10.0})
	queue_redraw()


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
#   0.42  bloom: eight brand-coloured arrows burst from the middle, and the
#         cleared arrows come back as dots (sized by their arrow) that pop in
#         and dance in a ripple from the middle, one pentatonic note per ring,
#         while the view eases in a little
#   1.15  shine: the bloom chime and win haptic
#   1.30  the dots fade out from the middle, leaving the board empty
#   1.85  `celebration_handover`: the result card comes in as the last dots go
# `cleared` itself fires right away, so the win is saved even if the app
# closes mid-celebration.
# Reduce motion: the dots fade in and out together, no ripple, zoom or burst.

const C_HUSH := 0.30
const C_WAVE := 0.42
const C_WAVE_LEN := 0.95
const C_SHINE := 1.15
const C_EMIT := 1.85
const C_END := 2.2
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
	_build_dots()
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
		pass
	if _beat("handover", C_EMIT):
		celebration_handover.emit()


## The logo moment: eight short arrows burst from the last arrow's cell in
## the brand colours, then fade.
func _arrow_bloom() -> void:
	var c := origin + Vector2(state.w, state.h) * cell / 2.0
	for k in 8:
		var d := Vector2.from_angle(-PI / 2 + k * TAU / 8.0)
		particles.append({"p": c + d * cell * 0.3, "v": d * cell * 5.5, "life": 0.6, "max": 0.6,
			"c": BRAND[k % 4] if BRAND[k % 4] != BRAND[3] else ink, "r": cell * 0.11, "arrow": d})


## The cleared arrows come back as dots: one per cell each arrow covered,
## sized by the arrow (long arrows leave bigger dots) with a little
## randomness, coloured per arrow. Every dot keeps its place along its
## arrow, so the ripple runs along the old paths.
var _dots: Array = []   # {c: cell coords, r: radius in cells, col, d: 0..1 from the middle, ph}


func _build_dots() -> void:
	_dots.clear()
	var mid := Vector2(state.w - 1, state.h - 1) / 2.0
	_wave_max = 1.0
	for y in state.h:
		for x in state.w:
			if mask[y * state.w + x]:
				_wave_max = maxf(_wave_max, Vector2(x, y).distance_to(mid))
	var seen := {}
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(level.get("name", "")) ^ state.arrows.size()
	for i in state.arrows.size():
		var a: Dictionary = state.arrows[i]
		var cells: Array = a["cells"]
		var n := cells.size()
		var size_k := 0.75 + 0.5 * minf(n, 8.0) / 8.0
		var am := Vector2.ZERO
		for c in cells:
			am += Vector2(c)
		am /= maxf(1.0, n)
		var col := _fill_color(am.distance_to(mid) / _wave_max, rng.randf())
		for j in n:
			var c := Vector2(cells[j])
			if seen.has(c):
				continue
			seen[c] = true
			_dots.append({"c": c, "r": rng.randf_range(0.14, 0.36) * size_k, "col": col,
				"d": c.distance_to(mid) / _wave_max, "ph": j * 0.55 + rng.randf() * 0.4})


func _fill_color(dist: float, jitter: float) -> Color:
	var shape: String = level.get("shape", "rect")
	if shape != "rect":
		return accent.lightened(0.28 * jitter * (1.0 - dist * 0.5)).darkened(0.1 * dist)
	var u := clampf(dist + (jitter - 0.5) * 0.15, 0.0, 1.0)
	return BRAND[0].lerp(BRAND[1], u * 2.0) if u < 0.5 else BRAND[1].lerp(BRAND[2], (u - 0.5) * 2.0)


const C_FADE := 1.3


## The dance: each dot pops in as the ripple from the middle reaches it,
## bobs and swells in a fading wave, then the whole field fades out from
## the middle, leaving the board empty.
func _draw_dots() -> void:
	var calm := Sfx.reduced_motion
	var mid := origin + Vector2(state.w, state.h) * cell / 2.0
	for dt in _dots:
		var d: float = dt["d"]
		var lt := celebrate_t - C_WAVE - d * C_WAVE_LEN * 0.7
		var k := clampf(lt / 0.24, 0.0, 1.0)
		if calm:
			k = clampf((celebrate_t - C_WAVE) / 0.4, 0.0, 1.0)
		var fade := 1.0 - clampf((celebrate_t - C_FADE - d * 0.3) / 0.55, 0.0, 1.0)
		if k <= 0.0 or fade <= 0.0:
			continue
		var p := _center(dt["c"])
		var r: float = dt["r"] * cell
		if calm:
			var cc: Color = dt["col"]
			cc.a = k * fade
			draw_circle(p, r, cc)
			continue
		var e := 1.0 + 2.6 * pow(k - 1.0, 3.0) + 1.6 * pow(k - 1.0, 2.0)
		var wob := sin(lt * 10.0 - dt["ph"]) * exp(-maxf(lt, 0.0) * 2.2)
		var out := (p - mid).normalized() if p != mid else Vector2.ZERO
		p += out * cell * 0.14 * wob
		r *= e * (1.0 + 0.35 * wob) * lerpf(0.6, 1.0, fade)
		var col: Color = dt["col"]
		col = col.lerp(Color.WHITE, 0.45 * clampf(1.0 - lt / 0.3, 0.0, 1.0))
		col.a = 0.92 * fade
		draw_circle(p, maxf(0.0, r), col)


## Before the dance: the board's small grid dots fade as the ripple passes.
func _grid_dot_alpha(x: int, y: int) -> float:
	if celebrate_t < 0.0:
		return 1.0
	var mid := Vector2(state.w - 1, state.h - 1) / 2.0
	var d := Vector2(x, y).distance_to(mid) / _wave_max
	return 1.0 - clampf((celebrate_t - C_WAVE - d * C_WAVE_LEN * 0.7) / 0.3, 0.0, 1.0)


# ---------------------------------------------------------------- drawing

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_layout()
		queue_redraw()
	elif what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		cancel_touches()
	elif what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		cancel_touches()


func _draw() -> void:
	if state.w == 0:
		return
	_layout()
	var off := Vector2.ZERO
	if shake > 0:
		off = Vector2(sin(_time * 70.0), cos(_time * 53.0)) * shake * cell * 0.12
	_off = off
	draw_set_transform(off)
	# The camera eases in a little while the dots dance, and stays there as
	# they fade.
	var breath := 0.0
	if celebrate_t > C_HUSH and not Sfx.reduced_motion:
		var u := clampf((celebrate_t - C_HUSH) / 1.1, 0.0, 1.0)
		breath = 0.09 * (1.0 - pow(1.0 - u, 3.0))
	if breath != 0.0:
		var mid := origin + Vector2(state.w, state.h) * cell / 2
		draw_set_transform(off + mid * -breath, 0.0, Vector2.ONE * (1.0 + breath))

	# Board cells: dots, or the revealed picture once cleared.
	for y in state.h:
		for x in state.w:
			if not mask[y * state.w + x]:
				continue
			var r := Rect2(origin + Vector2(x, y) * cell, Vector2(cell, cell)).grow(-cell * 0.06)
			if celebrate_t >= 0.0:
				var ga := _grid_dot_alpha(x, y)
				if ga > 0.0:
					draw_circle(r.get_center(), cell * 0.07, Color(dot, dot.a * ga))
			elif reveal >= 0:
				# Academy and multiplayer: a quick wash of soft dots.
				var k := clampf(reveal * 1.8 - float(x + y) / float(state.w + state.h), 0.0, 1.0)
				draw_circle(r.get_center(), cell * lerpf(0.07, 0.3, k), dot.lerp(accent, k * 0.8))
			else:
				draw_circle(r.get_center(), cell * 0.07, dot)
	if celebrate_t >= 0.0:
		_draw_dots()

	_draw_petals()
	if xray > 0:
		_draw_xray()
	for i in state.arrows.size():
		if state.removed[i] and not anims.has(i):
			continue
		if slide_mode and (slide_opts.has(i) or slide_stuck.has(i)):
			_draw_slide_glow(i)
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
	draw_set_transform(off)
	var font := get_theme_default_font()
	for f in floaters:
		var bgc := Color(pal.get("bg", "#FFFFFF"))
		# Bright gold on dark themes, deep orange on light ones, so the text
		# always stands out from the board behind it.
		var c := Color("#FFC94D") if bgc.get_luminance() < 0.5 else Color("#E8601C")
		if f.get("c") is Color:
			c = f["c"] if bgc.get_luminance() >= 0.5 else Color(f["c"]).lightened(0.25)
		c.a = clampf(f["life"] / 0.5, 0.0, 1.0)
		# Pop in big, settle, then drift up and fade.
		var pop := 1.0 + 0.5 * clampf((f["life"] - 0.75) / 0.15, 0.0, 1.0)
		var fs := int((cell * 0.45 + 14) * pop)
		if f.get("big", false):
			fs = int(clampf(size.x / 13.0, 30.0, 64.0) * (1.0 + 0.4 * clampf((f["life"] - 1.6) / 0.2, 0.0, 1.0)))
		var tsz := font.get_string_size(f["text"], HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		var fp: Vector2 = f["p"]
		fp.x = clampf(fp.x, tsz.x / 2 + 30, maxf(tsz.x / 2 + 30, size.x - tsz.x / 2 - 30))
		f["p"] = fp
		# A solid coral pill with white text reads on light and dark boards alike.
		var asc := font.get_ascent(fs)
		var pad := Vector2(fs * 0.45, fs * 0.18)
		var pill := Rect2(f["p"] - Vector2(tsz.x / 2, asc) - pad, tsz + pad * 2)
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(c, c.a * 0.95)
		sb.set_corner_radius_all(int(pill.size.y / 2))
		sb.shadow_color = Color(0, 0, 0, 0.25 * c.a)
		sb.shadow_size = 6
		draw_style_box(sb, pill)
		draw_string(font, f["p"] - Vector2(tsz.x / 2, 0), f["text"], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1, 1, 1, c.a))
	if tutorial_arrow >= 0 and not state.removed[tutorial_arrow]:
		_draw_hand(_center(Vector2(state.arrows[tutorial_arrow]["cells"][-1])))
	draw_set_transform(Vector2.ZERO)
	_draw_meter(font)


## The combo counter: "x5 Great" in the tier colour with a bar under it that
## empties as the time for the next clear runs out. It shows from x2 so you
## see a combo building, flashes red when a mis-tap ends it, and fades
## out when time runs out.
func _draw_meter(font: Font) -> void:
	if not combo_meter or _meter_fade <= 0.0 or _meter_n < 2:
		return
	var a := _meter_fade
	var n := _meter_n
	var col := Combo.color(n) if n >= Combo.START else Color("#9AA4B2")
	if _meter_break > 0.0:
		col = ERROR_COLOR
	var bgc := Color(pal.get("bg", "#FFFFFF"))
	var dark := bgc.get_luminance() < 0.5
	var fs := int(clampf(size.x / 16.0, 26.0, 44.0))
	var pop := 1.0 + (0.25 * _meter_pop / 0.25 if not Sfx.reduced_motion else 0.0)
	var big := "x%d" % n
	var label := Combo.tier_name(n) if n >= Combo.START else tr("Combo")
	var bfs := int(fs * pop)
	var sfs := int(fs * 0.55)
	var bw := font.get_string_size(big, HORIZONTAL_ALIGNMENT_LEFT, -1, bfs).x
	var sw := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, sfs).x
	var w := bw + sw + fs * 1.1
	var h := fs * 1.5
	var shake_x := 0.0
	if _meter_break > 0.0 and not Sfx.reduced_motion:
		shake_x = sin(_meter_break * 60.0) * 6.0 * (_meter_break / 0.6)
	var r := Rect2(Vector2((size.x - w) / 2 + shake_x, 6.0), Vector2(w, h))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(bgc.lightened(0.08) if dark else Color.WHITE, 0.88 * a)
	sb.border_color = Color(col, a)
	sb.set_border_width_all(3)
	sb.set_corner_radius_all(int(h / 2))
	draw_style_box(sb, r)
	var x := r.position.x + fs * 0.45
	var base := r.position.y + h * 0.5 + fs * 0.33
	draw_string(font, Vector2(x, base + (bfs - fs) * 0.3), big, HORIZONTAL_ALIGNMENT_LEFT, -1, bfs, Color(col, a))
	draw_string(font, Vector2(x + bw + fs * 0.2, base - 2), label, HORIZONTAL_ALIGNMENT_LEFT, -1, sfs, Color(Color("#E8EAF0") if dark else ink, a * 0.85))
	# Time bar: full right after a clear, empty when the combo would end.
	var t := clampf(combo_timer / Combo.WINDOW, 0.0, 1.0) if combo > 0 else 0.0
	var bar := Rect2(r.position + Vector2(h * 0.4, h - 9), Vector2((w - h * 0.8), 5))
	draw_rect(bar, Color(col, 0.18 * a))
	if t > 0.0:
		draw_rect(Rect2(bar.position, Vector2(bar.size.x * t, bar.size.y)), Color(col, a))


const PETAL_GATHER := 0.45
const PETAL_COLS := ["#FF7A3D", "#22A06B", "#E9B10A", "#E5484D"]


func _drop_petal(i: int) -> void:
	var cells: Array = state.arrows[i]["cells"]
	var c := Vector2(cells[cells.size() / 2])
	# Plain arrows take the logo's petal colours; special arrows keep their own.
	var col := _arrow_color(i)
	if state.arrows[i]["kind"] not in ["Chain", "Coin"] and not state.arrows[i]["two_way"]:
		col = Color(PETAL_COLS[petals.size() % PETAL_COLS.size()])
	petals.append({"c": c, "col": col, "a": randf() * TAU, "t": 0.0})


func _board_mid() -> Vector2:
	return origin + Vector2(state.w, state.h) * cell / 2


## Faint five-dot flowers on the cells arrows have left. Kept small and pale so
## they never read as something in an arrow's way.
func _draw_petals() -> void:
	if petals.is_empty():
		return
	# When the board clears, the petals gather into the celebration's bloom.
	var g := 0.0
	if celebrate_t >= 0.0:
		g = 1.0 if Sfx.reduced_motion else clampf(celebrate_t / PETAL_GATHER, 0.0, 1.0)
	var e := g * g * (3.0 - 2.0 * g)
	var fade := 1.0 - e
	if fade <= 0.01:
		return
	var mid := _board_mid()
	for pt in petals:
		var k: float = clampf(pt["t"] / 0.35, 0.0, 1.0)
		var p := _center(pt["c"]).lerp(mid, e)
		var col: Color = pt["col"]
		col.a = 0.4 * k * fade
		var r := cell * 0.085 * (0.6 + 0.4 * k)
		for j in 5:
			var a: float = pt["a"] + j * TAU / 5.0
			draw_circle(p + Vector2(cos(a), sin(a)) * r, r * 0.75, col)
		draw_circle(p, r * 0.55, Color(dot.lerp(col, 0.4), col.a * 1.4))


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


## Regular arrows can wear a cosmetic skin (monet/skins.gd); special arrows never do.
func _regular(i: int) -> bool:
	var kind: String = state.arrows[i]["kind"]
	return not state.arrows[i]["two_way"] and kind != "Chain" and kind != "Coin" and level.get("shape", "rect") == "rect" and not _is_key(i)


func _arrow_color(i: int) -> Color:
	var kind: String = state.arrows[i]["kind"]
	var c := ink
	if skin_on and _regular(i):
		c = Skins.body_color(skin, ink, pal["bg"], Palette.is_dark(pal))
	if level.get("shape", "rect") != "rect":
		c = accent.lerp(ink, 0.25)
	if state.arrows[i]["two_way"]:
		c = _col("two_way")
	if kind == "Chain":
		c = _col("chain")
	elif kind == "Coin":
		c = _col("coin")
	if is_mistake(i):
		c = _col("error")
	elif flashes.has(i):
		c = c.lerp(_col("error"), clampf(flashes[i] / 0.45, 0.0, 1.0))
	if anims.has(i) and anims[i].get("spin", false):
		c = c.lerp(_col("chain"), 0.7)
	if armed.has(i):
		c = c.lerp(UiKit.ARMED, 0.8 + 0.2 * sin(_time * 8.0))
	if i == hint_arrow:
		c = c.lerp(_col("hint"), 0.55 + 0.45 * sin(hint_time * 6.0))
	return c


## How far (in cells) a bouncing arrow has slid at time t (0..1): out to the
## blocker, a nudge into it, then back. Exactly 0 at both ends, so the arrow
## always lands back on its own cells.
static func bounce_offset(dist: int, t: float) -> float:
	var tt := clampf(t, 0.0, 1.0)
	return (float(dist) + 0.28) * (1.0 - absf(1.0 - 2.0 * tt))


## Cells an arrow is drawn shifted along its path right now (0 = at rest).
func slide_offset(i: int) -> float:
	if not anims.has(i) or anims[i]["type"] != "bounce":
		return 0.0
	return bounce_offset(anims[i]["dist"], anims[i]["t"] / anims[i]["dur"])


## True while arrow i is marked as a mistake (red until it leaves).
func is_mistake(i: int) -> bool:
	return mistakes.has(i) and not state.removed[i] and not armed.has(i)


## Red arrows whose path has stayed clear for ARMED_DELAY launch by themselves.
func _tick_mistakes(delta: float) -> void:
	for i in mistakes.keys():
		if state.removed[i]:
			mistakes.erase(i)
			_mistake_clear.erase(i)
			continue
		if anims.has(i) or state.is_locked(i) or armed.has(i):
			continue
		var clear: bool = state.blocker(i).is_empty() or (state.arrows[i]["two_way"] and state.blocker(i, true).is_empty())
		if not clear:
			_mistake_clear.erase(i)
			continue
		_mistake_clear[i] = float(_mistake_clear.get(i, 0.0)) + delta
		queue_redraw()
		if _mistake_clear[i] >= ARMED_DELAY:
			_mistake_clear.erase(i)
			_tap(i, -1, true)


## Undo of the last mis-tap: that arrow's mark goes, other marks stay.
func undo_mistake() -> void:
	if last_wrong >= 0:
		mistakes.erase(last_wrong)
	last_wrong = -1
	queue_redraw()


## Slide mode: a soft pulsing glow around an arrow that can slide, plus small
## dots on the cells it would glide over.
func _draw_slide_glow(i: int) -> void:
	var a: Dictionary = state.arrows[i]
	var cells: Array = a["cells"]
	var pulse := 0.5 + 0.5 * sin(_slide_t * 5.0 + i * 0.7)
	var gc := SLIDE_COLOR if not Palette.colorblind else Color("#FFFFFF")
	var pts := PackedVector2Array()
	for c in cells:
		pts.append(_center(Vector2(c)))
	var faint := not slide_opts.has(i)
	if faint:
		pulse = 0.0
	var w := cell * (0.62 + 0.1 * pulse)
	for layer in (1 if faint else 2):
		var lw := w * (1.0 + 0.45 * layer)
		var lc := Color(gc, (0.5 - 0.26 * layer) * (0.7 + 0.3 * pulse) * (0.45 if faint else 1.0))
		if pts.size() >= 2:
			draw_polyline(pts, lc, lw, true)
		for p in pts:
			draw_circle(p, lw * 0.5, lc)
	for end in slide_opts.get(i, []):
		var tail: bool = end == 1
		var d: Vector2i = a["tail_dir"] if tail else a["dir"]
		var c: Vector2i = cells[0] if tail else cells[-1]
		for k in state.slide_distance(i, tail):
			c += d
			draw_circle(_center(Vector2(c)), cell * (0.08 + 0.03 * pulse), Color(gc, 0.75))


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
		if an["type"] == "slide":
			# Drawn on its old cells, moved forward along its own path.
			cells = an["from"].duplicate()
			d = Vector2(an["from_dir"])
			if an["tail"]:
				cells.reverse()
				d = Vector2(an["from_tail"])
		elif an.get("tail", false):
			cells = cells.duplicate()
			cells.reverse()
			d = Vector2(a["tail_dir"])
		var t: float = maxf(0.0, an["t"]) / an["dur"]
		match an["type"]:
			"slide":
				# Glide out, ease in to a soft stop against the blocker.
				s = an["dist"] * (1.0 - pow(1.0 - t, 3.0))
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
				s = bounce_offset(an["dist"], t)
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
	if slide_mode and not slide_opts.has(i):
		col = col.lerp(dot, 0.25 if slide_stuck.has(i) else 0.55)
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

	var marked := is_mistake(i)
	if marked:
		# Outline in the board's contrast colour: the mistake reads by shape
		# as well as by red (colour-blind safe).
		var oc := Color(1, 1, 1, 0.95 * alpha) if Palette.is_dark(pal) else Color(ink, 0.9 * alpha)
		var ow := width + cell * 0.12
		if pts.size() >= 2:
			draw_polyline(pts, oc, ow, true)
		for p in pts:
			draw_circle(p, ow * 0.5, oc)
		_draw_head(head, d, oc, scale * 1.25)
	if skin_on and str(skin.get("style", "")) != "" and _regular(i) and not locked_now and not marked:
		Skins.draw_body(self, pts, col, width, skin, pal["bg"])
	else:
		if pts.size() >= 2:
			draw_polyline(pts, col, width, true)
		for p in pts:
			draw_circle(p, width * 0.5, col)
	_draw_head(head, d, col, scale)
	if marked:
		# A cross badge on the tail end: "this one was blocked".
		var bp := pts[0]
		var br := cell * 0.2
		draw_circle(bp, br, Color(1, 1, 1, alpha))
		draw_arc(bp, br, 0, TAU, 20, col, cell * 0.04, true)
		var xr := br * 0.5
		draw_line(bp + Vector2(-xr, -xr), bp + Vector2(xr, xr), col, cell * 0.06, true)
		draw_line(bp + Vector2(-xr, xr), bp + Vector2(xr, -xr), col, cell * 0.06, true)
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
