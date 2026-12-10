class_name Privacy
extends RefCounted
## Age gate, consent, privacy settings, parent check and "Delete my data"
## (Phase A, step A6).
##
## Stored in Save.data["privacy"]: {asked, birth_year, birth_month, ads, analytics}.
## Children (under 13 by birth month/year) get no personalised ads, no offers,
## and a parent check before any purchase. Until a birth month/year is set
## nothing is personalised and no offers or sponsor messages show.
##
## Yaser's rule (2026-12-08): the game NEVER asks for an age by itself, not on
## launch, not in play, not before an ad. It is an optional field the player
## can fill in (or clear) in Settings, Privacy. Unset = child-safe defaults.

const POLICY_URL := "https://yasserlhmd.github.io/arrow-bloom/privacy.html"
const CHILD_AGE := 13
const MONTHS := ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]


static func _p() -> Dictionary:
	var p = Save.data.get("privacy")
	if not p is Dictionary:
		p = {}
		Save.data["privacy"] = p
	return p


static func asked() -> bool:
	return bool(_p().get("asked", false))


static func age() -> int:
	var p := _p()
	if not p.has("birth_year"):
		return -1
	var d := Time.get_date_dict_from_system()
	var a := int(d["year"]) - int(p["birth_year"])
	if int(d["month"]) < int(p.get("birth_month", 1)):
		a -= 1
	return a


## Age known and 13 or over (offers and sponsor messages need this).
static func adult_known() -> bool:
	return asked() and age() >= CHILD_AGE


static func is_child() -> bool:
	var a := age()
	return a >= 0 and a < CHILD_AGE


static func personalised_ads() -> bool:
	return asked() and not is_child() and bool(_p().get("ads", false))


static func sponsors_on() -> bool:
	return bool(_p().get("sponsors", true))


static func analytics_on() -> bool:
	return bool(_p().get("analytics", true))


## True in the player's birth month (for the birthday offer).
static func birthday_month() -> bool:
	var p := _p()
	return p.has("birth_month") and int(p["birth_month"]) == int(Time.get_date_dict_from_system()["month"])


static func set_answer(year: int, month: int, ads: bool) -> void:
	var p := _p()
	p["asked"] = true
	p["birth_year"] = year
	p["birth_month"] = month
	p["ads"] = ads and not is_child()
	Save.save()
	Ads.privacy_changed()


## Forget the birth month/year: back to child-safe defaults.
static func clear_age() -> void:
	var p := _p()
	for k in ["asked", "birth_year", "birth_month", "skipped_t"]:
		p.erase(k)
	p["ads"] = false
	Save.save()
	Ads.privacy_changed()


## "March 1990", or "" when not set.
static func birth_text(main) -> String:
	var p := _p()
	if not asked() or not p.has("birth_year"):
		return ""
	var m := clampi(int(p.get("birth_month", 1)), 1, 12)
	return "%s %d" % [main.tr(MONTHS[m - 1]), int(p["birth_year"])]


static func _i18n_keys(main) -> Array:
	return [main.tr("January"), main.tr("February"), main.tr("March"), main.tr("April"), main.tr("May"), main.tr("June"),
		main.tr("July"), main.tr("August"), main.tr("September"), main.tr("October"), main.tr("November"), main.tr("December")]


# ---------------------------------------------------------------- screens

## Optional birth month/year picker. Opened only by the player from Settings,
## never by the game. No default that means "adult". Calls done after
## Save, Clear or Cancel.
static func open_age_gate(main, done: Callable) -> void:
	var p := _p()
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 12)
	var mo := OptionButton.new()
	mo.add_theme_font_size_override("font_size", 28)
	mo.add_item(main.tr("Month"))
	for m in MONTHS:
		mo.add_item(main.tr(m))
	var yr := OptionButton.new()
	yr.add_theme_font_size_override("font_size", 28)
	yr.add_item(main.tr("Year"))
	var this_year := int(Time.get_date_dict_from_system()["year"])
	for y in range(this_year, this_year - 100, -1):
		yr.add_item(str(y))
	if asked() and p.has("birth_year"):
		mo.selected = clampi(int(p.get("birth_month", 1)), 1, 12)
		yr.selected = clampi(this_year - int(p["birth_year"]) + 1, 1, 100)
	row.add_child(mo)
	row.add_child(yr)
	box.add_child(row)
	var close := func():
		main.overlay.visible = false
		done.call()
	var buttons := [
		[main.tr("Save"), func():
			if mo.selected <= 0 or yr.selected <= 0:
				main._toast(main.tr("Pick a month and a year"))
				return
			var year := this_year - (yr.selected - 1)
			set_answer(year, mo.selected, false)
			Analytics.track("age_set", {"child": is_child()})
			close.call(), UiKit.CORAL],
	]
	if asked():
		buttons.append([main.tr("Clear"), func():
			clear_age()
			close.call(), null])
	buttons.append([main.tr("Cancel"), close, null])
	main._panel(main.tr("Birth month and year"), main.tr("Optional. Leave it empty and the game stays child-safe: no offers and no personalised ads. Kept on this device; we don't share it."), -1, "", buttons, box)


