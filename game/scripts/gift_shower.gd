class_name GiftShower
extends Control
## A few small gifts that drift down on parachutes (Yaser, 2026-12-08: "gift
## was passing on top, not going down as parachutes. Why only one?").
##
## Used where nothing can be covered: the welcome card's daily gift and the
## level result card. Never over the board during play (drops.gd keeps one
## seed in the free lane there).
##
## Rules:
##  - Each parachute shows what it holds. Tap one to catch it (a pop and a
##    little burst); any you miss still land in the target, so nobody loses
##    anything. The reward is already paid before the show starts; the show
##    only moves the numbers.
##  - About 2.5 s in all; finish() lands every one at once (a tap to skip).
##  - Reduce motion: no show (callers skip it).
##
## landed(i, amount, caught) fires once per parachute; done fires at the end.

signal landed(index: int, amount: int, caught: bool)
signal done

const COLORS := ["#FF7A3D", "#2F80ED", "#8B5CF6", "#22A06B", "#E9B10A"]
const FALL := 1.7          # seconds from the top to the target
const GAP := 0.16          # between parachutes

var chutes: Array = []
var target := Vector2.ZERO
var k := 1.0               # UI scale (main.home.scale)
var caught := 0
var _left := 0


## amounts: what each parachute holds (coins, or a word such as "hint").
## from: global rect they start above (spread over its width).
## to: global point they land in.
static func make(host: Node, amounts: Array, from: Rect2, to: Vector2, scale_k := 1.0) -> GiftShower:
	var s := GiftShower.new()
	s.k = scale_k
	s.target = to
	s.top_level = true
	s.mouse_filter = Control.MOUSE_FILTER_IGNORE
	s.z_index = 50
	host.add_child(s)
	s.set_anchors_preset(Control.PRESET_FULL_RECT)
	s.position = Vector2.ZERO
	s.size = host.get_viewport().get_visible_rect().size
	var n := amounts.size()
	s._left = n
	for i in n:
		var c := Chute.new()
		c.shower = s
		c.index = i
		c.amount = amounts[i]
		c.color = Color(COLORS[i % COLORS.size()])
		c.scale = Vector2(scale_k, scale_k)
		# Spread across the top, in a shuffled order so they don't fall in a line.
		var slot := (i * 2 + 1) % maxi(n, 1) if n > 2 else i
		var fx := from.position.x + from.size.x * (0.12 + 0.76 * (float(slot) + 0.5) / maxf(1.0, n))
		c.start = Vector2(fx, from.position.y - Chute.H * scale_k * (0.6 + 0.35 * (i % 2)))
		c.delay = i * GAP
		c.dur = FALL + 0.12 * (i % 3)
		c.phase = i * 1.7
		s.add_child(c)
		s.chutes.append(c)
		c._place()
	return s


## Splits coins over n parachutes (bigger ones first).
static func split(coins: int, n: int) -> Array:
	n = maxi(1, mini(n, coins))
	var out := []
	for i in n:
		out.append(coins / n + (1 if i < coins % n else 0))
	return out


## How many parachutes the daily gift comes in on a streak day.
static func count_for_day(day: int) -> int:
	return [1, 2, 3, 3, 4, 4, 5][clampi(day, 1, 7) - 1]


## Lands every parachute that is still falling, right now.
func finish() -> void:
	for c in chutes.duplicate():
		if is_instance_valid(c) and not c.gone:
			c._land(false)


func _chute_gone(c, was_caught: bool) -> void:
	if was_caught:
		caught += 1
	landed.emit(c.index, c.amount, was_caught)
	_left -= 1
	if _left <= 0:
		done.emit()
		queue_free()


