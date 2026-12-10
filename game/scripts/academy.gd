class_name Academy
extends RefCounted
## The Academy: short lessons for the techniques strong players use, with
## practice questions made fresh each time.
##
## How it is meant to feel:
## - Lessons arrive just in time. The first chapter is open from the start;
##   the rest unlock when a level first shows that pattern or arrow kind
##   (level "tags" from the generator, or a board check as a fallback), or
##   when the player reaches the level where it starts to matter.
## - Each lesson is a few short steps with a demo on a real board, then
##   practice. Practice difficulty rises with right answers and drops after a
##   miss, so it stays at the edge of what the player can do.
## - Medals: Bronze for 8 of 10 in practice, Silver for 4 of 5 in the mastery
##   check, Gold for 5 of 5 done quickly. Medals add up to an Academy rank.
## - A daily drill reviews skills that are due (1, 3, 7, 14, 30 days apart)
##   and pays a few coins once a day.
## - After the second loss on the same level, "Why did I lose?" names the
##   mistake behind the last mis-tap and offers a short practice.
## Lesson text lives in res://academy/lessons.json (English source, other
## languages through the normal translation files).

const ACCENT := Color("#2563EB")
const GOLD_MEDAL := Color("#E9B10A")
const SILVER_MEDAL := Color("#9AA4B2")
const BRONZE_MEDAL := Color("#C2773A")
const CHAPTERS := ["Read the board", "Find moves", "Plan ahead", "Special arrows", "Expert"]
const PRACTICE_N := 10
const PRACTICE_PASS := 8
const MASTERY_N := 5
const MASTERY_T := 0.75
const DAILY_N := 5
const DAILY_COINS := 15   # fallback; the real value is in balance.json

static func daily_coins() -> int:
	return Balance.i("rewards.academy_daily", DAILY_COINS)

const GOLD_SECONDS := 15.0   # average seconds per question for Gold
const REVIEW_DAYS := [1, 3, 7, 14, 30]
const RANKS := [[0, "Beginner"], [5, "Apprentice"], [12, "Board reader"], [22, "Planner"], [32, "Expert"], [42, "Arrow master"]]
## Generator recipe tags (agreed with the level-curve work) -> skill.
const TAG_SKILLS := {
	"spiral": "head", "long_blocker": "blk", "bottleneck": "fdir", "decoy": "can",
	"interlock": "new", "mirror": "solve", "picture": "solve", "hard": "tgt", "super_hard": "exam",
}
## Skills that also open once the player reaches this level.
const LEVEL_UNLOCK := {"cmb": 3, "fdir": 12, "free": 12, "new": 18, "tgt": 25, "solve": 25, "cyc": 35}
const FAILS_FOR_HELP := 2

var main: Node
var skills: Array = []
var by_id := {}
var screen: Control
var _coin: Array

# Lesson / session state.
var board: BoardView
var overlay: AcademyOverlay
var ab: Dictionary = {}          # the academy board on screen (engine form)
var _demo_gen := 0
var _skill := ""
var _step := 0
var _text: RichTextLabel
var _step_label: Label
var _next_btn: Button
var _prev_btn: Button

var _kind := ""                 # "practice", "mastery" or "daily"
var _queue: Array = []          # skill per question
var _qi := 0
var _right := 0
var _q: Dictionary = {}
var _answered := false
var _t := {}                    # skill -> current difficulty this session
var _q_start := 0
var _total_ms := 0
var _hearts := 3
var _taps := 0
var _bounced := false
var _prompt: Label
var _progress: Label
var _answers: HBoxContainer
var _feedback: Label
var _results: Array = []        # [skill, right]

var _last_fail := {}            # {key, arrow, tail} of the last loss


## Names kept in constants, listed here so the translation check sees them.
static func _i18n_keys() -> Array:
	return [TranslationServer.translate("Read the board"), TranslationServer.translate("Find moves"),
		TranslationServer.translate("Plan ahead"), TranslationServer.translate("Special arrows"), TranslationServer.translate("Expert"),
		TranslationServer.translate("Beginner"), TranslationServer.translate("Apprentice"), TranslationServer.translate("Board reader"),
		TranslationServer.translate("Planner"), TranslationServer.translate("Arrow master")]


func _init(m: Node) -> void:
	main = m
	var f := FileAccess.open("res://academy/lessons.json", FileAccess.READ)
	if f:
		var parsed = JSON.parse_string(f.get_as_text())
		if parsed is Array:
			skills = parsed
	for s in skills:
		by_id[s["id"]] = s


# ------------------------------------------------------------- progress

func _p() -> Dictionary:
	var p = Save.data.get("academy")
	if not p is Dictionary:
		p = {}
		Save.data["academy"] = p
	for k in ["skills", "fails"]:
		if not p.get(k) is Dictionary:
			p[k] = {}
	return p


func _s(id: String) -> Dictionary:
	var all: Dictionary = _p()["skills"]
	if not all.get(id) is Dictionary:
		all[id] = {"unlocked": false, "new": false, "lesson": false, "medal": 0, "box": 0, "due": "", "t": 0.15, "right": 0, "asked": 0}
	return all[id]


func medal(id: String) -> int:
	return int(_s(id).get("medal", 0))


func is_unlocked(id: String) -> bool:
	if not by_id.has(id):
		return false
	var ch := int(by_id[id]["chapter"])
	if ch == 0:
		return true
	if id == "exam":
		for s in skills:
			if s["id"] != "exam" and medal(s["id"]) < 1:
				return false
		return true
	if _s(id).get("unlocked", false):
		return true
	return LEVEL_UNLOCK.has(id) and int(Save.data.get("level", 1)) >= int(LEVEL_UNLOCK[id])


## Opens a skill and flags it as new. True if it was closed before.
func unlock(id: String) -> bool:
	if not by_id.has(id) or is_unlocked(id):
		return false
	var s := _s(id)
	s["unlocked"] = true
	s["new"] = true
	Save.save()
	return true


func unlock_hint(id: String) -> String:
	if id == "exam":
		return tr("Opens when every other skill has a medal")
	if int(by_id[id]["chapter"]) == 3:
		return tr("Opens when you first meet this arrow in a level")
	if LEVEL_UNLOCK.has(id):
		return tr("Opens at level %d, or when a level needs it") % int(LEVEL_UNLOCK[id])
	return tr("Opens when a level needs it")


