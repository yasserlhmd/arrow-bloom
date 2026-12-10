extends Node
## Play streak + daily gift rules (streak.gd), the parachute split
## (gift_shower.gd) and the result-card shower (drops.gd). Runs inside the
## smoke test.

var fails := 0


func _ok(cond: bool, what: String) -> void:
	if not cond:
		fails += 1
		print("STREAK FAIL: ", what)


func _d(off: int) -> String:
	var today := Time.get_unix_time_from_datetime_string(Time.get_date_string_from_system())
	return Time.get_date_string_from_unix_time(today + off * 86400)


func run_in(main) -> int:
	fails = 0
	var saved: Dictionary = Save.data.duplicate(true)
	_rules()
	_gift()
	_repair()
	_shower(main)
	await _result_shower(main)
	Save.data = saved
	Save.save()
	print("STREAK failures=", fails)
	return fails


func _setup(days: Array, streak: int, freezes := 1) -> void:
	Save.data["play_days"] = days
	Save.data["streak"] = streak
	Save.data["freezes"] = freezes
	Save.data["gift_floor"] = 0
	Save.data.erase("streak_repair")


func _rules() -> void:
	# Fresh player: day 1 today, nothing to keep.
	_setup([], 0)
	_ok(Streak.current() == 0 and Streak.day_today() == 1, "fresh: day 1")
	var r := Streak.on_board_finished()
	_ok(r["day"] == 1 and r["new_run"], "first board starts day 1")
	_ok(Streak.on_board_finished().is_empty(), "second board the same day counts nothing")
	_ok(Streak.played_today() and Streak.day_today() == 1, "played today")
	# Played yesterday: today is day 5.
	_setup([_d(-2), _d(-1)], 4)
	_ok(Streak.current() == 4 and Streak.day_today() == 5, "yesterday -> day 5 today")
	r = Streak.on_board_finished()
	_ok(r["day"] == 5 and r["used_freezes"] == 0 and Save.freezes() == 1, "day 5 kept")
	_ok(int(r["tomorrow"]["coins"]) == 70, "tomorrow = day 6 gift (70)")
	# One missed day, one freeze: kept, freeze used.
	_setup([_d(-2)], 6, 1)
	_ok(Streak.alive() and Streak.day_today() == 7, "freeze covers a missed day")
	r = Streak.on_board_finished()
	_ok(r["day"] == 7 and r["used_freezes"] == 1 and Save.freezes() == 0, "freeze used on play")
	# Two missed days, one freeze: broken; a 7+ streak restarts gifts at day 3.
	_setup([_d(-3)], 9, 1)
	_ok(not Streak.alive() and Streak.current() == 0 and Streak.day_today() == 1, "two missed days break it")
	r = Streak.on_board_finished()
	_ok(r["day"] == 1 and r["new_run"] and int(Save.data["gift_floor"]) == 3, "long streak broke: floor 3")
	_ok(int(Streak.reward_for(1)["coins"]) == 30 and int(Streak.reward_for(5)["coins"]) == 55, "floor lifts early gifts only")
	_ok(int(Save.data.get("streak_best", 0)) >= 1, "best kept")
	# Old saves: daily puzzle days seed the play days.
	Save.data.erase("play_days")
	Save.data["daily_done"] = [_d(-1)]
	Save.data["streak"] = 3
	_ok(Streak.current() == 3 and Streak.day_today() == 4, "old save migrates")
	# The week row: chest on slot 7, today in its place.
	_setup([_d(-2), _d(-1)], 2)
	var w := Streak.week_slots()
	_ok(w.size() == 7 and w[2]["state"] == "today" and w[0]["state"] == "done" and w[6]["chest"], "week slots")


