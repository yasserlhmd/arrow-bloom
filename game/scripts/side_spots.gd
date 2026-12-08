class_name SideSpots
extends RefCounted
## Optional side spots on the level map, opened with coins (a coin sink).
##
##   treasure   one board; clearing it pays a fixed reward shown before buying
##   garden     a short branch of bloom-themed boards; finishing it pays coins,
##              blooms the garden on the map and can give an arrow skin
##   event      a garden with a date window (data only, see side_spots.json)
##   sponsored  an event garden a partner pays for: labelled "Sponsored", only
##              when the shared Sponsors gate allows it (adults with a known
##              age, sponsors switched on, an edition with sponsors). Turning
##              sponsors off hides it and keeps every normal reward.
##   shortcut   skip a Hard or Super hard level after losing it a few times;
##              it stays open to play later for its stars
##
## Fairness rules: the main path never needs a spot; every price is printed on
## the map before tapping and the panel asks once more before coins move;
## rewards are fixed, never random; coins are never taken back.
##
## Spots hang off main-path levels by rule (every N levels + offset), so they
## follow generated levels past the hand-made albums too. Ids:
## "t-<album>", "g-<album>", "e-<special id>", "s-<level>".
##
## Save.data["side_spots"] = {open: {id: true}, done: {id: true},
##   steps: {id: boards cleared}, skipped: {level: true}, anchor: {id: level}}

const PATH := "res://side_spots.json"

static var _cfg: Dictionary = {}
## Tests and demos: replaces the Sponsors gate with this campaign (or {}).
static var demo_sponsor = null
## Tests: pretend today is this date ("YYYY-MM-DD").
static var demo_today := ""


static func cfg() -> Dictionary:
	if _cfg.is_empty():
		var f := FileAccess.open(PATH, FileAccess.READ)
		if f:
			var d = JSON.parse_string(f.get_as_text())
			if d is Dictionary:
				_cfg = d
	return _cfg


static func enabled() -> bool:
	return bool(cfg().get("enabled", false))


static func _p() -> Dictionary:
	var p = Save.data.get("side_spots")
	if not p is Dictionary:
		p = {}
		Save.data["side_spots"] = p
	for k in ["open", "done", "steps", "skipped", "anchor"]:
		if not p.get(k) is Dictionary:
			p[k] = {}
	return p


static func _today() -> String:
	return demo_today if demo_today != "" else Time.get_date_string_from_system()


# ---------------------------------------------------------------- placing

static func _hook(kind: String) -> Dictionary:
	return cfg().get("hooks", {}).get(kind, {})


## Main-path level a treasure or garden of album `a` hangs off.
static func anchor_of(kind: String, a: int) -> int:
	var h := _hook(kind)
	return a * int(h.get("every", 20)) + int(h.get("offset", 1))


static func theme(a: int) -> Dictionary:
	var th: Array = cfg().get("themes", [])
	return th[a % th.size()] if not th.is_empty() else {"id": "rose", "name": "Rose Garden", "color": "#E5487A", "petals": 5}


static func price_of(kind: String, a: int) -> int:
	var p: Dictionary = cfg().get("prices", {}).get(kind, {})
	return mini(int(p.get("max", 800)), int(p.get("base", 300)) + a * int(p.get("per_album", 0)))


## Every spot that belongs on a map showing levels 1..count.
static func spots(count: int, unlocked: int) -> Array:
	var out := []
	if not enabled():
		return out
	for kind in ["treasure", "garden"]:
		var k := 0
		while anchor_of(kind, k) <= count and k < 10000:
			out.append(spot(("t-%d" if kind == "treasure" else "g-%d") % k))
			k += 1
	for g in specials():
		var id := "e-" + str(g["id"])
		var p := _p()
		if not p["anchor"].has(id):
			# Fixed beside the level where the player first saw it.
			p["anchor"][id] = maxi(1, mini(unlocked, count) - 1)
		var s := spot(id)
		if not s.is_empty() and int(s["anchor"]) <= count:
			out.append(s)
	var sc := shortcut_for(unlocked)
	if not sc.is_empty() and int(sc["anchor"]) <= count:
		out.append(sc)
	for s in out:
		s["state"] = state(s, unlocked)
	return out


## Special gardens live today (enabled, inside their dates, sponsor allowed).
static func specials() -> Array:
	var out := []
	for g in cfg().get("special_gardens", []):
		if not g is Dictionary or not bool(g.get("enabled", false)):
			continue
		var day := _today()
		if str(g.get("start", "")) != "" and day < str(g["start"]):
			continue
		if str(g.get("end", "")) != "" and day > str(g["end"]):
			continue
		if str(g.get("kind", "event")) == "sponsored" and sponsor_for(g).is_empty():
			continue
		out.append(g)
	return out


static func special_def(sid: String) -> Dictionary:
	for g in cfg().get("special_gardens", []):
		if g is Dictionary and str(g.get("id", "")) == sid:
			return g
	return {}


## The Sponsors module from the revenue work, when this build has it.
static func _sponsors():
	return _global_script(&"Sponsors")


