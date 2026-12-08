class_name Combo
extends RefCounted
## Combos: the rules, tiers, coins, records and medals, in one place so the
## board, the result card, training, the Academy and the ? legend all say
## the same thing.
##
## The rules (what players are told):
##   1. Every tap that clears an arrow adds 1 to the combo. A chain arrow that
##      pulls its neighbours out is still one tap, so it adds 1.
##   2. The next clear must come within WINDOW seconds. The bar under the
##      counter shows the time left.
##   3. A blocked tap ends the combo at once.
##   4. Nothing else ends it: tapping a locked arrow, peeking, zooming or a
##      hint doesn't, but the clock keeps running. Arrows that leave by
##      themselves (Zen) don't add to it and don't end it.
##   5. 3 in a row is a combo. Tiers: x3 Combo, x5 Great, x8 Super, x12 Bloom.
##   6. Each clear from x3 on pays coins: 1 (x3-x4), 2 (x5-x7), 3 (x8 and up).
##
## Records (Save.data["combo"], merged between devices by merge()):
##   best: longest combo ever, in any mode that keeps records
##   levels: level number -> longest combo on that level
##   runs: how many combos (x3 or longer) you have made
##   tiers: "great"/"super"/"bloom" -> how many combos reached that tier
##   medals: "5"/"8"/"12"/"20" -> true once earned (Bronze/Silver/Gold/Bloom)

const WINDOW := 1.5
const START := 3
## [first step, name, colour]
const TIERS := [
	[3, "Combo", Color("#F59E0B")],
	[5, "Great", Color("#FF7A3D")],
	[8, "Super", Color("#E8589C")],
	[12, "Bloom", Color("#8B5CF6")],
]
const TIER_KEYS := ["combo", "great", "super", "bloom"]
## One-time combo medals: [combo needed, name, colour]. Badges, not coins.
const MEDALS := [
	[5, "Bronze", Color("#C2773A")],
	[8, "Silver", Color("#9AA4B2")],
	[12, "Gold", Color("#E9B10A")],
	[20, "Bloom", Color("#8B5CF6")],
]
## Modes whose combos count for records. Training, the Academy and
## multiplayer don't.
const RECORD_MODES := ["level", "daily", "challenge", "zen", "free"]
## Modes where combo coins are paid.
const PAY_MODES := ["level", "daily", "challenge", "zen"]


static func _t(s: String) -> String:
	return TranslationServer.translate(s)


## Tier and medal names, listed so tools/check_i18n.py sees them.
static func _names() -> Array:
	return [TranslationServer.translate("Combo"), TranslationServer.translate("Great"), TranslationServer.translate("Super"),
		TranslationServer.translate("Bloom"), TranslationServer.translate("Bronze"), TranslationServer.translate("Silver"),
		TranslationServer.translate("Gold")]


## Tier index for a combo of n: -1 below x3, then 0..3.
static func tier(n: int) -> int:
	var t := -1
	for k in TIERS.size():
		if n >= int(TIERS[k][0]):
			t = k
	return t


static func tier_name(n: int) -> String:
	var t := tier(n)
	return _t(TIERS[t][1]) if t >= 0 else ""


static func color(n: int) -> Color:
	var t := tier(n)
	return TIERS[t][2] if t >= 0 else Color("#9AA4B2")


## True on the exact step that reaches a new tier (x3, x5, x8, x12).
static func tier_up(n: int) -> bool:
	for t in TIERS:
		if n == int(t[0]):
			return true
	return false


## Coins for one combo step: bigger combos pay more.
static func coins(n: int) -> int:
	# Amounts come from the economy (Perf.combo_coins, game/balance.json).
	return Perf.combo_coins(n) if n >= START else 0


## The short text that pops up over the arrow, e.g. "Great! x5  +2".
static func floater(n: int, pay: bool) -> String:
	var t := (TranslationServer.translate("%s! x%d") % [tier_name(n), n]) if tier_up(n) else "x%d" % n
	if pay and coins(n) > 0:
		t += "  +%d" % coins(n)
	return t


static func medal_name(need: int) -> String:
	for m in MEDALS:
		if int(m[0]) == need:
			return _t(m[1])
	return ""


# ---------------------------------------------------------------- records

static func data() -> Dictionary:
	if not Save.data.get("combo") is Dictionary:
		Save.data["combo"] = {}
	var d: Dictionary = Save.data["combo"]
	for k in ["best", "runs"]:
		if not d.has(k):
			d[k] = 0
	for k in ["levels", "tiers", "medals"]:
		if not d.get(k) is Dictionary:
			d[k] = {}
	return d


static func best() -> int:
	return int(data()["best"])


static func level_best(key: String) -> int:
	return int(data()["levels"].get(key, 0))


static func has_medal(need: int) -> bool:
	return bool(data()["medals"].get(str(need), false))


