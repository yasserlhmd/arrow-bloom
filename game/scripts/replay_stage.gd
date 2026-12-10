class_name ReplayStage
extends Control
## Plays a Replay back on its own board, framed as a portrait clip: title,
## hearts, timer and arrows-left on top, the board, and a small Arrow Bloom
## footer. The clip studio puts it in a SubViewport and records it.

signal finished

# What the clip shows. Bits so a link can carry them.
const SHOW_TAPS := 1
const SHOW_MISTAKES := 2
const SHOW_TIMER := 4
const SHOW_HINTS := 8
const SOUND := 16
const SKIP_PAUSES := 32
const SHOW_NAME := 64     # the player's name, face and the date under the board
const DEFAULT_OPTS := SHOW_TAPS | SHOW_MISTAKES | SHOW_TIMER | SHOW_HINTS | SOUND | SKIP_PAUSES | SHOW_NAME

const SIZE := Vector2(540, 960)
const MAX_GAP := 1.2      # longest pause kept when SKIP_PAUSES is on
const LEAD_IN := 0.6
const WIN_TAIL := 3.4
const END_TAIL := 1.4

var rep: Replay
var opts := DEFAULT_OPTS
var pal: Dictionary = Palette.get_theme("light")
var font: Font
var board: BoardView
var marks: Array = []     # {p, life, wrong}
var info: Array = []
var timeline: Array = []  # {pt, rt, k}
var pre: Array = []       # event indexes applied instantly before the clip
var t := 0.0
var end_t := 0.0
var idx := 0
var playing := false
var hearts := 3
var real_from := 0.0
var cleared_in_clip := false


func _ready() -> void:
	size = SIZE
	custom_minimum_size = SIZE
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	board = BoardView.new()
	board.recording = false
	board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	board.position = Vector2(8, 168)
	board.size = Vector2(SIZE.x - 16, SIZE.y - 168 - 92)
	add_child(board)
	add_marks_layer()


## Lays out the clip: events from real time `from_t` to `to_t` (-1 = end).
func prepare(r: Replay, o: int, from_t := 0.0, to_t := -1.0) -> void:
	rep = r
	opts = o
	board.size = Vector2(SIZE.x - 16, SIZE.y - 168 - (150 if shows_name() else 92))
	info = r.analyze()
	timeline.clear()
	pre.clear()
	real_from = maxf(0.0, from_t)
	var to := to_t if to_t >= 0.0 else INF
	var pt := LEAD_IN
	var last := real_from
	cleared_in_clip = false
	for k in r.events.size():
		var e: Array = r.events[k]
		var et: float = e[0]
		if et < real_from:
			pre.append(k)
			continue
		if et > to + 0.001:
			break
		var kind: int = e[1]
		if not (opts & SHOW_MISTAKES) and info[k]["wrong"]:
			continue
		if not (opts & SHOW_HINTS) and (kind == Replay.HINT or kind == Replay.XRAY):
			continue
		var gap := et - last
		if opts & SKIP_PAUSES:
			gap = minf(gap, MAX_GAP)
		pt += maxf(gap, 0.0)
		last = et
		timeline.append({"pt": pt, "rt": et, "k": k})
		if info[k]["cleared"]:
			cleared_in_clip = true
	end_t = pt + (WIN_TAIL if cleared_in_clip else END_TAIL)


func shows_name() -> bool:
	return rep != null and (opts & SHOW_NAME) != 0 and rep.player != ""


func clip_length() -> float:
	return end_t


## Resets the board and starts (or restarts) playback.
func play() -> void:
	board.load_level(rep.level, pal)
	board.arm_on_wrong = false
	marks.clear()
	hearts = rep.max_hearts
	Sfx.hush = true
	Sfx.replaying = true
	for k in pre:
		_apply(k, false)
	if not pre.is_empty():
		# Jump straight to the moment the clip starts.
		board.anims.clear()
		board.particles.clear()
		board.floaters.clear()
		board.rings.clear()
		board.bumps.clear()
		board.flashes.clear()
		board.lock_shake.clear()
		board.combo = 0
		board.shake = 0.0
		board.xray = 0.0
		board._gen += 1
		board.intro = 9.0
	Sfx.hush = not (opts & SOUND)
	t = 0.0
	idx = 0
	playing = true
	queue_redraw()


