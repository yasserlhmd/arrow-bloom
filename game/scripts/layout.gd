extends Node
## Screen-size rules for every device: phones, foldables (folded and open),
## tablets, monitors, TVs and projectors, in portrait or landscape.
##
## The game is drawn in "units". The short side of a phone is 720 units; on
## anything wider than 9:16 the height is 1280 units (Godot's canvas_items +
## expand stretch). On top of that, this autoload:
##  - shrinks the reference height on small landscape screens (a phone on its
##    side) so text stays readable,
##  - applies the player's Text size setting (TVs, projectors, far away),
##  - keeps the game inside the device's safe area (notches, rounded corners),
##  - tells screens when to switch to the wide (side-by-side) layout,
##  - keeps menu screens in a centred column on wide screens,
##  - lets phones rotate only on large screens (tablets, open foldables).
## Everything re-runs live when the window changes size (a foldable opening,
## a browser window being resized).

signal changed

## Wide layout: board in the middle, HUD in side columns.
const WIDE_RATIO := 1.05
## Text size choices (Settings): scale on top of the base fit.
const TEXT_SIZES := [1.0, 1.15, 1.3]
const TEXT_NAMES := ["Normal", "Large", "Larger"]
## Base canvas and the smaller reference height for phones on their side.
const BASE := Vector2i(720, 1280)
const SMALL_LANDSCAPE_H := 800
## A landscape screen shorter than this (nominal inches) counts as small.
const SMALL_INCHES := 5.0

## Visible size in units, after the safe area.
var size := Vector2(720, 1280)
var wide := false
var insets := Vector4.ZERO   # left, top, right, bottom in units
var _columns: Array = []      # [control, max_width, wide_max_width]
var _busy := false
var _again := false


func _ready() -> void:
	get_tree().root.size_changed.connect(_update)
	_update.call_deferred()


func text_scale() -> float:
	return TEXT_SIZES[clampi(int(Save.data.get("settings", {}).get("text_size", 0)), 0, TEXT_SIZES.size() - 1)]


func set_text_size(i: int) -> void:
	var s: Dictionary = Save.data.get("settings", {})
	s["text_size"] = clampi(i, 0, TEXT_SIZES.size() - 1)
	Save.data["settings"] = s
	Save.save()
	_update()


## Keep a full-screen control in a centred column at most max_w units wide
## (wide_max when the wide layout is on, e.g. a two-column home screen).
func column(c: Control, max_w: float, wide_max := -1.0) -> void:
	_columns.append([c, max_w, wide_max if wide_max > 0 else max_w])
	_fit_column(_columns[-1])


func _fit_column(e: Array) -> void:
	var c: Control = e[0]
	if not is_instance_valid(c):
		return
	var m: float = e[2] if wide else e[1]
	var pw: float = size.x   # columns live in full-screen parents
	var side := maxf(0.0, (pw - m) / 2.0)
	c.offset_left = side
	c.offset_right = -side


func _update() -> void:
	if _busy:
		_again = true
		return
	_busy = true
	_again = false
	var win := get_tree().root
	var px := Vector2(win.size)
	if px.x <= 0 or px.y <= 0:
		_busy = false
		return
	_orientation(px)
	var ref := BASE
	if px.x > px.y and px.y / _dpi() < SMALL_INCHES:
		ref = Vector2i(roundi(SMALL_LANDSCAPE_H * 0.5625), SMALL_LANDSCAPE_H)
	if win.content_scale_size != ref:
		win.content_scale_size = ref
	var f := text_scale()
	if not is_equal_approx(win.content_scale_factor, f):
		win.content_scale_factor = f
	# canvas_items + expand: the short fit decides the scale, the other side
	# grows. Worked out here because the viewport updates a frame later.
	var sc := minf(px.x / ref.x, px.y / ref.y) * f
	var vis := px / sc
	# Safe area (notch, cut-outs, rounded corners), in units.
	insets = Vector4.ZERO
	if OS.has_feature("mobile"):
		var safe := Rect2(DisplayServer.get_display_safe_area())
		var scr := Vector2(DisplayServer.screen_get_size())
		if safe.size.x > 0 and safe.size.y > 0 and scr.x > 0:
			var k := vis.x / px.x
			insets = Vector4(safe.position.x, safe.position.y,
				maxf(0.0, scr.x - safe.end.x), maxf(0.0, scr.y - safe.end.y)) * k
	size = vis - Vector2(insets.x + insets.z, insets.y + insets.w)
	wide = size.x >= size.y * WIDE_RATIO
	_busy = false
	if _again:   # the stretch change above resized the window: measure again
		_update.call_deferred()
	changed.emit()
	_fit_columns.call_deferred()


func _fit_columns() -> void:
	_columns = _columns.filter(func(e): return is_instance_valid(e[0]))
	for e in _columns:
		_fit_column(e)


func _dpi() -> float:
	var args := OS.get_cmdline_user_args()
	if "--dpi" in args:   # tests: pretend to be a phone screen
		return float(args[args.find("--dpi") + 1])
	var d := float(DisplayServer.screen_get_dpi())
	if OS.has_feature("web"):
		# Browsers report CSS pixels as 96 per inch, times the pixel ratio.
		var r := float(str(JavaScriptBridge.eval("window.devicePixelRatio||1", true)))
		d = 96.0 * maxf(1.0, r)
	return d if d > 0 else 96.0


## Phones stay upright; tablets and open foldables may turn.
func _orientation(px: Vector2) -> void:
	if not OS.has_feature("android"):
		return
	var dp := minf(px.x, px.y) / (_dpi() / 160.0)
	var want := DisplayServer.SCREEN_SENSOR if dp >= 600.0 else DisplayServer.SCREEN_SENSOR_PORTRAIT
	if DisplayServer.screen_get_orientation() != want:
		DisplayServer.screen_set_orientation(want)
