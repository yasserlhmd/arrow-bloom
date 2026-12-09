class_name FreeRun
extends RefCounted
## Custom free run: the player picks every setting (board size, arrow count,
## arrow length, which special arrows appear, difficulty, lives) and plays
## either a Finite board (clear it to win) or an Infinite one, where every
## arrow that leaves is replaced by a new one that starts blocked.
##
## The boards and refills come from arrow_core (core/src/custom.rs), which
## guarantees the board always stays solvable. This script owns the setup
## screen, the settings (saved in Save.data["free_run"]) and the run itself;
## main.gd only routes its play events here when mode == "free".

const DIFFICULTIES := [["Easy", "zen"], ["Normal", "target"], ["Hard", "flame"], ["Expert", "star"]]
## Arrow length presets: label, icon, [min, max] cells.
const LENGTHS := [["Short", "minus", [1, 3]], ["Mixed", "arrow", [2, 5]], ["Long", "plus", [4, 8]]]
const TYPES := [
	["two_way", "Two-way", "twoway", BoardView.TWO_WAY_COLOR],
	["chain", "Chain", "chain", BoardView.CHAIN_COLOR],
	["coin", "Coin", "coin", BoardView.COIN_COLOR],
	["lock", "Locked", "lock", BoardView.LOCK_COLOR],
]
const DEFAULTS := {
	"width": 7, "height": 9, "arrows": 18, "length": 1,
	"two_way": false, "chain": false, "coin": false, "lock": false,
	"difficulty": 1, "infinite": false, "hearts": false,
}
const MIN_SIDE := 4   # keep in step with core/src/custom.rs
const MAX_SIDE := 16
const ACCENT := Color("#6366F1")
const SPAWN_DELAY := 0.3

var main: Node            # main.gd
var screen: Control
var _coin: Array          # header coin pill
var settings := DEFAULTS.duplicate()

# The run in play.
var run_seed := 1
var cleared := 0
var mistakes := 0
var hints := 0
var owed := 0              # refills the board had no room for yet
var rescues := 0           # stuck boards the safety net had to open (should stay 0)
var _rescuing := false
var finish_btn: Button
var editor: BoardEditor
## A fixed board (from the editor or a friend) instead of generated settings.
var fixed := {}
var from_editor := false
var hall_id := ""          # Puzzle Hall board in play ("" = not a Hall board)
var hall: PuzzleHall
var _won_sent := false
var _value_labels := {}   # setting -> Label
var _summary: Label


func _init(m: Node) -> void:
	main = m
	hall = PuzzleHall.new(m, self)
	var saved = Save.data.get("free_run", {})
	if saved is Dictionary:
		for k in DEFAULTS:
			if saved.has(k):
				settings[k] = saved[k]


static func available() -> bool:
	return LevelSource.custom_available()


static func max_arrows(w: int, h: int) -> int:
	return maxi(2, w * h * 2 / 5)  # same rule as custom::max_arrows


## Longest arrow Hard and Expert may use, so the board is full
## (same rule as custom::tuned_lengths).
func longest_len() -> int:
	var lens: Array = LENGTHS[int(settings["length"])][2]
	if int(settings["difficulty"]) < 2:
		return int(lens[1])
	var avg := float(int(settings["width"]) * int(settings["height"])) / maxf(1.0, float(settings["arrows"]))
	return clampi(maxi(int(lens[1]), ceili(avg * 2.5)), 2, 12)


func infinite() -> bool:
	return bool(settings["infinite"]) and fixed.is_empty()


func has_hearts() -> bool:
	return bool(settings["hearts"]) and fixed.is_empty()


func save_settings() -> void:
	var keep := {}
	for k in DEFAULTS:
		keep[k] = settings[k]
	keep["best"] = best()
	Save.data["free_run"] = keep
	Save.save()


func best() -> int:
	var saved = Save.data.get("free_run", {})
	return int(saved.get("best", 0)) if saved is Dictionary else 0


