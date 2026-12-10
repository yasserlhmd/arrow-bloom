extends Node
## Economy checks, run from the smoke test: balance.json loads, prices by
## country follow the tiers, shop items and products grant what they say, and
## short ads follow their rules.


func check(ok: bool, what: String) -> int:
	if not ok:
		print("ECONOMY FAIL ", what)
	return 0 if ok else 1


func run(main) -> int:
	var f := 0
	var saved: Dictionary = Save.data.duplicate(true)
	f += check(Balance.i("prices.hint") > 0 and main.HINT_PRICE == Balance.i("prices.hint"), "hint price from balance.json")
	f += check(Balance.list("shop_items").size() >= 5, "shop items loaded")
	f += check(Balance.group_of("SA") == "gulf" and Balance.group_of("IN") == "low" and Balance.group_of("ZZ") == "us", "country groups")
	f += check(Balance.price_text("coins_m", "US") == "$4.99", "US price of the box of coins")
	f += check(Balance.price_text("coins_m", "SA") == "$5.99", "Gulf price is 1.2x, on a .99 point")
	f += check(Balance.price_usd("coins_m", "IN") < 2.5, "India price is lower")
	f += check(Balance.milestones().has(30) and Balance.list("streak.gift").size() == 7, "streak milestones and gift table loaded")
	f += check(Save.MILESTONES.has(30), "Save reads milestones from balance.json")
	# First coin pack doubles, the second does not.
	Save.data["bought"] = []
	var c0 := Save.coins()
	main._buy_product("coins_s")
	var c1 := Save.coins()
	f += check(c1 - c0 == 1000, "first purchase doubles 500 coins (got %d)" % (c1 - c0))
	main._buy_product("coins_s")
	f += check(Save.coins() - c1 == 500, "second purchase is not doubled")
	# Starter pack grants hints, no ads and its theme.
	Entitlements.revoke("no_ads")
	var h0 := Save.hints()
	main._buy_product("starter")
	f += check(Save.hints() == h0 + 5 and Entitlements.has("no_ads") and "ocean" in Save.data.get("owned_themes", []), "starter pack grants")
	# Coin shop item.
	Save.add_coins(500)
	var h1 := Save.hints()
	main._buy("hint3")
	f += check(Save.hints() == h1 + 3, "3 hints from the shop")
	# Short ads: never with Remove Ads; due on level 15 otherwise.
	main.mode = "level"
	main.level_no = 15
	Ads.reset_clock()
	Entitlements.grant("no_ads")
	f += check(not main._interstitial_due(16), "no short ads with Remove Ads")
	Entitlements.revoke("no_ads")
	f += check(main._interstitial_due(16), "short ad due on level 15")
	f += check(not Ads.interstitial_due(15, "level", true), "no short ad after a loss")
	Ads._last_interstitial_ms = Time.get_ticks_msec()
	f += check(not main._interstitial_due(16), "short ads keep their gap")
	main.level_no = 16
	Ads.reset_clock()
	f += check(not main._interstitial_due(17), "short ads only every 3 levels")
	# Performance bonus: fast + clean + no help is best; slow players still earn.
	var best := Perf.score({"arrows": 20, "seconds": 30, "mistakes": 0, "aids": 0, "combos": 5})
	f += check(best["total"] == 100 and best["coins"] == Balance.i("perf.max_coins"), "best play scores 100 (%s)" % best)
	var slow := Perf.score({"arrows": 20, "seconds": 600, "mistakes": 0, "aids": 0, "combos": 0})
	f += check(slow["speed"] == 0 and slow["coins"] >= Balance.i("perf.max_coins") / 2, "slow but clean still earns half (%s)" % slow)
	var helped := Perf.score({"arrows": 20, "seconds": 30, "mistakes": 2, "aids": 3, "combos": 0})
	f += check(helped["total"] < best["total"] and helped["solo"] == 0, "mistakes and help lower the score")
	var hard := Perf.score({"arrows": 20, "seconds": 80, "mistakes": 0, "aids": 0, "combos": 0, "peak": "hard"})
	var normal := Perf.score({"arrows": 20, "seconds": 80, "mistakes": 0, "aids": 0, "combos": 0})
	f += check(hard["speed"] > normal["speed"], "Hard boards get more par time")
	# Quick shop: at 0 magnets, tapping Magnet opens the shop panel instead of paying.
	main._start_level(30)
	Save.data["magnets"] = 0
	Save.data["coins"] = 1000
	main._use_magnet()
	f += check(main.overlay.visible and Save.coins() == 1000, "magnet at 0 opens the quick shop, no coins taken")
	main.overlay.visible = false
	main.overlay.visible = false
	Save.data = saved
	Save.save()
	print("ECONOMY failures=", f)
	return f
