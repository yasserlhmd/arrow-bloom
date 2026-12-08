class_name MapView
extends Control
## Saga-style level map: a winding path that climbs from level 1 at the bottom.
## Won levels show their stars and can be replayed, the current level pulses,
## and levels past it stay locked until it is won. Each album starts with a
## banner.
##
## The map scrolls itself (no ScrollContainer), the same way the play board
## zooms: a finger drag moves it and a flick glides, the ends stretch and
## spring back, the mouse wheel scrolls. A press only counts as a tap if the
## finger barely moved, so a drag never opens a level. Pinch out (or the
## overview button, or a double-tap on empty space) shows every album at once
## with its stars; tap an album there to fly back into it.
##
## Side spots (side_spots.gd) branch off the path: treasure chests, bloom
## gardens, event gardens and a shortcut past a Hard level. Each shows its
## coin price before it is tapped; the path itself never needs one.

signal level_tapped(n: int)
signal locked_tapped(n: int)
## The view moved between the normal map and the overview.
signal overview_changed(on: bool)
## A side spot was tapped (id from SideSpots).
signal spot_tapped(id: String)

const STEP := 150.0       # vertical distance between nodes
const BANNER := 170.0     # extra space for an album banner
const NODE_R := 46.0
const TOP_PAD := 220.0
const BOTTOM_PAD := 200.0
## Below this zoom the map is an overview: album cards, no level taps.
const OVERVIEW_Z := 0.55
const RUBBER := 0.35
const SPRING := 16.0
const FRICTION := 3.2
const MOUSE_FINGER := 100
## Space kept clear for the header at the top and the Play button at the
## bottom (map units), so the first and last levels can scroll into view.
var top_inset := 130.0
var bottom_inset := 160.0

var count := 0            # levels drawn
var unlocked := 1         # highest playable level
var stars := {}           # n -> stars
var ink := Color("#2B2D42")
var dot := Color("#E4DED3")
var panel := Color("#FFFDF8")
var font: Font
var just_unlocked := -1   # node that pops in when the map opens after a win
var _pos: Array[Vector2] = []
var _album_y := {}        # album index -> banner centre y
var _height := 0.0        # content height
var _time := 0.0
var _pop := 1.0
var _shake := {}          # n -> seconds left

# Camera: content y at the top of the view, and zoom (1 = normal map).
var cam_y := 0.0
var zoom := 1.0
var _fingers := {}        # index -> screen position
var _anchor_q := Vector2.ZERO   # content point under the fingers' centre
var _anchor_d := 0.0
var _anchor_zoom := 1.0
var _zoom_raw := 1.0
var _cam_raw := 0.0
var _press := Vector2.ZERO
var _press_t := 0.0
var _moved := false       # this press turned into a drag or pinch
var _track: Array = []    # [usec, centre y] for the flick speed
var _vel := 0.0           # glide speed, screen units/s
var _settling := false
var _anim := {}           # fly-to animation {from_y, to_y, from_z, to_z, t, dur}
var _last_empty_tap := -10.0
var _last_empty_pos := Vector2.ZERO
## Side spots on this map (SideSpots.spots) and where each one sits.
var spots: Array = []
var skipped := {}         # level (as string) -> true: passed with a shortcut
var _spot_at := {}        # id -> content position
const SPOT_R := 40.0
var _xf := Transform2D.IDENTITY   # the camera transform the map is drawn with


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true


func setup(total: int, unlocked_level: int, star_map: Dictionary, side: Array = []) -> void:
	unlocked = unlocked_level
	stars = star_map
	spots = side
	# Show every album up to the current one, plus the next album as a locked
	# preview so there is always somewhere to go.
	var a := (unlocked - 1) / LevelSource.ALBUM_SIZE
	count = mini(total, (a + 2) * LevelSource.ALBUM_SIZE)
	_layout()
	_pop = 0.0 if just_unlocked > 0 else 1.0
	queue_redraw()


func _layout() -> void:
	_pos.clear()
	_album_y.clear()
	var albums := int(ceil(float(count) / LevelSource.ALBUM_SIZE))
	var h := TOP_PAD + BOTTOM_PAD + count * STEP + albums * BANNER
	_height = h
	var w := _w()
	var y := h - BOTTOM_PAD
	for n in range(1, count + 1):
		if (n - 1) % LevelSource.ALBUM_SIZE == 0:
			_album_y[(n - 1) / LevelSource.ALBUM_SIZE] = y - BANNER * 0.35
			y -= BANNER
		var x := w / 2 + sin(n * 0.85) * minf(210.0, w * 0.3)
		_pos.append(Vector2(x, y))
		y -= STEP
	_place_spots()
	_clamp_hard()