## Settings in the shape core/src/custom.rs reads.
func params() -> Dictionary:
	var lens: Array = LENGTHS[int(settings["length"])][2]
	return {
		"width": int(settings["width"]), "height": int(settings["height"]),
		"arrows": int(settings["arrows"]), "min_len": lens[0], "max_len": lens[1],
		"two_way": bool(settings["two_way"]), "chain": bool(settings["chain"]),
		"coin": bool(settings["coin"]), "lock": bool(settings["lock"]),
		"difficulty": int(settings["difficulty"]), "seed": run_seed,
	}


func title() -> String:
	return tr("Free run · %s%s") % ["∞ " if infinite() else "", tr(DIFFICULTIES[int(settings["difficulty"])][0])]


# ---------------------------------------------------------------- setup screen

## (Re)builds the setup screen with the current theme and shows it.
func open() -> void:
	if screen:
		screen.queue_free()
	screen = _build()
	main.add_child(screen)
	main.move_child(screen, main.play.get_index() + 1)
	main._show(screen)
	_fit_coin.call_deferred()


func _build() -> Control:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.name = "FreeRunSetup"
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	var side := 28.0
	Layout.column(root, main.COLUMN)
	v.offset_left = side
	v.offset_right = -side
	v.offset_top = 30
	v.offset_bottom = -30
	v.add_theme_constant_override("separation", 16)
	root.add_child(v)
	var hdr: Array = main._header(tr("Free run"), func(): main._show(main.home))
	v.add_child(hdr[0])
	hdr[1][1].text = str(Save.coins())
	_coin = hdr[1]

	# The settings scroll; a soft fade at the bottom edge shows there is more
	# below instead of a row of buttons that looks cut off.
	var frame := Control.new()
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	frame.clip_contents = true
	v.add_child(frame)
	var scroll := ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	frame.add_child(scroll)
	var fade := TextureRect.new()
	var grad := Gradient.new()
	var bgc: Color = main.pal["bg"]
	grad.set_color(0, Color(bgc, 0.0))
	grad.set_color(1, bgc)
	var gt := GradientTexture2D.new()
	gt.gradient = grad
	gt.fill_from = Vector2(0, 0)
	gt.fill_to = Vector2(0, 1)
	gt.width = 4
	gt.height = 64
	fade.texture = gt
	fade.stretch_mode = TextureRect.STRETCH_SCALE
	fade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fade.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	fade.offset_top = -40
	frame.add_child(fade)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 14)
	scroll.add_child(body)

	# What kind of run and how hard come first: they are the main choices
	# and must never sit half hidden at the bottom of the list.
	_section(body, "infinite", tr("Mode"))
	body.add_child(_segmented("infinite", [["Finite", "flag"], ["Infinite", "infinite"]]))

	_section(body, "target", tr("Difficulty"))
	body.add_child(_segmented("difficulty", DIFFICULTIES))

	_section(body, "grid", tr("Board"))
	body.add_child(_stepper("width", "width", tr("Width"), MIN_SIDE, MAX_SIDE))
	body.add_child(_stepper("height", "height", tr("Height"), MIN_SIDE, MAX_SIDE))
	body.add_child(_stepper("arrows", "arrow", tr("Arrows"), 2, 999))

	_section(body, "length", tr("Arrow length"))
	body.add_child(_segmented("length", LENGTHS))

	_section(body, "custom", tr("Arrow types"))
	var note: Label = main._label(tr("Plain arrows are always in. Add any of these:"), 22)
	note.modulate.a = 0.7
	body.add_child(note)
	var types := GridContainer.new()
	types.columns = 2
	types.add_theme_constant_override("h_separation", 12)
	types.add_theme_constant_override("v_separation", 12)
	for t in TYPES:
		types.add_child(_toggle(t[0], t[2], t[1], t[3]))
	body.add_child(types)

	_section(body, "heart", tr("Lives"))
	body.add_child(_segmented("hearts", [[tr("No limit"), "infinite"], [tr("3 hearts"), "heart"]]))

	_summary = main._label("", 22)
	_summary.modulate.a = 0.75
	body.add_child(_summary)
	var pad := Control.new()
	pad.custom_minimum_size.y = 36   # room to scroll the last line above the fade
	body.add_child(pad)

	var own := HBoxContainer.new()
	own.add_theme_constant_override("separation", 14)
	v.add_child(own)
	own.add_child(icon_button("pencil", tr("Design"), open_editor, null, 22))
	own.add_child(icon_button("inbox", tr("Friend's"), func(): BoardEditor.ask_code(main, self), null, 22))
	own.add_child(icon_button("star", tr("Hall"), func(): hall.open(), null, 22))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	v.add_child(row)
	var dice := icon_button("dice", tr("Surprise me"), _surprise, null, 26)
	dice.custom_minimum_size = Vector2(0, 96)
	row.add_child(dice)
	var go := icon_button("play", tr("Start"), func(): start(true), UiKit.CORAL, 34)
	go.custom_minimum_size = Vector2(0, 96)
	go.size_flags_stretch_ratio = 1.6
	row.add_child(go)
	_refresh()
	return root


