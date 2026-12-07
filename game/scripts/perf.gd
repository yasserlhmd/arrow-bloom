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
