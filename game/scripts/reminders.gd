class_name Reminders
extends RefCounted
## Reminders: real notifications behind the three switches in
## Settings > Notifications (notify_daily, notify_streak, notify_events).
##
## Rules (the same on every platform):
## - At most ONE reminder a day, and only between 10:00 and 20:30 local time.
## - Only the next 3 days are planned. Every time the game is opened or put
##   away the plan is made again, so a player who stops playing gets three
##   gentle nudges and then silence. Nothing is ever sent while they play.
## - Today: only "your streak ends tonight" at 19:00, when the streak is 2+
##   days and today's daily puzzle is not done yet.
## - Tomorrow: the streak heads-up at 19:00 if the streak goes on, else the
##   daily puzzle at the hour they usually play. Days 2 and 3: daily puzzle.
## - A weekly event or new album that starts on a planned day takes that day.
## - The game asks before the phone or browser asks: a soft card once the
##   player has come back at least once, at most twice, 7 days apart.
##
## Delivery:
## - Android app: org.arrowbloom.Reminders (tools/android/), compiled into the
##   APK by the Gradle build. Alarms survive a phone restart.
## - Web app: window.ArrowPWA reminders (tools/pwa/pwa.js + service worker).
##   Works where the browser can wake the installed app (Chrome on Android
##   with Periodic Background Sync), and in any browser while a tab is open.
## - Anywhere else supported() is false and nothing happens.

const DAY := 86400
const EARLIEST := 10 * 3600
const LATEST := 20 * 3600 + 1800
const STREAK_AT := 19 * 3600
const DEFAULT_AT := 18 * 3600
const HORIZON := 3
const MIN_LEAD := 15 * 60
const MAX_ASKS := 2
const ASK_GAP := 7 * DAY
const ANDROID_CLASS := "org.arrowbloom.Reminders"
const ANDROID_PERMISSION := "android.permission.POST_NOTIFICATIONS"

static var _last_sent := "?"
static var _java = null
static var _java_tried := false


# ---------------------------------------------------------------- the plan

## Pure: which reminders to schedule. st = {now (unix, UTC), tz (seconds east
## of UTC), streak, done_today, last_played (unix, 0 = never),
## prefs {daily, streak, events}, events [{name, start (unix)}]}.
## Returns [{id, kind: "streak"|"daily"|"event"|"comeback", at, n?, name?}].
static func plan(st: Dictionary) -> Array:
	var now := int(st.get("now", 0))
	var tz := int(st.get("tz", 0))
	var prefs: Dictionary = st.get("prefs", {})
	var p_daily := bool(prefs.get("daily", true))
	var p_streak := bool(prefs.get("streak", true))
	var p_events := bool(prefs.get("events", true))
	var streak := int(st.get("streak", 0))
	var done_today := bool(st.get("done_today", false))
	var local_now := now + tz
	var day0 := local_now - posmod(local_now, DAY) - tz   # today's local midnight, as UTC
	var usual := DEFAULT_AT
	var last := int(st.get("last_played", 0))
	if last > 0:
		usual = clampi(posmod(last + tz, DAY) / 3600 * 3600, EARLIEST, LATEST - 1800)
	var out := []
	for d in range(0, HORIZON + 1):
		var start := day0 + d * DAY
		var item := {}
		# An event starting this day (from now on) takes the day.
		if p_events:
			for e in st.get("events", []):
				var es := int(e.get("start", 0))
				if es >= start and es < start + DAY:
					item = {"kind": "event", "at": maxi(es, start + EARLIEST), "name": str(e.get("name", ""))}
					break
		if item.is_empty():
			if d == 0:
				if p_streak and streak >= 2 and not done_today:
					item = {"kind": "streak", "at": start + STREAK_AT, "n": streak}
			elif d == 1 and p_streak and done_today and streak >= 2:
				item = {"kind": "streak", "at": start + STREAK_AT, "n": streak}
			elif p_daily:
				item = {"kind": "comeback" if d == HORIZON else "daily", "at": start + usual}
		if item.is_empty():
			continue
		item["at"] = clampi(int(item["at"]), start + EARLIEST, start + LATEST)
		if int(item["at"]) < now + MIN_LEAD:
			continue
		item["id"] = "%s-%d" % [item["kind"], d]
		out.append(item)
	return out


## Title and text of one planned reminder, in the player's language.
static func text_of(main, item: Dictionary) -> Dictionary:
	var body := ""
	match str(item.get("kind", "")):
		"streak":
			body = main.tr("Your %d-day streak ends at midnight. One daily puzzle keeps it going.") % int(item.get("n", 0))
		"event":
			body = main.tr("%s has started. Come and play!") % main.tr(str(item.get("name", "")))
		"comeback":
			body = main.tr("The arrows miss you. A fresh daily puzzle is waiting.")
		_:
			body = main.tr("Today's daily puzzle is ready. Your daily gift is waiting too.")
	return {"title": "Arrow Bloom", "body": body}


# ---------------------------------------------------------------- the game's state

static func pref(key: String) -> bool:
	return bool(SettingsScreen.pref(key, true))


static func any_on() -> bool:
	return pref("notify_daily") or pref("notify_streak") or pref("notify_events")


## Event gardens (side_spots.json special_gardens, kind event, switched on)
## that have not started yet.
static func upcoming_events(now: int) -> Array:
	var out := []
	for g in SideSpots.cfg().get("special_gardens", []):
		if not g is Dictionary or not bool(g.get("enabled", false)) or str(g.get("kind", "")) != "event":
			continue
		var s := str(g.get("start", ""))
		if s.length() < 10:
			continue
		var t := Time.get_unix_time_from_datetime_string(s + "T00:00:00") - _tz()
		if t > now:
			out.append({"name": str(g.get("name", "")), "start": t})
	return out