func total_medals() -> int:
	var n := 0
	for s in skills:
		n += medal(s["id"])
	return n


## Medals in a saved Academy dictionary (for avatar unlocks without an Academy node).
static func medals_in(p) -> int:
	var n := 0
	if p is Dictionary and p.get("skills") is Dictionary:
		for k in p["skills"]:
			var e = p["skills"][k]
			if e is Dictionary:
				n += int(e.get("medal", 0))
	return n


func rank_name() -> String:
	var name := ""
	for r in RANKS:
		if total_medals() >= int(r[0]):
			name = r[1]
	return tr(name)


func daily_ready() -> bool:
	return String(_p().get("daily", "")) != Save._date()


## Something new to look at: a new lesson, or today's drill.
func has_news() -> bool:
	if daily_ready():
		return true
	for s in skills:
		if _s(s["id"]).get("new", false) and is_unlocked(s["id"]):
			return true
	return false


## Cloud save: two devices' Academy progress combined. Medals, finished
## lessons and unlocks keep the best of both; review dates and difficulty
## come from the newer copy.
static func merge(a, b, b_newer: bool) -> Dictionary:
	var pa: Dictionary = a if a is Dictionary else {}
	var pb: Dictionary = b if b is Dictionary else {}
	var newer := pb if b_newer else pa
	var older := pa if b_newer else pb
	var out := older.duplicate(true)
	for k in newer:
		out[k] = newer[k] if not newer[k] is Dictionary else newer[k].duplicate(true)
	out["daily"] = Save.maxs(str(pa.get("daily", "")), str(pb.get("daily", "")))
	var sa: Dictionary = pa.get("skills") if pa.get("skills") is Dictionary else {}
	var sb: Dictionary = pb.get("skills") if pb.get("skills") is Dictionary else {}
	var sk := {}
	for id in sa.keys() + sb.keys():
		var x: Dictionary = sa.get(id) if sa.get(id) is Dictionary else {}
		var y: Dictionary = sb.get(id) if sb.get(id) is Dictionary else {}
		var n: Dictionary = (y if b_newer else x).duplicate()
		if n.is_empty():
			n = (x if b_newer else y).duplicate()
		n["medal"] = maxi(int(x.get("medal", 0)), int(y.get("medal", 0)))
		n["lesson"] = x.get("lesson", false) == true or y.get("lesson", false) == true
		n["unlocked"] = x.get("unlocked", false) == true or y.get("unlocked", false) == true
		sk[id] = n
	out["skills"] = sk
	return out


# ---------------------------------------------------- hooks from the game

## Called when a level starts. Unlocks lessons for what this board shows.
func on_board(level: Dictionary, st: PuzzleState) -> void:
	var found := []
	for tag in level.get("tags", []):
		if TAG_SKILLS.has(String(tag)):
			found.append(TAG_SKILLS[String(tag)])
	# Fallback board check until every level carries tags.
	var free := 0
	for i in st.arrows.size():
		var a: Dictionary = st.arrows[i]
		if a["len"] >= 9:
			found.append("head")
		if a["two_way"]:
			found.append("two")
		if a["key"] >= 0:
			found.append("lock")
		if a["kind"] == "Chain":
			found.append("chn")
		if st.is_free(i):
			free += 1
	if st.arrows.size() >= 20 and free * 100 <= st.arrows.size() * 15:
		found.append("fdir")
	for id in LEVEL_UNLOCK:
		if int(Save.data.get("level", 1)) >= int(LEVEL_UNLOCK[id]) and not _s(id).get("unlocked", false):
			found.append(id)
	var fresh := []
	for id in found:
		if unlock(id):
			fresh.append(id)
		elif LEVEL_UNLOCK.has(id) and not _s(id).get("unlocked", false):
			_s(id)["unlocked"] = true
			_s(id)["new"] = true
			fresh.append(id)
	if not fresh.is_empty():
		Save.save()
		main._toast(tr("New in the Academy: %s") % tr(by_id[fresh[0]]["name"]))


func note_fail(key: String, arrow: int, tail: bool) -> void:
	var fails: Dictionary = _p()["fails"]
	fails[key] = int(fails.get(key, 0)) + 1
	_last_fail = {"key": key, "arrow": arrow, "tail": tail}
	Save.save()


func fails_for(key: String) -> int:
	return int(_p()["fails"].get(key, 0))


## The skill behind a mis-tap, and a plain explanation.
func diagnose(st: PuzzleState, i: int, tail: bool) -> Array:
	if i < 0 or i >= st.arrows.size():
		return ["can", tr("Before each tap, walk your eye from the triangle to the edge. Any piece of another arrow on that line blocks it.")]
	var a: Dictionary = st.arrows[i]
	if st.is_locked(i):
		return ["lock", tr("That arrow was locked. A locked arrow waits for the key arrow of the same colour, even when its path is clear.")]
	var b := st.blocker(i, tail)
	if a["two_way"] and st.blocker(i, not tail).is_empty():
		return ["two", tr("That blue arrow could leave from its other end. Tap near the end whose path is clear.")]
	if b.is_empty():
		return ["free", tr("Look for arrows that are free right now: their path reaches the edge.")]
	var other: Dictionary = st.arrows[b[0]]
	var hit: Vector2i = a["cells"][0] + a["tail_dir"] * (b[1] + 1) if tail else a["cells"][a["len"] - 1] + a["dir"] * (b[1] + 1)
	var hit_head: bool = hit == other["cells"][other["len"] - 1]
	if other["len"] >= 5 and not hit_head:
		return ["blk", tr("It hit the body of a long arrow whose head was far away. Follow a body to its triangle to see which arrow it belongs to.")]
	if b[1] >= 3:
		return ["can", tr("The blocker was %d cells away. Always walk your eye all the way to the edge, not just a few cells.") % b[1]]
	if a["len"] >= 5:
		return ["dir", tr("Long arrows can fool the eye. Only the triangle tells you where an arrow goes, not the way its body runs.")]
	return ["tgt", tr("When no arrow looks free, pick one and ask who blocks it, then who blocks that one. The end of that chain is free.")]


