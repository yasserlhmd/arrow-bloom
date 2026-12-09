class_name ShareCard
extends Control
## The picture you can share from the share screen: who played and when, the
## level, how it went (stars, time, hearts) and the board itself, with the
## game's name and link at the bottom. Same 540x960 frame as the video, so
## both look alike in a chat.

const SIZE := ReplayStage.SIZE

var rep: Replay
var pal: Dictionary = Palette.get_theme("light")
var font: Font
var show_name := true
var stars := 0            # 0 = don't show stars
var board: BoardView
var _info := {}


func _ready() -> void:
	size = SIZE
	custom_minimum_size = SIZE
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	board = BoardView.new()
	board.recording = false
	board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(board)
	if rep:
		setup(rep)


## Shows `r` as it was at the start: the puzzle that was beaten.
func setup(r: Replay) -> void:
	rep = r
	var info := r.analyze()
	_info = info[-1] if not info.is_empty() else {}
	if board == null:
		return
	board.position = Vector2(40, 330)
	board.size = Vector2(SIZE.x - 80, SIZE.y - 330 - 150)
	board.load_level(r.level, pal)
	board.intro = 9.0
	queue_redraw()


func cleared() -> bool:
	return bool(_info.get("cleared", false))


func _draw() -> void:
	if rep == null:
		return
	var ink: Color = pal["ink"]
	var f := font if font else ThemeDB.fallback_font
	draw_rect(Rect2(Vector2.ZERO, SIZE), pal["bg"])
	draw_rect(Rect2(0, 0, SIZE.x, 10), UiKit.CORAL)
	var y := 52.0
	if show_name and rep.player != "":
		ReplayStage.draw_name_chip(self, f, rep, Vector2(SIZE.x / 2, y), pal, 22)
		y += 52.0
	else:
		y += 10.0
	_center(f, rep.title, y + 10, 24, Color(ink, 0.6))
	var head := tr("Bloomed!") if cleared() else tr("Nice try!")
	_center(f, head, y + 66, 50, ink)
	var sy := y + 104
	if stars > 0:
		for i in 3:
			UiKit.draw_star(self, Vector2(SIZE.x / 2 + (i - 1) * 46, sy), 18.0, UiKit.GOLD if i < stars else Color(ink, 0.15))
		sy += 44
	# Time and hearts.
	var secs := int(rep.duration())
	var tt := "%d:%02d" % [secs / 60, secs % 60]
	var calm := rep.mode == "zen" or rep.mode == "training"
	var hh := "%d/%d" % [int(_info.get("hearts", rep.max_hearts)), rep.max_hearts]
	var tw := f.get_string_size(tt, HORIZONTAL_ALIGNMENT_LEFT, -1, 26).x
	var hw := f.get_string_size(hh, HORIZONTAL_ALIGNMENT_LEFT, -1, 26).x
	var total := 30 + tw + (0.0 if calm else 40 + 30 + hw)
	var x := (SIZE.x - total) / 2
	ReplayStage.draw_icon(self, "clock", Vector2(x + 12, sy), 13.0, ink)
	draw_string(f, Vector2(x + 30, sy + 9), tt, HORIZONTAL_ALIGNMENT_LEFT, -1, 26, ink)
	if not calm:
		x += 30 + tw + 40
		UiKit.draw_icon(self, "heart", Vector2(x + 12, sy), 12.0, Color("#E5484D"))
		draw_string(f, Vector2(x + 30, sy + 9), hh, HORIZONTAL_ALIGNMENT_LEFT, -1, 26, Color("#E5484D"))
	# Under the board: a nudge, then the game's name.
	var nudge := tr("Can you beat my time?") if cleared() else tr("Can you clear it?")
	_center(f, nudge, SIZE.y - 100, 28, ink)
	var fy := SIZE.y - 46
	var name_w := f.get_string_size(tr("Arrow Bloom"), HORIZONTAL_ALIGNMENT_LEFT, -1, 26).x
	var tag := tr("free puzzle")
	var tag_w := f.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x
	var x0 := (SIZE.x - (34 + name_w + 12 + tag_w)) / 2
	UiKit.draw_bloom(self, Vector2(x0 + 15, fy), 15.0, 1.0, ink)
	draw_string(f, Vector2(x0 + 34, fy + 9), tr("Arrow Bloom"), HORIZONTAL_ALIGNMENT_LEFT, -1, 26, ink)
	draw_string(f, Vector2(x0 + 34 + name_w + 12, fy + 8), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color(ink, 0.55))


func _center(f: Font, t: String, y: float, fs: int, col: Color) -> void:
	var w := f.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	draw_string(f, Vector2((SIZE.x - minf(w, SIZE.x - 40)) / 2, y), t, HORIZONTAL_ALIGNMENT_LEFT, SIZE.x - 40, fs, col)
