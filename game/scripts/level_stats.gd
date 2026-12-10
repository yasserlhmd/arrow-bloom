class_name LevelStats
extends RefCounted
## How many players passed a level ("62% of players passed this level").
##
## One switch, SOURCE, picks where the numbers come from:
##   "dummy"  - believable made-up numbers, worked out from the level's own
##              difficulty score and tags (Hard / Super hard get lower
##              numbers). Stable: the same level always shows the same number.
##   "server" - real numbers from the game server (Nakama RPC "level_stats",
##              Phase B, built on the level_start / level_win analytics).
##              Until the server is live, or when it has too few players for a
##              level, it falls back to the dummy number (or hides, see
##              SERVER_FALLBACK_TO_DUMMY).
##
## To switch to real data later: write server/modules/level_stats.lua that
## answers {"level": "42"} with {"started": int, "passed": int}, then set
## SOURCE := "server". Nothing else in the game needs to change.
##
## Callers:  var s: Dictionary = await LevelStats.fetch(level_key, level)
##           s.is_empty()  -> show nothing
##           s["rate"]     -> 0..100 (int), s["source"] -> "dummy" | "server"

const SOURCE := "dummy"
## Server source only: below this many players a level's real rate is noise.
const MIN_PLAYERS := 50
## Server source only: show a made-up number when the server has none (false
## = show nothing). Turn off once real data is flowing.
const SERVER_FALLBACK_TO_DUMMY := true
## Server answers are kept this long per level, so retries don't ask again.
const CACHE_SECONDS := 600.0

static var _cache := {}   # level key -> {"at": seconds, "stats": Dictionary}


static func provider(source := SOURCE) -> Provider:
	return ServerProvider.new() if source == "server" else DummyProvider.new()


## Pass rate for a level. `key` is main._level_key() ("42", "daily-20261207"),
## `level` the level dictionary (difficulty, tags, stats). Never fails: an
## empty dictionary means "don't show anything".
static func fetch(key: String, level: Dictionary, source := SOURCE) -> Dictionary:
	var now := Time.get_ticks_msec() / 1000.0
	if _cache.has(key) and now - float(_cache[key]["at"]) < CACHE_SECONDS:
		return _cache[key]["stats"]
	var s: Dictionary = await provider(source).fetch(key, level)
	_cache[key] = {"at": now, "stats": s}
	return s


static func clear_cache() -> void:
	_cache.clear()


## The line shown to the player.
static func message(s: Dictionary) -> String:
	if s.is_empty():
		return ""
	# Until the server counts real players, the number is our estimate from
	# the tuning bot, and the line says so.
	if str(s.get("source", "")) != "server":
		return TranslationServer.translate("We expect about %d%% of players to pass this level") % int(s["rate"])
	return TranslationServer.translate("%d%% of players passed this level") % int(s["rate"])


class Provider extends RefCounted:
	func fetch(_key: String, _level: Dictionary) -> Dictionary:
		return {}


## Our estimate (shown as one): easy early boards ~95%, long late boards lower,
## Hard about 30% lower, Super hard about half. A small per-level wobble so
## neighbours don't all read the same.
class DummyProvider extends Provider:
	func fetch(key: String, level: Dictionary) -> Dictionary:
		return {"rate": rate_for(key, level), "players": 0, "source": "dummy"}

	static func rate_for(key: String, level: Dictionary) -> int:
		var d := float(level.get("difficulty", 60.0))       # ~20 (level 1) .. ~145 (late)
		var st: Dictionary = level.get("stats", {})
		var bot_fail := float(st.get("bot_fail", 0.0))      # 0..1, the tuning bot's fail rate
		var r := 98.0 - maxf(0.0, d - 20.0) * 0.22 - bot_fail * 8.0
		var tags: Array = level.get("tags", [])
		if tags.has("super_hard"):
			r *= 0.52
		elif tags.has("hard"):
			r *= 0.7
		var h := absi(hash(key)) % 1000
		r += (h / 999.0 - 0.5) * 8.0                         # +-4 points, stable per level
		return clampi(roundi(r), 9, 98)


## Real numbers from the game server. Stub until Phase B: the RPC does not
## exist yet, so this falls back (or returns nothing) without waiting.
class ServerProvider extends Provider:
	func fetch(key: String, level: Dictionary) -> Dictionary:
		var backend = Engine.get_main_loop().root.get_node_or_null("Backend") if Engine.get_main_loop() else null
		if backend and bool(backend.get("online")):
			var r = await backend.call_rpc("level_stats", {"level": key})
			if r is Dictionary and not r.has("error"):
				var started := int(r.get("started", 0))
				var passed := int(r.get("passed", 0))
				if started >= LevelStats.MIN_PLAYERS:
					return {"rate": clampi(roundi(100.0 * passed / started), 1, 99), "players": started, "source": "server"}
		if LevelStats.SERVER_FALLBACK_TO_DUMMY:
			return {"rate": DummyProvider.rate_for(key, level), "players": 0, "source": "dummy"}
		return {}