func explain_loss() -> void:
	var st: PuzzleState = main.board.state
	var d := diagnose(st, int(_last_fail.get("arrow", -1)), bool(_last_fail.get("tail", false)))
	var id: String = d[0]
	if not by_id.has(id):
		id = "can"
	unlock(id)
	main._panel(tr("Why did I lose?"), d[1], -1, "", [
		[tr("Practise: %s") % tr(by_id[id]["name"]), func(): main.overlay.visible = false; open_skill(id, true), ACCENT, "school"],
		[tr("Back"), func(): main._show_lose(), null],
	])


# ------------------------------------------------------------- hub screen

func open() -> void:
	_demo_gen += 1
	if screen and is_instance_valid(screen):
		screen.queue_free()
	screen = _build_hub()
	main.add_child(screen)
	main.move_child(screen, main.play.get_index() + 1)
	main._show(screen)
	main._fit_pill.call_deferred(_coin)


## "Words to know": the glossary page (words.gd). back = where Back goes.
func open_words(back: Callable, focus := "") -> void:
	_demo_gen += 1
	var v := _frame(tr("Words to know"), back)
	var intro: Label = main._label(tr("Every word in the game, with what it means."), 22)
	intro.modulate.a = 0.75
	v.add_child(intro)
	v.add_child(Words.build_list(Color(main.pal["ink"]), main.is_layout_rtl(), focus))


func _frame(title: String, back: Callable) -> VBoxContainer:
	if screen and is_instance_valid(screen):
		screen.queue_free()
	screen = Control.new()
	screen.set_anchors_preset(Control.PRESET_FULL_RECT)
	screen.name = "Academy"
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	var side := 28.0
	Layout.column(screen, main.COLUMN)
	v.offset_left = side
	v.offset_right = -side
	v.offset_top = 30
	v.offset_bottom = -30
	v.add_theme_constant_override("separation", 14)
	screen.add_child(v)
	var hdr: Array = main._header(title, back)
	v.add_child(hdr[0])
	hdr[1][1].text = str(Save.coins())
	_coin = hdr[1]
	main.add_child(screen)
	main.move_child(screen, main.play.get_index() + 1)
	main._show(screen)
	main._fit_pill.call_deferred(_coin)
	return v


func _build_hub() -> Control:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.name = "Academy"
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	var side := 28.0
	Layout.column(root, main.COLUMN)
	v.offset_left = side
	v.offset_right = -side
	v.offset_top = 30
	v.offset_bottom = -30
	v.add_theme_constant_override("separation", 14)
	root.add_child(v)
	var hdr: Array = main._header(tr("Academy"), func(): main._show(main.home))
	v.add_child(hdr[0])
	hdr[1][1].text = str(Save.coins())
	_coin = hdr[1]

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	main._touch_scroll_fix(scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 12)
	scroll.add_child(body)

	var rank: Label = main._label(tr("Rank: %s  ·  medals: %d of %d") % [rank_name(), total_medals(), skills.size() * 3], 26)
	body.add_child(rank)
	var daily: Button
	if daily_ready():
		daily = main._button(tr("Daily quiz: 5 questions, +%d coins") % daily_coins(), func(): start_session("daily", ""), 28)
		main._accent_button(daily, UiKit.GREEN)
		main._icon_label(daily, "daily", true)
	else:
		daily = main._button(tr("Daily quiz done. Come back tomorrow."), func(): pass, 24)
		daily.disabled = true
	body.add_child(daily)
	var words: Button = main._button(tr("Words to know"), func(): open_words(open), 26)
	main._icon_label(words, "hint", false)
	words.name = "WordsButton"
	body.add_child(words)

	for ch in CHAPTERS.size():
		var head: Label = main._label(tr(CHAPTERS[ch]), 30)
		head.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if not main.is_layout_rtl() else HORIZONTAL_ALIGNMENT_RIGHT
		head.modulate.a = 0.75
		body.add_child(head)
		for s in skills:
			if int(s["chapter"]) == ch:
				body.add_child(_skill_row(s))
	return root


func _skill_row(s: Dictionary) -> Control:
	var id: String = s["id"]
	var open_ := is_unlocked(id)
	var b: Button = main._button("", func(): open_skill(id), 24)
	b.custom_minimum_size = Vector2(0, 112)
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	h.offset_left = 18
	h.offset_right = -18
	h.add_theme_constant_override("separation", 16)
	b.add_child(h)
	var ink := Color(main.pal["button_text"])
	var ic := UiKit.Icon.new("school" if open_ else "lock", ink if open_ else Color(ink, 0.45), 44)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(ic)
	var tv := VBoxContainer.new()
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.alignment = BoxContainer.ALIGNMENT_CENTER
	tv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(tv)
	var n := Label.new()
	n.text = tr(s["name"])
	n.add_theme_font_size_override("font_size", 28)
	n.add_theme_color_override("font_color", ink if open_ else Color(ink, 0.5))
	n.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tv.add_child(n)
	var sub := Label.new()
	sub.text = tr(s["sub"]) if open_ else unlock_hint(id)
	sub.add_theme_font_size_override("font_size", 19)
	sub.add_theme_color_override("font_color", Color(ink, 0.65 if open_ else 0.45))
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tv.add_child(sub)
	if open_ and _s(id).get("new", false):
		var tag := Label.new()
		tag.text = tr("New")
		tag.add_theme_font_size_override("font_size", 20)
		tag.add_theme_color_override("font_color", Color.WHITE)
		var sb := StyleBoxFlat.new()
		sb.bg_color = UiKit.CORAL
		sb.set_corner_radius_all(12)
		sb.set_content_margin_all(6)
		tag.add_theme_stylebox_override("normal", sb)
		tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.add_child(tag)
	var mv := MedalView.new()
	mv.medal = medal(id)
	mv.ink = Color(ink, 0.25)
	mv.custom_minimum_size = Vector2(96, 40)
	mv.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(mv)
	return b


func open_skill(id: String, practise_now := false) -> void:
	if not is_unlocked(id):
		main._toast(unlock_hint(id))
		return
	var s := _s(id)
	if s.get("new", false):
		s["new"] = false
		Save.save()
	if practise_now and s.get("lesson", false):
		start_session("practice", id)
		return
	if not s.get("lesson", false):
		open_lesson(id)
		return
	var m := medal(id)
	var status: String = [tr("No medal yet. Score %d of %d in practice for Bronze.") % [PRACTICE_PASS, PRACTICE_N],
		tr("Bronze. Pass the mastery check for Silver or Gold."),
		tr("Silver. Get 5 of 5 quickly in the mastery check for Gold."),
		tr("Gold. You've mastered this skill.")][clampi(m, 0, 3)]
	var buttons := [[tr("Practice: %d questions") % PRACTICE_N, func(): start_session("practice", id), ACCENT, "target"]]
	if m >= 1:
		buttons.append([tr("Mastery check: %d hard questions") % MASTERY_N, func(): start_session("mastery", id), GOLD_MEDAL, "trophy"])
	buttons.append([tr("Watch the lesson again"), func(): open_lesson(id), null, "school"])
	buttons.append([tr("Close"), func(): main.overlay.visible = false, null, "close"])
	main._panel(tr(by_id[id]["name"]), tr(by_id[id]["sub"]) + "\n\n" + status, -1, "", buttons)


