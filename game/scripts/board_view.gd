class_name BoardView
extends Control
## Draws the board, handles taps and animates arrows.

signal wrong_tap(arrow: int, repeated: bool)
signal escaped(ids: Array, cells: int, coin_arrows: int, chain: bool)
signal cleared
signal touched

const PICTURE_COLORS := {
	"heart": Color("#E5484D"), "house": Color("#C8553D"), "fish": Color("#2F80ED"),
	"tree": Color("#2E9E5B"), "cat": Color("#8E6C8A"), "diamond": Color("#12A4B6"),
	"mushroom": Color("#D1495B"), "star": Color("#F2A900"), "cup": Color("#8D6E63"),
	"rocket": Color("#5B6CFF"),
}
const CHAIN_COLOR := Color("#FF7A3D")
const COIN_COLOR := Color("#E9B10A")
const HINT_COLOR := Color("#22C08A")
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
var hint_arrow := -1
var hint_time := 0.0
var shake := 0.0
var reveal := -1.0 # >= 0 after the board is cleared
var last_wrong := -1
var locked := false
var _time := 0.0


func load_level(l: Dictionary, dark: bool) -> void:
	level = l
	state.setup(l)
	mask.clear()
	for y in state.h:
		var row: String = l["mask"][y] if y < l["mask"].size() else ""
		for x in state.w:
			mask.append(x < row.length() and row[x] == "#")
	set_theme_colors(dark)
	anims.clear()
	flashes.clear()
	hint_arrow = -1
	reveal = -1.0
	last_wrong = -1
	locked = false
	queue_redraw()


func set_theme_colors(dark: bool) -> void:
	ink = Color("#ECEAF4") if dark else Color("#2B2D42")
	dot = Color("#2C2F42") if dark else Color("#E4DED3")
	var shape: String = level.get("shape", "rect")
	accent = PICTURE_COLORS.get(shape, Color("#5B6CFF") if dark else Color("#2B2D42"))
	queue_redraw()


func show_hint() -> int:
	hint_arrow = state.best_hint()
	hint_time = 0.0
	queue_redraw()
	return hint_arrow


func _layout() -> void:
	if state.w == 0:
		return
	var pad := 16.0
	var avail := size - Vector2(pad, pad) * 2
	cell = minf(minf(avail.x / state.w, avail.y / state.h), 96.0)
	origin = (size - Vector2(state.w, state.h) * cell) / 2.0


func _center(c: Vector2) -> Vector2:
	return origin + (c + Vector2(0.5, 0.5)) * cell


func _process(delta: float) -> void:
	_time += delta
	var dirty := false
	for i in anims.keys():
		var a: Dictionary = anims[i]
		a["t"] += delta
		dirty = true
		if a["t"] >= a["dur"]:
			anims.erase(i)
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
	if reveal >= 0 and reveal < 1.0:
		reveal = minf(1.0, reveal + delta * 1.6)
		dirty = true
	if dirty:
		queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		touched.emit()
		if locked:
			return
		var i := _pick(event.position)
		if i >= 0:
			_tap(i)
		accept_event()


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


func _tap(i: int) -> void:
	if anims.has(i):
		return
	var b := state.blocker(i)
	if not b.is_empty():
		var dist: int = b[1]
		anims[i] = {"type": "bounce", "t": 0.0, "dur": 0.22 + dist * 0.04, "dist": dist}
		flashes[b[0]] = 0.45
		flashes[i] = 0.45
		shake = 0.35
		var repeated := (last_wrong == i)
		last_wrong = i
		Sfx.play("thud")
		Input.vibrate_handheld(60)
		wrong_tap.emit(i, repeated)
		return
	last_wrong = -1
	var gone: Array[int] = [i]
	var chain: bool = state.arrows[i]["kind"] == "Chain"
	if chain:
		for n in state.neighbours(i):
			gone.append(n)
	var cells := 0
	var coins := 0
	var exit_d := state.exit_distance(i)
	for g in gone:
		state.remove(g)
		cells += int(state.arrows[g]["len"])
		if state.arrows[g]["kind"] == "Coin":
			coins += 1
		if g == i:
			var total := float(state.arrows[g]["len"] + exit_d + state.w + state.h)
			anims[g] = {"type": "escape", "t": 0.0, "dur": 0.28 + total * 0.012, "dist": total}
		else:
			anims[g] = {"type": "pop", "t": 0.0, "dur": 0.4, "dist": 0.0}
	if hint_arrow in gone:
		hint_arrow = -1
	Sfx.play("chain" if chain else "pop")
	if chain:
		shake = 0.5
		Input.vibrate_handheld(30)
	escaped.emit(gone, cells, coins, chain)
	if state.remaining == 0:
		locked = true
		get_tree().create_timer(0.55).timeout.connect(func():
			reveal = 0.0
			cleared.emit())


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
	draw_set_transform(off)

	# Board cells: dots, or the revealed picture once cleared.
	for y in state.h:
		for x in state.w:
			if not mask[y * state.w + x]:
				continue
			var r := Rect2(origin + Vector2(x, y) * cell, Vector2(cell, cell)).grow(-cell * 0.06)
			if reveal >= 0:
				var k := clampf(reveal * 1.8 - float(x + y) / float(state.w + state.h), 0.0, 1.0)
				draw_rect(r, dot.lerp(accent, k))
			else:
				draw_circle(r.get_center(), cell * 0.07, dot)

	for i in state.arrows.size():
		if state.removed[i] and not anims.has(i):
			continue
		_draw_arrow(i)
	draw_set_transform(Vector2.ZERO)


func _arrow_color(i: int) -> Color:
	var kind: String = state.arrows[i]["kind"]
	var c := ink
	if level.get("shape", "rect") != "rect":
		c = accent.lerp(ink, 0.25)
	if kind == "Chain":
		c = CHAIN_COLOR
	elif kind == "Coin":
		c = COIN_COLOR
	if flashes.has(i):
		c = c.lerp(ERROR_COLOR, clampf(flashes[i] / 0.45, 0.0, 1.0))
	if i == hint_arrow:
		c = c.lerp(HINT_COLOR, 0.55 + 0.45 * sin(hint_time * 6.0))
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
		var t: float = an["t"] / an["dur"]
		match an["type"]:
			"escape":
				s = an["dist"] * t * t
				alpha = 1.0 - clampf((t - 0.55) / 0.45, 0.0, 1.0)
			"bounce":
				var peak: float = an["dist"] + 0.28
				s = peak * (1.0 - absf(1.0 - 2.0 * t))
			"pop":
				alpha = 1.0 - t
				scale = 1.0 + t * 0.6
	var col := _arrow_color(i)
	col.a *= alpha
	var width := cell * 0.26 * scale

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

	# Arrowhead.
	var perp := Vector2(-d.y, d.x)
	var tip := head + d * cell * 0.36 * scale
	var base := head - d * cell * 0.06
	var tri := PackedVector2Array([tip, base + perp * cell * 0.3 * scale, base - perp * cell * 0.3 * scale])
	draw_colored_polygon(tri, col)

	# Markers for special arrows.
	var kind: String = a["kind"]
	var mid := _center(_path_pos(cells, d, s + (n - 1) * 0.5 if n > 1 else s - 0.15))
	if kind == "Coin":
		draw_circle(mid, width * 0.85, col)
		draw_circle(mid, width * 0.5, Color(1, 1, 1, alpha * 0.9))
	elif kind == "Chain":
		for p in pts:
			draw_circle(p, width * 0.22, Color(1, 1, 1, alpha * 0.85))