func stop() -> void:
	if playing:
		playing = false
	Sfx.hush = false
	Sfx.replaying = false


func _exit_tree() -> void:
	stop()


func _process(delta: float) -> void:
	for m in marks:
		m["life"] -= delta
	marks = marks.filter(func(m): return m["life"] > 0.0)
	if playing:
		t += delta
		while idx < timeline.size() and timeline[idx]["pt"] <= t:
			_apply(timeline[idx]["k"], true)
			idx += 1
		if t >= end_t:
			stop()
			finished.emit()
	queue_redraw()


func _apply(k: int, live: bool) -> void:
	var e: Array = rep.events[k]
	var kind: int = e[1]
	var a: int = e[2]
	hearts = info[k]["hearts"] if k < info.size() else hearts
	match kind:
		Replay.TAP, Replay.AUTO:
			if a < 0 or a >= board.state.arrows.size():
				return
			var arrow: Dictionary = board.state.arrows[a]
			var end: int = e[3]
			var cell: Vector2 = Vector2(arrow["cells"][0] if end == 1 else arrow["cells"][-1])
			board.anims.erase(a)
			board.locked = false
			board._tap(a, end, kind == Replay.AUTO)
			if live and kind == Replay.TAP and (opts & SHOW_TAPS):
				marks.append({"c": cell, "life": 0.7, "wrong": info[k]["wrong"]})
		Replay.HINT:
			if a >= 0:
				board.hint_arrow = a
				board.hint_time = 0.0
		Replay.XRAY:
			board.start_xray(maxf(a, 10) / 10.0)
		Replay.SLIDE:
			if a >= 0 and a < board.state.arrows.size():
				board.anims.erase(a)
				board.slide_arrow(a, e[3])


## Real game time at the current playback moment (for the clip's timer).
func real_time() -> float:
	if timeline.is_empty():
		return real_from
	if idx <= 0:
		var first: Dictionary = timeline[0]
		var u := clampf(t / maxf(first["pt"], 0.001), 0.0, 1.0)
		return lerpf(real_from, first["rt"], u)
	if idx >= timeline.size():
		return float(timeline[-1]["rt"])
	var a: Dictionary = timeline[idx - 1]
	var b: Dictionary = timeline[idx]
	var u2 := clampf((t - a["pt"]) / maxf(b["pt"] - a["pt"], 0.001), 0.0, 1.0)
	return lerpf(a["rt"], b["rt"], u2)


