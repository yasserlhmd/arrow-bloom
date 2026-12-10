extends Node
## Google AdMob through the Poing Studios Godot plugin (addons/admob), which
## CI adds to Android builds. The plugin's classes are looked up by name at
## run time, so this script (and the whole game) still loads on the web, on
## desktop and in tests, where the plugin is not there.
##
## Unit ids come from balance.json "ads.admob" ({"rewarded", "interstitial"});
## they start as Google's public test ids, so a build without real ids only
## ever shows test ads. The App ID goes into the manifest at export (CI sets
## it from the ADMOB_APP_ID repo variable, Google's test App ID otherwise).
##
## Privacy (Privacy autoload): children and unknown ages get child-directed,
## G-rated, non-personalised requests; adults who said yes get personalised.

signal rewarded_ready_changed(ready: bool)

const TEST_REWARDED := "ca-app-pub-3940256099942544/5224354917"
const TEST_INTERSTITIAL := "ca-app-pub-3940256099942544/1033173712"
const RETRY_SECONDS := [5.0, 15.0, 30.0, 60.0, 120.0]

var _classes := {}
var _started := false
var _rewarded = null          # RewardedAd
var _interstitial = null      # InterstitialAd
var _loading_rewarded := false
var _loading_interstitial := false
var _fails_rewarded := 0
var _fails_interstitial := 0
var _callback = null          # FullScreenContentCallback (kept alive)


## True when the plugin is in this build.
static func available() -> bool:
	if OS.get_name() != "Android":
		return false
	for c in ProjectSettings.get_global_class_list():
		if str(c["class"]) == "MobileAds":
			return true
	return false


func _cls(n: String):
	if _classes.has(n):
		return _classes[n]
	for c in ProjectSettings.get_global_class_list():
		if str(c["class"]) == n:
			_classes[n] = load(str(c["path"]))
			return _classes[n]
	_classes[n] = null
	return null


func unit(kind: String) -> String:
	var ids = Balance.value("ads.admob", {})
	var id := str(ids.get(kind, "")) if ids is Dictionary else ""
	if id == "":
		id = TEST_REWARDED if kind == "rewarded" else TEST_INTERSTITIAL
	return id


func start() -> void:
	if _started or not available():
		return
	_started = true
	var mobile_ads = _cls("MobileAds")
	if mobile_ads == null:
		return
	apply_privacy()
	mobile_ads.initialize()
	load_rewarded()
	load_interstitial()


## Child-directed / content rating / under-age tags from the Privacy answers.
## Called on start and whenever the age or ad answer changes.
func apply_privacy() -> void:
	var rc_cls = _cls("RequestConfiguration")
	var mobile_ads = _cls("MobileAds")
	if rc_cls == null or mobile_ads == null:
		return
	var rc = rc_cls.new()
	var adult := Privacy.adult_known()
	if Privacy.is_child():
		rc.tag_for_child_directed_treatment = rc_cls.TagForChildDirectedTreatment.TRUE
		rc.tag_for_under_age_of_consent = rc_cls.TagForUnderAgeOfConsent.TRUE
	elif adult:
		rc.tag_for_child_directed_treatment = rc_cls.TagForChildDirectedTreatment.FALSE
		rc.tag_for_under_age_of_consent = rc_cls.TagForUnderAgeOfConsent.FALSE
	else:
		rc.tag_for_child_directed_treatment = rc_cls.TagForChildDirectedTreatment.UNSPECIFIED
		rc.tag_for_under_age_of_consent = rc_cls.TagForUnderAgeOfConsent.UNSPECIFIED
	rc.max_ad_content_rating = rc_cls.MAX_AD_CONTENT_RATING_PG if adult else rc_cls.MAX_AD_CONTENT_RATING_G
	mobile_ads.set_request_configuration(rc)


func _request():
	var req = _cls("AdRequest").new()
	if not Privacy.personalised_ads():
		req.extras = {"npa": "1"}   # non-personalised ads
	return req


func rewarded_ready() -> bool:
	return _rewarded != null


func load_rewarded() -> void:
	if not _started or _rewarded != null or _loading_rewarded:
		return
	_loading_rewarded = true
	var cb = _cls("RewardedAdLoadCallback").new()
	cb.on_ad_loaded = func(ad):
		_loading_rewarded = false
		_fails_rewarded = 0
		_rewarded = ad
		rewarded_ready_changed.emit(true)
	cb.on_ad_failed_to_load = func(_err):
		_loading_rewarded = false
		_retry("rewarded")
	_cls("RewardedAdLoader").new().load(unit("rewarded"), _request(), cb)


func load_interstitial() -> void:
	if not _started or _interstitial != null or _loading_interstitial:
		return
	_loading_interstitial = true
	var cb = _cls("InterstitialAdLoadCallback").new()
	cb.on_ad_loaded = func(ad):
		_loading_interstitial = false
		_fails_interstitial = 0
		_interstitial = ad
	cb.on_ad_failed_to_load = func(_err):
		_loading_interstitial = false
		_retry("interstitial")
	_cls("InterstitialAdLoader").new().load(unit("interstitial"), _request(), cb)


func _retry(kind: String) -> void:
	var n := _fails_rewarded if kind == "rewarded" else _fails_interstitial
	var wait: float = RETRY_SECONDS[mini(n, RETRY_SECONDS.size() - 1)]
	if kind == "rewarded":
		_fails_rewarded += 1
	else:
		_fails_interstitial += 1
	get_tree().create_timer(wait).timeout.connect(func():
		if kind == "rewarded":
			load_rewarded()
		else:
			load_interstitial())


## Shows the rewarded video. done(earned: bool) runs after it closes.
func show_rewarded(done: Callable) -> void:
	if _rewarded == null:
		load_rewarded()
		done.call(false)
		return
	var ad = _rewarded
	_rewarded = null
	rewarded_ready_changed.emit(false)
	var earned := [false]
	var closed := [false]
	var finish := func(ok: bool):
		if closed[0]:
			return
		closed[0] = true
		ad.destroy()
		load_rewarded()
		# The SDK calls back off the main loop; hand over on the next frame.
		(func(): done.call(ok)).call_deferred()
	_callback = _cls("FullScreenContentCallback").new()
	_callback.on_ad_dismissed_full_screen_content = func(): finish.call(earned[0])
	_callback.on_ad_failed_to_show_full_screen_content = func(_e): finish.call(false)
	ad.full_screen_content_callback = _callback
	var listener = _cls("OnUserEarnedRewardListener").new()
	listener.on_user_earned_reward = func(_item): earned[0] = true
	ad.show(listener)


## Shows an interstitial if one is ready; then() always runs.
func show_interstitial(then: Callable) -> void:
	if _interstitial == null:
		load_interstitial()
		then.call()
		return
	var ad = _interstitial
	_interstitial = null
	var closed := [false]
	var finish := func():
		if closed[0]:
			return
		closed[0] = true
		ad.destroy()
		load_interstitial()
		then.call_deferred()
	_callback = _cls("FullScreenContentCallback").new()
	_callback.on_ad_dismissed_full_screen_content = func(): finish.call()
	_callback.on_ad_failed_to_show_full_screen_content = func(_e): finish.call()
	ad.full_screen_content_callback = _callback
	ad.show()
