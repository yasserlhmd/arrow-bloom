extends Node
## Ad plug (Phase A, step A6). Rewarded videos and interstitials go through
## here, so the rules live in one place (balance.json "ads"):
## rewarded first and capped per day; interstitials from level N, every K
## levels, S seconds apart, never after a loss, never with Remove Ads/Plus,
## none at all in school and catalog editions. Personalised ads only with
## consent and a known adult age (Privacy).
##
## Phase A provider is "stub" (a placeholder panel in main). Phase B adds
## AppLovin MAX / AdMob / portal SDKs; they get personalised() as the flag.

var provider := "stub"
var _last_interstitial_ms := -1


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--ads="):
			provider = a.substr(6)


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
	return Entitlements.rewarded_allowed() and rewarded_today() < Balance.i("ads.rewarded_daily_cap", 20)


## Shows a rewarded video; reward runs only when it was watched to the end.
func show_rewarded(main, placement: String, reward: Callable) -> void:
	if not rewarded_available():
		main._toast(main.tr("No more videos today. Come back tomorrow!"))
		return
	Privacy.ask_if_needed(main, func(): _play_rewarded(main, placement, reward))


func _play_rewarded(main, placement: String, reward: Callable) -> void:
	var done := func():
		Save.data["ads_rewarded"] = {"day": _today(), "n": rewarded_today() + 1}
		Save.save()
		Analytics.track("ad_rewarded", {"placement": placement, "personalised": personalised()})
		reward.call()
	match provider:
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
	Privacy.ask_if_needed(main, func():
		Analytics.track("ad_interstitial", {"level": str(level_no), "personalised": personalised()})
		main._stub_ad(false, then))


## Tests reset the spacing clock.
func reset_clock() -> void:
	_last_interstitial_ms = -1
