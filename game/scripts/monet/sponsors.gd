class_name Sponsors
extends RefCounted
## Sponsor campaigns (Phase A, step A6j). One shared gate for every sponsored
## placement: the Inbox, surprise drops (A6k), arrow skins (A6l) and albums
## (A6e). Campaigns live in balance.json "sponsors.campaigns"; in Phase B a
## server list replaces them, nothing else changes.
##
## Fairness rules (revenue design): always labelled "Sponsored", always a real
## reward, never for under-13 or unknown age, never in school/catalog
## editions, the player can turn them off (Settings, Privacy) and keeps every
## normal reward, at most one active Inbox message, targeting by country and
## language only, and only with ads consent (otherwise only untargeted
## campaigns). No paid random prizes.
##
## Caps (daily_cap, total_cap) count per campaign and placement.
## Campaign: {id, name, short, color, placements: [..], countries: [], langs: [],
##   start: "YYYY-MM-DD", end: "YYYY-MM-DD", reward: {coins, hints, skin},
##   daily_cap, total_cap, title, body, test_only}

static var demo := false   # --sponsor-demo shows test_only campaigns


static func allowed() -> bool:
	return Privacy.adult_known() and Privacy.sponsors_on() and not Entitlements.has("no_ads_at_all")


static func _log() -> Dictionary:
	var l = Save.data.get("sponsors")
	if not l is Dictionary:
		l = {}
		Save.data["sponsors"] = l
	return l


static func campaigns() -> Array:
	return Balance.list("sponsors.campaigns")


static func _today() -> String:
	return Time.get_date_string_from_system()


static func eligible(c: Dictionary, placement: String, country := "", lang := "") -> bool:
	if not placement in c.get("placements", []):
		return false
	if c.get("test_only", false) and not demo:
		return false
	var r: Dictionary = c.get("reward", {})
	if r.is_empty():
		return false   # rule: a sponsor message always carries a real reward
	var day := _today()
	if str(c.get("start", "")) != "" and day < str(c["start"]):
		return false
	if str(c.get("end", "")) != "" and day > str(c["end"]):
		return false
	var targeted: bool = not c.get("countries", []).is_empty() or not c.get("langs", []).is_empty()
	if targeted:
		if not Privacy.personalised_ads():
			return false
		if country == "":
			country = Balance.device_country()
		if lang == "":
			lang = TranslationServer.get_locale().substr(0, 2)
		if not c.get("countries", []).is_empty() and not country in c["countries"]:
			return false
		if not c.get("langs", []).is_empty() and not lang in c["langs"]:
			return false
	var e: Dictionary = _log().get(str(c["id"]) + ":" + placement, {})
	var shown_today := int(e.get("n", 0)) if str(e.get("day", "")) == day else 0
	if int(c.get("daily_cap", 1)) > 0 and shown_today >= int(c.get("daily_cap", 1)):
		return false
	if int(c.get("total_cap", 0)) > 0 and int(e.get("total", 0)) >= int(c["total_cap"]):
		return false
	return true


## The campaign to show in `placement`, or {} when none may show.
static func pick(placement: String) -> Dictionary:
	if not allowed():
		return {}
	for c in campaigns():
		if c is Dictionary and eligible(c, placement):
			return c
	return {}


static func shown(c: Dictionary, placement: String) -> void:
	if c.is_empty():
		return
	var id := str(c["id"])
	var e: Dictionary = _log().get(id + ":" + placement, {})
	if str(e.get("day", "")) != _today():
		e["day"] = _today()
		e["n"] = 0
	e["n"] = int(e.get("n", 0)) + 1
	e["total"] = int(e.get("total", 0)) + 1
	_log()[id + ":" + placement] = e
	Save.save()
	Analytics.track("sponsor_shown", {"id": id, "placement": placement})


static func clicked(c: Dictionary, placement: String) -> void:
	if c.is_empty():
		return
	var id := str(c["id"])
	var e: Dictionary = _log().get(id + ":" + placement, {})
	e["clicked"] = int(e.get("clicked", 0)) + 1
	_log()[id + ":" + placement] = e
	Save.save()
	Analytics.track("sponsor_clicked", {"id": id, "placement": placement})


static func label() -> String:
	return TranslationServer.translate("Sponsored")
