extends Node
## Store plug (Phase A, step A6): buy -> verify -> grant.
##
## The provider is a small object with purchase(pid) -> {"token": ...} or
## {"error": ...}. Phase A ships the "stub" provider, which returns a test
## token. Phase B adds Google Play, Apple, web (Stripe) and carrier billing
## providers; nothing else changes. Grants come only from balance.json, and
## they go through Entitlements for anything that is not coins or hints.

signal purchased(pid: String, coins: int)

var provider := "stub"
var _seq := 0


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--store="):
			provider = a.substr(8)


func can_buy() -> bool:
	return Entitlements.can_buy()


## Starts a purchase. done(ok: bool, coins: int) runs after the grant.
## Children answer a parent check first (main shows it).
func buy(pid: String, done: Callable) -> void:
	if not can_buy() or Balance.product(pid).is_empty():
		done.call(false, 0)
		return
	var r := _purchase(pid)
	if r.has("error"):
		Analytics.track("purchase_failed", {"item": pid, "error": str(r["error"])})
		done.call(false, 0)
		return
	if not await verify(pid, str(r["token"])):
		Analytics.track("purchase_failed", {"item": pid, "error": "verify"})
		done.call(false, 0)
		return
	var coins := apply(pid, "store")
	Analytics.track("purchase", {"item": pid, "usd": Balance.price_usd(pid), "provider": provider})
	purchased.emit(pid, coins)
	done.call(true, coins)


func _purchase(pid: String) -> Dictionary:
	match provider:
		"stub":
			_seq += 1
			return {"token": "test:%s:%d" % [pid, _seq]}
	return {"error": "provider %s not set up" % provider}


## Receipt check. With the server on, the server checks it (iap.lua) so a
## tampered client can't grant itself. Offline, only test tokens pass.
func verify(pid: String, token: String) -> bool:
	if Backend.enabled():
		var r = await Backend.call_rpc("verify_receipt", {"product": pid, "token": token, "provider": provider})
		return r is Dictionary and r.get("ok", false)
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
