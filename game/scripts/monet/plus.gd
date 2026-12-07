class_name Plus
extends RefCounted
## Bloom Plus (Phase A, step A6b): a subscription (plus_month, plus_year in
## balance.json) with a one-time 7-day free trial. Plus = no ads between
## levels, the season pass premium track, and a daily Inbox gift of coins and
## a hint ("plus" block in balance.json). Real billing is Phase B (B3); the
## stub store grants it now.


static func active() -> bool:
	return Entitlements.has("plus")


static func trial_used() -> bool:
	return Save.data.get("plus_trial", false)


static func start_trial() -> bool:
	if trial_used() or active() or not Store.can_buy():
		return false
	Save.data["plus_trial"] = true
	var days := int(Balance.product("plus_month").get("trial_days", 7))
	Entitlements.grant("plus", days, "trial")
	Analytics.track("plus_trial", {})
	return true


## Puts today's Plus gift in the Inbox (called from Inbox.refresh).
static func daily_gift() -> void:
	if not active():
		return
	var day := Time.get_date_string_from_system()
	Inbox.add("gifts", "plus:" + day, "Your Bloom Plus gift", "Thanks for supporting Arrow Bloom.",
		{"coins": Balance.i("plus.daily_coins", 50), "hints": Balance.i("plus.daily_hints", 1)})


static func open(main) -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	for line in [main.tr("No ads between levels"), main.tr("The season pass premium track"),
			main.tr("%d coins and %d hint every day in your Inbox") % [Balance.i("plus.daily_coins", 50), Balance.i("plus.daily_hints", 1)],
			main.tr("Cancel any time")]:
		var l: Label = main._label("•  " + line, 24)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		box.add_child(l)
	var buttons := []
	if active():
		var left := Entitlements.left("plus")
		box.add_child(main._label(main.tr("Plus is on") + ("" if left == 0 else " · " + main.tr("%d days left") % ceili(left / 86400.0)), 24))
	elif Store.can_buy():
		if not trial_used():
			buttons.append([main.tr("Try 7 days free"), func():
				start_trial()
				main._toast(main.tr("Bloom Plus is on. Enjoy!"))
				Inbox.refresh(main)
				open(main), Color("#8B5CF6")])
		buttons.append([main.tr("Monthly · %s") % Balance.price_text("plus_month"), func():
			main._buy_product("plus_month")
			open.call_deferred(main), Color("#8B5CF6")])
		buttons.append([main.tr("Yearly · %s") % Balance.price_text("plus_year"), func():
			main._buy_product("plus_year")
			open.call_deferred(main), null])
	buttons.append([main.tr("Close"), func(): main.overlay.visible = false, null])
	main._panel(main.tr("Bloom Plus"), "", -1, "", buttons, box)