## One parachute with its gift badge.
class Chute extends Control:
	const W := 96.0
	const H := 120.0
	var shower: GiftShower
	var index := 0
	var amount = 0
	var color := Color.ORANGE
	var start := Vector2.ZERO
	var delay := 0.0
	var dur := 1.7
	var phase := 0.0
	var t := 0.0
	var gone := false
	var pop := -1.0          # >= 0 while the catch burst plays
	var _pos := Vector2.ZERO

	func _init() -> void:
		size = Vector2(W, H)
		pivot_offset = Vector2(W / 2, 0)
		mouse_filter = Control.MOUSE_FILTER_STOP

	func _has_point(p: Vector2) -> bool:
		# Generous: the whole parachute and a bit around it.
		return Rect2(Vector2(-14, -10), size + Vector2(28, 20)).has_point(p)

	func _gui_input(e: InputEvent) -> void:
		var press: bool = (e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT) or (e is InputEventScreenTouch and e.pressed)
		if press and not gone and t > delay:
			accept_event()
			_land(true)

	func _process(delta: float) -> void:
		if pop >= 0.0:
			pop += delta
			queue_redraw()
			if pop > 0.45:
				queue_free()
			return
		t += delta
		_place()
		if t >= delay + dur and not gone:
			_land(false)

	func _place() -> void:
		var u := clampf((t - delay) / dur, 0.0, 1.0)
		var e := u * u * (3.0 - 2.0 * u) * 0.35 + u * 0.65
		var k := shower.k
		var to := shower.target - Vector2(W / 2, H * 0.78) * k
		var from := start - Vector2(W / 2, 0) * k
		var sway := sin((t - delay) * 3.1 + phase) * 26.0 * k * (1.0 - u)
		_pos = from.lerp(to, e) + Vector2(sway, 0)
		global_position = _pos
		rotation = sin((t - delay) * 3.1 + phase + 0.6) * 0.16 * (1.0 - u)
		modulate.a = clampf((t - delay) / 0.2, 0.0, 1.0)
		var near := clampf((u - 0.85) / 0.15, 0.0, 1.0)
		scale = Vector2(k, k) * (1.0 - 0.45 * near)
		visible = t >= delay

	func _land(was_caught: bool) -> void:
		if gone:
			return
		gone = true
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		if was_caught:
			Sfx.play("pop", 1.15 + index * 0.06, -4.0)
			Sfx.buzz(10, 0.3)
			pop = 0.0
			rotation = 0.0
		else:
			Sfx.play("tick", 1.0 + index * 0.08, -10.0)
			queue_free()
		shower._chute_gone(self, was_caught)

	func _draw() -> void:
		var c := Vector2(W / 2, 0)
		if pop >= 0.0:
			# Burst: a ring and the amount floating up.
			var u := pop / 0.45
			draw_arc(Vector2(W / 2, H * 0.72), 24.0 + 40.0 * u, 0.0, TAU, 32, Color(color, 1.0 - u), 5.0, true)
			for i in 8:
				var a := i * TAU / 8.0
				draw_circle(Vector2(W / 2, H * 0.72) + Vector2.from_angle(a) * (30.0 + 46.0 * u), 5.0 * (1.0 - u), Color("#FFD24A", 1.0 - u))
			var font := get_theme_default_font()
			var txt := _label()
			var ts := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 30)
			draw_string_outline(font, Vector2(W / 2 - ts.x / 2, H * 0.6 - 40.0 * u), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 30, 6, Color(1, 1, 1, 1.0 - u))
			draw_string(font, Vector2(W / 2 - ts.x / 2, H * 0.6 - 40.0 * u), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 30, Color(Color("#22A06B"), 1.0 - u))
			return
		# Canopy: a dome with lighter stripes.
		var r := W * 0.46
		var cc := c + Vector2(0, r * 0.9)
		var dome := PackedVector2Array()
		for i in 25:
			var a := PI + PI * i / 24.0
			dome.append(cc + Vector2(cos(a) * r, sin(a) * r * 0.8))
		for i in 4:
			var x := r - i * (2.0 * r / 4.0)
			dome.append(cc + Vector2(x - r / 4.0, r * 0.06 * (1.0 - 2.0 * (i % 2))))
		dome.append(cc + Vector2(-r, 0))
		draw_colored_polygon(dome, color)
		for i: int in [1, 3]:
			var a0: float = PI + PI * i / 5.0
			var a1: float = PI + PI * (i + 1) / 5.0
			var st := PackedVector2Array([cc])
			for j in 7:
				var a := lerpf(a0, a1, j / 6.0)
				st.append(cc + Vector2(cos(a) * r, sin(a) * r * 0.8))
			draw_colored_polygon(st, Color(1, 1, 1, 0.28))
		# Lines down to the badge.
		var b := Vector2(W / 2, H * 0.74)
		var br := 21.0
		var ln := Color(0.17, 0.18, 0.26, 0.45)
		draw_line(cc + Vector2(-r * 0.92, 2), b + Vector2(-br * 0.7, -br * 0.6), ln, 2.0, true)
		draw_line(cc + Vector2(r * 0.92, 2), b + Vector2(br * 0.7, -br * 0.6), ln, 2.0, true)
		draw_line(cc + Vector2(0, 2), b + Vector2(0, -br), ln, 2.0, true)
		# Badge: white with a green ring and what it holds.
		draw_circle(b, br + 3.0, Color("#22A06B"))
		draw_circle(b, br, Color.WHITE)
		if str(amount) == "hint":
			UiKit.draw_icon(self, "hint", b, br * 0.7, Color("#22A06B"))
		else:
			var font := get_theme_default_font()
			var txt := str(amount)
			var fs := 22 if txt.length() < 3 else 17
			var ts := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
			draw_string(font, b + Vector2(-ts.x / 2, fs * 0.36), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color("#22A06B"))

	func _label() -> String:
		return "+" + str(amount) if str(amount) != "hint" else "+1"
