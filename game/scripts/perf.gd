class_name Perf
extends RefCounted
## Performance bonus at the end of a level (A5b). Yaser: "a formula based on
## total performance... all the good and all the bad... extra coins based on
## time, reverse relation."
##
## Score out of 100, from four parts (weights in balance.json "perf"):
##   Speed  (40): full when you finish within par time, falling to 0 at
##                2x par. Par = base + seconds per arrow, x1.5 on Hard/Super.
##                Slow is never punished; it only earns less here.
##   Clean  (35): arrows / (arrows + mistakes), squared.
##   Solo   (15): minus a share for each hint, booster, peek top-up or undo.
##   Combos (10): 2 points per combo.
## Bonus coins = score / 100 x max_coins, rounded. Only in levels and the daily.


static func par_seconds(arrows: int, peak := "") -> float:
	var par := Balance.f("perf.par_base_seconds", 10.0) + Balance.f("perf.par_seconds_per_arrow", 2.5) * arrows
	if peak != "":
		par *= Balance.f("perf.par_peak_factor", 1.5)
	return par


## stats: {arrows, seconds, mistakes, aids, combos, peak}
static func score(stats: Dictionary) -> Dictionary:
	var arrows := maxi(1, int(stats.get("arrows", 1)))
	var t := maxf(0.1, float(stats.get("seconds", 0.0)))
	var par := par_seconds(arrows, str(stats.get("peak", "")))
	var w_speed := Balance.f("perf.w_speed", 40.0)
	var w_clean := Balance.f("perf.w_clean", 35.0)
	var w_solo := Balance.f("perf.w_solo", 15.0)
	var w_combo := Balance.f("perf.w_combo", 10.0)
	var speed := clampf((2.0 * par - t) / par, 0.0, 1.0) * w_speed
	var acc := float(arrows) / float(arrows + int(stats.get("mistakes", 0)))
	var clean := acc * acc * w_clean
	var solo := maxf(0.0, w_solo - Balance.f("perf.aid_cost", 5.0) * int(stats.get("aids", 0)))
	var combo := minf(w_combo, 2.0 * int(stats.get("combos", 0)))
	var total := clampf(speed + clean + solo + combo, 0.0, 100.0)
	var coins := int(round(total / 100.0 * Balance.i("perf.max_coins", 10)))
	return {"speed": int(round(speed)), "clean": int(round(clean)), "solo": int(round(solo)), "combo": int(round(combo)),
		"total": int(round(total)), "coins": coins, "par": par, "seconds": t}


static func grade(total: int) -> String:
	if total >= 90:
		return TranslationServer.translate("Brilliant")
	if total >= 70:
		return TranslationServer.translate("Great")
	if total >= 45:
		return TranslationServer.translate("Good")
	return TranslationServer.translate("Steady")


static func time_text(seconds: float) -> String:
	var s := int(seconds)
	return "%d:%02d" % [s / 60, s % 60]


## One line for the result card, e.g. "Great play +8 · 1:24 · speed 32, clean 35, solo 10, combos 4".
static func line(r: Dictionary) -> String:
	return TranslationServer.translate("%s play: +%d coins") % [grade(int(r["total"])), int(r["coins"])] + "\n" + \
		TranslationServer.translate("%s · speed %d · clean %d · solo %d · combos %d") % [time_text(float(r["seconds"])), int(r["speed"]), int(r["clean"]), int(r["solo"]), int(r["combo"])]


## Coins for one combo step: bigger chains pay more (x3-4: 1, x5-7: 2, x8+: 3).
static func combo_coins(n: int) -> int:
	var base := Balance.i("rewards.combo", 1)
	if n >= 8:
		return base * 3
	if n >= 5:
		return base * 2
	return base


## The very quick end-of-level tally: each row pops in (about 70 ms apart),
## then the total counts up. Tap to skip to the end.
## rows: [label, value_text, kind] where kind is "coin" (gold, adds to total) or "pts".
class Tally extends Control:
	var rows: Array = []
	var total := 0
	var shown := 0.0     # rows shown so far (fractional while animating)
	var count := 0.0     # total counted so far
	var ink := Color("#1F2430")
	var font: Font
	const STEP := 0.07
	const ROW_H := 34.0

	func _init(r: Array, t: int, f: Font, col: Color) -> void:
		rows = r
		total = t
		font = f
		ink = col
		custom_minimum_size = Vector2(480, ROW_H * (rows.size() + 1) + 12)
		mouse_filter = Control.MOUSE_FILTER_STOP

	func skip() -> void:
		shown = rows.size()
		count = total
		queue_redraw()

	func done() -> bool:
		return shown >= rows.size() and count >= total

	func _gui_input(ev: InputEvent) -> void:
		if (ev is InputEventMouseButton or ev is InputEventScreenTouch) and ev.pressed and not done():
			skip()
			accept_event()

	func _process(delta: float) -> void:
		if done():
			return
		if shown < rows.size():
			shown = minf(rows.size(), shown + delta / STEP)
		else:
			count = minf(total, count + maxf(1.0, total * delta / 0.25))
			if int(count) != int(count - 1):
				pass
		queue_redraw()

	func _draw() -> void:
		var w := size.x
		var fs := 22
		var gold := Color("#C99700")
		for k in rows.size():
			var a := clampf(shown - k, 0.0, 1.0)
			if a <= 0.0:
				break
			var r: Array = rows[k]
			var y := k * ROW_H + ROW_H * 0.72 + (1.0 - a) * 10.0
			var col := Color(ink, a * (0.75 if r[2] == "pts" else 1.0))
			draw_string(font, Vector2(8, y), str(r[0]), HORIZONTAL_ALIGNMENT_LEFT, w * 0.7, fs, col)
			var vc := Color(gold, a) if r[2] == "coin" else col
			draw_string(font, Vector2(w * 0.55, y), str(r[1]), HORIZONTAL_ALIGNMENT_RIGHT, w * 0.45 - 8, fs, vc)
		if shown >= rows.size():
			var y2 := rows.size() * ROW_H + ROW_H * 0.8
			draw_line(Vector2(8, y2 - ROW_H * 0.85), Vector2(w - 8, y2 - ROW_H * 0.85), Color(ink, 0.2), 2)
			draw_string(font, Vector2(8, y2), TranslationServer.translate("Total"), HORIZONTAL_ALIGNMENT_LEFT, -1, 26, ink)
			draw_string(font, Vector2(w * 0.4, y2), "+%d" % int(count), HORIZONTAL_ALIGNMENT_RIGHT, w * 0.6 - 8, 28, gold)
