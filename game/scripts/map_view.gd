class_name MapView
extends Control
## Saga-style level map: a winding path that climbs from level 1 at the bottom.
## Won levels show their stars and can be replayed, the current level pulses,
## and levels past it stay locked until it is won. Each album starts with a
## banner. Lives inside a ScrollContainer; taps are told apart from drags.

signal level_tapped(n: int)
signal locked_tapped(n: int)

const STEP := 150.0       # vertical distance between nodes
const BANNER := 170.0     # extra space for an album banner
const NODE_R := 46.0
const TOP_PAD := 220.0
const BOTTOM_PAD := 200.0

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
var _time := 0.0
var _pop := 1.0
var _shake := {}          # n -> seconds left
var _press := Vector2.ZERO
var _pressed := false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS


func setup(total: int, unlocked_level: int, star_map: Dictionary) -> void:
	unlocked = unlocked_level
	stars = star_map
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
	custom_minimum_size = Vector2(0, h)
	var w := size.x if size.x > 0 else 720.0
	var y := h - BOTTOM_PAD
	for n in range(1, count + 1):
		if (n - 1) % LevelSource.ALBUM_SIZE == 0:
			_album_y[(n - 1) / LevelSource.ALBUM_SIZE] = y - BANNER * 0.35
			y -= BANNER
		var x := w / 2 + sin(n * 0.85) * minf(210.0, w * 0.3)
		_pos.append(Vector2(x, y))
		y -= STEP


func node_pos(n: int) -> Vector2:
	return _pos[n - 1] if n >= 1 and n <= _pos.size() else Vector2.ZERO


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and count > 0:
		_layout()
		queue_redraw()


func _process(delta: float) -> void:
	_time += delta
	if _pop < 1.0:
		_pop = minf(1.0, _pop + delta * 1.4)
	for k in _shake.keys():
		_shake[k] -= delta
		if _shake[k] <= 0:
			_shake.erase(k)
	if is_visible_in_tree():
		queue_redraw()


var _press_scroll := 0


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		# Compare screen positions and the scroll offset: when a finger drags
		# the map, the content moves with it, so its local position barely
		# changes and a drag would otherwise read as a tap.
		var sc := get_parent() as ScrollContainer
		var scroll := sc.scroll_vertical if sc else 0
		if event.pressed:
			_press = event.global_position
			_press_scroll = scroll
			_pressed = true
		elif _pressed:
			_pressed = false
			if event.global_position.distance_to(_press) < 24.0 and absi(scroll - _press_scroll) < 12:
				_tap(event.position)


func _tap(p: Vector2) -> void:
	for n in range(1, count + 1):
		if p.distance_to(node_pos(n)) <= NODE_R * 1.25:
			if n <= unlocked:
				level_tapped.emit(n)
			else:
				_shake[n] = 0.4
				locked_tapped.emit(n)
			return


func _draw() -> void:
	if count == 0:
		return
	var view := Rect2(Vector2.ZERO, size)
	var sc := get_parent() as ScrollContainer
	if sc:
		view = Rect2(Vector2(0, sc.scroll_vertical - 200), Vector2(size.x, sc.size.y + 400))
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
		var first: int = a * LevelSource.ALBUM_SIZE + 1
		var won := 0
		for k in range(first, first + LevelSource.ALBUM_SIZE):
			if k < unlocked:
				won += 1
		var r := Rect2(Vector2(size.x / 2 - 250, y - 46), Vector2(500, 92))
		var sb := StyleBoxFlat.new()
		var locked_album := first > unlocked
		sb.bg_color = Color(ink, 0.12) if locked_album else ink
		sb.set_corner_radius_all(46)
		draw_style_box(sb, r)
		if font:
			var title: String = tr(LevelSource.ALBUMS[a % LevelSource.ALBUMS.size()])
			var sub := tr("Album %d  ·  %d/%d") % [a + 1, won, LevelSource.ALBUM_SIZE]
			var tc := Color(ink, 0.5) if locked_album else panel
			_text(title, Vector2(size.x / 2, y - 4), 34, tc)
			_text(sub, Vector2(size.x / 2, y + 30), 20, Color(tc, 0.75))
	# Nodes.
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