func _gift() -> void:
	var t := Streak.gift_table()
	_ok(t.map(func(x): return int(x)) == [15, 20, 30, 40, 55, 70, 90], "gift table")
	for i in t.size() - 1:
		_ok(int(t[i + 1]) > int(t[i]), "gift grows day %d" % (i + 2))
	_ok(int(Streak.reward_for(8, 0)["coins"]) == 90 and int(Streak.reward_for(40, 0)["base"]) == 90, "capped at 90")
	var c7 := Streak.reward_for(7, 0)
	_ok(c7["chest"] and int(c7["hints"]) == 1 and int(c7["freezes"]) == 1, "day 7 week chest")
	_ok(Streak.reward_for(14, 0)["chest"] and int(Streak.reward_for(14, 0)["coins"]) == 290, "day 14 chest + 200 bonus")
	_ok(int(Streak.reward_for(30, 0)["coins"]) == 590 and int(Streak.reward_for(30, 0)["freezes"]) == 1, "day 30 bonus")
	_ok(str(Streak.reward_for(365, 0)["skin"]) == Streak.SKIN_365, "day 365 skin")
	# Paying day 7 with full freezes: the freeze becomes a second hint.
	_setup([_d(-6), _d(-5), _d(-4), _d(-3), _d(-2), _d(-1)], 6, Save.MAX_FREEZES)
	var coins := Save.coins()
	var hints := Save.hints()
	var r := Streak.pay_gift()
	_ok(Save.coins() == coins + 90, "day 7 pays 90")
	_ok(int(r["freezes"]) == 0 and Save.hints() == hints + 2, "full freezes -> extra hint")
	_ok(int(Save.data["gift_paid"]["coins"]) == 90, "gift paid recorded")


func _repair() -> void:
	# Lost a 12-day streak yesterday: can bring it back once a month.
	_setup([_d(-3)], 12, 0)
	_ok(Streak.repair_offer() == 12, "repair offered")
	Save.data["gift_paid"] = {"day": _d(0), "coins": 15}
	var coins := Save.coins()
	var top := Streak.repair()
	_ok(Streak.alive() and Streak.day_today() == 13, "repair brings day 13")
	_ok(top == 75 and Save.coins() == coins + 75, "gift topped up to day 13 (%d)" % top)
	_ok(Streak.repair_offer() == 0, "not twice")
	_setup([_d(-3)], 12, 0)
	Save.data["streak_repair"] = _d(-10)
	_ok(Streak.repair_offer() == 0, "once a month")
	_setup([_d(-8)], 12, 0)
	_ok(Streak.repair_offer() == 0, "not after a long gap")
	_setup([_d(-3)], 2, 0)
	_ok(Streak.repair_offer() == 0, "not for short streaks")


func _shower(main) -> void:
	_ok(GiftShower.split(70, 4) == [18, 18, 17, 17], "split 70 in 4")
	_ok(GiftShower.split(15, 1) == [15], "split day 1")
	_ok(GiftShower.count_for_day(1) == 1 and GiftShower.count_for_day(6) == 4 and GiftShower.count_for_day(30) == 5, "parachutes per day")
	var got := []
	var s := GiftShower.make(main, [5, 6, 7], Rect2(0, 100, 400, 1), Vector2(200, 600))
	s.landed.connect(func(_i, a, c): got.append([a, c]))
	s.chutes[1]._land(true)
	s.finish()
	_ok(got.size() == 3 and got[0][0] == 6 and got[0][1] == true, "catch one, rest land")


func _result_shower(main) -> void:
	main.drops.pending_shower = true
	var coins := Save.coins()
	var card := Control.new()
	main.add_child(card)
	card.size = Vector2(400, 500)
	var calm := Sfx.reduced_motion
	Sfx.reduced_motion = false
	var s: GiftShower = main.drops.result_shower(card)
	_ok(s != null and Save.coins() == coins + 15, "result shower pays 15 first")
	_ok(main.drops.result_shower(card) == null, "only once")
	if s:
		s.finish()
	await get_tree().process_frame
	card.queue_free()
	Sfx.reduced_motion = calm