# ---------------------------------------------------------- lesson player

func _board_area(v: VBoxContainer) -> void:
	var area := Control.new()
	area.size_flags_vertical = Control.SIZE_EXPAND_FILL
	area.custom_minimum_size.y = 360
	v.add_child(area)
	board = BoardView.new()
	board.full_celebration = false
	board.recording = false
	board.set_anchors_preset(Control.PRESET_FULL_RECT)
	area.add_child(board)
	overlay = AcademyOverlay.new()
	overlay.board = board
	overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.picked.connect(_on_pick)
	board.add_child(overlay)
	board.wrong_tap.connect(_on_board_wrong)
	board.escaped.connect(_on_board_escaped)
	board.cleared.connect(_on_board_cleared)
	board.combo_ended.connect(_on_board_combo_ended)
	board.combo_pay = false


func open_lesson(id: String) -> void:
	main.overlay.visible = false
	_skill = id
	_kind = "lesson"
	var v := _frame(tr(by_id[id]["name"]), open)
	_step_label = main._label("", 22)
	_step_label.modulate.a = 0.6
	v.add_child(_step_label)
	_board_area(v)
	_text = RichTextLabel.new()
	_text.bbcode_enabled = true
	_text.fit_content = true
	_text.scroll_active = false
	_text.add_theme_font_size_override("normal_font_size", 26)
	_text.add_theme_font_size_override("bold_font_size", 26)
	_text.add_theme_color_override("default_color", Color(main.pal.get("ink", "#2B2D42")))
	_text.custom_minimum_size.y = 150
	v.add_child(_text)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	v.add_child(row)
	_prev_btn = main._button(tr("Back"), func(): _show_step(_step - 1), 26)
	_prev_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(_prev_btn)
	var again: Button = main._button(tr("Show me"), func(): _show_step(_step), 26)
	again.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main._icon_label(again, "play", false)
	row.add_child(again)
	_next_btn = main._button(tr("Next"), func(): _next_step(), 26)
	_next_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main._accent_button(_next_btn, ACCENT)
	row.add_child(_next_btn)
	_show_step.call_deferred(0)


func _steps() -> Array:
	return by_id[_skill]["steps"]


func _next_step() -> void:
	if _step + 1 < _steps().size():
		_show_step(_step + 1)
		return
	_s(_skill)["lesson"] = true
	Save.save()
	start_session("practice", _skill)


func _show_step(i: int) -> void:
	if not is_instance_valid(board):
		return
	_step = clampi(i, 0, _steps().size() - 1)
	var st: Dictionary = _steps()[_step]
	_step_label.text = tr("Step %d of %d") % [_step + 1, _steps().size()]
	_text.text = tr(st["t"])
	_prev_btn.disabled = _step == 0
	_next_btn.text = tr("Next") if _step + 1 < _steps().size() else tr("Practise now")
	ab = AcademyEngine.lesson_board(st["b"])
	board.locked = false
	board.load_level(AcademyEngine.to_level(ab), main.pal)
	overlay.clear()
	overlay.hl = st.get("hl", [])
	overlay.star = int(st.get("star", -1))
	overlay.queue_redraw()
	if st.has("demo"):
		_play_demo(st["demo"])


func _wait(s: float) -> void:
	await main.get_tree().create_timer(s).timeout


func _play_demo(cmds: Array) -> void:
	_demo_gen += 1
	var gen := _demo_gen
	board.locked = true
	await _wait(0.7)
	for c in cmds:
		if gen != _demo_gen or not is_instance_valid(board):
			return
		var op: String = c[0]
		var i: int = int(c[1]) if c.size() > 1 else -1
		match op:
			"ray":
				overlay.add_ray(i, false)
				await _wait(0.9)
			"rayT":
				overlay.add_ray(i, true)
				await _wait(0.9)
			"fly", "bounce", "chain":
				overlay.rays.clear()
				board._tap(i, 0 if board.state.arrows[i]["two_way"] else -1)
				await _wait(1.0)
			"quick":
				# Fast enough to keep a combo going (Combo.WINDOW).
				overlay.rays.clear()
				board._tap(i, 0 if board.state.arrows[i]["two_way"] else -1)
				await _wait(0.6)
			"wait":
				# Long enough for a combo to run out.
				await _wait(Combo.WINDOW + 0.8)
			"flyT":
				overlay.rays.clear()
				board._tap(i, 1)
				await _wait(1.0)
			"slideGlow":
				board.start_slide()
				await _wait(1.4)
			"slide":
				overlay.rays.clear()
				board.slide_arrow(i)
				board.stop_slide()
				await _wait(1.0)
			"trace":
				await overlay.trace(i, c.size() > 2 and bool(c[2]))
				await _wait(0.3)
			"scan":
				overlay.add_scan(i, int(c[2]))
				await _wait(1.0)
			"scanAll":
				for k in (board.state.h if i % 2 == 1 else board.state.w):
					overlay.add_scan(i, k)
					await _wait(0.12)
				await _wait(0.8)
			"free":
				overlay.marks.clear()
				for f in board.state.free_arrows():
					overlay.marks[f] = UiKit.GREEN
				overlay.queue_redraw()
				await _wait(1.2)
			"wave":
				var ids := board.state.free_arrows()
				overlay.marks.clear()
				if not ids.is_empty():
					board.force_escape(ids)
				await _wait(1.1)
			"waves":
				overlay.labels.clear()
				var w := AcademyEngine.waves(ab, false, board.state.removed.duplicate())
				for k in w.size():
					if w[k] >= 0:
						overlay.labels[k] = str(int(w[k]) + 1)
				overlay.queue_redraw()
				await _wait(1.6)
			"playAll":
				overlay.labels.clear()
				while board.state.remaining > 0 and gen == _demo_gen:
					var f := board.state.free_arrows()
					if f.is_empty():
						break
					for k in f:
						if gen != _demo_gen:
							return
						if not board.state.removed[k]:
							board._tap(k)
							await _wait(0.3)
					await _wait(0.5)
			"knot":
				var kn := AcademyEngine.knot(ab)
				overlay.knot = kn.get("loop", [])
				overlay.queue_redraw()
				await _wait(1.4)
	if gen == _demo_gen and is_instance_valid(board):
		board.locked = false


