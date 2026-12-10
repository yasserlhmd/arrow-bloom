extends Node
## Reminders (reminders.gd): the plan rules, texts, the soft ask and the
## Settings switches. godot --headless --path game -- --reminders-test

var f := 0

const H := 3600
const DAY := 86400
# 2027-01-04 00:00 UTC, a Monday. Player in UTC+3 (Gulf).
const MID := 1798934400
const TZ := 3 * H


func check(ok: bool, what: String) -> void:
	if not ok:
		f += 1
		print("FAIL reminders: ", what)


## Local hour (UTC+3) of a planned item.
func hour(it: Dictionary) -> float:
	return float(posmod(int(it["at"]) + TZ, DAY)) / H


## Local day index (0 = today) of a planned item, from "now".
func day(it: Dictionary, now: int) -> int:
	return int((int(it["at"]) + TZ) / DAY) - int((now + TZ) / DAY)


func st(now_local_h: float, extra := {}) -> Dictionary:
	var now := MID - TZ + int(now_local_h * H)   # local today, as UTC
	var d := {"now": now, "tz": TZ, "streak": 0, "done_today": false, "last_played": now - 2 * H,
		"prefs": {"daily": true, "streak": true, "events": true}, "events": []}
	d.merge(extra, true)
	return d


func run(main) -> int:
	# 1. Never more than one a day, never more than 3 days ahead, quiet hours.
	for h in [0.5, 6.0, 9.0, 12.0, 18.9, 19.5, 23.5]:
		for streak in [0, 1, 2, 9]:
			for done in [false, true]:
				var s := st(h, {"streak": streak, "done_today": done})
				var p := Reminders.plan(s)
				var days := {}
				for it in p:
					var dd := day(it, int(s["now"]))
					check(not days.has(dd), "one per day (h %s, streak %d)" % [h, streak])
					days[dd] = true
					check(dd >= 0 and dd <= Reminders.HORIZON, "within 3 days (got %d)" % dd)
					check(hour(it) >= 10.0 and hour(it) <= 20.5, "quiet hours (%.2f at %s)" % [hour(it), it["kind"]])
					check(int(it["at"]) >= int(s["now"]) + Reminders.MIN_LEAD, "never in the past or right now")
				check(p.size() <= Reminders.HORIZON + 1, "at most 4 planned")

	# 2. Streak at risk tonight: 2+ days, daily not done, before 19:00.
	var p2 := Reminders.plan(st(12.0, {"streak": 4}))
	check(p2.size() > 0 and p2[0]["kind"] == "streak" and day(p2[0], int(st(12.0)["now"])) == 0, "streak tonight first")
	check(is_equal_approx(hour(p2[0]), 19.0), "streak reminder at 19:00")
	check(int(p2[0]["n"]) == 4, "streak count carried")
	check(Reminders.plan(st(12.0, {"streak": 1})).all(func(it): return it["kind"] != "streak"), "no streak nudge for a 1-day streak")
	check(Reminders.plan(st(12.0, {"streak": 4, "done_today": true})).all(func(it): return day(it, int(st(12.0)["now"])) != 0), "nothing today once the daily is done")
	check(Reminders.plan(st(19.5, {"streak": 4})).all(func(it): return day(it, int(st(19.5)["now"])) != 0), "too late tonight: skip")
	# Streak kept today -> tomorrow evening heads-up, not the morning daily.
	var p3 := Reminders.plan(st(12.0, {"streak": 4, "done_today": true}))
	check(p3[0]["kind"] == "streak" and day(p3[0], int(st(12.0)["now"])) == 1, "streak heads-up tomorrow")

	# 3. Daily at the hour they usually play, clamped; day 3 is the gentle one.
	var s4 := st(8.0, {"last_played": MID - TZ + 7 * H})   # played at 07:00 local
	var p4 := Reminders.plan(s4)
	check(p4.size() == 3, "3 daily reminders when no streak (got %d)" % p4.size())
	check(is_equal_approx(hour(p4[0]), 10.0), "early player clamped to 10:00")
	check(p4[-1]["kind"] == "comeback", "last one is the come-back text")
	var p5 := Reminders.plan(st(8.0, {"last_played": MID - TZ + 23 * H}))
	check(hour(p5[0]) <= 20.0, "late player clamped before quiet hours")
	var p6 := Reminders.plan(st(8.0, {"last_played": 0}))
	check(is_equal_approx(hour(p6[0]), 18.0), "new player: 18:00")

	# 4. Switches.
	var off := {"prefs": {"daily": false, "streak": false, "events": false}, "streak": 5}
	check(Reminders.plan(st(12.0, off)).is_empty(), "all switches off: nothing")
	check(Reminders.plan(st(12.0, {"prefs": {"daily": false, "streak": true, "events": true}})).is_empty(), "daily off and no streak: nothing")
	check(Reminders.plan(st(12.0, {"streak": 5, "prefs": {"daily": true, "streak": false, "events": true}})).all(func(it): return it["kind"] != "streak"), "streak switch off")

	# 5. An event takes its day.
	var ev := {"name": "Lantern Garden", "start": MID - TZ + 2 * DAY}   # local midnight, day 2
	var p7 := Reminders.plan(st(12.0, {"events": [ev]}))
	var e7 := p7.filter(func(it): return it["kind"] == "event")
	check(e7.size() == 1 and day(e7[0], int(st(12.0)["now"])) == 2 and is_equal_approx(hour(e7[0]), 10.0), "event on its day, from 10:00")
	check(Reminders.plan(st(12.0, {"events": [ev], "prefs": {"daily": true, "streak": true, "events": false}})).all(func(it): return it["kind"] != "event"), "events switch off")

	# 6. Texts exist for every kind and carry the numbers.
	for k in ["streak", "daily", "event", "comeback"]:
		var t := Reminders.text_of(main, {"kind": k, "n": 7, "name": "Lantern Garden"})
		check(str(t["body"]) != "" and str(t["title"]) == "Arrow Bloom", "text for " + k)
	check("7" in str(Reminders.text_of(main, {"kind": "streak", "n": 7})["body"]), "streak text has the days")

	# 7. Event gardens from side_spots.json: only switched-on events still to come.
	var now := int(Time.get_unix_time_from_system())
	check(Reminders.upcoming_events(now).all(func(e): return int(e["start"]) > now), "upcoming events are in the future")

	# 8. The soft ask: never on an unsupported platform, never twice in 7 days.
	var saved := Save.data.duplicate(true)
	check(Reminders.permission() == "unsupported" or OS.has_feature("web") or OS.get_name() == "Android", "desktop test: unsupported")
	check(not Reminders.ask_due(), "no soft ask where reminders can't show")
	check(not Reminders.maybe_ask(main), "maybe_ask shows nothing here")
	Reminders.sync(main)   # must be a no-op, not an error
	Save.data = saved

	print("reminders failures=%d" % f)
	return f