func _section(parent: Control, icon: String, text: String) -> void:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	var ic := UiKit.Icon.new(icon, main._ink(), 34)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(ic)
	var l: Label = main._label(text, 28)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(l)
	parent.add_child(h)


## A button holding an icon beside its label.
func icon_button(icon: String, text: String, cb: Callable, color = null, font := 26) -> Button:
	var b: Button = main._button("", cb, font)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.custom_minimum_size.y = 76
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_theme_constant_override("separation", 10)
	b.add_child(h)
	var ink: Color = main.pal["button_text"] if color == null else Color.WHITE
	var ic := UiKit.Icon.new(icon, ink, font * 1.25)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	ic.name = "Icon"
	h.add_child(ic)
	var l := Label.new()
	l.text = text
	l.name = "Text"
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", font)
	l.add_theme_color_override("font_color", ink)
	h.add_child(l)
	if color != null:
		main._accent_button(b, color)
	return b


func _set_selected(b: Button, on: bool, color: Color) -> void:
	if on:
		main._accent_button(b, color)
	else:
		for st in ["normal", "hover", "pressed"]:
			b.remove_theme_stylebox_override(st)
	var ink: Color = Color.WHITE if on else main.pal["button_text"]
	var ic = b.find_child("Icon", true, false)
	if ic:
		ic.color = ink
		ic.queue_redraw()
	var l = b.find_child("Text", true, false)
	if l:
		l.add_theme_color_override("font_color", ink)


func _stepper(key: String, icon: String, text: String, lo: int, hi: int) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var ic := UiKit.Icon.new(icon, main._ink(), 36)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(ic)
	var l: Label = main._label(text, 26)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(l)
	var step := func(d: int):
		var top := hi if key != "arrows" else max_arrows(int(settings["width"]), int(settings["height"]))
		var by := d * (maxi(1, top / 25) if key == "arrows" else 1)
		settings[key] = clampi(int(settings[key]) + by, lo, top)
		_refresh()
	for d in [-1, 1]:
		var b: Button = main._button("", step.bind(d), 24)
		b.custom_minimum_size = Vector2(76, 64)
		var bi := UiKit.Icon.new("minus" if d < 0 else "plus", main.pal["button_text"], 30)
		bi.position = Vector2(23, 17)
		b.add_child(bi)
		UiKit.center_in_parent(bi)
		if d < 0:
			row.add_child(b)
			var val: Label = main._label("", 30)
			val.custom_minimum_size.x = 70
			row.add_child(val)
			_value_labels[key] = val
		else:
			row.add_child(b)
	return row


func _segmented(key: String, options: Array) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var buttons: Array[Button] = []
	for k in options.size():
		var b := icon_button(options[k][1], options[k][0], func(): pass, null, 22)
		b.custom_minimum_size.y = 70
		buttons.append(b)
		row.add_child(b)
	var pick := func(k: int):
		var val = k if typeof(DEFAULTS[key]) == TYPE_INT else k == 1
		settings[key] = val
		for j in buttons.size():
			_set_selected(buttons[j], j == k, ACCENT)
		_refresh()
	for k in buttons.size():
		buttons[k].pressed.connect(pick.bind(k))
	var cur: int = int(settings[key]) if typeof(DEFAULTS[key]) == TYPE_INT else (1 if settings[key] else 0)
	for j in buttons.size():
		_set_selected(buttons[j], j == cur, ACCENT)
	return row


