class_name UiKit
extends RefCounted
## Small vector widgets shared by every screen: the coin, menu icons, the
## Arrow Bloom logo and the arrows-left pill. Everything is drawn in code so
## it stays sharp at any size and follows the theme.

const CORAL := Color("#FF7A3D")
const GREEN := Color("#22A06B")
const GOLD := Color("#E9B10A")
const PURPLE := Color("#8B5CF6")
const SKY := Color("#0EA5E9")
const ARMED := Color("#F0563C")


## The game's coin: a gold disc with a rim, an embossed arrow and a shine.
class CoinIcon extends Control:
	var spin := 0.0   # > 0 while a pickup animation plays

	func _init(px := 40.0) -> void:
		custom_minimum_size = Vector2(px, px)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func pop() -> void:
		spin = 1.0

	func _process(delta: float) -> void:
		if spin > 0.0:
			spin = maxf(0.0, spin - delta * 2.5)
			queue_redraw()

	func _draw() -> void:
		UiKit.draw_coin(self, size / 2, minf(size.x, size.y) * 0.46, spin)


## Every filled polygon goes through here. The engine prints an error and
## draws nothing for a polygon it can't triangulate (a zero size in the first
## frame of a pop-in, a squashed flip, NaN); skip those quietly instead.
static func poly(ci: CanvasItem, pts: PackedVector2Array, col: Color, uvs := PackedVector2Array(), tex: Texture2D = null) -> void:
	var n := pts.size()
	if n < 3:
		return
	var area := 0.0
	for i in n:
		var p := pts[i]
		var q := pts[(i + 1) % n]
		if not (is_finite(p.x) and is_finite(p.y)):
			return
		area += p.x * q.y - q.x * p.y
	if absf(area) < 0.02 or Geometry2D.triangulate_polygon(pts).is_empty():
		return
	ci.draw_colored_polygon(pts, col, uvs, tex)


static func draw_coin(ci: CanvasItem, c: Vector2, r: float, spin := 0.0) -> void:
	if not (r >= 0.5):   # nothing to draw (also NaN); a zero size makes degenerate polygons
		return
	# A quick flip: squash horizontally while spinning.
	var sx := absf(cos(spin * PI * 2.0)) if spin > 0.0 else 1.0
	sx = maxf(sx, 0.15)
	ci.draw_set_transform(c, 0.0, Vector2(sx, 1.0))
	ci.draw_circle(Vector2(0, r * 0.08), r, Color("#B7791F"))          # edge / shadow
	ci.draw_circle(Vector2.ZERO, r, Color("#F2B705"))                 # rim
	ci.draw_circle(Vector2.ZERO, r * 0.78, Color("#FFD24A"))          # face
	ci.draw_arc(Vector2.ZERO, r * 0.78, 0, TAU, 32, Color("#D99A00"), maxf(1.0, r * 0.08), true)
	# Embossed arrow pointing up-right.
	var a := Color("#D08A00")
	var s := r * 0.42
	ci.draw_line(Vector2(-s * 0.7, s * 0.7), Vector2(s * 0.45, -s * 0.45), a, maxf(1.5, r * 0.16), true)
	UiKit.poly(ci, PackedVector2Array([Vector2(s * 0.8, -s * 0.8), Vector2(s * 0.05, -s * 0.7), Vector2(s * 0.7, -s * 0.05)]), a)
	# Shine.
	ci.draw_arc(Vector2.ZERO, r * 0.62, PI * 1.05, PI * 1.45, 10, Color(1, 1, 1, 0.75), maxf(1.0, r * 0.1), true)
	ci.draw_set_transform(Vector2.ZERO)


## Simple line icons for buttons and shop items.
## A one-line label that shrinks its font so the text always fits its width
## (button captions on narrow columns, longer translations, Larger text).
class FitLabel extends Label:
	var min_size := 12
	var _max := -1

	func _init() -> void:
		clip_text = true   # no minimum width: the font shrinks instead

	func _notification(what: int) -> void:
		if what == NOTIFICATION_RESIZED or what == NOTIFICATION_DRAW:
			fit()

	func fit() -> void:
		if size.x <= 0 or text == "":
			return
		if _max < 0:
			_max = get_theme_font_size("font_size")
		var f := get_theme_font("font")
		var fs := _max
		while fs > min_size and f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > size.x - 6.0:
			fs -= 1
		if fs != get_theme_font_size("font_size"):
			add_theme_font_size_override("font_size", fs)


class Icon extends Control:
	var kind := "map"
	var color := Color.WHITE
	var t := 0.0

	func _init(k := "map", col := Color.WHITE, px := 44.0) -> void:
		kind = k
		color = col
		custom_minimum_size = Vector2(px, px)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _process(delta: float) -> void:
		if kind in ["flame", "gift"]:
			t += delta
			queue_redraw()

	func _draw() -> void:
		UiKit.draw_icon(self, kind, size / 2, minf(size.x, size.y) * 0.5, color, t)


## Centres a fixed-size child (an icon on a button) so it also sits right in right-to-left layouts.
static func center_in_parent(c: Control) -> void:
	var s := Vector2(maxf(c.size.x, c.custom_minimum_size.x), maxf(c.size.y, c.custom_minimum_size.y))
	c.set_anchors_preset(Control.PRESET_CENTER)
	c.offset_left = -s.x / 2.0
	c.offset_right = s.x / 2.0
	c.offset_top = -s.y / 2.0
	c.offset_bottom = s.y / 2.0