## Each side spot sits beside its level, on whichever side is further from
## the path, a little above it (a shortcut sits level with its node).
func _place_spots() -> void:
	_spot_at.clear()
	var w := _w()
	var used: Array[Vector2] = []
	for s in spots:
		var n := int(s["anchor"])
		if n < 1 or n > _pos.size():
			continue
		var p := node_pos(n)
		var up := 0.0 if s["kind"] == "shortcut" else STEP * 0.45
		var best := Vector2.ZERO
		var best_d := -1.0
		for side in [-1.0, 1.0]:
			for reach in [210.0, 170.0, 250.0]:
				var q := Vector2(clampf(p.x + side * minf(reach, w * 0.36), SPOT_R + 34.0, w - SPOT_R - 34.0), p.y - up)
				var d := INF
				for m in range(maxi(1, n - 2), mini(_pos.size(), n + 3) + 1):
					d = minf(d, q.distance_to(node_pos(m)))
				for u in used:
					d = minf(d, q.distance_to(u) * 0.8)
				if d > best_d + 1.0:
					best_d = d
					best = q
		_spot_at[s["id"]] = best
		used.append(best)


func spot_pos(id: String) -> Vector2:
	return _spot_at.get(id, Vector2.ZERO)


func _w() -> float:
	return size.x if size.x > 0 else 720.0


func node_pos(n: int) -> Vector2:
	return _pos[n - 1] if n >= 1 and n <= _pos.size() else Vector2.ZERO


## Stars won in an album (shown instead of a level count).
func album_stars(a: int) -> int:
	var s := 0
	var first := a * LevelSource.ALBUM_SIZE + 1
	for k in range(first, mini(first + LevelSource.ALBUM_SIZE, unlocked)):
		s += int(stars.get(str(k), 0))
	return s


func album_count() -> int:
	return _album_y.size()


# ------------------------------------------------------------ camera

## Smallest zoom: the whole map fits (but never so small it is unreadable).
func min_zoom() -> float:
	if _height <= 0.0:
		return 1.0
	return clampf((size.y - top_inset - bottom_inset) / _height, 0.08, 1.0)


## Screen position of a content point.
func to_screen(p: Vector2) -> Vector2:
	return Vector2(size.x / 2.0 + (p.x - _w() / 2.0) * zoom, (p.y - cam_y) * zoom)


## Content point under a screen position.
func to_content(s: Vector2) -> Vector2:
	return Vector2(_w() / 2.0 + (s.x - size.x / 2.0) / zoom, s.y / zoom + cam_y)


## Allowed camera range at zoom z (content shorter than the view is centred).
func _cam_range(z: float) -> Vector2:
	var lo := -top_inset / z
	var hi := _height - (size.y - bottom_inset) / z
	if hi < lo:
		var mid := (lo + hi) / 2.0
		return Vector2(mid, mid)
	return Vector2(lo, hi)


func _clamp_hard() -> void:
	zoom = clampf(zoom, min_zoom(), 1.0)
	var r := _cam_range(zoom)
	cam_y = clampf(cam_y, r.x, r.y)


static func _rubber(v: float, lo: float, hi: float) -> float:
	if v < lo:
		return lo - (lo - v) * RUBBER
	if v > hi:
		return hi + (v - hi) * RUBBER
	return v


static func _unrubber(v: float, lo: float, hi: float) -> float:
	if v < lo:
		return lo - (lo - v) / RUBBER
	if v > hi:
		return hi + (v - hi) / RUBBER
	return v


## Puts content row y in the middle of the view (no animation).
func center_on(y: float) -> void:
	_anim = {}
	_vel = 0.0
	_settling = false
	cam_y = y - size.y * 0.55 / zoom
	_clamp_hard()
	queue_redraw()


## Flies the camera so content row y sits mid-view at zoom z.
func fly_to(y: float, z: float, dur := 0.45) -> void:
	z = clampf(z, min_zoom(), 1.0)
	var r := _cam_range(z)
	var to_y := clampf(y - size.y * 0.5 / z, r.x, r.y)
	_vel = 0.0
	_settling = false
	_anim = {"from_y": cam_y, "to_y": to_y, "from_z": zoom, "to_z": z, "t": 0.0, "dur": dur}
	var was := is_overview()
	if (z < OVERVIEW_Z) != was:
		overview_changed.emit(z < OVERVIEW_Z)


## Scroll to the level you are on.
func go_to_current() -> void:
	fly_to(node_pos(unlocked).y, 1.0)