func _draw() -> void:
	var ink: Color = pal["ink"]
	draw_rect(Rect2(Vector2.ZERO, SIZE), pal["bg"])
	var f := font if font else ThemeDB.fallback_font
	# Title.
	var title := rep.title if rep else ""
	var ts := f.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, 30)
	draw_string(f, Vector2((SIZE.x - minf(ts.x, SIZE.x - 40)) / 2, 62), title, HORIZONTAL_ALIGNMENT_LEFT, SIZE.x - 40, 30, ink)
	# Status row: hearts, timer, arrows left.
	var y := 118.0
	var calm := rep != null and (rep.mode == "zen" or rep.mode == "training")
	if (opts & SHOW_MISTAKES) and not calm and rep:
		for i in rep.max_hearts:
			_heart(Vector2(46 + i * 40, y), 13.0, Color("#E5484D") if i < hearts else Color(0.6, 0.6, 0.65, 0.35))
	if opts & SHOW_TIMER:
		var secs := int(real_time())
		var txt := "%d:%02d" % [secs / 60, secs % 60]
		var tw := f.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 28).x
		var cx := SIZE.x / 2
		draw_icon(self, "clock", Vector2(cx - tw / 2 - 20, y), 15.0, ink)
		draw_string(f, Vector2(cx - tw / 2 + 2, y + 10), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 28, ink)
	if board and board.state.arrows.size() > 0:
		var left := tr("%d left") % board.state.remaining
		var lw := f.get_string_size(left, HORIZONTAL_ALIGNMENT_LEFT, -1, 24).x
		var pill := Rect2(Vector2(SIZE.x - 30 - lw - 28, y - 20), Vector2(lw + 28, 40))
		draw_style_box(_pill_box(ink), pill)
		draw_string(f, pill.position + Vector2(14, 28), left, HORIZONTAL_ALIGNMENT_LEFT, -1, 24, ink)
	if shows_name():
		draw_name_chip(self, f, rep, Vector2(SIZE.x / 2, SIZE.y - 100), pal)
	# Footer: small bloom mark, the game's name and where to play.
	var fy := SIZE.y - 46
	var name_w := f.get_string_size("Arrow Bloom", HORIZONTAL_ALIGNMENT_LEFT, -1, 26).x
	var tag := tr("free puzzle")
	var tag_w := f.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x
	var x0 := (SIZE.x - (34 + name_w + 12 + tag_w)) / 2
	UiKit.draw_bloom(self, Vector2(x0 + 15, fy), 15.0, 1.0, ink)
	draw_string(f, Vector2(x0 + 34, fy + 9), tr("Arrow Bloom"), HORIZONTAL_ALIGNMENT_LEFT, -1, 26, ink)
	draw_string(f, Vector2(x0 + 34 + name_w + 12, fy + 8), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(ink, 0.55))