static func draw_icon(ci: CanvasItem, kind: String, c: Vector2, r: float, col: Color, t := 0.0) -> void:
	if not (r >= 0.5):   # nothing to draw (also NaN); a zero size makes degenerate polygons
		return
	var w := maxf(2.0, r * 0.16)
	match kind:
		"coin":
			draw_coin(ci, c, r * 0.9)
		"mail":
			# An envelope.
			var env := Rect2(c + Vector2(-r * 0.8, -r * 0.55), Vector2(r * 1.6, r * 1.1))
			ci.draw_rect(env, col)
			var ink := Color(0, 0, 0, 0.35)
			ci.draw_polyline(PackedVector2Array([env.position, c + Vector2(0, r * 0.12), env.position + Vector2(env.size.x, 0)]), ink, w, true)
		"globe":
			# A globe: rim, equator, two latitudes and a meridian.
			ci.draw_arc(c, r * 0.8, 0, TAU, 40, col, w, true)
			ci.draw_line(c + Vector2(-r * 0.8, 0), c + Vector2(r * 0.8, 0), col, w * 0.8, true)
			for yy in [-0.42, 0.42]:
				var hx := r * 0.8 * sqrt(1.0 - yy * yy / 0.64)
				ci.draw_line(c + Vector2(-hx, r * yy), c + Vector2(hx, r * yy), col, w * 0.7, true)
			var mer := PackedVector2Array()
			for i in 25:
				var a := -PI / 2 + PI * 2.0 * i / 24.0
				mer.append(c + Vector2(cos(a) * r * 0.36, sin(a) * r * 0.8))
			ci.draw_polyline(mer, col, w * 0.8, true)
		"map":
			# A winding path with a pin.
			var pts := PackedVector2Array([c + Vector2(-r * 0.7, r * 0.75), c + Vector2(-r * 0.1, r * 0.35), c + Vector2(-r * 0.55, -r * 0.05), c + Vector2(r * 0.2, -r * 0.35)])
			ci.draw_polyline(pts, col, w, true)
			for p in pts:
				ci.draw_circle(p, w * 0.5, col)
			var pin := c + Vector2(r * 0.42, -r * 0.5)
			ci.draw_circle(pin, r * 0.3, col)
			UiKit.poly(ci, PackedVector2Array([pin + Vector2(-r * 0.26, r * 0.12), pin + Vector2(r * 0.26, r * 0.12), pin + Vector2(0, r * 0.6)]), col)
			ci.draw_circle(pin, r * 0.12, Color(0, 0, 0, 0.35))
		"shop":
			# A shopping bag.
			var body := Rect2(c + Vector2(-r * 0.62, -r * 0.3), Vector2(r * 1.24, r * 1.0))
			ci.draw_rect(body, col)
			ci.draw_arc(c + Vector2(0, -r * 0.3), r * 0.36, PI, TAU, 14, col, w, true)
			ci.draw_circle(c + Vector2(0, r * 0.2), r * 0.16, Color(0, 0, 0, 0.3))
		"album":
			# Two stacked picture cards.
			ci.draw_rect(Rect2(c + Vector2(-r * 0.5, -r * 0.75), Vector2(r * 1.2, r * 1.2)), Color(col, 0.55))
			ci.draw_rect(Rect2(c + Vector2(-r * 0.75, -r * 0.45), Vector2(r * 1.2, r * 1.2)), col)
			UiKit.poly(ci, PackedVector2Array([c + Vector2(-r * 0.6, r * 0.6), c + Vector2(-r * 0.2, r * 0.05), c + Vector2(r * 0.25, r * 0.6)]), Color(0, 0, 0, 0.3))
			ci.draw_circle(c + Vector2(r * 0.1, -r * 0.15), r * 0.13, Color(0, 0, 0, 0.3))
		"more":
			for k in 3:
				ci.draw_circle(c + Vector2((k - 1) * r * 0.62, 0), r * 0.2, col)
		"gear":
			for k in 8:
				var a := k * TAU / 8.0
				ci.draw_line(c + Vector2(cos(a), sin(a)) * r * 0.45, c + Vector2(cos(a), sin(a)) * r * 0.85, col, r * 0.28)
			ci.draw_circle(c, r * 0.58, col)
			ci.draw_circle(c, r * 0.24, Color(0, 0, 0, 0.35))
		"sound", "mute":
			# Speaker body and cone.
			ci.draw_rect(Rect2(c + Vector2(-r * 0.8, -r * 0.28), Vector2(r * 0.4, r * 0.56)), col)
			UiKit.poly(ci, PackedVector2Array([c + Vector2(-r * 0.45, -r * 0.28), c + Vector2(r * 0.05, -r * 0.7), c + Vector2(r * 0.05, r * 0.7), c + Vector2(-r * 0.45, r * 0.28)]), col)
			if kind == "sound":
				ci.draw_arc(c + Vector2(r * 0.1, 0), r * 0.38, -PI / 3.5, PI / 3.5, 10, col, w, true)
				ci.draw_arc(c + Vector2(r * 0.1, 0), r * 0.68, -PI / 3.5, PI / 3.5, 12, col, w, true)
			else:
				ci.draw_line(c + Vector2(r * 0.3, -r * 0.3), c + Vector2(r * 0.85, r * 0.3), col, w * 1.1)
				ci.draw_line(c + Vector2(r * 0.3, r * 0.3), c + Vector2(r * 0.85, -r * 0.3), col, w * 1.1)
		"pause":
			ci.draw_rect(Rect2(c + Vector2(-r * 0.45, -r * 0.55), Vector2(r * 0.3, r * 1.1)), col)
			ci.draw_rect(Rect2(c + Vector2(r * 0.15, -r * 0.55), Vector2(r * 0.3, r * 1.1)), col)
		"home":
			UiKit.poly(ci, PackedVector2Array([c + Vector2(0, -r * 0.75), c + Vector2(r * 0.8, 0), c + Vector2(-r * 0.8, 0)]), col)
			ci.draw_rect(Rect2(c + Vector2(-r * 0.55, -r * 0.05), Vector2(r * 1.1, r * 0.75)), col)
		"lock":
			var lr := r * 0.55
			ci.draw_rect(Rect2(c + Vector2(-lr, -lr * 0.2), Vector2(lr * 2, lr * 1.5)), col)
			ci.draw_arc(c + Vector2(0, -lr * 0.2), lr * 0.62, PI, TAU, 14, col, lr * 0.3, true)
		"flame":
			var k := 1.0 + 0.06 * sin(t * 9.0)
			var outer := PackedVector2Array()
			for i in 24:
				var a := i * TAU / 24.0
				var rr := r * 0.62
				var p := Vector2(sin(a) * rr, cos(a) * rr * 0.9)
				if p.y < 0:
					p.y *= 1.6 * k
					p.x *= 1.0 - (-p.y / (r * 1.4)) * 0.6
				outer.append(c + p + Vector2(0, r * 0.25))
			UiKit.poly(ci, outer, Color("#FF7A3D"))
			ci.draw_circle(c + Vector2(0, r * 0.42), r * 0.3, Color("#FFD24A"))
		"star":
			draw_star(ci, c, r * 0.9, col)
		"hint":
			# Light bulb.
			ci.draw_circle(c + Vector2(0, -r * 0.15), r * 0.55, col)
			ci.draw_rect(Rect2(c + Vector2(-r * 0.26, r * 0.32), Vector2(r * 0.52, r * 0.42)), col)
			ci.draw_line(c + Vector2(-r * 0.26, r * 0.52), c + Vector2(r * 0.26, r * 0.52), Color(0, 0, 0, 0.3), w * 0.6)
		"magnet":
			ci.draw_arc(c + Vector2(0, -r * 0.05), r * 0.5, 0, PI, 16, col, r * 0.34)
			ci.draw_rect(Rect2(c + Vector2(-r * 0.67, -r * 0.65), Vector2(r * 0.34, r * 0.6)), col)
			ci.draw_rect(Rect2(c + Vector2(r * 0.33, -r * 0.65), Vector2(r * 0.34, r * 0.6)), col)
			ci.draw_rect(Rect2(c + Vector2(-r * 0.67, -r * 0.8), Vector2(r * 0.34, r * 0.22)), Color.WHITE)
			ci.draw_rect(Rect2(c + Vector2(r * 0.33, -r * 0.8), Vector2(r * 0.34, r * 0.22)), Color.WHITE)
		"slide":
			# An arrow gliding right, with speed lines behind it, up to a wall.
			ci.draw_line(c + Vector2(-r * 0.35, 0), c + Vector2(r * 0.3, 0), col, r * 0.26)
			UiKit.poly(ci, PackedVector2Array([c + Vector2(r * 0.62, 0), c + Vector2(r * 0.22, -r * 0.34), c + Vector2(r * 0.22, r * 0.34)]), col)
			for k in 3:
				var y := (k - 1) * r * 0.32
				ci.draw_line(c + Vector2(-r * 0.95, y), c + Vector2(-r * (0.55 if k == 1 else 0.65), y), Color(col, 0.75), r * 0.12)
			ci.draw_line(c + Vector2(r * 0.82, -r * 0.6), c + Vector2(r * 0.82, r * 0.6), col, r * 0.16)
		"xray":
			# An eye.
			var pts := PackedVector2Array()
			for i in 21:
				var u := i / 20.0
				pts.append(c + Vector2(lerpf(-r * 0.85, r * 0.85, u), -sin(u * PI) * r * 0.5))
			for i in range(19, 0, -1):
				var u := i / 20.0
				pts.append(c + Vector2(lerpf(-r * 0.85, r * 0.85, u), sin(u * PI) * r * 0.5))
			UiKit.poly(ci, pts, col)
			ci.draw_circle(c, r * 0.3, Color.WHITE)
			ci.draw_circle(c, r * 0.15, col.darkened(0.4))
		"freeze":
			for k in 3:
				var a := k * PI / 3.0
				var d := Vector2(cos(a), sin(a)) * r * 0.8
				ci.draw_line(c - d, c + d, col, w)
			ci.draw_circle(c, r * 0.18, col)
		"palette":
			ci.draw_circle(c, r * 0.8, col)
			var dots := [Color("#FF7A3D"), Color("#22A06B"), Color("#2F80ED"), Color("#E9B10A")]
			for k in 4:
				var a := -PI * 0.9 + k * PI * 0.42
				ci.draw_circle(c + Vector2(cos(a), sin(a)) * r * 0.45, r * 0.15, dots[k])
			ci.draw_circle(c + Vector2(r * 0.3, r * 0.35), r * 0.17, Color(0, 0, 0, 0.25))
		"noads":
			ci.draw_arc(c, r * 0.7, 0, TAU, 28, col, w * 1.2, true)
			ci.draw_line(c + Vector2(-r * 0.5, r * 0.5), c + Vector2(r * 0.5, -r * 0.5), col, w * 1.2)
		"gift":
			var bob := sin(t * 4.0) * r * 0.05
			var g := c + Vector2(0, bob)
			ci.draw_rect(Rect2(g + Vector2(-r * 0.7, -r * 0.2), Vector2(r * 1.4, r * 0.95)), col)
			ci.draw_rect(Rect2(g + Vector2(-r * 0.8, -r * 0.45), Vector2(r * 1.6, r * 0.3)), col.darkened(0.15))
			ci.draw_rect(Rect2(g + Vector2(-r * 0.12, -r * 0.45), Vector2(r * 0.24, r * 1.2)), Color("#FFD24A"))
			ci.draw_circle(g + Vector2(-r * 0.25, -r * 0.6), r * 0.2, Color("#FFD24A"))
			ci.draw_circle(g + Vector2(r * 0.25, -r * 0.6), r * 0.2, Color("#FFD24A"))
		"zen":
			# A leaf / lotus.
			for k in 3:
				var a := -PI / 2 + (k - 1) * 0.7
				var tip := c + Vector2(cos(a), sin(a)) * r * 0.85 + Vector2(0, r * 0.35)
				var base := c + Vector2(0, r * 0.45)
				var perp := (tip - base).orthogonal().normalized() * r * 0.25
				UiKit.poly(ci, PackedVector2Array([base, (base + tip) / 2 + perp, tip, (base + tip) / 2 - perp]), col)
		"play":
			UiKit.poly(ci, PackedVector2Array([c + Vector2(-r * 0.4, -r * 0.6), c + Vector2(r * 0.6, 0), c + Vector2(-r * 0.4, r * 0.6)]), col)
		"daily":
			ci.draw_rect(Rect2(c + Vector2(-r * 0.7, -r * 0.55), Vector2(r * 1.4, r * 1.25)), col)
			ci.draw_rect(Rect2(c + Vector2(-r * 0.7, -r * 0.55), Vector2(r * 1.4, r * 0.35)), col.darkened(0.25))
			ci.draw_line(c + Vector2(-r * 0.35, -r * 0.75), c + Vector2(-r * 0.35, -r * 0.4), col, w)
			ci.draw_line(c + Vector2(r * 0.35, -r * 0.75), c + Vector2(r * 0.35, -r * 0.4), col, w)
			ci.draw_circle(c + Vector2(0, r * 0.25), r * 0.18, Color(0, 0, 0, 0.3))
		"challenge":
			# Two crossed arrows.
			for s in [-1.0, 1.0]:
				var a := c + Vector2(-r * 0.7 * s, r * 0.7)
				var b := c + Vector2(r * 0.55 * s, -r * 0.55)
				ci.draw_line(a, b, col, w)
				var d := (b - a).normalized()
				var p := d.orthogonal()
				UiKit.poly(ci, PackedVector2Array([b + d * r * 0.25, b - d * r * 0.1 + p * r * 0.22, b - d * r * 0.1 - p * r * 0.22]), col)
		"stats":
			for k in 3:
				var hgt := r * (0.6 + k * 0.4)
				ci.draw_rect(Rect2(c + Vector2(-r * 0.75 + k * r * 0.55, r * 0.7 - hgt), Vector2(r * 0.38, hgt)), col)
		"school":
			# Graduation cap: training.
			UiKit.poly(ci, PackedVector2Array([c + Vector2(0, -r * 0.6), c + Vector2(r * 0.9, -r * 0.2), c + Vector2(0, r * 0.2), c + Vector2(-r * 0.9, -r * 0.2)]), col)
			ci.draw_rect(Rect2(c + Vector2(-r * 0.45, -r * 0.05), Vector2(r * 0.9, r * 0.5)), col)
			ci.draw_line(c + Vector2(r * 0.7, -r * 0.2), c + Vector2(r * 0.7, r * 0.5), col, w * 0.7)
		"friends":
			# Two people side by side: online play.
			for s in [[-0.38, 0.55], [0.38, 1.0]]:
				var hc := c + Vector2(r * s[0], -r * 0.38)
				var cc := Color(col, s[1])
				ci.draw_circle(hc, r * 0.26, cc)
				UiKit.poly(ci, PackedVector2Array([
					hc + Vector2(-r * 0.45, r * 1.05), hc + Vector2(-r * 0.36, r * 0.48), hc + Vector2(0, r * 0.34),
					hc + Vector2(r * 0.36, r * 0.48), hc + Vector2(r * 0.45, r * 1.05)]), cc)
		"bot":
			# A friendly robot head.
			ci.draw_rect(Rect2(c + Vector2(-r * 0.62, -r * 0.4), Vector2(r * 1.24, r * 1.0)), col)
			ci.draw_line(c + Vector2(0, -r * 0.4), c + Vector2(0, -r * 0.72), col, w)
			ci.draw_circle(c + Vector2(0, -r * 0.78), r * 0.13, col)
			ci.draw_circle(c + Vector2(-r * 0.27, r * 0.02), r * 0.14, Color(0, 0, 0, 0.45))
			ci.draw_circle(c + Vector2(r * 0.27, r * 0.02), r * 0.14, Color(0, 0, 0, 0.45))
			ci.draw_rect(Rect2(c + Vector2(-r * 0.28, r * 0.32), Vector2(r * 0.56, r * 0.1)), Color(0, 0, 0, 0.45))
		"trophy":
			UiKit.poly(ci, PackedVector2Array([c + Vector2(-r * 0.55, -r * 0.7), c + Vector2(r * 0.55, -r * 0.7),
				c + Vector2(r * 0.4, -r * 0.05), c + Vector2(0, r * 0.2), c + Vector2(-r * 0.4, -r * 0.05)]), col)
			ci.draw_arc(c + Vector2(-r * 0.55, -r * 0.4), r * 0.25, PI * 0.5, PI * 1.5, 10, col, w, true)
			ci.draw_arc(c + Vector2(r * 0.55, -r * 0.4), r * 0.25, -PI * 0.5, PI * 0.5, 10, col, w, true)
			ci.draw_rect(Rect2(c + Vector2(-r * 0.1, r * 0.15), Vector2(r * 0.2, r * 0.35)), col)
			ci.draw_rect(Rect2(c + Vector2(-r * 0.45, r * 0.5), Vector2(r * 0.9, r * 0.22)), col)
		"again":
			# Circular arrow: rematch.
			ci.draw_arc(c, r * 0.6, -PI * 0.35, PI * 1.45, 24, col, w * 1.2, true)
			var e := c + Vector2(cos(-PI * 0.35), sin(-PI * 0.35)) * r * 0.6
			UiKit.poly(ci, PackedVector2Array([e + Vector2(-r * 0.32, -r * 0.12), e + Vector2(r * 0.22, -r * 0.3), e + Vector2(r * 0.12, r * 0.28)]), col)
		"close":
			ci.draw_line(c + Vector2(-r * 0.5, -r * 0.5), c + Vector2(r * 0.5, r * 0.5), col, w * 1.3)
			ci.draw_line(c + Vector2(r * 0.5, -r * 0.5), c + Vector2(-r * 0.5, r * 0.5), col, w * 1.3)
		"custom":
			# Three sliders: free run settings.
			for k in 3:
				var y := c.y + (k - 1) * r * 0.62
				ci.draw_line(Vector2(c.x - r * 0.8, y), Vector2(c.x + r * 0.8, y), col, w)
				var kx: float = c.x + [-0.35, 0.4, -0.05][k] * r
				ci.draw_circle(Vector2(kx, y), r * 0.2, col)
		"infinite":
			var pts := PackedVector2Array()
			for i in 41:
				var a := i * TAU / 40.0
				var den := 1.0 + sin(a) * sin(a)
				pts.append(c + Vector2(cos(a) / den, sin(a) * cos(a) / den) * r * 0.95)
			ci.draw_polyline(pts, col, w * 1.2, true)
		"flag":
			# Finite: a finish flag.
			ci.draw_line(c + Vector2(-r * 0.55, -r * 0.8), c + Vector2(-r * 0.55, r * 0.85), col, w)
			UiKit.poly(ci, PackedVector2Array([c + Vector2(-r * 0.5, -r * 0.78), c + Vector2(r * 0.75, -r * 0.45), c + Vector2(-r * 0.5, -r * 0.1)]), col)
		"plus":
			ci.draw_line(c + Vector2(-r * 0.6, 0), c + Vector2(r * 0.6, 0), col, w * 1.3)
			ci.draw_line(c + Vector2(0, -r * 0.6), c + Vector2(0, r * 0.6), col, w * 1.3)
		"minus":
			ci.draw_line(c + Vector2(-r * 0.6, 0), c + Vector2(r * 0.6, 0), col, w * 1.3)
		"grid":
			var g := r * 0.75
			ci.draw_rect(Rect2(c - Vector2(g, g), Vector2(g, g) * 2), col, false, w)
			for k in [-1.0, 1.0]:
				ci.draw_line(c + Vector2(k * g / 3.0, -g), c + Vector2(k * g / 3.0, g), col, w * 0.7)
				ci.draw_line(c + Vector2(-g, k * g / 3.0), c + Vector2(g, k * g / 3.0), col, w * 0.7)
		"width", "height":
			var dv := Vector2(1, 0) if kind == "width" else Vector2(0, 1)
			var a := c - dv * r * 0.8
			var b := c + dv * r * 0.8
			ci.draw_line(a, b, col, w)
			var pv := dv.orthogonal()
			for e in [[a, -dv], [b, dv]]:
				var tip: Vector2 = e[0]
				var fd: Vector2 = e[1]
				UiKit.poly(ci, PackedVector2Array([tip + fd * r * 0.15, tip - fd * r * 0.3 + pv * r * 0.3, tip - fd * r * 0.3 - pv * r * 0.3]), col)
		"arrow", "length":
			# A bent arrow, like the pieces on the board.
			var pts := PackedVector2Array([c + Vector2(-r * 0.7, r * 0.6), c + Vector2(-r * 0.7, -r * 0.1), c + Vector2(r * 0.35, -r * 0.1)])
			ci.draw_polyline(pts, col, w * 1.2, true)
			UiKit.poly(ci, PackedVector2Array([c + Vector2(r * 0.8, -r * 0.1), c + Vector2(r * 0.3, -r * 0.45), c + Vector2(r * 0.3, r * 0.25)]), col)
			if kind == "length":
				ci.draw_line(c + Vector2(-r * 0.7, r * 0.85), c + Vector2(r * 0.8, r * 0.85), Color(col, 0.6), w * 0.6)
		"twoway":
			ci.draw_line(c + Vector2(-r * 0.4, 0), c + Vector2(r * 0.4, 0), col, w * 1.2)
			for s in [-1.0, 1.0]:
				UiKit.poly(ci, PackedVector2Array([c + Vector2(s * r * 0.85, 0), c + Vector2(s * r * 0.35, -r * 0.4), c + Vector2(s * r * 0.35, r * 0.4)]), col)
		"chain":
			for s in [-1.0, 1.0]:
				ci.draw_arc(c + Vector2(s * r * 0.3, 0), r * 0.38, 0, TAU, 20, col, w, true)
		"heart":
			ci.draw_circle(c + Vector2(-r * 0.32, -r * 0.18), r * 0.38, col)
			ci.draw_circle(c + Vector2(r * 0.32, -r * 0.18), r * 0.38, col)
			UiKit.poly(ci, PackedVector2Array([c + Vector2(-r * 0.68, -r * 0.05), c + Vector2(r * 0.68, -r * 0.05), c + Vector2(0, r * 0.75)]), col)
		"dice":
			ci.draw_rect(Rect2(c - Vector2(r * 0.7, r * 0.7), Vector2(r * 1.4, r * 1.4)), col)
			for p in [Vector2(-0.35, -0.35), Vector2(0, 0), Vector2(0.35, 0.35)]:
				ci.draw_circle(c + p * r, r * 0.13, Color(0, 0, 0, 0.4))
		"restart":
			ci.draw_arc(c, r * 0.6, -PI * 0.35, PI * 1.45, 24, col, w * 1.1, true)
			var tip := c + Vector2(cos(-PI * 0.35), sin(-PI * 0.35)) * r * 0.6
			UiKit.poly(ci, PackedVector2Array([tip + Vector2(r * 0.3, -r * 0.05), tip + Vector2(-r * 0.15, -r * 0.35), tip + Vector2(-r * 0.05, r * 0.25)]), col)
		"erase":
			ci.draw_line(c + Vector2(-r * 0.55, -r * 0.55), c + Vector2(r * 0.55, r * 0.55), col, w * 1.3)
			ci.draw_line(c + Vector2(r * 0.55, -r * 0.55), c + Vector2(-r * 0.55, r * 0.55), col, w * 1.3)
		"undo":
			ci.draw_arc(c + Vector2(r * 0.1, r * 0.1), r * 0.5, -PI * 0.5, PI * 0.6, 18, col, w * 1.1, true)
			ci.draw_line(c + Vector2(r * 0.1, -r * 0.4), c + Vector2(-r * 0.45, -r * 0.4), col, w * 1.1)
			UiKit.poly(ci, PackedVector2Array([c + Vector2(-r * 0.75, -r * 0.4), c + Vector2(-r * 0.35, -r * 0.72), c + Vector2(-r * 0.35, -r * 0.08)]), col)
		"share":
			var nodes := [c + Vector2(r * 0.5, -r * 0.55), c + Vector2(-r * 0.5, 0), c + Vector2(r * 0.5, r * 0.55)]
			ci.draw_line(nodes[0], nodes[1], col, w)
			ci.draw_line(nodes[1], nodes[2], col, w)
			for n in nodes:
				ci.draw_circle(n, r * 0.24, col)
		"pencil":
			var a := c + Vector2(r * 0.6, -r * 0.6)
			var b := c + Vector2(-r * 0.45, r * 0.45)
			ci.draw_line(a, b, col, r * 0.36)
			UiKit.poly(ci, PackedVector2Array([b + Vector2(-r * 0.18, -r * 0.18), b + Vector2(r * 0.18, r * 0.18), c + Vector2(-r * 0.75, r * 0.75)]), col)
		"inbox":
			ci.draw_rect(Rect2(c + Vector2(-r * 0.75, -r * 0.1), Vector2(r * 1.5, r * 0.8)), col)
			ci.draw_line(c + Vector2(0, -r * 0.8), c + Vector2(0, r * 0.15), col, w * 1.1)
			UiKit.poly(ci, PackedVector2Array([c + Vector2(0, r * 0.35), c + Vector2(-r * 0.32, 0), c + Vector2(r * 0.32, 0)]), col)
		"fit":
			# Four corner brackets: "fit the whole board".
			var q := r * 0.7
			var L := r * 0.38
			for sx in [-1.0, 1.0]:
				for sy in [-1.0, 1.0]:
					var k := c + Vector2(sx * q, sy * q)
					ci.draw_line(k, k - Vector2(sx * L, 0), col, w * 1.1)
					ci.draw_line(k, k - Vector2(0, sy * L), col, w * 1.1)
		"target":
			ci.draw_arc(c, r * 0.75, 0, TAU, 28, col, w, true)
			ci.draw_arc(c, r * 0.42, 0, TAU, 20, col, w, true)
			ci.draw_circle(c, r * 0.14, col)
		"feedback":
			# Speech bubble with three dots.
			var body := Rect2(c + Vector2(-r * 0.78, -r * 0.62), Vector2(r * 1.56, r * 1.05))
			var sb := StyleBoxFlat.new()
			sb.bg_color = col
			sb.set_corner_radius_all(int(r * 0.32))
			ci.draw_style_box(sb, body)
			UiKit.poly(ci, PackedVector2Array([c + Vector2(-r * 0.45, r * 0.38), c + Vector2(-r * 0.05, r * 0.38), c + Vector2(-r * 0.55, r * 0.8)]), col)
			for i in 3:
				ci.draw_circle(c + Vector2((i - 1) * r * 0.42, -r * 0.1), r * 0.12, Color(0, 0, 0, 0.35))
		"install":
			# Arrow down into a tray: "add to home screen".
			ci.draw_line(c + Vector2(0, -r * 0.8), c + Vector2(0, r * 0.1), col, w * 1.2)
			UiKit.poly(ci, PackedVector2Array([c + Vector2(0, r * 0.38), c + Vector2(-r * 0.38, -r * 0.02), c + Vector2(r * 0.38, -r * 0.02)]), col)
			ci.draw_polyline(PackedVector2Array([c + Vector2(-r * 0.75, r * 0.2), c + Vector2(-r * 0.75, r * 0.72), c + Vector2(r * 0.75, r * 0.72), c + Vector2(r * 0.75, r * 0.2)]), col, w * 1.1, true)
		"sparkle":
			# A four-point star with a small one beside it: "what's new".
			for s in [[c + Vector2(-r * 0.12, r * 0.08), r * 0.72], [c + Vector2(r * 0.55, -r * 0.5), r * 0.32]]:
				var p: Vector2 = s[0]
				var k: float = s[1]
				UiKit.poly(ci, PackedVector2Array([p + Vector2(0, -k), p + Vector2(k * 0.22, -k * 0.22), p + Vector2(k, 0), p + Vector2(k * 0.22, k * 0.22),
					p + Vector2(0, k), p + Vector2(-k * 0.22, k * 0.22), p + Vector2(-k, 0), p + Vector2(-k * 0.22, -k * 0.22)]), col)
		"flower":
			# A bloom: petals round a gold centre (side gardens on the map).
			draw_flower(ci, c, r, col, 5)
		"chest":
			# Treasure chest: lid, body, clasp.
			var cw := r * 0.85
			ci.draw_rect(Rect2(c + Vector2(-cw, -r * 0.05), Vector2(cw * 2, r * 0.75)), col)
			UiKit.poly(ci, PackedVector2Array([c + Vector2(-cw, -r * 0.1), c + Vector2(-cw * 0.8, -r * 0.6), c + Vector2(cw * 0.8, -r * 0.6), c + Vector2(cw, -r * 0.1)]), col.darkened(0.15))
			ci.draw_line(c + Vector2(-cw, -r * 0.08), c + Vector2(cw, -r * 0.08), col.darkened(0.35), w)
			ci.draw_rect(Rect2(c + Vector2(-r * 0.14, -r * 0.2), Vector2(r * 0.28, r * 0.34)), Color("#FFF3C4"))
		"skip":
			# Two chevrons: jump past a level.
			for k in 2:
				var o := Vector2((k - 0.5) * r * 0.62, 0)
				ci.draw_polyline(PackedVector2Array([c + o + Vector2(-r * 0.3, -r * 0.55), c + o + Vector2(r * 0.25, 0), c + o + Vector2(-r * 0.3, r * 0.55)]), col, w * 1.3, true)
		_:
			ci.draw_circle(c, r * 0.5, col)