static func open_settings(main) -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	var ads := CheckButton.new()
	ads.text = main.tr("Personalised ads")
	ads.add_theme_font_size_override("font_size", 28)
	ads.focus_mode = Control.FOCUS_NONE
	ads.button_pressed = personalised_ads()
	ads.disabled = is_child() or not asked()
	ads.toggled.connect(func(on: bool):
		_p()["ads"] = on
		Save.save())
	box.add_child(ads)
	var an := CheckButton.new()
	an.text = main.tr("Share play statistics")
	an.add_theme_font_size_override("font_size", 28)
	an.focus_mode = Control.FOCUS_NONE
	an.button_pressed = analytics_on()
	an.toggled.connect(func(on: bool):
		_p()["analytics"] = on
		Save.save())
	box.add_child(an)
	var sp := CheckButton.new()
	sp.text = main.tr("Sponsored messages in the Inbox")
	sp.add_theme_font_size_override("font_size", 28)
	sp.focus_mode = Control.FOCUS_NONE
	sp.button_pressed = sponsors_on()
	sp.toggled.connect(func(on: bool):
		_p()["sponsors"] = on
		Save.save())
	box.add_child(sp)
	box.add_child(main._button(main.tr("Birth month and year"), func(): open_age_gate(main, func(): open_settings(main)), 26))
	box.add_child(main._button(main.tr("Privacy policy"), func(): OS.shell_open(POLICY_URL), 26))
	box.add_child(main._button(main.tr("Delete my data"), func(): confirm_delete(main), 26))
	main._panel(main.tr("Privacy"), "", -1, "", [[main.tr("Done"), func(): main.overlay.visible = false, UiKit.CORAL]], box)


static func confirm_delete(main) -> void:
	main._panel(main.tr("Delete my data?"), main.tr("This deletes your progress, coins, purchases record and statistics on this device, and your cloud save if you have one. It can't be undone."), -1, "", [
		[main.tr("Delete"), func(): delete_all(main), UiKit.CORAL],
		[main.tr("Cancel"), func(): open_settings(main), null],
	])


static func delete_all(main) -> void:
	if Backend.enabled():
		Backend.call_rpc("account_delete", {})
	Analytics.events.clear()
	Analytics.levels.clear()
	Analytics._save()
	Save.reset()
	Save.data["trained"] = false
	Save.data.erase("privacy")
	Save.data.erase("ent")
	Save.data.erase("bought")
	Save.data.erase("profile")
	Save.data.erase("ads_rewarded")
	Save.data.erase("mp_name")
	Save.data.erase("first_day_t")
	Save.save()
	main.overlay.visible = false
	main._toast(main.tr("Your data is deleted"))
	main._show(main.home)


## A simple sum a young child can't answer quickly; shown before purchases
## when the player is a child.
static func parent_gate(main, ok: Callable) -> void:
	var a := randi_range(6, 9)
	var b := randi_range(6, 9)
	var right := a * b
	var opts := [right, right + randi_range(2, 6), right - randi_range(2, 6)]
	opts.shuffle()
	var buttons := []
	for o in opts:
		var v: int = o
		buttons.append([str(v), func():
			main.overlay.visible = false
			if v == right:
				ok.call()
			else:
				main._toast(main.tr("Ask a parent to help")), null])
	main._panel(main.tr("Ask a parent"), main.tr("Grown-ups only: what is %d × %d?") % [a, b], -1, "", buttons)
