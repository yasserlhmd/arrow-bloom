extends Node
## Every number of the economy, read from res://balance.json.
## Prices, rewards, caps, products, country price tiers and the planning model
## live there so tuning never needs a code change. tools/economy_sim.py reads
## the same file and checks it in CI.

const PATH := "res://balance.json"

var data: Dictionary = {}


func _init() -> void:
	load_file(PATH)


func load_file(path: String) -> void:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("balance: cannot open " + path)
		return
	var d = JSON.parse_string(f.get_as_text())
	if d is Dictionary:
		data = d
	else:
		push_error("balance: bad JSON in " + path)


## Value at a dotted path such as "prices.hint", or `fallback` when missing.
func value(path: String, fallback = null):
	var cur = data
	for part in path.split("."):
		if cur is Dictionary and cur.has(part):
			cur = cur[part]
		else:
			return fallback
	return cur


func i(path: String, fallback := 0) -> int:
	return int(value(path, fallback))


func f(path: String, fallback := 0.0) -> float:
	return float(value(path, fallback))


func list(path: String) -> Array:
	var v = value(path, [])
	return v if v is Array else []


func dict(path: String) -> Dictionary:
	var v = value(path, {})
	return v if v is Dictionary else {}


## Streak milestones as {days: [coins, freezes]} with int keys.
func milestones() -> Dictionary:
	var out := {}
	var m := dict("streak_milestones")
	for k in m:
		out[int(k)] = m[k]
	return out


func product(id: String) -> Dictionary:
	for p in list("products"):
		if p.get("id", "") == id:
			return p
	return {}


func shop_item(id: String) -> Dictionary:
	for p in list("shop_items"):
		if p.get("id", "") == id:
			return p
	return {}


# ---------------------------------------------------------------- prices by country

## Two-letter country code from the device locale ("ar_SA" -> "SA"), or "".
static func device_country() -> String:
	var loc := OS.get_locale()
	var parts := loc.replace("-", "_").split("_")
	for k in range(1, parts.size()):
		if parts[k].length() == 2:
			return parts[k].to_upper()
	return ""


func group_of(country: String) -> String:
	var groups := dict("country_groups")
	for g in groups:
		if country in groups[g].get("countries", []):
			return g
	return str(value("default_group", "us"))


## Price in US dollars for a product in a country, from its tier and the
## country group's factor, rounded to the nearest .99 price point. Stores show their own
## local price later; this is the shared table every channel starts from.
func price_usd(product_id: String, country := "") -> float:
	var p := product(product_id)
	if p.is_empty():
		return 0.0
	var base := f("price_tiers_usd." + str(p.get("tier", "T1")))
	var c := country if country != "" else device_country()
	var k := f("country_groups.%s.factor" % group_of(c), 1.0)
	if is_equal_approx(k, 1.0):
		return base
	return maxf(0.49, roundf(base * k + 0.01) - 0.01)


func price_text(product_id: String, country := "") -> String:
	var local := Store.local_price(product_id) if country == "" else ""
	if local != "":
		return local   # the store's own price in the player's currency
	return "$%.2f" % price_usd(product_id, country)
