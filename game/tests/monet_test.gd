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
	# The game never asks for an age by itself (Yaser 2026-12-08): ads show
	# straight away, no birth month/year picker, and age stays unknown.
	Save.data.erase("privacy")
	main.overlay.visible = false
	Ads.reset_clock()
	var called := [false]
	Ads.show_interstitial(main, 30, func(): called[0] = true)
	await get_tree().process_frame
	f += check(not _has_picker(main.overlay) and not Privacy.asked(), "short ad after level 30 never asks for an age")
	_press(main.overlay, main.tr("Continue"))
	f += check(called[0] and not main.overlay.visible, "short ad continues to the next level")
	Ads.show_rewarded(main, "probe", func(): pass)
	await get_tree().process_frame
	f += check(not _has_picker(main.overlay) and not Privacy.asked(), "rewarded video never asks for an age")
	main.overlay.visible = false
	# Settings is the only place to set it, and it can be cleared again.
	Privacy.open_age_gate(main, func(): pass)
	await get_tree().process_frame
	f += check(_has_picker(main.overlay), "Settings opens the optional birth month/year picker")
	main.overlay.visible = false
	Privacy.set_answer(y - 30, 3, false)
	f += check(Privacy.adult_known() and Privacy.birth_text(main) != "", "birth month/year saved: %s" % Privacy.birth_text(main))
	Privacy.clear_age()
	f += check(not Privacy.asked() and not Privacy.personalised_ads() and not Entitlements.offers_allowed() and Privacy.birth_text(main) == "", "cleared: back to child-safe defaults")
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
	# Inbox: gift, news, friends; one labelled sponsor message only for known adults who allow it.
	Save.data["inbox"] = []
	Save.data["gift_day"] = ""
	Save.data.erase("sponsors")
	Sponsors.demo = true
	Save.data["privacy"] = {}
	Inbox.refresh(main)
	f += check(not Inbox.messages("gifts").is_empty() and not Inbox.messages("news").is_empty(), "inbox has the gift and news")
	f += check(Inbox.messages("gifts").filter(func(m): return str(m.get("sponsor", "")) != "").is_empty(), "no sponsor message at unknown age")
	Privacy.set_answer(y - 30, 1, false)
	Inbox.refresh(main)
	var sp := Inbox.messages("gifts").filter(func(m): return str(m.get("sponsor", "")) != "")
	f += check(sp.size() == 1, "one sponsor message for an adult")
	Inbox.refresh(main)
	f += check(Inbox.messages("gifts").filter(func(m): return str(m.get("sponsor", "")) != "").size() == 1, "never two sponsor messages")
	var c0 := Save.coins()
	Inbox.claim(main, sp[0])
	f += check(Save.coins() == c0 + 40, "sponsor message pays its reward")
	Save.data["privacy"]["sponsors"] = false
	f += check(Sponsors.pick("inbox").is_empty() and Sponsors.pick("drop").is_empty(), "sponsors off: nothing picked")
	Save.data["privacy"]["sponsors"] = true
	Entitlements.edition = "school"
	f += check(Sponsors.pick("inbox").is_empty(), "no sponsors in the school edition")
	Entitlements.edition = "store"
	var gm: Dictionary = Inbox.find("gift:" + Time.get_date_string_from_system())
	var c1 := Save.coins()
	Inbox.claim(main, gm)
	f += check(Save.coins() == c1 + main.GIFT_COINS and not main._gift_ready(), "gift claimed from the inbox")
	Inbox.add("friends", "req:x", "%s wants to add you as a friend, so you can invite each other to play.")["args"] = ["Bob"]
	f += check(Inbox.badge("friends") == 1, "friend request badge")
	var targeted := {"id": "t", "placements": ["inbox"], "countries": ["SA"], "reward": {"coins": 5}, "daily_cap": 1}
	Save.data["privacy"]["ads"] = false
	f += check(not Sponsors.eligible(targeted, "inbox", "SA", "ar"), "targeted campaigns need ads consent")
	Save.data["privacy"]["ads"] = true
	f += check(Sponsors.eligible(targeted, "inbox", "SA", "ar") and not Sponsors.eligible(targeted, "inbox", "US", "en"), "country targeting")
	f += check(not Sponsors.eligible({"id": "n", "placements": ["inbox"], "reward": {}}, "inbox"), "a sponsor message always has a reward")
	# Skins: cosmetic only, readable, unlock paths.
	for sk in Skins.SKINS:
		for key in ["light", "dark"]:
			if str(sk[key]) != "":
				f += check(Skins.hue_ok(str(sk[key])), "skin %s %s keeps clear of special-arrow colours" % [sk["id"], key])
	f += check(Skins._contrast(Skins.body_color(Skins.by_id("slate"), Color("#2B2D42"), Color("#F5F1EA"), false), Color("#F5F1EA")) >= 3.0, "skin contrast on light board")
	f += check(Skins._contrast(Skins.body_color({"light": "#F5F1EA"}, Color("#2B2D42"), Color("#F5F1EA"), false), Color("#F5F1EA")) >= 3.0, "a pale skin is pulled to readable")
	Palette.colorblind = true
	f += check(Skins.body_color(Skins.by_id("teal"), Color("#2B2D42"), Color("#F5F1EA"), false) == Color("#2B2D42"), "colour-blind: skins keep the ink body")
	Palette.colorblind = false
	Save.data.erase("skins")
	Save.data.erase("ent")
	f += check(Skins.current()["id"] == "classic" and Skins.owned(Skins.by_id("slate")) and not Skins.owned(Skins.by_id("lime")), "starter skins")
	Save.data["coins"] = 1000
	f += check(Skins.buy_with_coins(Skins.by_id("lime")) and Skins.owned(Skins.by_id("lime")) and Save.coins() == 600, "buy a skin with coins")
	Skins.add_shards(9)
	f += check(not Skins.owned(Skins.by_id("aurora")), "9 shards not enough")
	Skins.add_shards(1)
	f += check(Skins.owned(Skins.by_id("aurora")), "10 shards unlock Aurora")
	Store.apply("skin_neon", "store")
	f += check(Skins.owned(Skins.by_id("neon")), "Neon skin purchase")
	Skins.set_current("lime")
	main._start_level(30)
	f += check(main.board.skin_on and main.board.skin["id"] == "lime", "board wears the skin")
	var sp_sk: Array = Skins.all().filter(func(x): return x.get("sponsored", false))
	f += check(sp_sk.size() == 1, "sponsor skin offered to an adult")
	if sp_sk.size() == 1:
		f += check(not Skins.owned(sp_sk[0]), "sponsor skin is opt-in")
		Skins.take_sponsor(sp_sk[0])
		f += check(Skins.owned(sp_sk[0]), "sponsor skin taken")
	# Season pass and Bloom Plus.
	Save.data.erase("pass")
	Save.data.erase("ent")
	Save.data.erase("plus_trial")
	for k in 25:
		SeasonPass.earn("level_win")
	f += check(SeasonPass.tier() == 2 and SeasonPass.can_claim(1, false) and not SeasonPass.can_claim(1, true), "pass: tiers from XP, premium locked")
	var cp := Save.coins()
	SeasonPass.claim(1, false)
	f += check(Save.coins() == cp + 15 and not SeasonPass.can_claim(1, false), "pass: claim a free reward once")
	f += check(not SeasonPass.can_claim(3, false), "pass: future tiers locked")
	f += check(Plus.start_trial() and Plus.active() and Entitlements.has("pass_premium") and Entitlements.has("no_ads"), "Plus trial gives Plus")
	f += check(not Plus.start_trial(), "trial only once")
	f += check(SeasonPass.can_claim(1, true), "pass premium track opens with Plus")
	Save.data["inbox"] = []
	Inbox.refresh(main)
	f += check(not Inbox.find("plus:" + Time.get_date_string_from_system()).is_empty(), "Plus daily gift in the Inbox")
	# Smart offers: adults only, one a day, fixed deals.
	Save.data.erase("offers")
	Save.data["fail_streak"] = 3
	Save.data["privacy"] = {}
	f += check(Offers.due() == "", "no offers at unknown age")
	Privacy.set_answer(y - 30, 6 if int(Time.get_date_dict_from_system()["month"]) != 6 else 7, false)
	f += check(Offers.due() == "stuck", "stuck offer after 3 losses (%s)" % Offers.due())
	main.overlay.visible = false
	Offers.maybe_show(main)
	f += check(main.overlay.visible and Offers.due() == "", "offer shows once, then none today")
	main.overlay.visible = false
	Save.data["fail_streak"] = 0
	Sponsors.demo = false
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


func _has_picker(n: Node) -> bool:
	for c in n.get_children():
		if c is OptionButton or _has_picker(c):
			return true
	return false


func _press(n: Node, label: String) -> bool:
	for c in n.get_children():
		if c is Button and (c as Button).text == label:
			(c as Button).pressed.emit()
			return true
		if _press(c, label):
			return true
	return false

