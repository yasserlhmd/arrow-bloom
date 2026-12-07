class_name PassRateChip
extends PanelContainer
## A small, quiet pill at the top of the board when a level starts:
## "62% of players passed this level". Fades out by itself after ~2 s, and
## any tap or key makes it leave at once (the tap still reaches the board).
## Reduce motion: no slide, just a fade. Numbers come from LevelStats.

const HOLD := 2.0
const FADE_IN := 0.25
const FADE_OUT := 0.45
## Each level shows it once per session, so Restart doesn't repeat it.
static var _shown := {}

var _tw: Tween
var _leaving := false


## Main hook, called from main._start_board. Only main-path levels: never in
## daily, challenge, free run, zen, training or multiplayer, and not on the
## very first board while the tutorial hand is up.
static func maybe_show(main: Control, key: String, level: Dictionary) -> void:
	var old: Node = main.play.get_node_or_null("PassRateChip")
	if old:
		old.queue_free()
	if _shown.has(key):
		return
	_shown[key] = true
	var s: Dictionary = await LevelStats.fetch(key, level)
	var text := LevelStats.message(s)
	if text == "":
		return
	await main.get_tree().create_timer(0.35).timeout
	# The player may have left or moved on while we waited.
	if not main.play.visible or main.mode != "level" or main._level_key() != key:
		return
	var prev: Node = main.play.get_node_or_null("PassRateChip")
	if prev:
		prev.free()
	var chip := PassRateChip.new()
	chip.name = "PassRateChip"
	main.play.add_child(chip)
	chip.setup(text, main.board, main.size)
	Analytics.track("pass_rate_shown", {"level": key, "rate": int(s["rate"]), "source": str(s["source"])})


static func reset_session() -> void:
	_shown.clear()


func setup(text: String, board: Control, screen: Vector2) -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.1, 0.1, 0.16, 0.82)
	sb.set_corner_radius_all(22)
	sb.content_margin_left = 22
	sb.content_margin_right = 22
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	add_theme_stylebox_override("panel", sb)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 10)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	add_child(row)
	var icon := UiKit.Icon.new("flag", Color("#FFD27A"), 28)
	icon.custom_minimum_size = Vector2(28, 28)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(icon)
	var l := UiKit.FitLabel.new()
	l.text = text
	l.min_size = 14
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.add_theme_font_size_override("font_size", 24)
	l.add_theme_color_override("font_color", Color("#F5F1EA"))
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(l)
	# Width: the text's natural width, but never wider than the board (any
	# screen size, any language); FitLabel shrinks the font if it must.
	var font := l.get_theme_font("font")
	var natural := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 24).x + 28 + 10 + 44 + 8
	var max_w := maxf(200.0, minf(board.size.x, screen.x) - 24.0)
	l.custom_minimum_size.x = minf(natural, max_w) - 28 - 10 - 44
	size = get_combined_minimum_size()
	var o: Vector2 = board.get("origin") if board.get("origin") != null else Vector2.ZERO
	# Sit in the free strip above the grid when there is one, else at the top
	# edge of the board area, just under the play header.
	var y := board.position.y + clampf((o.y - size.y) / 2.0, 6.0, 40.0)
	position = Vector2(board.position.x + (board.size.x - size.x) / 2.0, y)
	modulate.a = 0.0
	var calm := Sfx.reduced_motion
	var end_y := position.y
	if not calm:
		position.y -= 14.0
	_tw = create_tween()
	_tw.tween_property(self, "modulate:a", 1.0, FADE_IN)
	if not calm:
		_tw.parallel().tween_property(self, "position:y", end_y, FADE_IN).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_tw.tween_interval(HOLD)
	_tw.tween_property(self, "modulate:a", 0.0, FADE_OUT)
	_tw.tween_callback(queue_free)


## Skippable: the first tap, click or key sends it away (without eating the
## event, so a tap on an arrow still plays).
func _input(event: InputEvent) -> void:
	if _leaving:
		return
	var press: bool = (event is InputEventScreenTouch and event.pressed) \
		or (event is InputEventMouseButton and event.pressed) \
		or (event is InputEventKey and event.pressed)
	if press:
		dismiss()


func dismiss() -> void:
	if _leaving or not is_inside_tree():
		return
	_leaving = true
	if _tw:
		_tw.kill()
	_tw = create_tween()
	_tw.tween_property(self, "modulate:a", 0.0, 0.15)
	_tw.tween_callback(queue_free)