func is_overview() -> bool:
	return zoom < OVERVIEW_Z


## Overview on/off (the button and double-tap).
func toggle_overview() -> void:
	if is_overview():
		go_to_current()
	else:
		fly_to(_height / 2.0, min_zoom())


# ------------------------------------------------------------ fingers

func _gui_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.pressed:
			_down(event.index, event.position)
		else:
			_up(event.index, event.position, event.canceled)
		accept_event()
		return
	if event is InputEventScreenDrag:
		_move(event.index, event.position)
		accept_event()
		return
	if event is InputEventMagnifyGesture:
		_zoom_around(event.position, zoom * event.factor)
		accept_event()
		return
	if event is InputEventPanGesture:
		_anim = {}
		cam_y += event.delta.y * 30.0 / zoom
		_clamp_hard()
		queue_redraw()
		accept_event()
		return
	# Mouse events made from a finger: the touch events handle that finger.
	if event is InputEventMouse and (event.device == InputEvent.DEVICE_ID_EMULATION or (not _fingers.is_empty() and not _fingers.has(MOUSE_FINGER))):
		accept_event()
		return
	if event is InputEventMouseButton:
		if event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			var dir := -1.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0
			if event.ctrl_pressed:
				_zoom_around(event.position, zoom * (1.15 if dir < 0 else 1.0 / 1.15))
			else:
				var base: float = _anim["to_y"] if not _anim.is_empty() else cam_y
				var r := _cam_range(zoom)
				_anim = {"from_y": cam_y, "to_y": clampf(base + dir * 160.0 / zoom, r.x, r.y), "from_z": zoom, "to_z": zoom, "t": 0.0, "dur": 0.18}
			accept_event()
			return
		if event.button_index != MOUSE_BUTTON_LEFT:
			return
		if event.pressed:
			_down(MOUSE_FINGER, event.position)
		else:
			_up(MOUSE_FINGER, event.position)
		accept_event()
		return
	if event is InputEventMouseMotion and _fingers.has(MOUSE_FINGER):
		_move(MOUSE_FINGER, event.position)
		accept_event()


func _zoom_around(at: Vector2, z: float) -> void:
	_anim = {}
	var q := to_content(at)
	var was := is_overview()
	zoom = clampf(z, min_zoom(), 1.0)
	cam_y = q.y - at.y / zoom
	_clamp_hard()
	if is_overview() != was:
		overview_changed.emit(is_overview())
	queue_redraw()


## Board units per millimetre of real screen (tap slop feels the same on any
## screen).
func _slop() -> float:
	var dpi := float(DisplayServer.screen_get_dpi())
	if dpi < 50.0:
		dpi = 160.0
	var k := 1.0
	if is_inside_tree():
		k = (get_viewport().get_final_transform() * get_global_transform_with_canvas()).get_scale().x
		if k < 0.25 or k > 8.0:
			k = 1.0
	return clampf(2.5 * dpi / 25.4 / k, 14.0, 40.0)


func _centre() -> Array:
	var ps: Array = _fingers.values()
	if ps.size() >= 2:
		return [(ps[0] + ps[1]) / 2.0, (ps[0] as Vector2).distance_to(ps[1])]
	return [ps[0] if ps.size() == 1 else Vector2.ZERO, 0.0]


func _reanchor() -> void:
	_track.clear()
	if _fingers.is_empty():
		return
	var cs := _centre()
	var c: Vector2 = cs[0]
	_anchor_q = Vector2(0, c.y / zoom + _cam_raw)
	_anchor_d = cs[1]
	_anchor_zoom = _zoom_raw


func _follow() -> void:
	var cs := _centre()
	var c: Vector2 = cs[0]
	var d: float = cs[1]
	var was := is_overview()
	if _anchor_d > 1.0 and d > 1.0:
		_zoom_raw = _anchor_zoom * d / _anchor_d
	var zmin := min_zoom()
	zoom = exp(_rubber(log(maxf(_zoom_raw, 0.01)), log(zmin), 0.0)) if zmin < 1.0 else 1.0
	_cam_raw = _anchor_q.y - c.y / zoom
	var r := _cam_range(zoom)
	cam_y = _rubber(_cam_raw, r.x, r.y)
	var now := Time.get_ticks_usec()
	_track.append([now, c.y])
	while _track.size() > 2 and now - int(_track[0][0]) > 100000:
		_track.pop_front()
	if is_overview() != was:
		overview_changed.emit(is_overview())
	queue_redraw()


