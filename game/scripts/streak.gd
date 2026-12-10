class_name Streak
extends RefCounted
## The play streak and the daily gift that grows with it (Yaser, 2026-12-08).
##
## Rules:
##  - A streak day is a day you finish at least one board in any mode (levels,
##    daily, zen, free run, side spots, challenges, training). Opening the game
##    alone does not count.
##  - The daily gift is paid when you open the game, for "day N": the day this
##    one counts as if you play today. It grows about a third a day up to day 7
##    (balance "streak.gift"), then stays at the top amount.
##  - Every 7th day adds a week chest (a hint and a freeze, or a second hint
##    when your freezes are full). Days 14, 30, 60, 100 and 365 add a milestone
##    ("streak_milestones" = {day: [coins, freezes]}); day 365 also unlocks a skin.
##  - A missed day uses a freeze by itself. Hold up to 2 (3 with Plus).
##  - Softer falls: a streak of 3+ that broke a short while ago (gap of up to
##    3 days, no board since) can be brought back once every 30 days for a
##    video or coins. After a streak of 7+ breaks, the new run's gifts start
##    at the day 3 amount instead of day 1.
##
## Save keys: streak, streak_best, play_days (last 60 dates), freezes,
## gift_floor, gift_paid {day, coins}, streak_repair (date last used),
## plus_freeze_week.

const SKIN_365 := "bloomfire"


static func today() -> String:
	return Time.get_date_string_from_system()


## Older saves counted only daily puzzles: their days seed the play days.
static func days() -> Array:
	var d = Save.data.get("play_days")
	if not d is Array:
		d = (Save.data.get("daily_done", []) as Array).duplicate()
		Save.data["play_days"] = d
	return d


static func last_play() -> String:
	var d := days()
	return str(d[-1]) if not d.is_empty() else ""


static func played_today() -> bool:
	return last_play() == today()


## Days missed since the last play day (0 = played today or yesterday).
static func missed() -> int:
	var lp := last_play()
	if lp == "":
		return 0
	return maxi(0, Save._days_between(lp, today()) - 1)


static func max_freezes() -> int:
	return Save.MAX_FREEZES + (1 if _plus() else 0)


static func _plus() -> bool:
	return Entitlements.has("plus")


## True while the streak still counts (any missed days are covered by freezes).
static func alive() -> bool:
	return last_play() != "" and missed() <= Save.freezes()


static func current() -> int:
	return int(Save.data.get("streak", 0)) if alive() else 0


## Which day today counts as if the player finishes a board today.
static func day_today() -> int:
	if played_today():
		return maxi(1, int(Save.data.get("streak", 1)))
	return current() + 1


static func gift_table() -> Array:
	var t := Balance.list("streak.gift")
	return t if not t.is_empty() else [15, 20, 30, 40, 55, 70, 90]


static func chest_every() -> int:
	return maxi(1, Balance.i("streak.chest_every", 7))


## Everything the gift holds on a given streak day:
## {day, base, milestone, coins, hints, freezes, chest, skin}.
static func reward_for(day: int, floor_ := -1) -> Dictionary:
	day = maxi(1, day)
	var t := gift_table()
	var fl := int(Save.data.get("gift_floor", 0)) if floor_ < 0 else floor_
	var idx := clampi(maxi(day, fl), 1, t.size()) - 1
	var out := {"day": day, "base": int(t[idx]), "milestone": 0, "coins": int(t[idx]), "hints": 0, "freezes": 0, "chest": false, "skin": ""}
	if day % chest_every() == 0:
		out["chest"] = true
		out["hints"] = Balance.i("streak.chest.hints", 1)
		out["freezes"] = Balance.i("streak.chest.freezes", 1)
	var ms: Dictionary = Balance.milestones()
	if ms.has(day):
		var m: Array = ms[day]
		out["milestone"] = int(m[0])
		out["coins"] += int(m[0])
		out["freezes"] += int(m[1])
	if day == 365:
		out["skin"] = SKIN_365
	return out


static func gift_today() -> Dictionary:
	return reward_for(day_today())