## A flower of `petals` petals in `col` with a gold centre. open (0..1) grows
## the petals from a bud to a full bloom.
static func draw_flower(ci: CanvasItem, c: Vector2, r: float, col: Color, petals := 5, open := 1.0, spin := 0.0) -> void:
	if not (r >= 0.5):   # nothing to draw (also NaN); a zero size makes degenerate polygons
		return
	var n := maxi(3, petals)
	var pr := r * (0.30 + 0.12 * open) * (5.0 / n if n > 6 else 1.0) + r * 0.06
	for k in n:
		var a := spin + TAU * k / n - PI / 2
		var d := r * (0.25 + 0.3 * open)
		ci.draw_circle(c + Vector2(cos(a), sin(a)) * d, pr, col)
	for k in n:
		var a := spin + TAU * k / n - PI / 2
		var d := r * (0.25 + 0.3 * open)
		ci.draw_circle(c + Vector2(cos(a), sin(a)) * d * 0.9, pr * 0.55, col.lightened(0.22))
	ci.draw_circle(c, r * 0.26, Color("#F2A900"))
	ci.draw_circle(c + Vector2(-r * 0.06, -r * 0.06), r * 0.1, Color("#FFD24A"))


static func draw_star(ci: CanvasItem, c: Vector2, r: float, col: Color) -> void:
	if not (r >= 0.5):   # nothing to draw (also NaN); a zero size makes degenerate polygons
		return
	var pts := PackedVector2Array()
	for k in 10:
		var rr := r if k % 2 == 0 else r * 0.45
		var a := -PI / 2 + k * PI / 5
		pts.append(c + Vector2(cos(a), sin(a)) * rr)
	UiKit.poly(ci, pts, col)