func _down(idx: int, p: Vector2) -> void:
	if _fingers.is_empty():
		_anim = {}
		_vel = 0.0
		_settling = false
		var zmin := min_zoom()
		_zoom_raw = exp(_unrubber(log(zoom), log(zmin), 0.0)) if zmin < 1.0 else zoom
		var r := _cam_range(zoom)
		_cam_raw = _unrubber(cam_y, r.x, r.y)
		_press = p
		_press_t = _time
		_moved = false
	_fingers[idx] = p
	if _fingers.size() >= 2:
		_moved = true
	_reanchor()


func _move(idx: int, p: Vector2) -> void:
	if not _fingers.has(idx):
		return
	_fingers[idx] = p
	if not _moved:
		var off := p - _press
		if off.length() < _slop():
			return
		# Start dragging from the edge of the slop circle: no jump.
		_moved = true
		_fingers[idx] = _press + off.normalized() * _slop()
		_reanchor()
		_fingers[idx] = p
	_follow()


func _up(idx: int, p: Vector2, canceled := false) -> void:
	if not _fingers.has(idx):
		return
	_fingers.erase(idx)
	if not _fingers.is_empty():
		_reanchor()
		return
	var fling := 0.0
	if _moved and _track.size() >= 2:
		var now := Time.get_ticks_usec()
		var last: Array = _track[-1]
		var first: Array = _track[0]
		var dt := float(int(last[0]) - int(first[0])) / 1e6
		if now - int(last[0]) < 60000 and dt > 0.012:
			fling = (float(last[1]) - float(first[1])) / dt
	if not _moved and not canceled and p.distance_to(_press) < _slop():
		_tap(p)
	_vel = fling if absf(fling) > 150.0 else 0.0
	_settling = _anim.is_empty()


## Drops every finger without a tap.
func cancel_touches() -> void:
	for idx in _fingers.keys():
		_up(idx, _press, true)
	_fingers.clear()


func _tap(screen: Vector2) -> void:
	var p := to_content(screen)
	if is_overview():
		# Overview: tap an album card (or anywhere near it) to fly into it.
		var best := -1
		var best_d := INF
		for a in _album_y:
			var mid := _album_mid(a)
			var d := absf(mid - p.y)
			if d < best_d:
				best_d = d
				best = a
		if best >= 0:
			var target := node_pos(clampi(unlocked, best * LevelSource.ALBUM_SIZE + 1, (best + 1) * LevelSource.ALBUM_SIZE)).y
			fly_to(target, 1.0)
		return
	for s in spots:
		if _spot_at.has(s["id"]) and p.distance_to(_spot_at[s["id"]]) <= SPOT_R * 1.35:
			_shake["spot:" + str(s["id"])] = 0.4 if s.get("state", "") == "teaser" else 0.0
			spot_tapped.emit(str(s["id"]))
			_last_empty_tap = -10.0
			return
	for n in range(1, count + 1):
		if p.distance_to(node_pos(n)) <= NODE_R * 1.25:
			if n <= unlocked:
				level_tapped.emit(n)
			else:
				_shake[n] = 0.4
				locked_tapped.emit(n)
			_last_empty_tap = -10.0
			return
	# Double-tap on empty space: overview on/off.
	if _time - _last_empty_tap < 0.35 and screen.distance_to(_last_empty_pos) < 80.0:
		_last_empty_tap = -10.0
		toggle_overview()
		return
	_last_empty_tap = _time
	_last_empty_pos = screen


## Content y of the middle of an album's levels.
func _album_mid(a: int) -> float:
	var first := a * LevelSource.ALBUM_SIZE + 1
	var last := mini(count, first + LevelSource.ALBUM_SIZE - 1)
	return (node_pos(first).y + node_pos(last).y) / 2.0


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and count > 0:
		_layout()
		queue_redraw()
	elif what == NOTIFICATION_VISIBILITY_CHANGED and not is_visible_in_tree():
		cancel_touches()


func _process(delta: float) -> void:
	_time += delta
	if _pop < 1.0:
		_pop = minf(1.0, _pop + delta * 1.4)
	for k in _shake.keys():
		_shake[k] -= delta
		if _shake[k] <= 0:
			_shake.erase(k)
	_tick_camera(delta)
	if is_visible_in_tree():
		queue_redraw()