func _toggle(key: String, icon: String, text: String, color: Color) -> Button:
	var b := icon_button(icon, text, func(): pass, null, 24)
	b.custom_minimum_size.y = 72
	b.pressed.connect(func():
		settings[key] = not bool(settings[key])
		_set_selected(b, settings[key], color)
		_refresh())
	_set_selected(b, settings[key], color)
	return b


func _refresh() -> void:
	var w := int(settings["width"])
	var h := int(settings["height"])
	settings["arrows"] = clampi(int(settings["arrows"]), 2, max_arrows(w, h))
	for k in _value_labels:
		_value_labels[k].text = str(settings[k])
	if _summary:
		var kinds := []
		for t in TYPES:
			if settings[t[0]]:
				kinds.append(t[1].to_lower())
		var lives := tr("3 hearts") if has_hearts() else tr("no hearts to lose")
		if infinite():
			_summary.text = tr("Infinite: every arrow you clear is replaced by a new one that starts blocked, so there is always a puzzle. %s. Best run: %d arrows.") % [lives.capitalize(), best()]
		else:
			_summary.text = tr("Finite: clear all %d arrows to win. %s.") % [int(settings["arrows"]), lives.capitalize()]
		if not kinds.is_empty():
			_summary.text += tr(" Special arrows: %s.") % ", ".join(kinds)
		var d := int(settings["difficulty"])
		var lens: Array = LENGTHS[int(settings["length"])][2]
		if d >= 2 and longest_len() > int(lens[1]):
			_summary.text += " " + tr("%s fills the whole board, so some arrows will be up to %d long.") % [tr(DIFFICULTIES[d][0]), longest_len()]
		elif d >= 2 and int(settings["arrows"]) < w * h / 6:
			_summary.text += " " + tr("Tip: %s is hardest with more arrows on the board.") % tr(DIFFICULTIES[d][0])
	save_settings()


func _surprise() -> void:
	var w := randi_range(5, 11)
	var h := randi_range(6, 13)
	settings["width"] = w
	settings["height"] = h
	settings["arrows"] = randi_range(mini(8, max_arrows(w, h)), max_arrows(w, h))
	settings["length"] = randi_range(0, LENGTHS.size() - 1)
	for t in TYPES:
		settings[t[0]] = randf() < 0.5
	settings["difficulty"] = randi_range(0, 3)
	open()


func open_editor() -> void:
	if not editor:
		editor = BoardEditor.new(main, self)
	editor.open()


# ---------------------------------------------------------------- the run

## Plays a fixed board: a test from the editor or a friend's shared board.
func play_board(l: Dictionary, title_text: String, test := false, from_hall := "") -> void:
	fixed = l.duplicate(true)
	from_editor = test
	hall_id = from_hall
	_won_sent = false
	cleared = 0
	mistakes = 0
	hints = 0
	owed = 0
	rescues = 0
	main.mode = "free"
	main.overlay.visible = false
	main._start_board(l.duplicate(true), title_text)


## Builds a board from the settings and starts it. new_seed = false replays
## the same board (Restart).
func start(new_seed := true) -> void:
	if not fixed.is_empty() and not new_seed:
		play_board(fixed, main.title_label.text, from_editor, hall_id)
		if hall_id != "":
			hall.record(hall_id, {"played": true})
		return
	fixed = {}
	hall_id = ""
	from_editor = false
	if not available():
		main._toast(tr("Free run needs the live puzzle engine, which isn't loaded here"))
		return
	if new_seed:
		run_seed = randi() % 2000000000 + 1
	save_settings()
	var l := LevelSource.custom_board(params())
	if l.is_empty() or l.get("arrows", []).is_empty():
		main._toast(tr("Couldn't build that board. Try other settings"))
		return
	cleared = 0
	mistakes = 0
	hints = 0
	owed = 0
	rescues = 0
	main.mode = "free"
	main._start_board(l, title())