# ------------------------------------------------------- practice sessions

func start_session(kind: String, id: String) -> void:
	main.overlay.visible = false
	_demo_gen += 1
	_kind = kind
	_skill = id
	_queue.clear()
	_t.clear()
	_results.clear()
	match kind:
		"practice":
			for k in PRACTICE_N:
				_queue.append(id)
		"mastery":
			for k in MASTERY_N:
				_queue.append(id)
		"daily":
			_queue = _daily_queue()
	if _queue.is_empty():
		open()
		return
	_qi = 0
	_right = 0
	_total_ms = 0
	var title := tr("Daily quiz") if kind == "daily" else (tr("Mastery check") if kind == "mastery" else tr("Practice")) + ": " + tr(by_id[id]["name"])
	var v := _frame(title, open)
	_progress = main._label("", 22)
	_progress.modulate.a = 0.6
	v.add_child(_progress)
	_prompt = main._label("", 26)
	_prompt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_prompt)
	_board_area(v)
	_feedback = main._label("", 24)
	_feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_feedback.custom_minimum_size.y = 64
	v.add_child(_feedback)
	_answers = HBoxContainer.new()
	_answers.add_theme_constant_override("separation", 12)
	_answers.custom_minimum_size.y = 86
	v.add_child(_answers)
	_next_question.call_deferred()


## Skills due for review first, then the weakest open ones.
func _daily_queue() -> Array:
	var today := Save._date()
	var due := []
	var pool := []
	for s in skills:
		var id: String = s["id"]
		if not is_unlocked(id) or id == "exam":
			continue
		var p := _s(id)
		if int(p.get("medal", 0)) >= 1 and String(p.get("due", "")) <= today:
			due.append(id)
		pool.append(id)
	if pool.is_empty():
		return []
	pool.sort_custom(func(a, b): return float(_s(a).get("t", 0.15)) < float(_s(b).get("t", 0.15)))
	var q := []
	var src := due + pool
	var k := 0
	while q.size() < DAILY_N:
		q.append(src[k % src.size()])
		k += 1
	return q


func _diff(id: String) -> float:
	if not _t.has(id):
		var base := float(_s(id).get("t", 0.15))
		_t[id] = maxf(base, MASTERY_T) if _kind == "mastery" else base
	return _t[id]


func _next_question() -> void:
	if not is_instance_valid(board):
		return
	if _qi >= _queue.size():
		_finish_session()
		return
	var id: String = _queue[_qi]
	var t := _diff(id)
	_q = {}
	var seed := int(Time.get_unix_time_from_system()) % 100000 * 31 + _qi * 977 + randi() % 1000
	var tt := t
	while _q.is_empty() and tt >= -0.01:
		_q = AcademyEngine.build(id, seed, tt)
		tt -= 0.15
	if _q.is_empty():
		_qi += 1
		_next_question()
		return
	_q["skill"] = id
	ab = _q["b"]
	_answered = false
	_hearts = int(_q.get("hearts", 3))
	_taps = 0
	_bounced = false
	board.load_level(AcademyEngine.to_level(ab), main.pal)
	overlay.clear()
	overlay.hl = [int(_q["hl"])] if _q.has("hl") else []
	overlay.star = int(_q.get("star", -1))
	overlay.xmark = int(_q.get("x", -1))
	if _q.has("ring"):
		overlay.ring = _q["ring"]
	overlay.queue_redraw()
	_progress.text = tr("Question %d of %d  ·  right: %d") % [_qi + 1, _queue.size(), _right]
	_feedback.text = ""
	_prompt.text = _prompt_for(_q)
	for c in _answers.get_children():
		c.queue_free()
	var play: bool = _q["ask"] == "play"
	board.locked = not play
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP if _q["ask"] in ["tap_head", "tap_arrow", "multi"] else Control.MOUSE_FILTER_IGNORE
	match _q["ask"]:
		"choice":
			var names := [tr("Goes up"), tr("Goes right"), tr("Goes down"), tr("Goes left")]
			for d in 4:
				_answer_btn(names[d], func(): _check(d == int(_q["ans"])))
		"yn":
			_answer_btn(tr("Yes"), func(): _check(bool(_q["ans"])))
			_answer_btn(tr("No"), func(): _check(not bool(_q["ans"])))
		"two4":
			for opt in [["h", tr("Head end")], ["t", tr("Tail end")], ["b", tr("Both ends")], ["n", tr("Neither")]]:
				var key: String = opt[0]
				_answer_btn(opt[1], func(): _check(key == String(_q["ans"])))
		"multi":
			var done := _answer_btn(tr("Done"), func(): _check_multi())
			main._accent_button(done, ACCENT)
		"play":
			_update_hearts()
	_combo_end = 0
	_combo_why = ""
	_q_start = Time.get_ticks_msec()


func _prompt_for(q: Dictionary) -> String:
	var id: String = q["skill"]
	var t: String = tr(by_id[id]["ex"])
	match q["ask"]:
		"choice": t = tr("Where will the marked arrow fly?")
		"tap_head": t = tr("The ringed cell is part of an arrow. Tap that arrow.")
		"tap_arrow": t = tr("The marked arrow is blocked. Tap the arrow blocking it.")
		"two4": t = tr("Which end of the marked blue arrow can leave right now?")
		"yn":
			if id == "cyc":
				t = tr("Can this whole board be cleared?")
			else:
				t = tr("Can the marked arrow fly right now?")
		"multi":
			if q.get("chain_q", false):
				t = tr("Which arrows fly out with the marked orange arrow? Tap them, then Done.")
			elif q.has("x"):
				t = tr("Imagine the marked arrow flew. Tap every arrow it frees, then Done (or Done with none).")
			elif q.has("dir"):
				t = tr("Tap every arrow that can fly out to the %s right now, then Done.") % [tr("top"), tr("right"), tr("bottom"), tr("left")][int(q["dir"])]
			else:
				t = tr("Tap every free arrow, then Done.")
			if q.get("show_count", false):
				t += " " + tr("(%d to find)") % q["set"].size()
		"play":
			if q.get("mode", "") == "combo":
				t = tr("Make a combo of x%d: clear arrows one after another, each within %s seconds. No mis-taps.") % [int(q["need"]), Combo._secs()]
			elif q.get("mode", "") == "target":
				t = tr("Get the target arrow out with no bounces, using only the arrows you need.")
			else:
				t = tr("Clear the whole board. You have %d hearts.") % int(q.get("hearts", 3))
	return t