## The campaign behind a sponsored garden, or {} when it may not show.
static func sponsor_for(g: Dictionary) -> Dictionary:
	var want := str(g.get("sponsor", ""))
	if want == "":
		return {}
	if demo_sponsor != null:
		return demo_sponsor if demo_sponsor is Dictionary and str(demo_sponsor.get("id", "")) == want else {}
	var sp = _sponsors()
	if sp == null or not sp.allowed():
		return {}
	for c in sp.campaigns():
		if c is Dictionary and str(c.get("id", "")) == want and sp.eligible(c, "garden"):
			return c
	return {}


## Builds a spot from its id: {id, kind, anchor, album, price, name, color,
## petals, boards, reward}. {} for an unknown id.
static func spot(id: String) -> Dictionary:
	var parts := id.split("-", true, 1)
	if parts.size() < 2:
		return {}
	match parts[0]:
		"t":
			var a := int(parts[1])
			var price := price_of("treasure", a)
			var r: Dictionary = cfg().get("treasure_reward", {})
			return {"id": id, "kind": "treasure", "album": a, "anchor": anchor_of("treasure", a), "price": price,
				"name": "Treasure", "color": "#F2A900", "boards": 1,
				"reward": {"coins": _round10(price * float(r.get("coins_per_price", 1.25))), "hints": int(r.get("hints", 1))}}
		"g":
			var a := int(parts[1])
			var th := theme(a)
			var price := price_of("garden", a)
			var gc: Dictionary = cfg().get("garden", {})
			var rw := {"coins": _round10(price * float(gc.get("finish_coins_per_price", 0.25)))}
			if str(th.get("skin", "")) != "":
				rw["skin"] = str(th["skin"])
			return {"id": id, "kind": "garden", "album": a, "anchor": anchor_of("garden", a), "price": price,
				"name": str(th.get("name", "")), "color": str(th.get("color", "#E5487A")), "petals": int(th.get("petals", 5)),
				"theme": str(th.get("id", "")), "boards": int(gc.get("boards", 4)), "reward": rw}
		"e":
			var g := special_def(parts[1])
			if g.is_empty():
				return {}
			var s := {"id": id, "kind": str(g.get("kind", "event")), "anchor": int(_p()["anchor"].get(id, 1)),
				"album": -1, "price": int(g.get("price", 0)), "name": str(g.get("name", "")),
				"color": str(g.get("color", "#F2A900")), "petals": int(g.get("petals", 6)),
				"boards": int(g.get("boards", 4)), "reward": g.get("reward", {}), "end": str(g.get("end", ""))}
			if s["kind"] == "sponsored":
				var c := sponsor_for(g)
				s["sponsor"] = c
				s["sponsor_name"] = str(c.get("name", ""))
			return s
		"s":
			var n := int(parts[1])
			var b := LevelSource.beat(n)
			var pr: Dictionary = cfg().get("prices", {}).get("shortcut", {})
			return {"id": id, "kind": "shortcut", "anchor": n, "album": (n - 1) / 20, "beat": b,
				"price": int(pr.get(b, pr.get("hard", 300))), "name": "Shortcut", "color": "#22A06B", "boards": 0, "reward": {}}
	return {}


static func _round10(v: float) -> int:
	return int(roundf(v / 10.0)) * 10


## "teaser" (its level not won yet), "locked" (can buy), "open", "done".
static func state(s: Dictionary, unlocked: int) -> String:
	var p := _p()
	var id: String = s["id"]
	if p["done"].has(id):
		return "done"
	if p["open"].has(id):
		return "open"
	if s["kind"] == "shortcut":
		return "locked"
	return "locked" if int(s["anchor"]) < unlocked else "teaser"


static func step(id: String) -> int:
	return int(_p()["steps"].get(id, 0))


# ---------------------------------------------------------------- shortcut

## Losses on a main-path level (the Academy keeps the count).
static func fails(n: int) -> int:
	var a = Save.data.get("academy", {})
	if not a is Dictionary or not a.get("fails") is Dictionary:
		return 0
	return int(a["fails"].get(str(n), 0))


## The shortcut on the current level, or {} when none is offered.
static func shortcut_for(unlocked: int) -> Dictionary:
	if not enabled():
		return {}
	var b := LevelSource.beat(unlocked)
	if b != "hard" and b != "super_hard":
		return {}
	if unlocked >= LevelSource.count():
		return {}   # nothing after it to skip to
	if fails(unlocked) < int(cfg().get("shortcut", {}).get("after_fails", 2)):
		return {}
	return spot("s-%d" % unlocked)


static func skipped(n: int) -> bool:
	return _p()["skipped"].has(str(n))


## Call after a main-path win: a skipped level that is now won is normal again.
static func on_level_won(n: int) -> void:
	var p := _p()
	if p["skipped"].has(str(n)):
		p["skipped"].erase(str(n))


# ---------------------------------------------------------------- buying

static func can_afford(s: Dictionary) -> bool:
	return Save.coins() >= int(s["price"])