## Called by main._start_board: free run's own HUD bits.
func setup_play() -> void:
	if not finish_btn:
		# Same size and look as Restart and Hint beside it.
		finish_btn = main._tool("flag", tr("Finish"), finish, Color("#14B8A6"))
		main.restart_btn.get_parent().add_child(finish_btn)
	finish_btn.visible = infinite()
	if not fixed.is_empty():
		main.coach.text = tr("Your board: clear every arrow to prove it can be solved.") if from_editor else tr("A board made by a friend. Clear every arrow.")
		return
	main.coach.text = (tr("Infinite: each arrow you clear brings a new blocked one. Tap Finish to end the run.") if infinite()
		else tr("Free run: clear the board. Hints are free here."))


func hide_play() -> void:
	if finish_btn:
		finish_btn.visible = false


func progress_text() -> String:
	return tr("Cleared %d") % cleared


## A blocked tap. Returns true when free run has handled it (no hearts).
func on_wrong(repeated: bool) -> bool:
	if repeated:
		return true
	mistakes += 1
	# Three blocked taps in a row: show where the way out is (hints are free
	# here), so a tight Expert board never feels like a dead end.
	if main.wrong_streak == 3 and fixed.is_empty():
		main.board.show_hint()
		main._toast(tr("This one can leave"))
	return not has_hearts()


func on_escaped(ids: Array) -> void:
	if not _rescuing:
		cleared += ids.size()
	if infinite():
		_refill(ids.size() + owed)


## Infinite: ask the core for as many new arrows as just left. Each starts
## blocked and keeps the board solvable.
func _refill(count: int) -> void:
	var b: BoardView = main.board
	var s: PuzzleState = b.state
	var arrows := []
	for a in b.level["arrows"]:
		arrows.append(_clean(a))
	var removed := []
	for r in s.removed:
		removed.append(r)
	var state := {
		"width": s.w, "height": s.h, "mask": b.level.get("mask", []),
		"arrows": arrows, "removed": removed, "params": params(),
		"seed": run_seed * 7919 + cleared, "count": count,
	}
	var got := LevelSource.custom_refill(state)
	for a in got:
		b.spawn(a, SPAWN_DELAY)
	owed = count - got.size()
	if got.size() < count and s.remaining == 0:
		main._toast(tr("No room for new arrows: board cleared!"))
	_ensure_move()


## Safety net for Infinite: the core only adds arrows that keep the board
## solvable, but if a board ever has arrows left and none can move, take out
## the arrow that holds up the most others and say so.
func _ensure_move(tries := 3) -> void:
	var b: BoardView = main.board
	var s: PuzzleState = b.state
	if s.remaining == 0 or not s.free_arrows().is_empty() or tries <= 0:
		return
	var pick := stuck_rescue(s)
	if pick < 0:
		return
	push_warning("Free run: no move left, rescuing arrow %d" % pick)
	rescues += 1
	_rescuing = true
	b.force_escape([pick])
	_rescuing = false
	main._toast(tr("No moves left, so one arrow was cleared for you"))
	_ensure_move(tries - 1)


## Which arrow to take out of a stuck board: the one blocking (or holding the
## key for) the most other arrows.
static func stuck_rescue(s: PuzzleState) -> int:
	var counts := {}
	for j in s.arrows.size():
		if s.removed[j]:
			continue
		var bl := s.blocker(j)
		if not bl.is_empty():
			counts[bl[0]] = counts.get(bl[0], 0) + 1
		var k: int = s.arrows[j]["key"]
		if k >= 0 and not s.removed[k]:
			counts[k] = counts.get(k, 0) + 2
	var best := -1
	for i in counts:
		if best < 0 or counts[i] > counts[best]:
			best = i
	if best < 0:
		for j in s.arrows.size():
			if not s.removed[j]:
				return j
	return best


