class_name Offers
extends RefCounted
## Smart offers (Phase A, step A6c). At most one a day, on the home screen
## only (never inside a level), never for children or unknown age, never in
## school/catalog/portal editions (Entitlements.offers_allowed). Every offer
## is a fixed, shown-up-front deal; nothing random. Cooldowns per trigger
## come from balance.json "offers.triggers".
##   stuck       lost 3 levels in a row -> 5 hints for coins, cheaper than the shop
##   milestone   streak 7/30/100 -> streak pack (freeze + hints) for coins
##   comeback    back after 7+ days -> a free gift in the Inbox + welcome pack
##   birthday    birth month -> a free gift in the Inbox (no purchase asked)
##   season_end  3 days left and no premium pass -> pass reminder
## Save.data["offers"] = {day, last: {trigger: unix}}

const DEALS := {
	"stuck": {"title": "Stuck? Here's a hand", "body": "5 hints for %d coins, a third off the shop price. Today only.", "coins": 200, "grants": {"hints": 5}},
	"milestone": {"title": "Streak pack", "body": "Keep your streak safe: 1 streak freeze and 3 hints for %d coins.", "coins": 250, "grants": {"freezes": 1, "hints": 3}},
	"comeback": {"title": "Welcome back!", "body": "We missed you. A gift of 100 coins is waiting in your Inbox.", "gift": {"coins": 100}},
	"birthday": {"title": "Happy birthday month!", "body": "A birthday gift of 200 coins is waiting in your Inbox.", "gift": {"coins": 200}},
	"season_end": {"title": "The season ends soon", "body": "%d days left. The premium track opens every premium reward you've already earned."},
}


static func _p() -> Dictionary:
	var p = Save.data.get("offers")
	if not p is Dictionary:
		p = {"day": "", "last": {}}
		Save.data["offers"] = p
	return p


static func _now() -> int:
	return int(Time.get_unix_time_from_system())


static func _cool(trigger: String) -> bool:
	var h := Balance.i("offers.triggers.%s.cooldown_hours" % trigger, 24)
	return _now() - int(_p()["last"].get(trigger, 0)) >= h * 3600


static func _days_between(a: String, b: String) -> int:
	if a == "" or b == "":
		return 0
	var ta := Time.get_unix_time_from_datetime_string(a + "T00:00:00")
	var tb := Time.get_unix_time_from_datetime_string(b + "T00:00:00")
	return int((tb - ta) / 86400)


## Which offer fits now, or "".
static func due() -> String:
	if not Entitlements.offers_allowed():
		return ""
	if str(_p()["day"]) == Time.get_date_string_from_system():
		return ""   # one a day
	if Privacy.birthday_month() and _cool("birthday"):
		return "birthday"
	var away := _days_between(str(Save.data.get("prev_day", "")), Time.get_date_string_from_system())
	if away >= Balance.i("offers.triggers.comeback.days_away", 7) and _cool("comeback"):
		return "comeback"
	if int(Save.data.get("fail_streak", 0)) >= Balance.i("offers.triggers.stuck.fails", 3) and _cool("stuck"):
		return "stuck"
	var streak := int(Save.data.get("streak", 0))
	if streak in Balance.list("offers.triggers.milestone.streaks") and _cool("milestone"):
		return "milestone"
	if SeasonPass.days_left() <= Balance.i("offers.triggers.season_end.days_left", 3) and not SeasonPass.premium() and SeasonPass.tier() >= 3 and _cool("season_end"):
		return "season_end"
	return ""


static func _mark(trigger: String) -> void:
	_p()["day"] = Time.get_date_string_from_system()
	_p()["last"][trigger] = _now()
	Save.save()
	Analytics.track("offer_shown", {"trigger": trigger})


## Shows the due offer, if any. Returns true when one showed.
static func maybe_show(main) -> bool:
	var t := due()
	if t == "":
		return false
	_mark(t)
	var d: Dictionary = DEALS[t]
	var title: String = main.tr(d["title"])
	if d.has("gift"):
		Inbox.add("gifts", "offer:%s:%s" % [t, Time.get_date_string_from_system()], d["title"], "", d["gift"])
		main._panel(title, main.tr(d["body"]), -1, "", [
			[main.tr("Open Inbox"), func(): Inbox.open(main, "gifts"), UiKit.CORAL],
			[main.tr("Later"), func():
				main.overlay.visible = false
				main._refresh_inbox_button(), null]])
		return true
	if t == "season_end":
		main._panel(title, main.tr(d["body"]) % SeasonPass.days_left(), -1, "", [
			[main.tr("See the pass"), func(): SeasonPass.open(main), Color("#8B5CF6")],
			[main.tr("Not now"), func(): main.overlay.visible = false, null]])
		return true
	var price := int(d["coins"])
	main._panel(title, main.tr(d["body"]) % price, -1, "", [
		[main.tr("Buy for %d coins") % price, func():
			if not Save.spend(price):
				main._toast(main.tr("Not enough coins"))
				return
			var g: Dictionary = d["grants"]
			if g.has("hints"):
				Save.data["hints"] = Save.hints() + int(g["hints"])
			if g.has("freezes"):
				Save.data["freezes"] = mini(Save.max_freezes(), Save.freezes() + int(g["freezes"]))
			Save.save()
			Analytics.track("offer_bought", {"trigger": t})
			Sfx.play("coin")
			main.overlay.visible = false
			main._refresh_home(), Color("#E9B10A")],
		[main.tr("No, thanks"), func(): main.overlay.visible = false, null]])
	return true


static func _i18n_keys() -> Array:
	var out := []
	for k in DEALS:
		out.append(TranslationServer.translate(DEALS[k]["title"]))
		out.append(TranslationServer.translate(DEALS[k]["body"]))
	return out
