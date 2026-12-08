extends Node
## What the player has unlocked (Phase A, step A6).
##
## Every revenue plug only grants entitlements: the store adapter after a
## verified purchase, a signed redeem code, a build edition. The game never
## asks a store what was bought; it asks Entitlements.has(key).
##
## Keys: no_ads, plus, pass_premium, all_content, no_store, no_offers, no_ads_at_all.
## Each grant is {until: unix seconds or 0 for forever, source}. Plus includes
## no_ads and pass_premium. A build edition switches keys on for everyone.

signal changed

const EDITIONS := {
	"store": [],
	"portal": ["no_store"],
	"catalog": ["all_content", "no_ads", "no_ads_at_all", "pass_premium", "no_store", "no_offers"],
	"school": ["no_ads", "no_ads_at_all", "no_store", "no_offers"],
	"brand": [],
}

var edition := "store"


func _ready() -> void:
	edition = str(ProjectSettings.get_setting("application/config/edition", "store"))
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--edition="):
			edition = a.substr(10)
	if not EDITIONS.has(edition):
		edition = "store"
	# Older saves kept Remove Ads as a plain flag.
	if Save.data.get("no_ads", false) and not _grants().has("no_ads"):
		grant("no_ads", 0, "store")


func _grants() -> Dictionary:
	var g = Save.data.get("ent")
	if not g is Dictionary:
		g = {}
		Save.data["ent"] = g
	return g


static func now() -> int:
	return int(Time.get_unix_time_from_system())


func has(key: String) -> bool:
	if key in EDITIONS[edition]:
		return true
	if key in ["no_ads", "pass_premium"] and _own("plus"):
		return true
	return _own(key)


func _own(key: String) -> bool:
	var e = _grants().get(key)
	if not e is Dictionary:
		return false
	var u := int(e.get("until", 0))
	return u == 0 or now() < u


## Seconds left on a timed grant, 0 when forever or not owned.
func left(key: String) -> int:
	var e = _grants().get(key)
	if not e is Dictionary or int(e.get("until", 0)) == 0:
		return 0
	return maxi(0, int(e["until"]) - now())


## Grant a key for `days` (0 = forever). Timed grants stack from the later of
## now and the current end, so a renewal or a second code adds time.
func grant(key: String, days := 0, source := "store") -> void:
	var g := _grants()
	var e: Dictionary = g.get(key, {})
	var until := 0
	if days > 0:
		var cur := int(e.get("until", 0))
		if e.has("until") and cur == 0:
			until = 0   # already forever
		else:
			until = maxi(cur, now()) + days * 86400
	g[key] = {"until": until, "source": source}
	if key == "no_ads":
		Save.data["no_ads"] = true
	Save.save()
	changed.emit()


func revoke(key: String) -> void:
	_grants().erase(key)
	if key == "no_ads":
		Save.data["no_ads"] = false
	Save.save()
	changed.emit()


# ---------------------------------------------------------------- questions the game asks

## Short ads between levels.
func interstitials_allowed() -> bool:
	return not has("no_ads")


## Rewarded ads stay optional for everyone except editions with no ads at all.
func rewarded_allowed() -> bool:
	return not has("no_ads_at_all")


func can_buy() -> bool:
	return not has("no_store")


func offers_allowed() -> bool:
	return not has("no_offers") and Privacy.adult_known()


## Merge two saves' grants for cloud save: the later end wins, forever beats timed.
static func merge(a, b) -> Dictionary:
	var out := {}
	for src in [a, b]:
		if not src is Dictionary:
			continue
		for k in src:
			var e: Dictionary = src[k]
			if not out.has(k):
				out[k] = e.duplicate()
				continue
			var cu := int(out[k].get("until", 0))
			var nu := int(e.get("until", 0))
			if cu != 0 and (nu == 0 or nu > cu):
				out[k] = e.duplicate()
	return out
