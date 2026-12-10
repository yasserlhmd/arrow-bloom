extends Node
## Google Play Billing through the official GodotGooglePlayBilling plugin
## (godot-sdk-integrations, class BillingClient), which CI adds to Android
## builds. The class is looked up by name at run time, so the game still loads
## where the plugin is absent (web, desktop, tests).
##
## Play Console product ids = balance.json product ids. One-time products:
## coins_s .. coins_xxl (consumable), starter, remove_ads, pass_season,
## skin_neon. Subscriptions: plus_month, plus_year, each with the base plan id
## in balance.json "play_base_plan" (default "monthly" / "yearly").
##
## Flow: connect -> query product details (local prices) -> purchase ->
## on_purchase_updated -> Store grants -> consume (consumables) or
## acknowledge (everything else). On every connect, owned purchases are
## restored: non-consumables and active subscriptions are granted again,
## and any consumable left unconsumed (app closed mid-purchase) is granted
## once and consumed.

signal ready_changed(ready: bool)
signal _purchase_result(result: Dictionary)

const PURCHASED := 1          # BillingClient.PurchaseState.PURCHASED
const RC_OK := 0              # BillingClient.BillingResponseCode.OK
const RC_USER_CANCELED := 1

var client = null
var connected := false
var prices := {}              # product id -> "SAR 18.99" (Play's local text)
var _details := {}            # product id -> product details dictionary
var _waiting := ""            # product id of the purchase in flight
var _retry := 2.0


static func available() -> bool:
	if OS.get_name() != "Android":
		return false
	return _class_path("BillingClient") != ""


static func _class_path(n: String) -> String:
	for c in ProjectSettings.get_global_class_list():
		if str(c["class"]) == n:
			return str(c["path"])
	return ""


func start() -> void:
	if client != null or not available():
		return
	client = load(_class_path("BillingClient")).new()
	if client is Node:
		add_child(client)
	client.connected.connect(_on_connected)
	client.disconnected.connect(_on_disconnected)
	client.connect_error.connect(func(_code, _msg): _on_disconnected())
	client.query_product_details_response.connect(_on_details)
	client.query_purchases_response.connect(_on_owned)
	client.on_purchase_updated.connect(_on_purchase_updated)
	client.start_connection()


func _on_connected() -> void:
	connected = true
	_retry = 2.0
	ready_changed.emit(true)
	var inapp := PackedStringArray()
	var subs := PackedStringArray()
	for p in Balance.value("products", []):
		if str(p.get("kind", "")) == "subscription":
			subs.append(str(p["id"]))
		else:
			inapp.append(str(p["id"]))
	client.query_product_details(inapp, _enum("ProductType", "INAPP", 0))
	if not subs.is_empty():
		client.query_product_details(subs, _enum("ProductType", "SUBS", 1))
	client.query_purchases(_enum("ProductType", "INAPP", 0))
	client.query_purchases(_enum("ProductType", "SUBS", 1))


func _on_disconnected() -> void:
	connected = false
	ready_changed.emit(false)
	get_tree().create_timer(_retry).timeout.connect(func():
		if not connected and client != null:
			client.start_connection())
	_retry = minf(_retry * 2.0, 120.0)


func _enum(group: String, key: String, fallback: int) -> int:
	var cls = load(_class_path("BillingClient"))
	var consts: Dictionary = cls.get_script_constant_map() if cls else {}
	var e = consts.get(group)
	if e is Dictionary and e.has(key):
		return int(e[key])
	return fallback


func _on_details(r: Dictionary) -> void:
	if int(r.get("response_code", -1)) != RC_OK:
		return
	for d in r.get("product_details", []):
		var id := str(d.get("product_id", d.get("id", "")))
		if id == "":
			continue
		_details[id] = d
		var price := ""
		var one = d.get("one_time_purchase_offer_details", {})
		if one is Dictionary:
			price = str(one.get("formatted_price", ""))
		if price == "":
			for o in d.get("subscription_offer_details", []):
				for ph in o.get("pricing_phases", []):
					price = str(ph.get("formatted_price", ""))
		if price != "":
			prices[id] = price


func price_text(pid: String) -> String:
	return str(prices.get(pid, ""))


## Starts a purchase; returns {"token"} or {"error"} once Play answers.
func purchase(pid: String) -> Dictionary:
	if not connected:
		return {"error": "not_connected"}
	if not _details.has(pid):
		return {"error": "unknown_product"}
	_waiting = pid
	var pr := Balance.product(pid)
	var launched
	if str(pr.get("kind", "")) == "subscription":
		var plan := str(pr.get("play_base_plan", "yearly" if pid.ends_with("year") else "monthly"))
		launched = client.purchase_subscription(pid, plan)
	else:
		launched = client.purchase(pid)
	if launched is Dictionary and int(launched.get("response_code", RC_OK)) != RC_OK:
		_waiting = ""
		return {"error": "launch_%d" % int(launched.get("response_code", -1))}
	var r: Dictionary = await _purchase_result
	_waiting = ""
	return r


func _on_purchase_updated(r: Dictionary) -> void:
	var code := int(r.get("response_code", -1))
	if code != RC_OK:
		if _waiting != "":
			_purchase_result.emit({"error": "cancelled" if code == RC_USER_CANCELED else "code_%d" % code})
		return
	for p in r.get("purchases", []):
		if int(p.get("purchase_state", 0)) != PURCHASED:
			continue   # pending (cash, bank): granted when it turns PURCHASED
		var ids: Array = Array(p.get("product_ids", []))
		var token := str(p.get("purchase_token", ""))
		if _waiting != "" and _waiting in ids:
			_purchase_result.emit({"token": token, "purchase": p})
		else:
			_grant_owned(p)   # finished after a restart, or bought elsewhere


## The Store calls this after it granted the items.
func finish(pid: String, token: String) -> void:
	if client == null or token == "":
		return
	if str(Balance.product(pid).get("kind", "")) == "consumable":
		client.consume_purchase(token)
	else:
		client.acknowledge_purchase(token)


func _on_owned(r: Dictionary) -> void:
	if int(r.get("response_code", -1)) != RC_OK:
		return
	for p in r.get("purchases", []):
		if int(p.get("purchase_state", 0)) == PURCHASED:
			_grant_owned(p)


## Restores one owned purchase (see the header).
func _grant_owned(p: Dictionary) -> void:
	var token := str(p.get("purchase_token", ""))
	var done: Array = Save.data.get("play_tokens", [])
	for pid in Array(p.get("product_ids", [])):
		pid = str(pid)
		var pr := Balance.product(pid)
		if pr.is_empty():
			continue
		var kind := str(pr.get("kind", ""))
		if kind == "subscription":
			# Play lists a subscription only while it is active, so keep a short
			# rolling grant topped up; it lapses a few days after it ends.
			if Entitlements.left("plus") < 2 * 86400 and not (Entitlements._own("plus") and Entitlements.left("plus") == 0):
				Entitlements.grant("plus", 3, "play")
			if not bool(p.get("is_acknowledged", true)):
				client.acknowledge_purchase(token)
			continue
		if token in done:
			if not bool(p.get("is_acknowledged", true)):
				finish(pid, token)
			continue
		if kind == "consumable" or not pid in Save.data.get("bought", []):
			Store.apply(pid, "store")   # counts as bought, like the first time
		done.append(token)
		Save.data["play_tokens"] = done
		Save.save()
		finish(pid, token)