## The Arrow Bloom mark: eight arrows bursting out of a centre like petals.
## t runs 0..1 for the opening animation; idle adds a slow breathing.
class BloomLogo extends Control:
	var t := 1.0
	var idle := true
	var ink := Color("#2B2D42")
	var _clock := 0.0

	func _process(delta: float) -> void:
		_clock += delta
		if idle:
			queue_redraw()

	func _draw() -> void:
		var r := minf(size.x, size.y) * 0.5
		UiKit.draw_bloom(self, size / 2, r, t, ink, _clock if idle else 0.0)


const BLOOM_COLS := ["ink", "#FF7A3D", "#22A06B", "#E9B10A"]


static func draw_bloom(ci: CanvasItem, c: Vector2, r: float, t: float, ink: Color, clock := 0.0) -> void:
	if not (r >= 0.5):   # nothing to draw (also NaN); a zero size makes degenerate polygons
		return
	var breathe := 1.0 + 0.03 * sin(clock * 2.2)
	for i in 8:
		var delay := i * 0.06
		var k := clampf((t - delay) / 0.5, 0.0, 1.0)
		if k <= 0.0:
			continue
		var e := 1.0 + 2.7 * pow(k - 1.0, 3.0) + 1.7 * pow(k - 1.0, 2.0)  # ease-out-back
		var a := -PI / 2 + i * TAU / 8.0 + clock * 0.08
		var d := Vector2(cos(a), sin(a))
		var cs: String = BLOOM_COLS[i % 4]
		var col := ink if cs == "ink" else Color(cs)
		col.a = k
		var inner := r * 0.26 * e
		var outer := r * (0.26 + 0.52 * e) * breathe
		var wdt := r * 0.13
		ci.draw_line(c + d * inner, c + d * outer, col, wdt, true)
		ci.draw_circle(c + d * inner, wdt * 0.5, col)
		var perp := d.orthogonal()
		var tip := c + d * (outer + r * 0.2)
		UiKit.poly(ci, PackedVector2Array([tip, c + d * (outer - r * 0.02) + perp * r * 0.15, c + d * (outer - r * 0.02) - perp * r * 0.15]), col)
	var ck := clampf(t / 0.35, 0.0, 1.0)
	ci.draw_circle(c, r * 0.17 * ck, Color("#FF7A3D"))
	ci.draw_circle(c, r * 0.08 * ck, Color("#FFD24A"))