func _tick_camera(delta: float) -> void:
	if not _anim.is_empty():
		_anim["t"] += delta
		var u := clampf(_anim["t"] / _anim["dur"], 0.0, 1.0)
		var e := 1.0 - pow(1.0 - u, 3.0)
		zoom = lerpf(_anim["from_z"], _anim["to_z"], e)
		cam_y = lerpf(_anim["from_y"], _anim["to_y"], e)
		if u >= 1.0:
			_anim = {}
			_clamp_hard()
		return
	if not _settling or not _fingers.is_empty():
		return
	var k := 1.0 - exp(-SPRING * delta)
	var zt := clampf(zoom, min_zoom(), 1.0)
	if not is_equal_approx(zt, zoom):
		var mid := size.y / 2.0
		var q := mid / zoom + cam_y
		zoom = zt if absf(zt - zoom) < 0.002 else lerpf(zoom, zt, k)
		cam_y = q - mid / zoom
	var r := _cam_range(zoom)
	cam_y -= _vel * delta / zoom
	_vel *= exp(-FRICTION * delta)
	if cam_y < r.x or cam_y > r.y:
		_vel *= exp(-25.0 * delta)
	if absf(_vel) < 20.0:
		_vel = 0.0
	var ct := clampf(cam_y, r.x, r.y)
	cam_y = lerpf(cam_y, ct, k) if absf(cam_y - ct) > 0.5 else ct
	if _vel == 0.0 and cam_y == ct and is_equal_approx(zoom, zt):
		_settling = false


