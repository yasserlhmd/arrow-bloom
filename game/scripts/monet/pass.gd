class_name SeasonPass
extends RefCounted
## Season pass (Phase A, step A6b). A season is a calendar month. Playing
## earns XP (balance.json "pass.xp": level wins, the daily puzzle, events,
## the Academy drill); every xp_per_tier XP opens a tier. Each tier has a free
## reward, and a premium reward for pass holders (pass_premium: the season
## pass product or Bloom Plus). Tiers can't be bought (fairness rule), and
## nothing is random: every reward is shown up front.
## Save.data["pass"] = {season, xp, free: [tiers claimed], prem: [tiers claimed]}


static func season() -> String:
	return Time.get_date_string_from_system().substr(0, 7)


static func days_left() -> int:
	var d := Time.get_date_dict_from_system()
	var dim := [31, 29 if int(d["year"]) % 4 == 0 else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
	return dim[int(d["month"]) - 1] - int(d["day"]) + 1


static func _p() -> Dictionary:
	var p = Save.data.get("pass")
	if not p is Dictionary or str(p.get("season", "")) != season():
		p = {"season": season(), "xp": 0, "free": [], "prem": []}
		Save.data["pass"] = p
	return p


static func xp() -> int:
	return int(_p()["xp"])


static func tiers() -> int:
	return Balance.i("pass.tiers", 40)


static func tier() -> int:
	return mini(tiers(), xp() / maxi(1, Balance.i("pass.xp_per_tier", 100)))


## Adds XP for a source in balance.json "pass.xp" (level_win, daily, event, academy).
static func earn(source: String) -> void:
	var n := Balance.i("pass.xp." + source, 0)
	if n <= 0:
		return
	var before := tier()
	_p()["xp"] = xp() + n
	Save.save()
	if tier() > before:
		Analytics.track("pass_tier", {"tier": tier()})


static func premium() -> bool:
	return Entitlements.has("pass_premium")


## Rewards by tier: every tier pays; every 5th is bigger; set pieces at 10, 20, 30, 40.
static func reward(t: int, prem: bool) -> Dictionary:
	if not prem:
		if t % 10 == 0:
			return {"hints": 2}
		if t % 5 == 0:
			return {"coins": 60}
		return {"coins": 15} if t % 2 == 1 else {}
	match t:
		10: return {"skin": "pearl"}
		20: return {"avatar": "crown"}
		30: return {"coins": 400}
		40: return {"avatar": "starry"}
	if t % 5 == 0:
		return {"hints": 3}
	return {"coins": 30}


static func claimed(t: int, prem: bool) -> bool:
	return t in _p()["prem" if prem else "free"]


static func can_claim(t: int, prem: bool) -> bool:
	return t <= tier() and not claimed(t, prem) and not reward(t, prem).is_empty() and (not prem or premium())


static func claim(t: int, prem: bool) -> Dictionary:
	if not can_claim(t, prem):
		return {}
	var r := reward(t, prem)
	Save.next_key = "pass:%s:%d:%s" % [season(), t, "p" if prem else "f"]
	Save.next_reason = "pass"
	if r.has("coins"):
		Save.add_coins(int(r["coins"]))
	if r.has("hints"):
		Save.data["hints"] = Save.hints() + int(r["hints"])
	if r.has("skin"):
		Skins.unlock(str(r["skin"]), "pass")
	(_p()["prem" if prem else "free"] as Array).append(t)
	Save.save()
	return r


static func claimable() -> int:
	var n := 0
	for t in range(1, tier() + 1):
		if can_claim(t, false):
			n += 1
		if can_claim(t, true):
			n += 1
	return n


static func reward_text(r: Dictionary) -> String:
	var tr := func(s): return TranslationServer.translate(s)
	if r.has("coins"):
		return tr.call("%d coins") % int(r["coins"])
	if r.has("hints"):
		return tr.call("%d hints") % int(r["hints"])
	if r.has("skin"):
		return tr.call("Skin: %s") % tr.call(str(Skins.by_id(str(r["skin"]))["title"]))
	if r.has("avatar"):
		return tr.call("New avatar")
	return ""


# ---------------------------------------------------------------- screen

static func open(main, scroll_to := -1) -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	var per := Balance.i("pass.xp_per_tier", 100)
	var head: Label = main._label(main.tr("Tier %d of %d · %d days left") % [tier(), tiers(), days_left()], 24)
	box.add_child(head)
	var bar := UiKit.ProgressPill.new()
	bar.custom_minimum_size = Vector2(0, 34)
	bar.font = main.ui_theme.default_font
	bar.fill = Color("#8B5CF6")
	var cur := xp() % per if tier() < tiers() else per
	bar.label_override = main.tr("XP %d / %d") % [cur, per]
	bar.set_progress(cur, per)
	box.add_child(bar)
	var how: Label = main._label(main.tr("Clear levels, play the daily puzzle and the Academy's Daily quiz to earn XP. Tiers can't be bought."), 18)
	how.modulate.a = 0.7
	how.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(how)
	if not premium():
		var get_btn: Button = main._button(main.tr("Get the premium track · %s") % Balance.price_text("pass_season"), func():
			main._buy_product("pass_season")
			open.call_deferred(main), 24)
		main._accent_button(get_btn, Color("#8B5CF6"))
		get_btn.disabled = not Store.can_buy()
		box.add_child(get_btn)
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.custom_minimum_size = Vector2(0, minf(560.0, Layout.size.y * 0.45))
	box.add_child(sc)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 6)
	sc.add_child(list)
	for t in range(1, tiers() + 1):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var n: Label = main._label(str(t), 22)
		n.custom_minimum_size.x = 44
		n.modulate.a = 1.0 if t <= tier() else 0.45
		row.add_child(n)
		for prem in [false, true]:
			var pr: bool = prem
			var tt: int = t
			var r := reward(t, pr)
			var txt := reward_text(r) if not r.is_empty() else "·"
			if claimed(t, pr):
				txt = main.tr("Claimed")
			var b: Button = main._button(txt, func():
				var got := claim(tt, pr)
				if not got.is_empty():
					Sfx.play("coin")
					main._toast("+" + reward_text(got))
				open(main), 18)
			b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			b.disabled = not can_claim(t, pr)
			if can_claim(t, pr):
				main._accent_button(b, Color("#8B5CF6") if pr else Color("#E9B10A"))
			elif pr and not premium():
				b.modulate.a = 0.55
			row.add_child(b)
		list.add_child(row)
	var cols := HBoxContainer.new()
	var c0: Label = main._label("", 18)
	c0.custom_minimum_size.x = 44
	cols.add_child(c0)
	for name in [main.tr("Free"), main.tr("Premium")]:
		var l: Label = main._label(name, 18)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cols.add_child(l)
	box.add_child(cols)
	box.move_child(cols, box.get_child_count() - 2)
	main._panel(main.tr("Season pass"), "", -1, "", [[main.tr("Done"), func():
		main.overlay.visible = false
		main._refresh_home(), UiKit.CORAL]], box)
	if scroll_to < 0:
		scroll_to = maxi(0, tier() - 2)
	(func(): sc.scroll_vertical = int(scroll_to * 46)).call_deferred()