## "(face) Captain Noodle · 8 Dec 2026", centred on `c`.
static func draw_name_chip(ci: CanvasItem, f: Font, r: Replay, c: Vector2, p: Dictionary, fs := 22) -> void:
	var ink: Color = p["ink"]
	var nm := r.player
	var dt := Replay.date_text(r.day)
	var tail := (" · " + dt) if dt != "" else ""
	var nw := f.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var tw := f.get_string_size(tail, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var ar := fs * 0.75
	var w := ar * 2 + 10 + nw + tw + 28
	var h := fs * 1.9
	var box := StyleBoxFlat.new()
	box.bg_color = Color(ink, 0.07)
	box.set_corner_radius_all(int(h / 2))
	var rect := Rect2(c - Vector2(w, h) / 2, Vector2(w, h))
	ci.draw_style_box(box, rect)
	var rtl := TranslationServer.get_locale().begins_with("ar")
	var fc := rect.position + Vector2(14 + ar, h / 2)
	if rtl:
		fc.x = rect.end.x - 14 - ar
	var col := Color("#FF7A3D")
	var face := r.avatar
	for a in Profile.AVATARS:
		if a["id"] == face:
			col = Color(a["col"])
	ci.draw_circle(fc, ar, col)
	if face != "":
		Profile.draw_face(ci, face, fc, ar * 0.85)
	var base := c.y + fs * 0.36
	if rtl:
		# Right to left: one run so the text engine orders name and date.
		var whole := nm + tail
		var ww := f.get_string_size(whole, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		ci.draw_string(f, Vector2(fc.x - ar - 10 - ww, base), whole, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ink)
	else:
		var x := fc.x + ar + 10
		ci.draw_string(f, Vector2(x, base), nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ink)
		ci.draw_string(f, Vector2(x + nw, base), tail, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(ink, 0.65))


## Tap marks sit above the board (drawn by a child so they cover arrows).
class Marks extends Control:
	var stage: ReplayStage

	func _process(_d: float) -> void:
		queue_redraw()

	func _draw() -> void:
		var b := stage.board
		for m in stage.marks:
			var u: float = 1.0 - m["life"] / 0.7
			var p: Vector2 = b.position + b.origin + (m["c"] + Vector2(0.5, 0.5)) * b.cell
			var col := Color("#E5484D") if m["wrong"] else Color("#FFFFFF")
			var r := b.cell * (0.25 + u * 0.45)
			draw_circle(p, b.cell * 0.2 * (1.0 - u), Color(col, 0.55 * (1.0 - u)))
			draw_arc(p, r, 0, TAU, 28, Color(0, 0, 0, 0.35 * (1.0 - u)), maxf(2.0, b.cell * 0.09), true)
			draw_arc(p, r, 0, TAU, 28, Color(col, 0.95 * (1.0 - u)), maxf(1.5, b.cell * 0.06), true)


func add_marks_layer() -> void:
	var m := Marks.new()
	m.stage = self
	m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m.size = SIZE
	add_child(m)


func _pill_box(ink: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = pal["panel"]
	sb.border_color = Color(ink, 0.12)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(20)
	return sb


func _heart(c: Vector2, r: float, col: Color) -> void:
	draw_circle(c + Vector2(-r * 0.5, -r * 0.2), r * 0.58, col)
	draw_circle(c + Vector2(r * 0.5, -r * 0.2), r * 0.58, col)
	UiKit.poly(self, PackedVector2Array([c + Vector2(-r * 1.06, -r * 0.05), c + Vector2(r * 1.06, -r * 0.05), c + Vector2(0, r * 1.0)]), col)


# ---------------------------------------------------------------- icons

## Icons for the clip screens. Kinds UiKit already draws fall through to it.
static func draw_icon(ci: CanvasItem, kind: String, c: Vector2, r: float, col: Color) -> void:
	if not (r >= 0.5):   # nothing to draw (also NaN); a zero size makes degenerate polygons
		return
	var w := maxf(2.0, r * 0.16)
	match kind:
		"clock":
			ci.draw_arc(c, r * 0.78, 0, TAU, 28, col, w, true)
			ci.draw_line(c, c + Vector2(0, -r * 0.5), col, w, true)
			ci.draw_line(c, c + Vector2(r * 0.38, 0), col, w, true)
		"video":
			ci.draw_rect(Rect2(c + Vector2(-r * 0.85, -r * 0.5), Vector2(r * 1.15, r * 1.0)), col)
			UiKit.poly(ci, PackedVector2Array([c + Vector2(r * 0.35, -r * 0.1), c + Vector2(r * 0.9, -r * 0.45), c + Vector2(r * 0.9, r * 0.45), c + Vector2(r * 0.35, r * 0.1)]), col)
		"gif":
			ci.draw_rect(Rect2(c + Vector2(-r * 0.85, -r * 0.6), Vector2(r * 1.7, r * 1.2)), col, false, w)
			for k in 3:
				ci.draw_rect(Rect2(c + Vector2(-r * 0.6 + k * r * 0.45, -r * 0.3), Vector2(r * 0.3, r * 0.6)), col)
		"share":
			var a := c + Vector2(r * 0.55, -r * 0.55)
			var b := c + Vector2(-r * 0.55, 0)
			var d := c + Vector2(r * 0.55, r * 0.55)
			ci.draw_line(a, b, col, w, true)
			ci.draw_line(b, d, col, w, true)
			for p in [a, b, d]:
				ci.draw_circle(p, r * 0.24, col)
		"download":
			ci.draw_line(c + Vector2(0, -r * 0.8), c + Vector2(0, r * 0.25), col, w * 1.2, true)
			UiKit.poly(ci, PackedVector2Array([c + Vector2(-r * 0.45, -r * 0.05), c + Vector2(r * 0.45, -r * 0.05), c + Vector2(0, r * 0.45)]), col)
			ci.draw_line(c + Vector2(-r * 0.8, r * 0.75), c + Vector2(r * 0.8, r * 0.75), col, w * 1.2, true)
		"link":
			for s in [-1.0, 1.0]:
				var o := c + Vector2(r * 0.32 * s, -r * 0.32 * s)
				ci.draw_set_transform(o, -PI / 4, Vector2.ONE)
				ci.draw_rect(Rect2(Vector2(-r * 0.55, -r * 0.28), Vector2(r * 1.1, r * 0.56)), col, false, w)
				ci.draw_set_transform(Vector2.ZERO)
		"tap":
			ci.draw_circle(c, r * 0.22, col)
			ci.draw_arc(c, r * 0.5, 0, TAU, 24, col, w, true)
			ci.draw_arc(c, r * 0.82, 0, TAU, 28, Color(col, 0.5), w * 0.8, true)
		"heart":
			var hr := r * 0.75
			ci.draw_circle(c + Vector2(-hr * 0.5, -hr * 0.2), hr * 0.58, col)
			ci.draw_circle(c + Vector2(hr * 0.5, -hr * 0.2), hr * 0.58, col)
			UiKit.poly(ci, PackedVector2Array([c + Vector2(-hr * 1.06, -hr * 0.05), c + Vector2(hr * 1.06, -hr * 0.05), c + Vector2(0, hr * 1.0)]), col)
		"sound":
			UiKit.poly(ci, PackedVector2Array([c + Vector2(-r * 0.8, -r * 0.25), c + Vector2(-r * 0.45, -r * 0.25), c + Vector2(r * 0.05, -r * 0.7), c + Vector2(r * 0.05, r * 0.7), c + Vector2(-r * 0.45, r * 0.25), c + Vector2(-r * 0.8, r * 0.25)]), col)
			ci.draw_arc(c + Vector2(r * 0.05, 0), r * 0.4, -PI / 3, PI / 3, 10, col, w, true)
			ci.draw_arc(c + Vector2(r * 0.05, 0), r * 0.72, -PI / 3, PI / 3, 12, col, w, true)
		"skip":
			for k in 2:
				var o := c + Vector2(-r * 0.45 + k * r * 0.55, 0)
				UiKit.poly(ci, PackedVector2Array([o + Vector2(-r * 0.3, -r * 0.5), o + Vector2(r * 0.35, 0), o + Vector2(-r * 0.3, r * 0.5)]), col)
			ci.draw_rect(Rect2(c + Vector2(r * 0.65, -r * 0.5), Vector2(w, r * 1.0)), col)
		"bolt":
			UiKit.poly(ci, PackedVector2Array([c + Vector2(r * 0.15, -r * 0.9), c + Vector2(-r * 0.5, r * 0.1), c + Vector2(-r * 0.02, r * 0.1), c + Vector2(-r * 0.2, r * 0.9), c + Vector2(r * 0.5, -r * 0.15), c + Vector2(r * 0.03, -r * 0.15)]), col)
		"back":
			ci.draw_line(c + Vector2(r * 0.7, 0), c + Vector2(-r * 0.6, 0), col, w * 1.2, true)
			ci.draw_polyline(PackedVector2Array([c + Vector2(-r * 0.05, -r * 0.6), c + Vector2(-r * 0.65, 0), c + Vector2(-r * 0.05, r * 0.6)]), col, w * 1.2, true)
		"replay":
			ci.draw_arc(c, r * 0.7, -PI * 0.35, PI * 1.5, 28, col, w * 1.1, true)
			var tip := c + Vector2(cos(-PI * 0.35), sin(-PI * 0.35)) * r * 0.7
			UiKit.poly(ci, PackedVector2Array([tip + Vector2(-r * 0.05, -r * 0.4), tip + Vector2(r * 0.4, r * 0.08), tip + Vector2(-r * 0.32, r * 0.22)]), col)
			UiKit.poly(ci, PackedVector2Array([c + Vector2(-r * 0.2, -r * 0.3), c + Vector2(r * 0.3, 0), c + Vector2(-r * 0.2, r * 0.3)]), col)
		"check":
			ci.draw_polyline(PackedVector2Array([c + Vector2(-r * 0.6, 0), c + Vector2(-r * 0.15, r * 0.45), c + Vector2(r * 0.65, -r * 0.45)]), col, w * 1.3, true)
		"box":
			ci.draw_rect(Rect2(c - Vector2(r, r) * 0.62, Vector2(r, r) * 1.24), col, false, w)
		_:
			UiKit.draw_icon(ci, kind, c, r, col)


class Icon extends Control:
	var kind := "video"
	var color := Color.WHITE

	func _init(k := "video", col := Color.WHITE, px := 36.0) -> void:
		kind = k
		color = col
		custom_minimum_size = Vector2(px, px)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		ReplayStage.draw_icon(self, kind, size / 2, minf(size.x, size.y) * 0.5, color)
