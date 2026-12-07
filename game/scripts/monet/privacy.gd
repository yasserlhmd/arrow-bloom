class_name Privacy
extends RefCounted
## Age gate, consent, privacy settings, parent check and "Delete my data"
## (Phase A, step A6).
##
## Stored in Save.data["privacy"]: {asked, birth_year, birth_month, ads, analytics}.
## Children (under 13 by the age gate) get no personalised ads, no offers, and
## a parent check before any purchase. Until the age gate is answered nothing
## is personalised and no offers or sponsor messages show.
##
## Yaser's rule: never ask on first launch. ask_if_needed() asks softly at the
## first moment that needs it (first ad, first offer, first sponsor message)
## and can be skipped; a skip waits SKIP_DAYS before asking again.

const POLICY_URL := "https://yasserlhmd.github.io/arrow-bloom/privacy.html"
const CHILD_AGE := 13
const SKIP_DAYS := 3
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


## Ask the age once, softly, when a feature first needs it. Calls done either way.
static func ask_if_needed(main, done: Callable) -> void:
	var p := _p()
	var now := int(Time.get_unix_time_from_system())
	if asked() or now - int(p.get("skipped_t", 0)) < SKIP_DAYS * 86400:
		done.call()
		return
	open_age_gate(main, done)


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


static func _i18n_keys(main) -> Array:
	return [main.tr("January"), main.tr("February"), main.tr("March"), main.tr("April"), main.tr("May"), main.tr("June"),
		main.tr("July"), main.tr("August"), main.tr("September"), main.tr("October"), main.tr("November"), main.tr("December")]


# ---------------------------------------------------------------- screens

## Neutral age screen: month and year, no default that means "adult".
static func open_age_gate(main, done: Callable) -> void:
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
	row.add_child(mo)
	row.add_child(yr)
	box.add_child(row)
	main._panel(main.tr("Quick question"), main.tr("When were you born? It keeps ads and offers right for your age. We don't share it."), -1, "", [
		[main.tr("Continue"), func():
			if mo.selected <= 0 or yr.selected <= 0:
				main._toast(main.tr("Pick a month and a year"))
				return
			var year := this_year - (yr.selected - 1)
			set_answer(year, mo.selected, false)
			Analytics.track("age_gate", {"child": is_child()})
			if is_child():
				main.overlay.visible = false
				done.call()
			else:
				open_consent(main, done), UiKit.CORAL],
		[main.tr("Skip"), func():
			_p()["skipped_t"] = int(Time.get_unix_time_from_system())
			Save.save()
			main.overlay.visible = false
			done.call(), null],
	], box)


static func open_consent(main, done: Callable) -> void:
	main._panel(main.tr("Ads that fit you?"), main.tr("Arrow Bloom is free because of ads. With your permission, ad partners can pick ads that fit your interests. You can change this any time in Settings, Privacy."), -1, "", [
		[main.tr("Allow"), func():
			_p()["ads"] = true
			Save.save()
			main.overlay.visible = false
			done.call(), UiKit.CORAL],
		[main.tr("No, thanks"), func():
			_p()["ads"] = false
			Save.save()
			main.overlay.visible = false
			done.call(), null],
	])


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
	if not asked():
		box.add_child(main._button(main.tr("Set your age"), func(): open_age_gate(main, func(): open_settings(main)), 26))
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
