class_name Guide
extends Control
## Teaching layer: one-line tips the first time something appears, a replayable
## tour of the play screen, and the "?" legend of the pieces on the board.
##
## Tips are just-in-time: each shows once (remembered in Save.data.tips), points
## at the thing it explains with a pulsing ring, and never blocks play.

var main: Node
var _queue: Array = []        # pending tips: {key, title, text, target, force, next}
var _card: PanelContainer
var _target = null            # Control, or int (arrow index on the board), or null
var _time := 0.0
var _left := 0.0              # seconds before an unanswered tip fades


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func seen(key: String) -> bool:
	return bool(Save.data.get("tips", {}).get(key, false))


func _mark(key: String) -> void:
	var t: Dictionary = Save.data.get("tips", {})
	t[key] = true
	Save.data["tips"] = t
	Save.save()


## Forget every tip so they show again (Settings > Replay tips).
func reset() -> void:
	Save.data["tips"] = {}
	Save.save()


## Show a tip once. target: a Control, an arrow index on the board, or null.
func tip(key: String, title: String, text: String, target = null) -> bool:
	if seen(key) or _queued(key):
		return false
	# Never over a panel (result card, lose card, pause): the tip stays unseen
	# and shows the next time it comes up.
	if main and main.overlay.visible:
		return false
	_queue.append({"key": key, "title": title, "text": text, "target": target, "force": false})
	if _card == null:
		_next()
	return true


## A guided walk through several tips, shown even if seen before.
func tour(steps: Array) -> void:
	clear()
	for i in steps.size():
		var st: Array = steps[i]
		_queue.append({"key": st[0], "title": st[1], "text": st[2], "target": st[3], "force": true,
			"step": "%d/%d" % [i + 1, steps.size()]})
	_next()


func clear() -> void:
	_queue.clear()
	_close()


func busy() -> bool:
	return _card != null


func _queued(key: String) -> bool:
	for q in _queue:
		if q["key"] == key:
			return true
	return false


func _next() -> void:
	_close()
	while not _queue.is_empty():
		var q: Dictionary = _queue.pop_front()
		if not q["force"] and seen(q["key"]):
			continue
		_open(q)
		return


func _close() -> void:
	if _card:
		_card.queue_free()
		_card = null
	_target = null
	queue_redraw()