static func medal_count() -> int:
	var n := 0
	for m in MEDALS:
		if has_medal(int(m[0])):
			n += 1
	return n


## Per-board state.
static var _record := false     # does this board keep records?
static var _level_key := ""     # set only for numbered levels
static var _best_before := 0    # overall best when the board started
static var _level_before := 0   # this level's best when the board started
static var _announced := false  # the "new best" moment shows once per board
static var board_best := 0      # longest combo on this board so far


## Call when a board starts. key is the level number for numbered levels,
## "" for everything else; record is false for training, Academy, online.
static func begin(key: String, record: bool) -> void:
	_record = record
	_level_key = key
	_best_before = best()
	_level_before = level_best(key) if key != "" else 0
	_announced = false
	board_best = 0


## Call on every clear with the combo count after it (1, 2, 3...).
## Returns {"record": true} the moment you pass your best combo ever (once a
## board, and only once you have a best of x3 or more to beat), and
## {"medal": need} when a combo medal is earned.
static func step(n: int) -> Dictionary:
	board_best = maxi(board_best, n)
	var out := {"record": false, "medal": 0}
	if not _record:
		return out
	var d := data()
	var save := false
	if n > int(d["best"]):
		d["best"] = n
		save = n >= START
	if not _announced and _best_before >= START and n == _best_before + 1:
		_announced = true
		out["record"] = true
	for m in MEDALS:
		var need := int(m[0])
		if n >= need and not d["medals"].get(str(need), false):
			d["medals"][str(need)] = true
			out["medal"] = need
			save = true
	if save:
		Save.save()
	return out


## Call when a combo ends (time ran out, a blocked tap, or the board ended).
static func ended(n: int) -> void:
	if not _record or n < START:
		return
	var d := data()
	d["runs"] = int(d["runs"]) + 1
	var t := tier(n)
	if t >= 1:
		var key: String = TIER_KEYS[t]
		d["tiers"][key] = int(d["tiers"].get(key, 0)) + 1


## Call when the board is cleared, with the combo still running (if any).
## Returns what the result card needs.
static func finish(running: int) -> Dictionary:
	ended(running)
	var r := {"best": board_best, "level_before": _level_before, "best_before": _best_before,
		"new_level": false, "new_best": false}
	if _record:
		var d := data()
		if _level_key != "" and board_best > _level_before and board_best >= START:
			d["levels"][_level_key] = board_best
			r["new_level"] = _level_before >= START
		r["new_best"] = board_best > _best_before and _best_before >= START
		Save.save()
	_record = false
	return r


## One line for the result card, or "" when there was no combo.
static func result_line(r: Dictionary) -> String:
	var b := int(r.get("best", 0))
	if b < START:
		return ""
	var line := TranslationServer.translate("Best combo: x%d (%s)") % [b, tier_name(b)]
	if r.get("new_best", false):
		return line + " · " + TranslationServer.translate("new personal best!")
	if r.get("new_level", false):
		return line + " · " + TranslationServer.translate("new best on this level!")
	var lb := int(r.get("level_before", 0))
	if lb > b:
		return line + " · " + TranslationServer.translate("your best here: x%d") % lb
	return line


## Same idea as Save.merge_progress: never behind either device.
static func merge(a, b) -> Dictionary:
	var da: Dictionary = a if a is Dictionary else {}
	var db: Dictionary = b if b is Dictionary else {}
	var out := {"best": maxi(int(da.get("best", 0)), int(db.get("best", 0))),
		"runs": maxi(int(da.get("runs", 0)), int(db.get("runs", 0))),
		"levels": {}, "tiers": {}, "medals": {}}
	for k in ["levels", "tiers"]:
		for src in [da.get(k), db.get(k)]:
			if src is Dictionary:
				for key in src:
					out[k][key] = maxi(int(out[k].get(key, 0)), int(src[key]))
	for src in [da.get("medals"), db.get("medals")]:
		if src is Dictionary:
			for key in src:
				if src[key]:
					out["medals"][key] = true
	return out


# ---------------------------------------------------------------- rules text

## The rules as short lines, for the Combos card and the Academy.
static func rule_lines() -> Array:
	return [
		TranslationServer.translate("Every tap that clears an arrow adds 1. A chain arrow counts as one tap."),
		TranslationServer.translate("Clear the next one within %s seconds. The bar under the counter shows the time left.") % _secs(),
		TranslationServer.translate("A blocked tap ends the combo. Peeking, zooming, hints and locked arrows don't, but the clock keeps running."),
		TranslationServer.translate("3 in a row is a combo: x3 Combo, x5 Great, x8 Super, x12 Bloom."),
		TranslationServer.translate("Coins for every clear from x3: +1, from x5: +2, from x8: +3."),
	]


static func _secs() -> String:
	return ("%.1f" % WINDOW).replace(".0", "")


