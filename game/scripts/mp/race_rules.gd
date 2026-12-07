class_name RaceRules
extends RefCounted
## Scoring for the online race. Every player's game computes results from
## the same shared numbers, so everyone sees the same scoreboard.
##
## Per round:
##   +10 per arrow cleared
##   -5  per mis-tap (each also costs a heart; 0 hearts = out, points kept)
##   place bonus for finishers: 1st +50, 2nd +30, 3rd +20, 4th +10
##   speed bonus: +1 per whole second left on the clock (finishers only)
##   clean bonus: +20 for finishing with no mis-taps
## Match: 3 rounds, highest total wins. Ties: more round wins, then fewer
## mis-taps, then whoever finished faster overall.

const ROUNDS := 3
const ROUND_SECONDS := 120
const HEARTS := 3
const SEATS := 4
const PER_ARROW := 10
const PER_MISS := -5
const PLACE_BONUS := [50, 30, 20, 10]
const CLEAN_BONUS := 20
const TEAM_HEARTS := 5        # co-op and team race: one shared pool per board
const TOP_GRABBER := 30       # grab: most arrows this round
const COOP_CLEAR := 50        # co-op: the team cleared the board

## Modes offered in the party lobby. icon = UiKit icon kind.
const MODES := {
	"race": {"title": "Race", "icon": "challenge", "rivals": true,
		"desc": "Same board for everyone, each on your own copy. Clear it first and cleanest."},
	"coop": {"title": "Co-op", "icon": "friends", "rivals": false,
		"desc": "Everyone on ONE board together. Shared hearts. Clear it before time runs out."},
	"grab": {"title": "Grab", "icon": "magnet", "rivals": true,
		"desc": "One shared board, rivals. Every arrow you clear is yours. Most points wins."},
	"team": {"title": "Team race", "icon": "flame", "rivals": true,
		"desc": "Two teams. Each team shares one board. First team to clear it wins."},
}
const MODE_ORDER := ["race", "coop", "grab", "team"]


## racers: id -> {c: cleared, tot, m: misses, fin: finish ms (-1 if not
## finished)}. Returns an Array of rows sorted best first:
## {id, place, score, arrows, misses, place_bonus, speed, clean, fin}
static func score_round(racers: Dictionary) -> Array:
	var finishers: Array = []
	for id in racers:
		if int(racers[id].get("fin", -1)) >= 0:
			finishers.append(id)
	finishers.sort_custom(func(a, b):
		var fa := int(racers[a]["fin"])
		var fb := int(racers[b]["fin"])
		return fa < fb if fa != fb else str(a) < str(b))
	var rows: Array = []
	for id in racers:
		var r: Dictionary = racers[id]
		var c := int(r.get("c", 0))
		var m := int(r.get("m", 0))
		var fin := int(r.get("fin", -1))
		var row := {"id": id, "arrows": c, "misses": m, "fin": fin, "place_bonus": 0, "speed": 0, "clean": 0}
		var fpos := finishers.find(id)
		if fpos >= 0:
			row["place_bonus"] = PLACE_BONUS[mini(fpos, PLACE_BONUS.size() - 1)]
			row["speed"] = maxi(0, ROUND_SECONDS - int(ceil(fin / 1000.0)))
			row["clean"] = CLEAN_BONUS if m == 0 else 0
		row["score"] = c * PER_ARROW + m * PER_MISS + row["place_bonus"] + row["speed"] + row["clean"]
		rows.append(row)
	rows.sort_custom(func(a, b):
		if a["score"] != b["score"]:
			return a["score"] > b["score"]
		var fa: int = a["fin"] if a["fin"] >= 0 else 1 << 30
		var fb: int = b["fin"] if b["fin"] >= 0 else 1 << 30
		if fa != fb:
			return fa < fb
		return str(a["id"]) < str(b["id"]))
	for i in rows.size():
		rows[i]["place"] = i + 1
	return rows


## rounds: Array of score_round() results. Returns rows sorted best first:
## {id, place, total, wins, misses, time}
static func score_match(rounds: Array) -> Array:
	var tally := {}
	for rows in rounds:
		for row in rows:
			var id = row["id"]
			if not tally.has(id):
				tally[id] = {"id": id, "total": 0, "wins": 0, "misses": 0, "time": 0, "arrows": 0}
			var t: Dictionary = tally[id]
			t["total"] += int(row["score"])
			t["misses"] += int(row["misses"])
			t["arrows"] += int(row["arrows"])
			t["time"] += int(row["fin"]) if int(row["fin"]) >= 0 else ROUND_SECONDS * 1000
			if int(row["place"]) == 1:
				t["wins"] += 1
	var out: Array = tally.values()
	out.sort_custom(func(a, b):
		if a["total"] != b["total"]:
			return a["total"] > b["total"]
		if a["wins"] != b["wins"]:
			return a["wins"] > b["wins"]
		if a["misses"] != b["misses"]:
			return a["misses"] < b["misses"]
		if a["time"] != b["time"]:
			return a["time"] < b["time"]
		return str(a["id"]) < str(b["id"]))
	for i in out.size():
		out[i]["place"] = i + 1
	return out