func _answer_btn(text: String, cb: Callable) -> Button:
	var b: Button = main._button(text, cb, 24)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.custom_minimum_size.y = 80
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_answers.add_child(b)
	return b


func _update_hearts() -> void:
	if _q.get("mode", "") == "clear":
		_feedback.text = tr("Hearts: %d") % _hearts
		_feedback.add_theme_color_override("font_color", Color("#E5484D"))


func _on_pick(i: int) -> void:
	if _answered or _q.is_empty():
		return
	match _q["ask"]:
		"tap_head", "tap_arrow":
			if i >= 0:
				_check(i == int(_q["ans"]), i)
		"multi":
			if i < 0:
				return
			if overlay.marks.has(i):
				overlay.marks.erase(i)
			else:
				overlay.marks[i] = ACCENT
			overlay.queue_redraw()
			Sfx.play("tick")


func _check_multi() -> void:
	var picked := overlay.marks.keys()
	var want: Array = _q["set"]
	var ok := picked.size() == want.size()
	for i in picked:
		if not i in want:
			ok = false
	_check(ok)


func _on_board_wrong(arrow: int, repeated: bool) -> void:
	if _kind == "lesson" or _answered or _q.get("ask", "") != "play":
		return
	_bounced = true
	if repeated:
		return
	_hearts -= 1
	_update_hearts()
	if _q.get("mode", "") == "combo":
		_combo_why = "blocked"
	if _q.get("mode", "") in ["target", "combo"] or _hearts <= 0:
		board.locked = true
		_check(false)


func _on_board_escaped(ids: Array, _cells: int, _coins: int, _chain: bool) -> void:
	if _kind == "lesson" or _answered or _q.get("ask", "") != "play" or board.remote:
		return
	_taps += 1
	if _q.get("mode", "") == "combo":
		if board.combo >= int(_q["need"]):
			board.locked = true
			_check(true)
		elif board.state.remaining == 0:
			board.locked = true
			_check(false)
		return
	if _q.get("mode", "") == "target":
		if int(_q["star"]) in ids:
			board.locked = true
			_check(not _bounced and _taps <= _q["need"].size() + 1)
		elif _taps > _q["need"].size() + 1:
			board.locked = true
			_check(false)


## Combo practice fails when the combo runs out of time before "need".
## (A mis-tap fails it in _on_board_wrong.)
var _combo_end := 0
var _combo_why := ""

func _on_board_combo_ended(n: int, why: String) -> void:
	if _kind == "lesson" or _answered or _q.get("mode", "") != "combo":
		return
	_combo_end = n
	_combo_why = why
	if why == "time":
		board.locked = true
		_check(false)


func _on_board_cleared() -> void:
	if _kind == "lesson":
		if is_instance_valid(_text):
			main._toast(tr("Nice! Tap Next when you're ready."))
		return
	if not _answered and _q.get("ask", "") == "play" and _q.get("mode", "") == "clear":
		_check(true)


func _check(ok: bool, picked := -1) -> void:
	if _answered:
		return
	_answered = true
	board.locked = true
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_total_ms += Time.get_ticks_msec() - _q_start
	var id: String = _q["skill"]
	var p := _s(id)
	p["asked"] = int(p.get("asked", 0)) + 1
	_t[id] = clampf(_t.get(id, 0.15) + (0.08 if ok else -0.1), 0.0, 1.0)
	if ok:
		_right += 1
		p["right"] = int(p.get("right", 0)) + 1
		Sfx.play("pop")
		_feedback.text = tr("Right!")
		_feedback.add_theme_color_override("font_color", UiKit.GREEN)
	else:
		Sfx.play("thud")
		_feedback.text = _explain(picked)
		_feedback.add_theme_color_override("font_color", Color("#E5484D"))
	_results.append([id, ok])
	for c in _answers.get_children():
		c.queue_free()
	var last := _qi + 1 >= _queue.size()
	var nb: Button = main._button(tr("See results") if last else tr("Next question"), func():
		_qi += 1
		_next_question(), 26)
	nb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main._accent_button(nb, ACCENT)
	_answers.add_child(nb)


## Shows the right answer on the board and says why in one line.
func _explain(picked: int) -> String:
	var q := _q
	var o := AcademyEngine.occ(ab, board.state.removed)
	match q["ask"]:
		"choice":
			var i: int = q["hl"]
			overlay.add_ray(i, false, true)
			return tr("Follow the triangle, not the body: it flies %s.") % [tr("up"), tr("right"), tr("down"), tr("left")][int(q["ans"])]
		"yn":
			if q["skill"] == "cyc":
				if not q["knot"].is_empty():
					overlay.knot = q["knot"]["loop"]
					overlay.queue_redraw()
					return tr("These arrows wait for each other forever: a knot.")
				var w := AcademyEngine.waves(ab)
				for k in w.size():
					overlay.labels[k] = str(int(w[k]) + 1)
				overlay.queue_redraw()
				return tr("No knot: it clears wave by wave (the numbers show the waves).")
			var i: int = q["hl"]
			overlay.add_ray(i, false)
			if int(ab["arrows"][i]["key"]) >= 0 and board.state.is_locked(i):
				overlay.marks[int(ab["arrows"][i]["key"])] = GOLD_MEDAL
				return tr("Locked: it waits for its key (marked), even with a clear path.")
			return tr("Its path is clear all the way to the edge.") if q["ans"] else tr("Blocked: something sits on its line before the edge.")
		"tap_head":
			overlay.marks[int(q["ans"])] = UiKit.GREEN
			overlay.trace(int(q["ans"]), false)
			return tr("Follow the line cell by cell from the ring. This is the arrow.")
		"tap_arrow":
			overlay.add_ray(int(q["hl"]), false)
			overlay.marks[int(q["ans"])] = UiKit.GREEN
			return tr("The first piece on its line is the blocker (marked green).")
		"two4":
			overlay.add_ray(int(q["hl"]), false)
			overlay.add_ray(int(q["hl"]), true)
			return tr("Check both lines: each end leaves only if its own line is clear.")
		"multi":
			var want: Array = q["set"]
			var picked_set := overlay.marks.keys()
			overlay.marks.clear()
			for i in want:
				overlay.marks[i] = UiKit.GREEN
			for i in picked_set:
				if not i in want:
					overlay.marks[i] = Color("#E5484D")
			overlay.queue_redraw()
			if want.is_empty():
				return tr("None this time: nothing was waiting on that space.")
			return tr("Green: the right ones. Red: picked by mistake.")
		"play":
			if q.get("mode", "") == "combo":
				if _combo_why == "blocked":
					return tr("A mis-tap ends the combo. Tap only arrows whose path is clear.")
				if _combo_why == "time":
					return tr("Too slow: the combo ended at x%d. Find the next free arrow while the last one flies.") % _combo_end
				return tr("The board ran out before x%d. Next time keep the taps coming faster.") % int(q["need"])
			if q.get("mode", "") == "target":
				for i in q["need"]:
					overlay.marks[i] = GOLD_MEDAL
				overlay.queue_redraw()
				return tr("Work backwards from the target: only the marked arrows had to leave before it.")
			return tr("Out of hearts. Before each tap, walk the line from the triangle to the edge.")
	return ""


