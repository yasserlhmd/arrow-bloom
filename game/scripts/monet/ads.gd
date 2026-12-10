extends Node
## Ad plug (Phase A, step A6). Rewarded videos and interstitials go through
## here, so the rules live in one place (balance.json "ads"):
## rewarded first and capped per day; interstitials from level N, every K
## levels, S seconds apart, never after a loss, never with Remove Ads/Plus,
## none at all in school and catalog editions. Personalised ads only with
## consent and a known adult age (Privacy).
##
## Providers: "admob" on Android builds that carry the AdMob plugin
## (admob.gd), "stub" (a placeholder panel in main) in debug builds and tests,
## "none" elsewhere (the web build: no rewarded videos are offered there and no
## interstitials show). Portal SDKs (CrazyGames/Poki) come later as providers.

var provider := "none"
var admob: Node = null
var _last_interstitial_ms := -1


func _ready() -> void:
	if preload("res://scripts/monet/admob.gd").available():
		provider = "admob"
	elif OS.is_debug_build():
		provider = "stub"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--ads="):
			provider = a.substr(6)
	if provider == "admob":
		admob = preload("res://scripts/monet/admob.gd").new()
		admob.name = "AdMob"
		add_child(admob)
		admob.start.call_deferred()


## The age or ad answer changed (Privacy calls this).
func privacy_changed() -> void:
	if admob:
		admob.apply_privacy()


func personalised() -> bool:
	return Privacy.personalised_ads()


func _today() -> String:
	return Time.get_date_string_from_system()


func rewarded_today() -> int:
	var r = Save.data.get("ads_rewarded")
	if r is Dictionary and str(r.get("day", "")) == _today():
		return int(r.get("n", 0))
	return 0


func rewarded_available() -> bool:
	if provider == "none":
		return false
	return Entitlements.rewarded_allowed() and rewarded_today() < Balance.i("ads.rewarded_daily_cap", 20)


## Shows a rewarded video; reward runs only when it was watched to the end.
func show_rewarded(main, placement: String, reward: Callable) -> void:
	if provider == "none":
		main._toast(main.tr("Videos work in the Android app for now."))
		return
	if not rewarded_available():
		main._toast(main.tr("No more videos today. Come back tomorrow!"))
		return
	_play_rewarded(main, placement, reward)   # never asks for an age (Settings only)


func _play_rewarded(main, placement: String, reward: Callable) -> void:
	var done := func():
		Save.data["ads_rewarded"] = {"day": _today(), "n": rewarded_today() + 1}
		Save.save()
		Analytics.track("ad_rewarded", {"placement": placement, "personalised": personalised()})
		reward.call()
	match provider:
		"admob":
			admob.show_rewarded(func(earned: bool):
				if earned:
					done.call()
				else:
					main._toast(main.tr("No video is ready right now. Try again in a minute.")))
		"none":
			main._toast(main.tr("No video is ready right now. Try again in a minute."))
		_:
			main._stub_ad(true, done)


## True when a short ad should show before `next_level`.
func interstitial_due(level_no: int, mode: String, lost := false) -> bool:
	if not Entitlements.interstitials_allowed() or Entitlements.has("no_ads_at_all") or mode != "level":
		return false
	if lost and not Balance.value("ads.interstitial_after_loss", false):
		return false
	var first := Balance.i("ads.interstitial_first_level", 15)
	var every := maxi(1, Balance.i("ads.interstitial_every_levels", 3))
	if level_no < first or level_no % every != 0:
		return false
	var gap_ms := Balance.i("ads.interstitial_min_seconds", 180) * 1000
	return _last_interstitial_ms < 0 or Time.get_ticks_msec() - _last_interstitial_ms >= gap_ms


func show_interstitial(main, level_no: int, then: Callable) -> void:
	_last_interstitial_ms = Time.get_ticks_msec()
	Analytics.track("ad_interstitial", {"level": str(level_no), "personalised": personalised()})
	match provider:
		"admob":
			admob.show_interstitial(then)
		"none":
			then.call()
		_:
			main._stub_ad(false, then)


## Tests reset the spacing clock.
func reset_clock() -> void:
	_last_interstitial_ms = -1
