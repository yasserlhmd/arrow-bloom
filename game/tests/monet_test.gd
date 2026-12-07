extends Node
## A6 / A6i checks, run from the smoke test: entitlements, editions, store
## plug, ad caps, soft age rules, delete my data, funny names and avatars.


func check(ok: bool, what: String) -> int:
	if not ok:
		print("MONET FAIL ", what)
	return 0 if ok else 1


func run(main) -> int:
	var f := 0
	var saved: Dictionary = Save.data.duplicate(true)
	var ed := Entitlements.edition
	# Entitlements: timed grants stack, forever wins, plus implies no_ads.
	Save.data.erase("ent")
	f += check(not Entitlements.has("plus"), "no plus at start")
	Entitlements.grant("plus", 30, "test")
	f += check(Entitlements.has("plus") and Entitlements.has("no_ads") and Entitlements.has("pass_premium"), "plus includes no ads and pass")
	var l1 := Entitlements.left("plus")
	Entitlements.grant("plus", 30, "test")
	f += check(Entitlements.left("plus") > l1 + 29 * 86400, "timed grants stack")
	var m := Entitlements.merge({"x": {"until": 100}}, {"x": {"until": 0}})
	f += check(int(m["x"]["until"]) == 0, "merge: forever beats timed")
	m = Entitlements.merge({"x": {"until": 100}}, {"x": {"until": 200}})
	f += check(int(m["x"]["until"]) == 200, "merge: later end wins")
	Save.data.erase("ent")
	# Editions.
	Entitlements.edition = "school"
	f += check(not Entitlements.interstitials_allowed() and not Entitlements.rewarded_allowed() and not Store.can_buy(), "school: no ads, no store")
	f += check(not Ads.interstitial_due(15, "level"), "school: no short ads")
	Entitlements.edition = "catalog"
	f += check(Entitlements.has("all_content") and not Entitlements.offers_allowed(), "catalog: everything, no offers")
	Entitlements.edition = "store"
	# Store plug: a test purchase grants through Entitlements.
	Save.data["bought"] = []
	main._buy_product("remove_ads")
	f += check(Entitlements.has("no_ads"), "Remove ads grants no_ads")
	var v1: bool = await Store.verify("coins_s", "test:coins_s:1")
	var v2: bool = await Store.verify("coins_s", "forged")
	f += check(v1 and not v2, "offline verify accepts only test tokens")
	main._buy_product("pass_season")
	f += check(Entitlements.has("pass_premium") and Entitlements.left("pass_premium") > 29 * 86400, "pass lasts 30 days")
	# Rewarded ads: daily cap.
	Save.data["ads_rewarded"] = {"day": Time.get_date_string_from_system(), "n": Balance.i("ads.rewarded_daily_cap", 20)}
	f += check(not Ads.rewarded_available(), "rewarded ads stop at the daily cap")
	Save.data.erase("ads_rewarded")
	f += check(Ads.rewarded_available(), "rewarded ads available")
	# Privacy: unknown age is child-safe; no age question at start.
	Save.data.erase("privacy")
	f += check(not Privacy.asked() and not Privacy.personalised_ads() and not Entitlements.offers_allowed(), "unknown age: nothing personalised, no offers")
	var y := int(Time.get_date_dict_from_system()["year"])
	Privacy.set_answer(y - 9, 1, true)
	f += check(Privacy.is_child() and not Privacy.personalised_ads() and not Entitlements.offers_allowed(), "child: no personalised ads, no offers")
	Privacy.set_answer(y - 30, 1, true)
	f += check(Privacy.adult_known() and Privacy.personalised_ads() and Entitlements.offers_allowed(), "adult with consent")
	Save.data["privacy"]["analytics"] = false
	var n0 := Analytics.events.size()
	Analytics.track("monet_probe", {})
	f += check(Analytics.events.size() == n0, "statistics off records nothing")
	Save.data["privacy"]["analytics"] = true
	# Skip waits a few days.
	Save.data["privacy"] = {"skipped_t": int(Time.get_unix_time_from_system())}
	var called := [false]
	Privacy.ask_if_needed(main, func(): called[0] = true)
	f += check(called[0] and not main.overlay.visible, "a skipped age question waits")
	# Profile: funny automatic name in English and Arabic, avatars.
	Save.data.erase("profile")
	Save.data.erase("mp_name")
	var nm := Profile.display_name()
	f += check(nm.length() > 3 and not Profile.has_custom(), "automatic name: %s" % nm)
	f += check(Online.my_name() == nm, "multiplayer uses the profile name")
	var old_loc := TranslationServer.get_locale()
	I18n.set_lang("ar")
	var ar := Profile.display_name()
	I18n.set_lang(old_loc.substr(0, 2))
	f += check(ar != nm and ar.length() > 3, "Arabic name: %s" % ar)
	Profile.set_custom_name("  Bob the Great Big Arrow  ")
	f += check(Profile.display_name().length() == 14 and Profile.display_name().begins_with("Bob the Great") and Online.my_name() == Profile.display_name(), "custom name, max 14: [%s] [%s]" % [Profile.display_name(), Online.my_name()])
	Profile.reroll()
	f += check(not Profile.has_custom(), "new silly name")
	var free := 0
	for a in Profile.AVATARS:
		if Profile.unlocked(a):
			free += 1
	f += check(free >= 8, "8 free avatars")
	Save.data.erase("ent")
	var crown: Dictionary = Profile.AVATARS[15]
	f += check(not Profile.unlocked(crown), "pass avatar locked")
	Entitlements.grant("pass_premium", 30)
	f += check(Profile.unlocked(crown), "pass avatar unlocks with the pass")
	f += check(not Profile._p().get("social_asked", false), "name not asked before a social moment")
	Profile.social_moment(main, func(): pass)
	f += check(main.overlay.visible and Profile._p()["social_asked"], "name asked at the first social moment")
	main.overlay.visible = false
	# Delete my data wipes profile, privacy and grants.
	Profile.set_custom_name("Bob")
	Privacy.delete_all(main)
	f += check(not Privacy.asked() and not Entitlements.has("pass_premium") and not Profile.has_custom(), "delete my data")
	main.overlay.visible = false
	Entitlements.edition = ed
	Save.data = saved
	Save.save()
	print("MONET failures=", f)
	return f