func _finish_session() -> void:
	var n := _queue.size()
	var title := tr("%d of %d right") % [_right, n]
	var body := ""
	var extra := ""
	var buttons := []
	var avg := float(_total_ms) / 1000.0 / maxf(1.0, float(n))
	match _kind:
		"practice":
			var p := _s(_skill)
			p["t"] = _t.get(_skill, p.get("t", 0.15))
			if _right >= PRACTICE_PASS:
				if int(p.get("medal", 0)) < 1:
					p["medal"] = 1
					extra = tr("Bronze medal!")
					Sfx.play("win")
				_schedule(_skill, true)
				body = tr("Ready for the mastery check: %d hard questions for Silver or Gold.") % MASTERY_N
				buttons.append([tr("Mastery check"), func(): start_session("mastery", _skill), GOLD_MEDAL, "trophy"])
			else:
				body = tr("Get %d of %d for Bronze. The questions adapt to you, so each try gets you closer.") % [PRACTICE_PASS, n]
			buttons.append([tr("Practise again"), func(): start_session("practice", _skill), ACCENT, "again"])
		"mastery":
			var p := _s(_skill)
			var m := 0
			if _right >= MASTERY_N and avg <= GOLD_SECONDS:
				m = 3
			elif _right >= MASTERY_N - 1:
				m = 2
			if m > int(p.get("medal", 0)):
				p["medal"] = m
				extra = tr("Gold medal!") if m == 3 else tr("Silver medal!")
				Sfx.play("win")
			if m >= 2:
				_schedule(_skill, true)
			body = tr("Average %.1f s per question.") % avg
			if m == 2:
				body += " " + tr("Gold needs 5 of 5 in under %d s each.") % int(GOLD_SECONDS)
			elif m == 0:
				body += " " + tr("Silver needs %d of %d.") % [MASTERY_N - 1, MASTERY_N]
			buttons.append([tr("Try again"), func(): start_session("mastery", _skill), GOLD_MEDAL, "again"])
		"daily":
			for r in _results:
				_schedule(r[0], r[1])
			_p()["daily"] = Save._date()
			Save.next_key = "academy_daily_" + Save._date()
			Save.add_coins(daily_coins())
			SeasonPass.earn("academy")
			extra = tr("+%d coins") % daily_coins()
			body = tr("See you tomorrow for the next quiz.")
	Save.save()
	buttons.append([tr("Back to Academy"), open, null, "school"])
	main._panel(title, body, -1, extra, buttons)


## Leitner-style review: a right answer moves the skill to a longer gap.
func _schedule(id: String, ok: bool) -> void:
	var p := _s(id)
	var box := clampi(int(p.get("box", 0)) + 1, 1, REVIEW_DAYS.size()) if ok else 1
	p["box"] = box
	p["due"] = Save._date(REVIEW_DAYS[box - 1])


# ---------------------------------------------------------------- drawing

## Medal shown on a skill row: three stars, filled up to the medal.
class MedalView extends Control:
	var medal := 0
	var ink := Color(0, 0, 0, 0.25)

	func _draw() -> void:
		var cols := [Academy.BRONZE_MEDAL, Academy.SILVER_MEDAL, Academy.GOLD_MEDAL]
		for k in 3:
			var c := Vector2(size.x / 2 + (k - 1) * 30, size.y / 2)
			UiKit.draw_star(self, c, 13, cols[medal - 1] if k < medal else ink)