## JSON numbers come back as floats; the core wants whole numbers.
static func _clean(a: Dictionary) -> Dictionary:
	var cells := []
	for c in a["cells"]:
		cells.append([int(c[0]), int(c[1])])
	var out := {"cells": cells, "dir": a["dir"], "kind": a.get("kind", "Normal"), "two_way": bool(a.get("two_way", false))}
	var k = a.get("key", null)
	if k != null:
		out["key"] = int(k)
	return out


func on_hint() -> void:
	hints += 1


## Ends an Infinite run (or reports a cleared Finite board).
func finish(out_of_hearts := false) -> void:
	var b: BoardView = main.board
	b.locked = true
	var new_best := infinite() and cleared > best()
	if new_best:
		var saved = Save.data.get("free_run", {})
		saved["best"] = cleared
		Save.data["free_run"] = saved
		save_settings()
	var title_text := tr("Out of hearts") if out_of_hearts else (tr("Run finished") if infinite() else tr("Bloomed!"))
	var stars := -1
	if not infinite() and not out_of_hearts:
		stars = 3 if mistakes == 0 else (2 if mistakes <= 2 else 1)
	var msg := tr("Arrows cleared: %d  ·  mis-taps: %d  ·  hints: %d") % [cleared, mistakes, hints]
	var extra := ""
	if infinite():
		extra = tr("New best run!") if new_best else tr("Best run: %d") % best()
	Analytics.track("free_run_end", {"cleared": cleared, "mistakes": mistakes, "infinite": infinite(), "time": main.elapsed})
	if not out_of_hearts and not infinite():
		Sfx.play("win")
	if not fixed.is_empty():
		var won := not out_of_hearts and b.state.remaining == 0
		if from_editor and won and editor:
			editor.beaten(fixed)
		var again := func(): start(false)
		var buttons := [[tr("Play again"), again, UiKit.CORAL, "restart"]]
		if hall_id != "":
			var id := hall_id
			if won and not _won_sent:
				_won_sent = true
				hall.record(id, {"won": true})
			var mine: Dictionary = hall.by_id.get(id, {}).get("mine", {}) if hall.by_id.get(id, {}).get("mine", null) is Dictionary else {}
			var liked := bool(mine.get("l", false))
			buttons = [
				[tr("Unlike") if liked else tr("Like this board"), func():
					hall.record(id, {"liked": not liked})
					if hall.by_id.has(id):
						var m2 = hall.by_id[id].get("mine", null)
						if not (m2 is Dictionary):
							m2 = {}
						m2["l"] = not liked
						hall.by_id[id]["mine"] = m2
					main._toast(tr("Thanks! Likes help good boards rise") if not liked else tr("Like removed"))
					main.overlay.visible = false
					finish(out_of_hearts), UiKit.CORAL, "heart"],
				[tr("Share it"), func():
					hall.record(id, {"shared": true})
					var text := tr("Try this Arrow Bloom board: %s%s%s") % [main.SHARE_URL, BoardCode.LINK_PREFIX, BoardCode.encode(fixed)]
					DisplayServer.clipboard_set(text)
					main._toast(tr("Link copied. Send it to a friend")), null, "share"],
				[tr("Play again"), again, null, "restart"],
				[tr("Back to the Puzzle Hall"), func(): hall.open(), null, "star"],
				["Report", func():
					hall.record(id, {"reported": true})
					main._toast(tr("Reported. We'll take a look")), null, "erase"],
			]
		if from_editor:
			buttons.insert(0, [tr("Back to editor"), open_editor, UiKit.CORAL if won else null, "pencil"])
			buttons[1][2] = null
			if won:
				msg += tr("\nYou beat your own board, so you can share it now.")
		buttons.append(["Home", func(): main._show(main.home), null, "home"])
		main._panel(title_text, msg, stars, extra, buttons)
		return
	main._panel(title_text, msg, stars, extra, [
		[tr("Play again"), func(): start(true), UiKit.CORAL, "restart"],
		[tr("Change settings"), open, null, "custom"],
		["Home", func(): main._show(main.home), null, "home"],
	])

func _fit_coin() -> void:
	if not _coin.is_empty() and is_instance_valid(_coin[0]):
		main._fit_pill(_coin)