## Pays today's gift (coins, chest, milestone, Plus weekly freeze). Returns
## what was given, with "freezes" as actually added and "hints" including
## any hint given in place of a freeze that did not fit.
static func pay_gift() -> Dictionary:
	var r := gift_today()
	Save.add_coins(int(r["coins"]))
	var room := maxi(0, max_freezes() - Save.freezes())
	var fz := mini(int(r["freezes"]), room)
	var hints := int(r["hints"])
	if r["chest"] and fz < int(r["freezes"]):
		hints += 1
	if _plus():
		var wk := str(int(Time.get_unix_time_from_system()) / (7 * 86400))
		if str(Save.data.get("plus_freeze_week", "")) != wk and fz < room:
			Save.data["plus_freeze_week"] = wk
			fz += mini(Balance.i("plus.weekly_freezes", 1), room - fz)
	Save.data["freezes"] = Save.freezes() + fz
	if hints > 0:
		Save.add_item("hints", hints)
	if str(r["skin"]) != "":
		Skins.unlock(str(r["skin"]), "streak")
	r["freezes"] = fz
	r["hints"] = hints
	Save.data["gift_paid"] = {"day": today(), "coins": int(r["coins"])}
	return r


## Call when any board is finished. Returns {} if today already counted, else
## {day, used_freezes, new_run, tomorrow (reward_for day + 1)}.
static func on_board_finished() -> Dictionary:
	if played_today():
		return {}
	var d := days()
	var keep := alive()
	var used := 0
	var st := int(Save.data.get("streak", 0))
	if keep:
		used = missed()
		if used > 0:
			Save.data["freezes"] = Save.freezes() - used
		st += 1
	else:
		# A long streak that breaks: the next run's gifts start at day 3.
		Save.data["gift_floor"] = Balance.i("streak.comeback_floor", 3) if st >= 7 else 0
		st = 1
	Save.data["streak"] = st
	Save.data["streak_best"] = maxi(int(Save.data.get("streak_best", 0)), st)
	d.append(today())
	while d.size() > 60:
		d.pop_front()
	Save.save()
	Analytics.track("streak_day", {"day": st, "freezes_used": used, "new_run": not keep})
	return {"day": st, "used_freezes": used, "new_run": not keep, "tomorrow": reward_for(st + 1)}


## The length of a streak that can still be brought back, else 0.
static func repair_offer() -> int:
	var st := int(Save.data.get("streak", 0))
	if st < 3 or alive() or played_today() or last_play() == "":
		return 0
	if missed() > Balance.i("streak.repair_max_gap", 3):
		return 0
	var used := str(Save.data.get("streak_repair", ""))
	if used != "" and Save._days_between(used, today()) < Balance.i("streak.repair_every_days", 30):
		return 0
	return st


static func repair_coins() -> int:
	return Balance.i("streak.repair_coins", 200)


## Brings the lost streak back: the missed days count as played (the streak
## number itself does not grow for them). If today's gift was already paid
## at the lower amount, the difference is paid now. Returns that top-up.
static func repair() -> int:
	if repair_offer() <= 0:
		return 0
	var d := days()
	var lp := Time.get_unix_time_from_datetime_string(last_play())
	var gap := missed()
	for i in gap:
		d.append(Time.get_date_string_from_unix_time(lp + (i + 1) * 86400))
	while d.size() > 60:
		d.pop_front()
	Save.data["streak_repair"] = today()
	var top := 0
	var paid: Dictionary = Save.data.get("gift_paid", {}) if Save.data.get("gift_paid") is Dictionary else {}
	if str(paid.get("day", "")) == today():
		var now := gift_today()
		top = maxi(0, int(now["coins"]) - int(paid.get("coins", 0)))
		if top > 0:
			Save.add_coins(top)
			Save.data["gift_paid"] = {"day": today(), "coins": int(now["coins"])}
	Save.save()
	Analytics.track("streak_repaired", {"streak": int(Save.data.get("streak", 0)), "gap": gap})
	return top


## The 7 slots of the current week of the streak, for the welcome card:
## [{date, state ("done", "today", "next"), chest}]. Slot 7 is the chest day.
static func week_slots() -> Array:
	var n := day_today()
	var pos := (n - 1) % chest_every()
	var out := []
	var now := Time.get_unix_time_from_datetime_string(today())
	for i in chest_every():
		var date := Time.get_date_string_from_unix_time(now + (i - pos) * 86400)
		var state := "done" if i < pos else ("today" if i == pos else "next")
		if i == pos and played_today():
			state = "done"
		out.append({"date": date, "state": state, "chest": i == chest_every() - 1, "day": n - pos + i})
	return out