## Marks drawn over the board: highlights, rays, traces, window scans,
## picked arrows, wave numbers and knots. Uses the board's own geometry.
class AcademyOverlay extends Control:
	signal picked(i: int)
	var board: BoardView
	var hl: Array = []
	var star := -1
	var xmark := -1
	var ring = null
	var marks := {}      # arrow -> colour
	var labels := {}     # arrow -> text
	var knot: Array = []
	var rays: Array = [] # {pts: PackedVector2Array, ok}
	var scans: Array = []
	var _trace: Array = []
	var _trace_u := 0.0
	var _time := 0.0

	func clear() -> void:
		hl = []
		star = -1
		xmark = -1
		ring = null
		marks.clear()
		labels.clear()
		knot = []
		rays.clear()
		scans.clear()
		_trace = []
		queue_redraw()

	func _process(delta: float) -> void:
		_time += delta
		if not hl.is_empty() or star >= 0 or ring != null or xmark >= 0 or not _trace.is_empty():
			queue_redraw()

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			picked.emit(board._pick(event.position))
			accept_event()

	func _c(p: Vector2i) -> Vector2:
		return board._center(Vector2(p))

	func _head(i: int) -> Vector2i:
		var cells: Array = board.state.arrows[i]["cells"]
		return cells[cells.size() - 1]

	## Line from an arrow's head (or tail) to the first blocker or the edge.
	func add_ray(i: int, tail: bool, neutral := false) -> void:
		if i < 0 or i >= board.state.arrows.size():
			return
		var a: Dictionary = board.state.arrows[i]
		var d: Vector2i = a["tail_dir"] if tail else a["dir"]
		if d == Vector2i.ZERO:
			return
		var p: Vector2i = a["cells"][0] if tail else _head(i)
		var pts := PackedVector2Array([_c(p)])
		var ok := true
		while true:
			p += d
			if not board.state.in_bounds(p):
				pts.append(_c(p - d) + Vector2(d) * board.cell * 0.9)
				break
			var o := board.state.occupant(p)
			pts.append(_c(p))
			if o >= 0 and o != i:
				ok = false
				break
		rays.append({"pts": pts, "ok": ok, "neutral": neutral})
		queue_redraw()

	## A window scan from side `side` (0 top, 1 right, 2 bottom, 3 left) along line k.
	func add_scan(side: int, k: int) -> void:
		var look: Vector2i = -AcademyEngine.D[side]
		var w := board.state.w
		var h := board.state.h
		var start: Vector2i
		match side:
			0: start = Vector2i(k, -1)
			1: start = Vector2i(w, k)
			2: start = Vector2i(k, h)
			_: start = Vector2i(-1, k)
		var p := start
		var ok := false
		var hit := -1
		while true:
			p += look
			if not board.state.in_bounds(p):
				break
			var o := board.state.occupant(p)
			if o >= 0:
				hit = o
				ok = p == _head(o) and board.state.arrows[o]["dir"] == -look and not board.state.is_locked(o)
				break
		var end := p if hit >= 0 else p - look
		scans.append({"from": _c(start), "to": _c(end), "ok": ok})
		if ok:
			marks[hit] = UiKit.GREEN
		queue_redraw()

	func trace(i: int, reverse: bool) -> void:
		var cells: Array = board.state.arrows[i]["cells"].duplicate()
		if reverse:
			cells.reverse()
		_trace = cells
		var dur := 0.25 * cells.size()
		var t := 0.0
		while t < dur and is_inside_tree():
			await get_tree().process_frame
			t += get_process_delta_time()
			_trace_u = t / dur
		_trace_u = 1.0
		queue_redraw()

	func _draw() -> void:
		if board == null or board.state.arrows.is_empty():
			return
		var cs := board.cell
		var pulse := 0.5 + 0.5 * sin(_time * 5.0)
		for i in marks:
			if i < board.state.arrows.size() and not board.state.removed[i]:
				for p in board.state.arrows[i]["cells"]:
					draw_rect(Rect2(_c(p) - Vector2(cs, cs) * 0.5, Vector2(cs, cs)), Color(marks[i], 0.28))
				draw_arc(_c(_head(i)), cs * 0.55, 0, TAU, 28, marks[i], 4.0, true)
		for i in knot:
			if i < board.state.arrows.size() and not board.state.removed[i]:
				for p in board.state.arrows[i]["cells"]:
					draw_rect(Rect2(_c(p) - Vector2(cs, cs) * 0.5, Vector2(cs, cs)), Color("#E5484D", 0.3))
		for s in scans:
			var col: Color = UiKit.GREEN if s["ok"] else Color(0.4, 0.4, 0.45, 0.8)
			draw_line(s["from"], s["to"], col, 4.0, true)
			draw_circle(s["from"], cs * 0.22, col)
		for r in rays:
			var col: Color = Academy.ACCENT if r.get("neutral", false) else (UiKit.GREEN if r["ok"] else Color("#E5484D"))
			draw_polyline(r["pts"], col, 5.0, true)
			var e: Vector2 = r["pts"][r["pts"].size() - 1]
			if r["ok"] or r.get("neutral", false):
				draw_circle(e, cs * 0.14, col)
			else:
				var k := cs * 0.22
				draw_line(e + Vector2(-k, -k), e + Vector2(k, k), col, 5.0, true)
				draw_line(e + Vector2(-k, k), e + Vector2(k, -k), col, 5.0, true)
		for i in hl:
			if i >= 0 and i < board.state.arrows.size() and not board.state.removed[i]:
				draw_arc(_c(_head(i)), cs * (0.62 + 0.08 * pulse), 0, TAU, 32, Academy.GOLD_MEDAL, 4.0, true)
		if xmark >= 0 and xmark < board.state.arrows.size() and not board.state.removed[xmark]:
			for p in board.state.arrows[xmark]["cells"]:
				draw_rect(Rect2(_c(p) - Vector2(cs, cs) * 0.45, Vector2(cs, cs) * 0.9), Color(Academy.ACCENT, 0.35 + 0.2 * pulse), false, 3.0)
		if star >= 0 and star < board.state.arrows.size() and not board.state.removed[star]:
			UiKit.draw_star(self, _c(_head(star)) + Vector2(cs * 0.4, -cs * 0.4), cs * 0.32, Academy.GOLD_MEDAL)
		if ring != null:
			draw_arc(_c(ring), cs * (0.36 + 0.05 * pulse), 0, TAU, 28, Academy.ACCENT, 5.0, true)
		if not _trace.is_empty():
			var n := _trace.size()
			var upto := _trace_u * float(n - 1)
			var pts := PackedVector2Array()
			for k in n:
				if float(k) <= upto:
					pts.append(_c(_trace[k]))
			var fk := floori(upto)
			if fk + 1 < n:
				pts.append(_c(_trace[fk]).lerp(_c(_trace[fk + 1]), upto - fk))
			if pts.size() >= 2:
				draw_polyline(pts, Color(Academy.ACCENT, 0.85), cs * 0.18, true)
			if not pts.is_empty():
				draw_circle(pts[pts.size() - 1], cs * 0.16, Academy.ACCENT)
		var f: Font = get_theme_default_font()
		for i in labels:
			if i < board.state.arrows.size() and not board.state.removed[i]:
				var cells: Array = board.state.arrows[i]["cells"]
				var c := _c(cells[(cells.size() - 1) / 2]) if cells.size() > 1 else _c(cells[0]) + Vector2(cs * 0.3, -cs * 0.3)
				draw_circle(c, cs * 0.3, Color(1, 1, 1, 0.92))
				draw_string(f, c + Vector2(-cs * 0.3, cs * 0.12), labels[i], HORIZONTAL_ALIGNMENT_CENTER, cs * 0.6, maxi(1, int(cs * 0.36)), Color("#2B2D42"))