## Grab: players: id -> {c, m}. Rows {id, arrows, misses, top, score, place, fin}.
static func score_grab(players: Dictionary) -> Array:
	var best := 0
	for id in players:
		best = maxi(best, int(players[id].get("c", 0)))
	var rows: Array = []
	for id in players:
		var c := int(players[id].get("c", 0))
		var m := int(players[id].get("m", 0))
		var top := TOP_GRABBER if c == best and best > 0 else 0
		rows.append({"id": id, "arrows": c, "misses": m, "top": top, "fin": -1,
			"place_bonus": 0, "speed": 0, "clean": 0, "score": c * PER_ARROW + m * PER_MISS + top})
	rows.sort_custom(func(a, b):
		if a["score"] != b["score"]:
			return a["score"] > b["score"]
		if a["misses"] != b["misses"]:
			return a["misses"] < b["misses"]
		return str(a["id"]) < str(b["id"]))
	for i in rows.size():
		rows[i]["place"] = i + 1
	return rows


## Co-op: board {c, tot, m, fin}. One team score:
##   +10 per arrow, -5 per mis-tap, +50 if cleared, +1 per second left,
##   +20 clean clear. Stars: 3 = cleared with 60 s+ left, 2 = cleared,
##   1 = at least half the board.
static func score_coop(board: Dictionary) -> Dictionary:
	var c := int(board.get("c", 0))
	var tot := maxi(1, int(board.get("tot", 1)))
	var m := int(board.get("m", 0))
	var fin := int(board.get("fin", -1))
	var r := {"id": "team", "arrows": c, "misses": m, "fin": fin, "clear": 0, "speed": 0, "clean": 0, "stars": 0}
	if fin >= 0:
		r["clear"] = COOP_CLEAR
		r["speed"] = maxi(0, ROUND_SECONDS - int(ceil(fin / 1000.0)))
		r["clean"] = CLEAN_BONUS if m == 0 else 0
		r["stars"] = 3 if r["speed"] >= 60 else 2
	elif c * 2 >= tot:
		r["stars"] = 1
	r["score"] = c * PER_ARROW + m * PER_MISS + r["clear"] + r["speed"] + r["clean"]
	r["place"] = 1
	return r


## Lifetime online stats kept in Save.data["mp"].
static func stats() -> Dictionary:
	var d = Save.data.get("mp", {})
	if not d is Dictionary:
		d = {}
	for k in ["matches", "wins", "rounds", "round_wins", "best_round", "arrows", "misses", "best_time", "podiums"]:
		if not d.has(k):
			d[k] = 0
	Save.data["mp"] = d
	return d


static func record_round(row: Dictionary) -> void:
	var s := stats()
	s["rounds"] += 1
	s["arrows"] += int(row["arrows"])
	s["misses"] += int(row["misses"])
	s["best_round"] = maxi(int(s["best_round"]), int(row["score"]))
	if int(row["place"]) == 1:
		s["round_wins"] += 1
	if int(row["fin"]) >= 0 and (int(s["best_time"]) == 0 or int(row["fin"]) < int(s["best_time"])):
		s["best_time"] = int(row["fin"])
	Save.save()


static func record_match(place: int, mode := "race") -> void:
	var s := stats()
	s["matches"] += 1
	var per = s.get("modes", {})
	if not per is Dictionary:
		per = {}
	per[mode] = int(per.get(mode, 0)) + 1
	s["modes"] = per
	if place == 1:
		s["wins"] += 1
	if place <= 3:
		s["podiums"] += 1
	Save.save()


static func accuracy(s: Dictionary) -> int:
	var total := int(s["arrows"]) + int(s["misses"])
	return 0 if total == 0 else roundi(100.0 * int(s["arrows"]) / total)


static func stats_text() -> String:
	var s := stats()
	if int(s["matches"]) == 0 and int(s["rounds"]) == 0:
		return TranslationServer.translate("No matches played yet.")
	var win_rate := 0 if int(s["matches"]) == 0 else roundi(100.0 * int(s["wins"]) / int(s["matches"]))
	var lines := [
		TranslationServer.translate("Matches: %d  ·  Wins: %d (%d%%)") % [s["matches"], s["wins"], win_rate],
		TranslationServer.translate("Top 3 finishes: %d") % s["podiums"],
		TranslationServer.translate("Rounds won: %d of %d") % [s["round_wins"], s["rounds"]],
		TranslationServer.translate("Best round score: %d") % s["best_round"],
		TranslationServer.translate("Accuracy: %d%%") % accuracy(s),
	]
	if int(s["best_time"]) > 0:
		lines.append(TranslationServer.translate("Fastest clear: %.1f s") % (int(s["best_time"]) / 1000.0))
	var per = s.get("modes", {})
	if per is Dictionary and not per.is_empty():
		var parts := []
		for m in MODE_ORDER:
			if per.has(m):
				parts.append(TranslationServer.translate("%s %d") % [MODES[m]["title"], per[m]])
		lines.append(TranslationServer.translate("Played: ") + ", ".join(parts))
	return "\n".join(lines)