## Rounded "arrows left" capsule shown in the header, away from the board, so
## it reads as information rather than a wall on the grid.
class ProgressPill extends Control:
	var done := 0
	var total := 1
	var ink := Color("#2B2D42")
	var fill := Color("#22A06B")
	var font: Font
	var fmt := "%d arrow%s left"   # or "won" style, see set_text_fn
	var won_style := false
	var label_override := ""  # shown instead of the count when set (Infinite free run)
	var _shown := 0.0
	var _time := 0.0

	func _process(delta: float) -> void:
		_time += delta
		var target := float(done) / maxf(1.0, total)
		if absf(_shown - target) > 0.001 or target >= 0.8:
			_shown = lerpf(_shown, target, minf(1.0, delta * 10.0))
			queue_redraw()

	func set_progress(d: int, t: int) -> void:
		if t != total or d < done:
			_shown = float(d) / maxf(1.0, t)
		done = d
		total = t
		queue_redraw()

	func _draw() -> void:
		var h := minf(size.y, 44.0)
		var r := Rect2(Vector2(0, (size.y - h) / 2), Vector2(size.x, h))
		var bg := StyleBoxFlat.new()
		bg.bg_color = Color(ink, 0.08)
		bg.set_corner_radius_all(int(h / 2))
		draw_style_box(bg, r)
		if _shown > 0.005:
			var f := StyleBoxFlat.new()
			var col := fill
			if _shown >= 0.8:
				col = col.lerp(Color.WHITE, 0.15 + 0.15 * sin(_time * 7.0))
			f.bg_color = Color(col, 0.55) if not won_style else col
			f.set_corner_radius_all(int(h / 2))
			draw_style_box(f, Rect2(r.position, Vector2(maxf(h, r.size.x * _shown), h)))
		if font:
			var left := total - done
			var txt := tr("%d of %d won") % [done, total] if won_style else tr("Arrows left: %d") % left
			if label_override != "":
				txt = label_override
			var fs := maxi(1, int(h * 0.5))
			var ts := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
			var p := Vector2((size.x - ts.x) / 2, r.position.y + h / 2 + fs * 0.36)
			draw_string(font, p, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE if won_style and _shown >= 0.5 else ink)
