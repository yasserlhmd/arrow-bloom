extends Node
## Store plug (Phase A, step A6): buy -> verify -> grant.
##
## Providers: "play" (Google Play Billing, play_billing.gd) on Android builds
## that carry the plugin; "stub" (test tokens, no money) in debug builds and
## tests; "none" elsewhere, where buying says where purchases are available.
## Apple, web (Stripe) and carrier billing slot in the same way. Grants come
## only from balance.json, and they go through Entitlements for anything
## that is not coins or hints.

signal purchased(pid: String, coins: int)

var provider := "none"
var play: Node = null
var last_error := ""
var _seq := 0


func _ready() -> void:
	if preload("res://scripts/monet/play_billing.gd").available():
		provider = "play"
	elif OS.is_debug_build():
		provider = "stub"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--store="):
			provider = a.substr(8)
	if provider == "play":
		play = preload("res://scripts/monet/play_billing.gd").new()
		play.name = "PlayBilling"
		add_child(play)
		play.start.call_deferred()


## Play's local price ("SAR 18.99") when known, "" otherwise.
func local_price(pid: String) -> String:
	return play.price_text(pid) if play else ""


func can_buy() -> bool:
	return Entitlements.can_buy()


## Starts a purchase. done(ok: bool, coins: int) runs after the grant.
## Children answer a parent check first (main shows it).
func buy(pid: String, done: Callable) -> void:
	if not can_buy() or Balance.product(pid).is_empty():
		done.call(false, 0)
		return
	var r: Dictionary = await _purchase(pid)
	if r.has("error"):
		last_error = str(r["error"])
		Analytics.track("purchase_failed", {"item": pid, "error": last_error})
		done.call(false, 0)
		return
	last_error = ""
	if not await verify(pid, str(r["token"])):
		Analytics.track("purchase_failed", {"item": pid, "error": "verify"})
		done.call(false, 0)
		return
	var coins := apply(pid, "store")
	if provider == "play":
		var t: Array = Save.data.get("play_tokens", [])
		t.append(str(r["token"]))
		Save.data["play_tokens"] = t
		Save.save()
		play.finish(pid, str(r["token"]))
	Analytics.track("purchase", {"item": pid, "usd": Balance.price_usd(pid), "provider": provider})
	purchased.emit(pid, coins)
	done.call(true, coins)


func _purchase(pid: String) -> Dictionary:
	match provider:
		"stub":
			_seq += 1
			return {"token": "test:%s:%d" % [pid, _seq]}
		"play":
			return await play.purchase(pid)
	return {"error": "no_store"}


## Receipt check. With the server on, the server checks it (iap.lua) so a
## tampered client can't grant itself. Offline, only test tokens pass.
func verify(pid: String, token: String) -> bool:
	if Backend.enabled():
		var r = await Backend.call_rpc("verify_receipt", {"product": pid, "token": token, "provider": provider})
		return r is Dictionary and r.get("ok", false)
	if provider == "play":
		return token != ""   # Play signed it; the server re-checks once it is on
	return provider == "stub" and token.begins_with("test:%s:" % pid)


## Applies a product's grants. Returns the coins added. Used by the store,
## redeem codes and tests; the first consumable purchase doubles coins.
func apply(pid: String, source := "store") -> int:
	var pr := Balance.product(pid)
	if pr.is_empty():
		return 0
	var g: Dictionary = pr.get("grants", {})
	var bought: Array = Save.data.get("bought", [])
	var coins := int(g.get("coins", 0))
	if source == "store" and bought.is_empty() and pr.get("kind", "") == "consumable":
		coins = int(round(coins * Balance.f("first_purchase_bonus", 1.0)))
	Save.next_reason = "purchase"
	if g.has("hints"):
		Save.data["hints"] = Save.hints() + int(g["hints"])
	if g.has("theme"):
		var owned: Array = Save.data.get("owned_themes", [])
		if not str(g["theme"]) in owned:
			owned.append(str(g["theme"]))
		Save.data["owned_themes"] = owned
	if g.has("skin"):
		Entitlements.grant("skin_" + str(g["skin"]), 0, source)
	for key in ["no_ads", "plus", "pass_premium"]:
		if g.get(key, false):
			var days := int(pr.get("period_days", 0))
			if key == "pass_premium":
				days = Balance.i("pass.days", 30)
			Entitlements.grant(key, days, source)
	if source == "store":
		bought.append(pid)
		Save.data["bought"] = bought
	if coins > 0:
		Save.add_coins(coins)
	Save.save()
	return coins