func _draw() -> void:
	if count == 0:
		return
	# Content rows in view (plus a margin), then draw the map scaled.
	var view := Rect2(Vector2(0, cam_y - 200.0 / zoom), Vector2(_w(), size.y / zoom + 400.0 / zoom))
	_xf = Transform2D(0.0, Vector2(zoom, zoom), 0.0, Vector2(size.x / 2.0 - _w() / 2.0 * zoom, -cam_y * zoom))
	draw_set_transform_matrix(_xf)
	var over := is_overview()
	# Path: the walked part in colour, the rest as soft dots.
	for n in range(1, count):
		var a := node_pos(n)
		var b := node_pos(n + 1)
		if maxf(a.y, b.y) < view.position.y or minf(a.y, b.y) > view.end.y:
			continue
		var walked := n + 1 <= unlocked
		var segs := 9
		for k in segs + 1:
			var u := float(k) / segs
			var p := a.lerp(b, u) + Vector2(sin(u * PI) * 26.0 * (1 if n % 2 == 0 else -1), 0)
			draw_circle(p, 8.0 if walked else 6.0, Color("#FF7A3D", 0.85) if walked else Color(ink, 0.18))
	# Album banners.
	for a in _album_y:
		var y: float = _album_y[a]
		if y < view.position.y - 100 or y > view.end.y + 100:
			continue
		if over:
			continue   # the overview draws its own album cards
		var first: int = a * LevelSource.ALBUM_SIZE + 1
		var r := Rect2(Vector2(_w() / 2 - 250, y - 46), Vector2(500, 92))
		var sb := StyleBoxFlat.new()
		var locked_album := first > unlocked
		sb.bg_color = Color(ink, 0.12) if locked_album else ink
		sb.set_corner_radius_all(46)
		draw_style_box(sb, r)
		if font:
			var title: String = tr(LevelSource.ALBUMS[a % LevelSource.ALBUMS.size()])
			var sub := tr("Album %d") % (a + 1)
			var st := album_stars(a)
			var tc := Color(ink, 0.5) if locked_album else panel
			_text(title, Vector2(_w() / 2, y - 4), 34, tc)
			if st > 0:
				sub += "  ·  "
			var subw := font.get_string_size(sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x
			var stw := font.get_string_size(str(st), HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x if st > 0 else 0.0
			var total := subw + (stw + 26.0 if st > 0 else 0.0)
			var x0 := _w() / 2 - total / 2
			draw_string(font, Vector2(x0, y + 30), sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color(tc, 0.75))
			if st > 0:
				UiKit.draw_star(self, Vector2(x0 + subw + 10, y + 23), 10.0, Color("#F2A900"))
				draw_string(font, Vector2(x0 + subw + 24, y + 30), str(st), HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color(tc, 0.75))
	# Nodes. The overview shows them as plain dots under the album cards.
	if over:
		for n in range(1, count + 1):
			var p := node_pos(n)
			if p.y < view.position.y - 80 or p.y > view.end.y + 80:
				continue
			var col := ink if n < unlocked else (Color("#FF7A3D") if n == unlocked else Color(ink, 0.15))
			draw_circle(p, NODE_R * (1.4 if n == unlocked else 0.9), col)
		draw_set_transform(Vector2.ZERO)
		_draw_overview()
		return
	_draw_spots(view)
	for n in range(1, count + 1):
		var p := node_pos(n)
		if p.y < view.position.y - 80 or p.y > view.end.y + 80:
			continue
		if _shake.has(n):
			p.x += sin(_shake[n] * 50.0) * 8.0
		var r := NODE_R
		if n < unlocked:
			draw_circle(p + Vector2(0, 6), r, Color(0, 0, 0, 0.15))
			draw_circle(p, r, ink)
			draw_circle(p, r - 6, ink.lightened(0.12))
			_text(str(n), p + Vector2(0, 11), 32, panel)
			_peak_mark(n, p, r)
			if skipped.has(str(n)):
				# Passed with a shortcut: still open for its stars.
				var c := p + Vector2(-r * 0.78, -r * 0.78)
				draw_circle(c, 18.0, Color.WHITE)
				draw_circle(c, 15.0, Color("#22A06B"))
				UiKit.draw_icon(self, "skip", c, 11.0, Color.WHITE)
			var s: int = int(stars.get(str(n), 0))
			for k in 3:
				var sp := p + Vector2((k - 1) * 26, r + 10 - (6 if k == 1 else 0))
				UiKit.draw_star(self, sp, 13.0, Color("#F2A900") if k < s else Color(ink, 0.2))
		elif n == unlocked:
			var k := _pop if n == just_unlocked else 1.0
			var e := 1.0 + 2.7 * pow(k - 1.0, 3.0) + 1.7 * pow(k - 1.0, 2.0)
			var pulse := 1.0 + 0.06 * sin(_time * 4.0)
			r = NODE_R * 1.18 * pulse * e
			for ring in 2:
				var rt := fposmod(_time * 0.8 + ring * 0.5, 1.0)
				draw_arc(p, r + rt * 34.0, 0, TAU, 40, Color("#FF7A3D", 0.45 * (1.0 - rt)), 5.0, true)
			draw_circle(p + Vector2(0, 7), r, Color(0, 0, 0, 0.18))
			draw_circle(p, r, Color("#FF7A3D"))
			draw_circle(p, r - 7, Color("#FF8F5C"))
			_text(str(n), p + Vector2(0, 13), 38, Color.WHITE)
			_peak_mark(n, p, r)
			# "You are here" marker bobbing above the node.
			var bob := sin(_time * 3.0) * 6.0
			var m := p + Vector2(0, -r - 52 + bob)
			var tag := Rect2(m - Vector2(64, 24), Vector2(128, 44))
			var sb := StyleBoxFlat.new()
			sb.bg_color = Color("#22A06B")
			sb.set_corner_radius_all(22)
			draw_style_box(sb, tag)
			draw_colored_polygon(PackedVector2Array([m + Vector2(-12, 19), m + Vector2(12, 19), m + Vector2(0, 33)]), Color("#22A06B"))
			_text(tr("PLAY"), m + Vector2(0, 8), 24, Color.WHITE)
		else:
			draw_circle(p, r * 0.88, Color(ink, 0.1))
			draw_circle(p, r * 0.88 - 5, Color(dot, 1.0))
			UiKit.draw_icon(self, "lock", p + Vector2(0, -6), 22.0, Color(ink, 0.35))
			_text(str(n), p + Vector2(0, 30), 18, Color(ink, 0.4))
			_peak_mark(n, p, r * 0.88)


## Side spots: a dotted branch from the level, the spot itself, and a pill
## with its price (or progress, or a check once finished).
func _draw_spots(view: Rect2) -> void:
	for s in spots:
		var id := str(s["id"])
		if not _spot_at.has(id):
			continue
		var q: Vector2 = _spot_at[id]
		if q.y < view.position.y - 120 or q.y > view.end.y + 120:
			continue
		var st := str(s.get("state", "locked"))
		var kind := str(s["kind"])
		var col := Color(str(s.get("color", "#F2A900")))
		var fade := 0.45 if st == "teaser" else 1.0
		var k := "spot:" + id
		if _shake.has(k):
			q.x += sin(_shake[k] * 50.0) * 7.0
		var from := node_pos(int(s["anchor"]))
		var segs := 7
		for i in range(1, segs):
			var u := float(i) / segs
			draw_circle(from.lerp(q, u), 5.0, Color(col, 0.5 * fade))
		if kind == "shortcut":
			_draw_shortcut(s, q)
			continue
		# Bed: a soft round patch with a ring.
		var bed := Color(col, 0.16 * fade) if st != "done" else Color(col, 0.28)
		draw_circle(q + Vector2(0, 5), SPOT_R + 6, Color(0, 0, 0, 0.10 * fade))
		draw_circle(q, SPOT_R + 6, Color(panel, fade))
		draw_circle(q, SPOT_R + 2, bed)
		draw_arc(q, SPOT_R + 6, 0, TAU, 40, Color(col, 0.8 * fade), 4.0, true)
		if st == "open":
			var rt := fposmod(_time * 0.7, 1.0)
			draw_arc(q, SPOT_R + 8 + rt * 22.0, 0, TAU, 40, Color(col, 0.5 * (1.0 - rt)), 4.0, true)
		if kind == "treasure":
			UiKit.draw_icon(self, "chest", q + Vector2(0, 2), SPOT_R * 0.8, Color(col.darkened(0.1), fade) if st != "done" else Color(col, 0.55))
		else:
			var opened := 1.0 if st == "done" else (0.35 + 0.65 * float(SideSpots.step(id)) / maxf(1.0, float(s.get("boards", 4)))) if st == "open" else 0.3
			var sway := sin(_time * 1.6 + q.y) * 0.08 if st != "teaser" else 0.0
			UiKit.draw_flower(self, q, SPOT_R * (0.85 if st == "done" else 0.75), Color(col, fade), int(s.get("petals", 5)), opened, sway)
		if st == "teaser" or st == "locked":
			if st == "teaser":
				draw_circle(q + Vector2(SPOT_R * 0.7, -SPOT_R * 0.7), 15.0, Color(panel))
				UiKit.draw_icon(self, "lock", q + Vector2(SPOT_R * 0.7, -SPOT_R * 0.72), 13.0, Color(ink, 0.5))
			_spot_pill(q + Vector2(0, SPOT_R + 22), str(s["price"]), Color("#FFF3C4") if st == "locked" else Color(dot), Color(ink, fade), true)
		elif st == "open":
			_spot_pill(q + Vector2(0, SPOT_R + 22), "%d/%d" % [SideSpots.step(id), int(s.get("boards", 1))], col, Color.WHITE, false)
		else:
			var cc := q + Vector2(SPOT_R * 0.72, -SPOT_R * 0.72)
			draw_circle(cc, 15.0, Color("#22A06B"))
			draw_polyline(PackedVector2Array([cc + Vector2(-7, 0), cc + Vector2(-2, 5), cc + Vector2(8, -6)]), Color.WHITE, 3.5, true)
		var tag := ""
		if kind == "sponsored":
			tag = tr("Sponsored") + ((" · " + str(s.get("sponsor_name", ""))) if str(s.get("sponsor_name", "")) != "" else "")
		elif kind == "event":
			tag = tr("Event")
		if tag != "" and font:
			_spot_pill(q + Vector2(0, -SPOT_R - 22), tag, Color(ink, 0.85), Color.WHITE, false, 18)


## The shortcut: a green pill beside the stuck level, with its price.
func _draw_shortcut(s: Dictionary, q: Vector2) -> void:
	if not font:
		return
	var fs := 22
	var word := tr("Skip")
	var price := str(s["price"])
	var ww := font.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var pw := font.get_string_size(price, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	# [skip icon] Skip  (coin) 300
	var w := 22.0 + 26.0 + 8.0 + ww + 14.0 + 22.0 + 6.0 + pw + 22.0
	var r := Rect2(q - Vector2(w / 2, 30), Vector2(w, 60))
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#22A06B")
	sb.set_corner_radius_all(30)
	sb.shadow_color = Color(0, 0, 0, 0.18)
	sb.shadow_size = 6
	draw_style_box(sb, r)
	var x := r.position.x + 22.0
	UiKit.draw_icon(self, "skip", Vector2(x + 13, q.y), 14.0, Color.WHITE)
	x += 34.0
	draw_string(font, Vector2(x, q.y + fs * 0.36), word, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
	x += ww + 14.0
	_coin(Vector2(x + 11, q.y), 11.0)
	x += 28.0
	draw_string(font, Vector2(x, q.y + fs * 0.36), price, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)


## A coin in map space (UiKit.draw_coin sets its own transform, so the
## camera transform is put back afterwards).
func _coin(c: Vector2, r: float) -> void:
	UiKit.draw_coin(self, _xf * c, r * _xf.get_scale().x)
	draw_set_transform_matrix(_xf)


## Small rounded label under or over a spot; with_coin puts a coin before it.
func _spot_pill(c: Vector2, t: String, bgc: Color, fg: Color, with_coin: bool, fs := 20) -> void:
	if not font:
		return
	var tw := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var w := tw + 28.0 + (26.0 if with_coin else 0.0)
	var r := Rect2(c - Vector2(w / 2, 17), Vector2(w, 34))
	var sb := StyleBoxFlat.new()
	sb.bg_color = bgc
	sb.set_corner_radius_all(17)
	draw_style_box(sb, r)
	var x := r.position.x + 14.0
	if with_coin:
		_coin(Vector2(x + 10, c.y), 10.0)
		x += 26.0
	draw_string(font, Vector2(x, c.y + fs * 0.36), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, fg)


## Hard levels wear a flame badge on the map (two for Super hard), so a
## tough board never comes as a surprise.
func _peak_mark(n: int, p: Vector2, r: float) -> void:
	var b := LevelSource.beat(n)
	if b != "hard" and b != "super_hard":
		return
	var c := p + Vector2(r * 0.78, -r * 0.78)
	var col := Color("#E5484D") if b == "super_hard" else Color("#FF7A3D")
	draw_circle(c, 20.0, Color.WHITE)
	draw_circle(c, 17.0, col)
	UiKit.draw_icon(self, "flame", c, 12.0, Color.WHITE)
	if b == "super_hard":
		draw_circle(c + Vector2(20, -8), 11.0, Color.WHITE)
		draw_circle(c + Vector2(20, -8), 9.0, col)
		UiKit.draw_icon(self, "flame", c + Vector2(20, -8), 7.0, Color.WHITE)


func _text(t: String, at: Vector2, fs: int, col: Color) -> void:
	if not font:
		return
	var ts := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	draw_string(font, Vector2(at.x - ts.x / 2, at.y), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)


## Overview layer, in screen units so it reads at any zoom: one card per
## album with its name, stars and a check when every level is won, and a
## "You are here" pill on the current level.
func _draw_overview() -> void:
	if not font:
		return
	var cw := minf(size.x * 0.82, 520.0)
	for a in _album_y:
		var y := to_screen(Vector2(0, _album_mid(a))).y
		if y < -80 or y > size.y + 80:
			continue
		var first: int = a * LevelSource.ALBUM_SIZE + 1
		var locked_album := first > unlocked
		var done := first + LevelSource.ALBUM_SIZE <= unlocked
		var h := clampf(STEP * LevelSource.ALBUM_SIZE * zoom * 0.7, 64.0, 120.0)
		var r := Rect2(Vector2(size.x / 2 - cw / 2, y - h / 2), Vector2(cw, h))
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(ink, 0.1) if locked_album else Color(panel, 0.96)
		sb.border_color = Color("#FF7A3D") if (not locked_album and not done) else Color(ink, 0.15)
		sb.set_border_width_all(4 if (not locked_album and not done) else 2)
		sb.set_corner_radius_all(int(h / 2))
		sb.shadow_size = 0 if locked_album else 6
		sb.shadow_color = Color(0, 0, 0, 0.12)
		draw_style_box(sb, r)
		var tc := Color(ink, 0.45) if locked_album else ink
		var title: String = tr(LevelSource.ALBUMS[a % LevelSource.ALBUMS.size()])
		var fs := int(clampf(h * 0.36, 22.0, 34.0))
		draw_string(font, Vector2(r.position.x + h * 0.55, y + fs * 0.35), title, HORIZONTAL_ALIGNMENT_LEFT, cw - h * 1.9, fs, tc)
		var right := Vector2(r.end.x - h * 0.5, y)
		if locked_album:
			UiKit.draw_icon(self, "lock", right, fs * 0.6, tc)
		else:
			var st := album_stars(a)
			var t := str(st)
			var tw := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			draw_string(font, Vector2(right.x - tw - (30.0 if done else 0.0), y + fs * 0.35), t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, tc)
			UiKit.draw_star(self, Vector2(right.x - tw - (30.0 if done else 0.0) - 20.0, y), fs * 0.42, Color("#F2A900"))
			if done:
				draw_circle(right + Vector2(4, 0), fs * 0.5, Color("#22A06B"))
				draw_polyline(PackedVector2Array([right + Vector2(-5, 0), right + Vector2(1, 6), right + Vector2(13, -7)]), Color.WHITE, 4.0, true)
	# You are here.
	var me := to_screen(node_pos(unlocked))
	var bob := sin(_time * 3.0) * 4.0
	var label := tr("Level %d") % unlocked
	var lw := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 22).x + 32.0
	var tag := Rect2(Vector2(me.x + 26.0, me.y - 22 + bob), Vector2(lw, 44))
	tag.position.x = minf(tag.position.x, size.x - lw - 12.0)
	draw_line(me, Vector2(tag.position.x, me.y + bob), Color("#22A06B"), 3.0, true)
	var sb2 := StyleBoxFlat.new()
	sb2.bg_color = Color("#22A06B")
	sb2.set_corner_radius_all(22)
	draw_style_box(sb2, tag)
	draw_string(font, tag.position + Vector2(16, 30), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, Color.WHITE)