## The one-line version for the ? legend.
static func legend_text() -> String:
	return TranslationServer.translate("Clear arrows one after another, each within %s seconds. 3 in a row is a combo and pays coins; a blocked tap ends it.") % _secs()


# ---------------------------------------------------------------- the card

## Rules, records and medals, for the Combos card (Stats, legend, results).
static func card(font_size := 22) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	var d := data()
	box.add_child(_line(TranslationServer.translate("How combos work"), font_size + 4, true))
	for i in rule_lines().size():
		box.add_child(_line("%d. %s" % [i + 1, rule_lines()[i]], font_size))
	var tiers := HBoxContainer.new()
	tiers.alignment = BoxContainer.ALIGNMENT_CENTER
	tiers.add_theme_constant_override("separation", 10)
	for t in TIERS:
		var chip := Badge.new()
		chip.text = "x%d" % int(t[0])
		chip.sub = _t(t[1])
		chip.col = t[2]
		chip.on = true
		chip.custom_minimum_size = Vector2(96, 112)
		tiers.add_child(chip)
	box.add_child(tiers)
	box.add_child(_line(TranslationServer.translate("Your records"), font_size + 4, true))
	var b := int(d["best"])
	box.add_child(_line(TranslationServer.translate("Best combo ever: x%d") % b if b >= START else TranslationServer.translate("No combo yet. Clear 3 arrows in a row quickly."), font_size))
	box.add_child(_line(TranslationServer.translate("Combos made: %d") % int(d["runs"]), font_size))
	var tl := []
	for k in [["great", "Great"], ["super", "Super"], ["bloom", "Bloom"]]:
		tl.append("%s %d" % [_t(k[1]), int(d["tiers"].get(k[0], 0))])
	box.add_child(_line(" · ".join(tl), font_size))
	var levels: Dictionary = d["levels"]
	if not levels.is_empty():
		var keys := levels.keys()
		keys.sort_custom(func(x, y): return int(levels[x]) > int(levels[y]) or (int(levels[x]) == int(levels[y]) and int(x) < int(y)))
		var top := []
		for k in keys.slice(0, 3):
			top.append(TranslationServer.translate("level %s: x%d") % [str(k), int(levels[k])])
		box.add_child(_line(TranslationServer.translate("Top levels: %s") % ", ".join(top), font_size))
	box.add_child(_line(TranslationServer.translate("Combo medals"), font_size + 4, true))
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 10)
	for m in MEDALS:
		var badge := Badge.new()
		badge.text = "x%d" % int(m[0])
		badge.sub = _t(m[1])
		badge.col = m[2]
		badge.on = has_medal(int(m[0]))
		badge.medal = true
		badge.custom_minimum_size = Vector2(96, 116)
		row.add_child(badge)
	box.add_child(row)
	return box


static func _line(text: String, fs: int, head := false) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", fs)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size.x = 380
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	if head:
		l.add_theme_color_override("font_color", Color("#FF7A3D"))
	return l


## A round tier chip or medal: big "x5" with the name under it. Medals not
## earned yet are grey outlines.
class Badge extends Control:
	var text := ""
	var sub := ""
	var col := Color.WHITE
	var on := true
	var medal := false

	func _draw() -> void:
		var font := get_theme_default_font()
		var r := minf(size.x, size.y - 26.0) * 0.40
		var c := Vector2(size.x / 2, r + 4)
		if medal:
			# Ribbon tails behind the disc.
			var rc := col if on else Color(0.6, 0.62, 0.66, 0.5)
			draw_colored_polygon(PackedVector2Array([c + Vector2(-r * 0.6, 0), c + Vector2(-r * 0.15, 0), c + Vector2(-r * 0.3, r * 1.2), c + Vector2(-r * 0.55, r * 1.05)]), rc.darkened(0.2))
			draw_colored_polygon(PackedVector2Array([c + Vector2(r * 0.15, 0), c + Vector2(r * 0.6, 0), c + Vector2(r * 0.55, r * 1.05), c + Vector2(r * 0.3, r * 1.2)]), rc.darkened(0.2))
		if on:
			draw_circle(c, r, col)
			draw_circle(c, r * 0.82, col.lightened(0.15))
		else:
			draw_arc(c, r, 0, TAU, 48, Color(0.6, 0.62, 0.66), 3.0, true)
		var fs := int(r * 0.7)
		var tc := Color.WHITE if on else Color(0.6, 0.62, 0.66)
		var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		draw_string(font, c + Vector2(-ts.x / 2, fs * 0.35), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, tc)
		var sfs := 17
		var ss := font.get_string_size(sub, HORIZONTAL_ALIGNMENT_LEFT, -1, sfs)
		var sy := size.y - 4.0
		draw_string(font, Vector2((size.x - ss.x) / 2, sy), sub, HORIZONTAL_ALIGNMENT_LEFT, -1, sfs, col.darkened(0.15) if on else Color(0.6, 0.62, 0.66))