## Spends the price and opens the spot (a shortcut moves the path on).
## False when it is not for sale now or the coins are short; nothing moves then.
static func unlock(s: Dictionary, unlocked: int) -> bool:
	if s.is_empty() or state(s, unlocked) != "locked":
		return false
	if s["kind"] == "shortcut" and shortcut_for(unlocked).get("id", "") != s["id"]:
		return false
	var price := int(s["price"])
	if price > 0 and not Save.spend(price):
		return false
	var p := _p()
	if s["kind"] == "shortcut":
		var n := int(s["anchor"])
		p["skipped"][str(n)] = true
		p["done"][s["id"]] = true
		if int(Save.data["level"]) <= n:
			Save.data["level"] = n + 1
	else:
		p["open"][s["id"]] = true
	if s.get("sponsor") is Dictionary and not s["sponsor"].is_empty():
		var sp = _sponsors()
		if sp != null and demo_sponsor == null:
			sp.clicked(s["sponsor"], "garden")
	Save.save()
	Analytics.track("side_spot_unlock", {"id": s["id"], "kind": s["kind"], "coins": price})
	return true


## Seeded board number `k` (0-based) of an open spot.
static func board(s: Dictionary, k: int) -> Dictionary:
	var seed := absi(hash(str(s["id"]) + ":" + str(k))) % 900000 + 1000
	var name := "%s %d/%d" % [s["name"], k + 1, int(s["boards"])]
	return LevelSource.get_seeded(seed, name)


## Records a cleared board. Returns {finished, reward} (reward empty until the
## last board). Pays the reward once.
static func on_clear(s: Dictionary) -> Dictionary:
	var p := _p()
	var id: String = s["id"]
	if p["done"].has(id) or not p["open"].has(id):
		return {"finished": p["done"].has(id), "reward": {}}
	var k := step(id) + 1
	p["steps"][id] = k
	if k < int(s["boards"]):
		Save.save()
		return {"finished": false, "reward": {}}
	p["done"][id] = true
	p["open"].erase(id)
	var r: Dictionary = s.get("reward", {})
	if int(r.get("coins", 0)) > 0:
		Save.next_key = "side:" + id
		Save.add_coins(int(r["coins"]))
	if int(r.get("hints", 0)) > 0:
		Save.data["hints"] = int(Save.data.get("hints", 0)) + int(r["hints"])
	var got := r.duplicate()
	if str(r.get("skin", "")) != "":
		if not _give_skin(str(r["skin"])):
			got.erase("skin")
	Save.save()
	Analytics.track("side_spot_done", {"id": id, "kind": s["kind"]})
	return {"finished": true, "reward": got}


static func _global_script(name: StringName):
	for c in ProjectSettings.get_global_class_list():
		if c["class"] == name:
			return load(c["path"])
	return null


## True when this build has arrow skins, so a garden may promise one.
static func skins_available() -> bool:
	return _global_script(&"Skins") != null


## Counts a sponsored garden's panel as one showing for the sponsor's caps.
static func sponsor_shown(s: Dictionary) -> void:
	if demo_sponsor != null or not s.get("sponsor") is Dictionary or s["sponsor"].is_empty():
		return
	var sp = _sponsors()
	if sp != null:
		sp.shown(s["sponsor"], "garden")


## Arrow skins come from the revenue work (Skins); skipped in builds without it.
static func _give_skin(id: String) -> bool:
	var sk = _global_script(&"Skins")
	if sk == null:
		return false
	sk.unlock(id, "garden")
	return true


# ---------------------------------------------------------------- cloud save

## Two devices' side spot progress: everything opened or finished on either.
static func merge(a, b) -> Dictionary:
	var out := {}
	var da: Dictionary = a if a is Dictionary else {}
	var db: Dictionary = b if b is Dictionary else {}
	for k in ["open", "done", "skipped", "anchor"]:
		var m := {}
		for src in [da.get(k, {}), db.get(k, {})]:
			if src is Dictionary:
				for key in src:
					m[key] = src[key]
		out[k] = m
	var steps := {}
	for src in [da.get("steps", {}), db.get("steps", {})]:
		if src is Dictionary:
			for key in src:
				steps[key] = maxi(int(steps.get(key, 0)), int(src[key]))
	out["steps"] = steps
	for id in out["done"]:
		out["open"].erase(id)
	return out


## Data strings (theme names) for the translation check.
static func _i18n_keys() -> Array:
	return [TranslationServer.translate("Rose Garden"), TranslationServer.translate("Jasmine Garden"), TranslationServer.translate("Lotus Pond"), TranslationServer.translate("Tulip Field"),
		TranslationServer.translate("Lavender Rows"), TranslationServer.translate("Sunflower Hill"), TranslationServer.translate("Orchid House"), TranslationServer.translate("Iris Brook"),
		TranslationServer.translate("Daisy Meadow"), TranslationServer.translate("Lily Garden"), TranslationServer.translate("Magnolia Walk"), TranslationServer.translate("Cherry Blossom Path"),
		TranslationServer.translate("Hibiscus Court"), TranslationServer.translate("Desert Rose Oasis"), TranslationServer.translate("Lime Blossom Grove"), TranslationServer.translate("Lantern Garden"),
		TranslationServer.translate("Treasure"), TranslationServer.translate("Shortcut")]