func _open(q: Dictionary) -> void:
	_mark(q["key"])
	_target = q["target"]
	_card = PanelContainer.new()
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.11, 0.11, 0.17, 0.96)
	sb.set_corner_radius_all(26)
	sb.set_content_margin_all(24)
	sb.shadow_color = Color(0, 0, 0, 0.3)
	sb.shadow_size = 14
	_card.add_theme_stylebox_override("panel", sb)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	_card.add_child(v)
	var head := HBoxContainer.new()
	v.add_child(head)
	var t := Label.new()
	t.text = q["title"]
	t.add_theme_font_size_override("font_size", 30)
	t.add_theme_color_override("font_color", Color("#FFC861"))
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(t)
	if q.has("step"):
		var stp := Label.new()
		stp.text = q["step"]
		stp.add_theme_font_size_override("font_size", 22)
		stp.add_theme_color_override("font_color", Color(1, 1, 1, 0.5))
		head.add_child(stp)
	var body := Label.new()
	body.text = q["text"]
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_theme_font_size_override("font_size", 25)
	body.add_theme_color_override("font_color", Color("#F5F1EA"))
	v.add_child(body)
	var b := Button.new()
	var last: bool = _queue.is_empty() or not _queue[0]["force"]
	b.text = tr("Got it") if not q["force"] else (tr("Done") if last else tr("Next"))
	b.add_theme_font_size_override("font_size", 24)
	b.focus_mode = Control.FOCUS_NONE
	b.size_flags_horizontal = Control.SIZE_SHRINK_END
	b.pressed.connect(func():
		Sfx.play("click", 1.0, -6.0)
		_next())
	v.add_child(b)
	add_child(_card)
	var vs := get_viewport_rect().size
	var cw := minf(600.0, vs.x - 48.0)
	_card.custom_minimum_size.x = cw
	body.custom_minimum_size.x = cw - 48.0
	_card.reset_size()
	_place()
	_left = 9.0 if not q["force"] else 1e9
	_card.modulate.a = 0.0
	_card.scale = Vector2(0.92, 0.92)
	_card.pivot_offset = _card.size / 2
	var tw := create_tween().set_parallel(true)
	tw.tween_property(_card, "modulate:a", 1.0, 0.18)
	tw.tween_property(_card, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	Sfx.play("tick", 1.5, -4.0)


## Put the card where it does not cover what it points at.
func _place() -> void:
	if _card == null:
		return
	var r := _target_rect()
	var vs := get_viewport_rect().size
	var x := (vs.x - _card.size.x) / 2.0
	var y := vs.y - _card.size.y - 380.0      # above the booster row
	if r.size != Vector2.ZERO and r.get_center().y > vs.y * 0.55:
		y = 240.0                             # target is low: card goes high
	_card.position = Vector2(x, clampf(y, 20.0, maxf(20.0, vs.y - _card.size.y - 20.0)))


func _target_rect() -> Rect2:
	if _target is Control and is_instance_valid(_target) and _target.is_visible_in_tree():
		var c: Control = _target
		return Rect2(c.global_position - global_position, c.size * c.get_global_transform().get_scale())
	if _target is int and main and main.board:
		var b: BoardView = main.board
		if _target >= 0 and _target < b.state.arrows.size() and not b.state.removed[_target]:
			var cells: Array = b.state.arrows[_target]["cells"]
			var p := b._center(Vector2(cells[cells.size() / 2]))
			var at := b.global_position - global_position + p
			return Rect2(at - Vector2(b.cell, b.cell) * 0.8, Vector2(b.cell, b.cell) * 1.6)
	return Rect2()


func _process(delta: float) -> void:
	_time += delta
	if _card:
		_left -= delta
		if _left <= 0.0:
			_next()
			return
		# Wrapped labels only know their height after a layout pass.
		var h := _card.get_combined_minimum_size().y
		if absf(_card.size.y - h) > 0.5:
			_card.size = Vector2(_card.size.x, h)
			_card.pivot_offset = _card.size / 2
			_place()
		queue_redraw()


func _draw() -> void:
	if _card == null:
		return
	var r := _target_rect()
	if r.size == Vector2.ZERO:
		return
	var k := fmod(_time * 1.1, 1.0)
	var col := Color("#FFC861")
	draw_rect(r.grow(6 + k * 10), Color(col, 0.9 * (1.0 - k)), false, 4.0)
	draw_rect(r.grow(4), Color(col, 0.9), false, 3.0)


# ---------------------------------------------------------------- legend

## Every piece on the current board, with a picture and one sentence.
static func legend_rows(board: BoardView) -> Array:
	var kinds := {}
	for i in board.state.arrows.size():
		var a: Dictionary = board.state.arrows[i]
		if a["two_way"]:
			kinds["two_way"] = true
		if a["kind"] == "Chain":
			kinds["chain"] = true
		if a["kind"] == "Coin":
			kinds["coin"] = true
		if a["key"] >= 0:
			kinds["lock"] = true
	var rows := [["arrow", TranslationServer.translate("Arrow"), TranslationServer.translate("Tap it. If nothing is in its way, it slides off the board.")],
		["blocked", TranslationServer.translate("Blocked"), TranslationServer.translate("If another arrow is in the way, it bounces back and you lose a heart.")]]
	if kinds.has("two_way"):
		rows.append(["two_way", TranslationServer.translate("Two-way arrow"), TranslationServer.translate("Has a head at both ends. Tap the end you want it to leave from.")])
	if kinds.has("chain"):
		rows.append(["chain", TranslationServer.translate("Chain arrow"), TranslationServer.translate("Takes the arrows touching it along when it leaves.")])
	if kinds.has("coin"):
		rows.append(["coin", TranslationServer.translate("Coin arrow"), TranslationServer.translate("Pays 5 bonus coins when it leaves.")])
	if kinds.has("lock"):
		rows.append(["lock", TranslationServer.translate("Locked arrow"), TranslationServer.translate("Can't move until its key arrow has left.")])
		rows.append(["key", TranslationServer.translate("Key arrow"), TranslationServer.translate("Clear it to open the matching lock.")])
	rows.append(["combo", TranslationServer.translate("Combo"), Combo.legend_text()])
	rows.append(["heart", TranslationServer.translate("Hearts"), TranslationServer.translate("Three per level. Tapping the same blocked arrow again is free.")])
	rows.append(["undo", TranslationServer.translate("Undo"), TranslationServer.translate("Takes back your last mis-tap and gives the heart back.")])
	rows.append(["hint", TranslationServer.translate("Hint"), TranslationServer.translate("Shows a free arrow. One free hint a day.")])
	rows.append(["slide", TranslationServer.translate("Slide"), TranslationServer.translate("Tap Slide, then a glowing arrow: it moves up to the arrow in its way and stops. No heart lost. Free arrows don't glow. Tap Slide again to cancel.")])
	rows.append(["magnet", TranslationServer.translate("Magnet"), TranslationServer.translate("Pulls out every free arrow at once.")])
	rows.append(["xray", TranslationServer.translate("X-ray"), TranslationServer.translate("Shows each arrow's path for 5 seconds: green is clear, red is blocked.")])
	rows.append(["hold", TranslationServer.translate("Hold to peek"), TranslationServer.translate("Hold your finger on an arrow to see the line it will travel. Letting go doesn't move it.")])
	rows.append(["zoom", TranslationServer.translate("Zoom"), TranslationServer.translate("Pinch (or mouse wheel) to zoom. Double-tap an empty spot to zoom in there, double-tap again or tap the corners button to fit.")])
	rows.append(["pan", TranslationServer.translate("Move around"), TranslationServer.translate("When zoomed, drag with one finger to move the board. A drag never counts as a tap.")])
	return rows


class LegendIcon extends Control:
	var kind := "arrow"
	var ink := Color("#2B2D42")

	func _draw() -> void:
		var c := size / 2
		var col := ink
		match kind:
			"two_way": col = BoardView.TWO_WAY_COLOR
			"chain": col = BoardView.CHAIN_COLOR
			"coin": col = BoardView.COIN_COLOR
			"lock", "key": col = BoardView.LOCK_COLOR
			"blocked": col = BoardView.ERROR_COLOR
			"heart": col = Color("#E5484D")
			"undo": col = Color("#F59E0B")
			"hint": col = BoardView.HINT_COLOR
			"magnet": col = Color("#8B5CF6")
			"slide": col = BoardView.SLIDE_COLOR
			"xray": col = Color("#0EA5E9")
			"zoom", "hold", "pan": col = ink
			"combo": col = Combo.color(5)
		var w := 9.0
		var a := c - Vector2(26, 0)
		var b := c + Vector2(18, 0)
		match kind:
			"arrow", "two_way", "chain", "coin", "blocked":
				draw_line(a, b, col, w, true)
				_head(b, Vector2.RIGHT, col)
				if kind == "two_way":
					_head(a, Vector2.LEFT, col)
					draw_line(a, b, Color(1, 1, 1, 0.6), 2.0, true)
				if kind == "chain":
					for p in [a, c - Vector2(4, 0), b - Vector2(6, 0)]:
						draw_circle(p, 2.5, Color.WHITE)
				if kind == "coin":
					draw_circle(c - Vector2(4, 0), 8, col)
					draw_circle(c - Vector2(4, 0), 4.5, Color.WHITE)
				if kind == "blocked":
					draw_line(c + Vector2(30, -14), c + Vector2(30, 14), ink, 8, true)
			"lock":
				draw_line(a, b, col.lerp(Color.WHITE, 0.4), w, true)
				draw_circle(c, 15, Color.WHITE)
				draw_rect(Rect2(c - Vector2(8, 3), Vector2(16, 12)), col)
				draw_arc(c - Vector2(0, 3), 6, PI, TAU, 10, col, 3)
			"key":
				draw_circle(c - Vector2(8, 0), 7, col)
				draw_circle(c - Vector2(8, 0), 3, Color.WHITE)
				draw_line(c - Vector2(2, 0), c + Vector2(16, 0), col, 4)
				draw_line(c + Vector2(12, 0), c + Vector2(12, 7), col, 4)
			"heart":
				draw_circle(c + Vector2(-7, -3), 9, col)
				draw_circle(c + Vector2(7, -3), 9, col)
				draw_colored_polygon(PackedVector2Array([c + Vector2(-16, 0), c + Vector2(16, 0), c + Vector2(0, 16)]), col)
			"undo":
				draw_arc(c, 13, -PI * 0.9, PI * 0.6, 16, col, 5, true)
				draw_colored_polygon(PackedVector2Array([c + Vector2(-19, -8), c + Vector2(-7, -8), c + Vector2(-13, 2)]), col)
			"hint":
				draw_circle(c - Vector2(0, 4), 11, col)
				draw_rect(Rect2(c + Vector2(-5, 8), Vector2(10, 6)), col)
			"magnet":
				draw_arc(c, 13, PI, TAU, 14, col, 8)
				draw_line(c + Vector2(-13, 0), c + Vector2(-13, 10), col, 8)
				draw_line(c + Vector2(13, 0), c + Vector2(13, 10), col, 8)
			"slide":
				draw_line(a + Vector2(10, 0), b - Vector2(8, 0), Color(col, 0.35), 18, true)
				draw_line(a + Vector2(10, 0), b - Vector2(8, 0), col, w, true)
				_head(b - Vector2(8, 0), Vector2.RIGHT, col)
				for k in 2:
					draw_line(a + Vector2(-6, -6 + k * 12), a + Vector2(4, -6 + k * 12), col, 3, true)
				draw_line(c + Vector2(30, -14), c + Vector2(30, 14), ink, 8, true)
			"xray":
				for k in 4:
					draw_circle(a + Vector2(k * 14, 0), 4, col if k < 3 else BoardView.ERROR_COLOR)
			"hold":
				draw_line(a, b, col, w, true)
				_head(b, Vector2.RIGHT, col)
				for k in 3:
					draw_circle(b + Vector2(18 + k * 9, 0), 2.5, col)
				draw_arc(a + Vector2(10, 0), 14, 0, TAU, 20, Color(col, 0.5), 3, true)
			"pan":
				for d in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
					draw_line(c, c + d * 12, col, 4, true)
					_head(c + d * 12, d, col)
			"combo":
				# Three short arrows leaving one after another, then "x3".
				for k in 3:
					var p := c + Vector2(-30 + k * 16, 6 - k * 6)
					draw_line(p - Vector2(6, 0), p + Vector2(4, 0), Color(col, 0.5 + k * 0.25), 5, true)
					_head(p + Vector2(4, 0), Vector2.RIGHT, Color(col, 0.5 + k * 0.25))
				var f := get_theme_default_font()
				draw_string(f, c + Vector2(16, 8), "x3", HORIZONTAL_ALIGNMENT_LEFT, -1, 20, col)
			"zoom":
				draw_arc(c - Vector2(4, 4), 11, 0, TAU, 20, col, 4, true)
				draw_line(c + Vector2(4, 4), c + Vector2(14, 14), col, 5, true)

	func _head(at: Vector2, d: Vector2, col: Color) -> void:
		var perp := Vector2(-d.y, d.x)
		draw_colored_polygon(PackedVector2Array([at + d * 12, at - d * 2 + perp * 10, at - d * 2 - perp * 10]), col)