static func _tz() -> int:
	return int(Time.get_time_zone_from_system().get("bias", 0)) * 60


static func gather() -> Dictionary:
	var now := int(Time.get_unix_time_from_system())
	return {
		"now": now,
		"tz": _tz(),
		"streak": Save.current_streak(),
		"done_today": Save.daily_done_today(),
		"last_played": int(Save.data.get("played_at", Save.last_played_at)),
		"prefs": {"daily": pref("notify_daily"), "streak": pref("notify_streak"), "events": pref("notify_events")},
		"events": upcoming_events(now),
	}


# ---------------------------------------------------------------- platforms

static func _android():
	if _java_tried:
		return _java
	_java_tried = true
	if OS.get_name() != "Android" or not ClassDB.class_exists("JavaClassWrapper"):
		return null
	var w = JavaClassWrapper.wrap(ANDROID_CLASS)
	if w == null:
		return null
	_java = w
	return _java


static func _context():
	if not Engine.has_singleton("AndroidRuntime"):
		return null
	var rt = Engine.get_singleton("AndroidRuntime")
	return rt.getApplicationContext() if rt.has_method("getApplicationContext") else rt.getActivity()


static func _web(expr: String, fallback = null):
	if not OS.has_feature("web"):
		return fallback
	var v = JavaScriptBridge.eval("(function(){try{var R=window.ArrowPWA&&window.ArrowPWA.reminders;return R?(%s):null}catch(e){return null}})()" % expr, true)
	return fallback if v == null else v


## This platform can show reminders at all.
static func supported() -> bool:
	if OS.has_feature("web"):
		return bool(_web("R.supported()", false))
	return _android() != null


## "granted", "denied", "default" (not asked yet) or "unsupported".
static func permission() -> String:
	if not supported():
		return "unsupported"
	if OS.has_feature("web"):
		return str(_web("R.permission()", "unsupported"))
	var j = _android()
	var ctx = _context()
	if ctx != null and bool(j.allowed(ctx)):
		return "granted"
	return "denied" if bool(Save.data.get("remind", {}).get("denied", false)) else "default"


## Ask the phone or browser. Android shows its own dialog; the answer comes
## back through main's permission signal, then sync() runs again.
static func request(main) -> void:
	var r: Dictionary = Save.data.get("remind", {})
	r["asked_os"] = int(Time.get_unix_time_from_system())
	Save.data["remind"] = r
	Save.save()
	if OS.has_feature("web"):
		_web("R.request()")
	elif _android() != null:
		if not main.get_tree().on_request_permissions_result.is_connected(_on_android_result):
			main.get_tree().on_request_permissions_result.connect(_on_android_result.bind(main))
		OS.request_permission(ANDROID_PERMISSION)
		# Phones before Android 13 have no runtime permission: nothing to wait for.
		sync.call_deferred(main, true)


static func _on_android_result(perm: String, granted: bool, main) -> void:
	if perm != ANDROID_PERMISSION:
		return
	var r: Dictionary = Save.data.get("remind", {})
	r["denied"] = not granted
	Save.data["remind"] = r
	Save.save()
	sync(main, true)


## Make the plan again and hand it to the platform. Cheap when nothing
## changed. Called on start, on every Home visit and when the game is put
## away, and after any reminder switch changes.
static func sync(main, force := false) -> void:
	if not supported():
		return
	var items := []
	if any_on() and permission() == "granted":
		for it in plan(gather()):
			var t := text_of(main, it)
			items.append({"id": it["id"], "at": it["at"], "title": t["title"], "body": t["body"]})
	var json := JSON.stringify(items)
	if json == _last_sent and not force:
		return
	_last_sent = json
	if OS.has_feature("web"):
		_web("R.set(%s)" % JSON.stringify(json))
	else:
		var ctx = _context()
		if ctx != null:
			_android().schedule(ctx, json)


# ---------------------------------------------------------------- the soft ask

## True when the soft card should show now: the platform can remind, the
## player has not answered the phone/browser yet, they came back at least
## once and have played, at most twice and 7 days apart.
static func ask_due(now: int = -1) -> bool:
	if now < 0:
		now = int(Time.get_unix_time_from_system())
	if not any_on() or permission() != "default":
		return false
	var r: Dictionary = Save.data.get("remind", {})
	if int(r.get("asks", 0)) >= MAX_ASKS or now - int(r.get("last_ask", 0)) < ASK_GAP:
		return false
	var played: bool = not Save.data["daily_done"].is_empty() or int(Save.data["level"]) >= 6
	return played and int(Save.data.get("opens", 0)) >= 2


## Shows the soft card if due. Returns true when it showed.
static func maybe_ask(main) -> bool:
	if not ask_due():
		return false
	var r: Dictionary = Save.data.get("remind", {})
	r["asks"] = int(r.get("asks", 0)) + 1
	r["last_ask"] = int(Time.get_unix_time_from_system())
	Save.data["remind"] = r
	Save.save()
	Analytics.track("remind_ask", {"n": r["asks"]})
	open_ask(main)
	return true


static func open_ask(main) -> void:
	main._panel(main.tr("Want a reminder?"), main.tr("One nudge a day when the new daily puzzle is ready, and a heads-up before your streak ends. Never more than one a day. Change it any time in Settings."), -1, "", [
		[main.tr("Yes, remind me"), func():
			main.overlay.visible = false
			Analytics.track("remind_yes", {})
			request(main), UiKit.CORAL, "daily"],
		[main.tr("Not now"), func(): main.overlay.visible = false, null],
	])
