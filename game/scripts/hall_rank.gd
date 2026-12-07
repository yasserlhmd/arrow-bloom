class_name HallRank
extends RefCounted
## Puzzle Hall ranking. Pure functions over board records and per-player
## stats, so they're easy to test and identical on every device.
##
## Signals, as Yaser approved:
## 1. Only verified boards get in (solvable, and the creator beat it first).
## 2. Completion in the sweet spot: most players finish, but not first try.
## 3. Likes relative to plays (smoothed, so 1 like from 1 play isn't 100%).
## 4. Replays and shares, the strongest signs of love.
## 5. Freshness: new boards get a short boost.
## Boards reported by REPORTS_TO_HIDE different players are hidden until a
## moderator reviews them (hall_review in server/modules/hall.lua).

const DAY := 86400
const SWEET_FINISH := 0.75     # share of players who finish
const SWEET_FIRST_TRY := 0.3   # share of finishers who win on attempt one
const REPORTS_TO_HIDE := 2
const FAME_MIN_PLAYERS := 8
const TRENDING_DAYS := 7
const NEW_DAYS := 14
const FRESH_DAYS := 3.0


## Adds up per-player stats into one summary per board.
## stats: {player_id: {p: plays, w: wins, f: won first try, l: liked,
##         r: reported, sh: shares, t: last update (unix)}}
## since: only count players active since this time (0 = all time).
static func summarize(stats: Dictionary, since := 0) -> Dictionary:
	var s := {"players": 0, "plays": 0, "finishers": 0, "first_try": 0, "likes": 0, "reports": 0, "replays": 0, "shares": 0}
	for pid in stats:
		var st: Dictionary = stats[pid]
		if since > 0 and int(st.get("t", 0)) < since:
			continue
		var p := int(st.get("p", 0))
		if p <= 0 and not st.get("r", false):
			continue
		s["players"] += 1 if p > 0 else 0
		s["plays"] += p
		s["replays"] += maxi(0, p - 1)
		if int(st.get("w", 0)) > 0:
			s["finishers"] += 1
			if st.get("f", false):
				s["first_try"] += 1
		if st.get("l", false):
			s["likes"] += 1
		if st.get("r", false):
			s["reports"] += 1
		s["shares"] += int(st.get("sh", 0))
	return s


static func hidden(summary: Dictionary) -> bool:
	return int(summary.get("reports", 0)) >= REPORTS_TO_HIDE


## 0..1: how close the board sits to "most finish, few on the first try".
static func sweet_spot(summary: Dictionary) -> float:
	var n := int(summary["players"])
	if n == 0:
		return 0.0
	var finish := float(summary["finishers"]) / n
	var first := float(summary["first_try"]) / maxf(1.0, summary["finishers"])
	var a := clampf(1.0 - absf(finish - SWEET_FINISH) * 2.2, 0.0, 1.0)
	var b := clampf(1.0 - absf(first - SWEET_FIRST_TRY) * 1.4, 0.0, 1.0)
	return a * (0.5 + 0.5 * b)


## Likes per player, pulled toward 10% until there are enough players.
static func like_rate(summary: Dictionary) -> float:
	return (float(summary["likes"]) + 0.5) / (float(summary["players"]) + 5.0)


## 0..1 from replays and shares per player.
static func love(summary: Dictionary) -> float:
	var n := maxf(1.0, summary["players"])
	return clampf((float(summary["replays"]) + 3.0 * float(summary["shares"])) / n / 2.0, 0.0, 1.0)


## Quality 0..1 (before freshness). Confidence grows with players.
static func quality(summary: Dictionary) -> float:
	var n := float(summary["players"])
	var confidence := n / (n + 6.0)
	return confidence * (0.4 * sweet_spot(summary) + 0.35 * clampf(like_rate(summary) * 2.5, 0.0, 1.0) + 0.25 * love(summary))


static func freshness(created: int, now: int) -> float:
	var age := maxf(0.0, float(now - created) / DAY)
	return exp(-age / FRESH_DAYS)


static func week_id(t: int) -> int:
	return (t + 3 * DAY) / (7 * DAY)   # same as hall.lua: weeks start Monday


static func _hidden_item(it: Dictionary) -> bool:
	var a: Dictionary = it.get("agg", {})
	return hidden(a) and not a.get("reviewed", false)


static func _summary(it: Dictionary) -> Dictionary:
	var a: Dictionary = it.get("agg", {})
	var s := {}
	for k in ["players", "plays", "finishers", "first_try", "likes", "reports", "replays", "shares"]:
		s[k] = int(a.get(k, 0))
	return s


## This week's summary (or last week's, early in a week).
static func _week(it: Dictionary, now: int) -> Dictionary:
	var a: Dictionary = it.get("agg", {})
	var wk = a.get("wk", null)
	if wk == null or week_id(now) - int(a.get("week", 0)) > 1:
		return _summary({})
	return _summary({"agg": wk})


## Sections over board items from hall_list: {id, t, by_id, agg: summary
## + {week, wk: weekly summary, reviewed}}. Return ids, best first.
static func trending(items: Array, now: int, limit := 30) -> Array:
	var scored := []
	for it in items:
		if _hidden_item(it):
			continue
		var week := _week(it, now)
		if int(week["players"]) == 0:
			continue
		var score := quality(week) * (1.0 + 0.6 * freshness(int(it.get("t", 0)), now)) + 0.02 * log(1.0 + week["players"])
		scored.append([score, it["id"]])
	return _top(scored, limit)


static func hall_of_fame(items: Array, limit := 30) -> Array:
	var scored := []
	for it in items:
		var s := _summary(it)
		if _hidden_item(it) or int(s["players"]) < FAME_MIN_PLAYERS:
			continue
		scored.append([quality(s), it["id"]])
	return _top(scored, limit)


static func newest(items: Array, now: int, limit := 30) -> Array:
	var scored := []
	for it in items:
		var t := int(it.get("t", 0))
		if now - t > NEW_DAYS * DAY or _hidden_item(it):
			continue
		scored.append([float(t), it["id"]])
	return _top(scored, limit)


static func _top(scored: Array, limit: int) -> Array:
	scored.sort_custom(func(a, b): return a[0] > b[0] or (a[0] == b[0] and str(a[1]) < str(b[1])))
	var out := []
	for e in scored.slice(0, limit):
		out.append(e[1])
	return out


## Creator badges: "Top creator" for the three best creators by summed
## quality (at least one Hall of Fame board), "Creator" for anyone with a
## Hall of Fame board or 50+ players across their boards.
static func badges(items: Array) -> Dictionary:
	var fame := hall_of_fame(items, 100000)
	var per := {}   # creator id -> {q, players, fame}
	for it in items:
		var by := str(it.get("by_id", ""))
		if by == "" or _hidden_item(it):
			continue
		var s := _summary(it)
		if not per.has(by):
			per[by] = {"q": 0.0, "players": 0, "fame": 0}
		per[by]["q"] += quality(s)
		per[by]["players"] += int(s["players"])
		if it["id"] in fame:
			per[by]["fame"] += 1
	var ranked := []
	for by in per:
		if per[by]["fame"] > 0:
			ranked.append([per[by]["q"], by])
	var top := _top(ranked, 3)
	var out := {}
	for by in per:
		if by in top:
			out[by] = TranslationServer.translate("Top creator")
		elif per[by]["fame"] > 0 or per[by]["players"] >= 50:
			out[by] = TranslationServer.translate("Creator")
	return out
