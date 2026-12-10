class_name LevelSource
extends RefCounted
## Where levels come from.
##
## Levels 1-300 are the fixed pack (levels.json, built by arrow_core). From
## 301 the path never ends: arrow_core's endless engine (core/src/endless.rs)
## builds level n from rules, the same board on every device. Native builds
## call it through the GDExtension, the web build through WebAssembly.
##
## Rules have versions. Save.data["level_rules"] maps version -> first level
## it applies to, so a new build never changes a board the player has seen.

const PACK_PATH := "res://levels/levels.json"
## Web builds ship the pack gzipped (CI makes it; about 1.7 MB less to
## download). Unpacking takes a few milliseconds.
const PACK_GZ_PATH := "res://levels/levels.json.gz"
## Main path: 15 albums of 20 levels. Keep in step with core/src/pack.rs.
const MAIN_LEVELS := 300
const ALBUM_SIZE := 20
const ALBUMS := [
	"First Steps", "Meadow", "Harbour", "Orchard", "Old Town",
	"Night Sky", "Tea House", "Snowfield", "Lighthouse", "Market",
	"Canyon", "Lagoon", "Observatory", "Bazaar", "Summit",
]


## Album names after the first 15, then the whole list again with a season.
## Keep in step with MORE_ALBUMS / SEASONS / album_name() in core/src/endless.rs.
const MORE_ALBUMS := [
	"Riverbank", "Bamboo Grove", "Coral Reef", "Oasis", "Waterfall",
	"Rose Garden", "Vineyard", "Lantern Street", "Windmill", "Pine Forest",
	"Glacier", "Volcano", "Palm Grove", "Spice Road", "Castle",
	"Library", "Rooftops", "Railway", "Fountain", "Cherry Hill",
	"Sunflower Field", "Lotus Pond", "Mountain Pass", "Seashell Bay", "Aurora",
	"Moon Garden", "Clock Tower", "Kite Festival", "Dunes", "Rainforest",
	"Harvest", "Fireflies", "Rainbow", "Island", "Desert Rose",
]
const SEASONS := ["", "Spring", "Summer", "Autumn", "Winter", "Dawn", "Dusk", "Starlight"]
const FIRST_ENDLESS := 301
## Newest endless rules this script knows (the Rust core reports its own).
const ENGINE_VERSION := 1
## "No cap": the map and buttons only ever look one album ahead.
const ENDLESS_LIMIT := 999999


## English album name of album index a (0-based), as in the level names.
static func album_key(a: int) -> String:
	if a < ALBUMS.size():
		return ALBUMS[a]
	var names := ALBUMS.size() + MORE_ALBUMS.size()
	var i := a % names
	var base: String = ALBUMS[i] if i < ALBUMS.size() else MORE_ALBUMS[i - ALBUMS.size()]
	var season: String = SEASONS[(a / names) % SEASONS.size()]
	return base if season == "" else base + " · " + season


static func album_of(n: int) -> String:
	var key := album_key((n - 1) / ALBUM_SIZE)
	return " · ".join(Array(key.split(" · ")).map(func(p): return TranslationServer.translate(p)))

static var _pack: Array = []
static var _core: Object = null
static var _checked := false


static func _init_source() -> void:
	if _checked:
		return
	_checked = true
	if ClassDB.class_exists("ArrowCore"):
		_core = ClassDB.instantiate("ArrowCore")
	var text := _read_pack()
	if text != "":
		var parsed = JSON.parse_string(text)
		if parsed is Array:
			_pack = parsed


## The pack's JSON text: the gzipped copy when the build has one, else the
## plain file (editor, tests, Android).
static func _read_pack(gz_path := PACK_GZ_PATH) -> String:
	if FileAccess.file_exists(gz_path):
		var raw := FileAccess.get_file_as_bytes(gz_path)
		if not raw.is_empty():
			var out := raw.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
			if not out.is_empty():
				return out.get_string_from_utf8()
	var f := FileAccess.open(PACK_PATH, FileAccess.READ)
	return f.get_as_text() if f else ""


## Web build: arrow_core compiled to plain WebAssembly, loaded by the page.
static func _web_ready() -> bool:
	return OS.has_feature("web") and bool(JavaScriptBridge.eval("!!(window.ArrowCoreWeb && window.ArrowCoreWeb.ready)", true))


static func backend() -> String:
	_init_source()
	if _core:
		return "Rust core (GDExtension)"
	if _web_ready():
		return "Rust core (WebAssembly)"
	return "Rust-built level pack"


static func count() -> int:
	_init_source()
	if _core or _web_endless():
		return ENDLESS_LIMIT
	if _web_ready():
		return MAIN_LEVELS
	return mini(_pack.size(), MAIN_LEVELS)


static func _web_endless() -> bool:
	return _web_ready() and bool(JavaScriptBridge.eval("!!window.ArrowCoreWeb.makeEndless", true))


## Newest rules version the live core knows.
static func engine_version() -> int:
	_init_source()
	if _core and _core.has_method("engine_version"):
		return int(_core.call("engine_version"))
	if _web_endless():
		return int(JavaScriptBridge.eval("ArrowCoreWeb.engineVersion()", true))
	return ENGINE_VERSION


## Version -> first level, made sure to include the newest version. A new
## version starts after the furthest level this player has unlocked.
static func rules() -> Dictionary:
	var r = Save.data.get("level_rules", {})
	if not (r is Dictionary):
		r = {}
	var cur := engine_version()
	if r.is_empty():
		r[str(cur)] = FIRST_ENDLESS
	elif not r.has(str(cur)):
		var newest := 0
		for k in r:
			newest = maxi(newest, int(k))
		if cur > newest:
			r[str(cur)] = maxi(FIRST_ENDLESS, int(Save.data.get("level", 1)) + 1)
	if Save.data.get("level_rules") != r:
		Save.data["level_rules"] = r
		Save.save()
	return r


## Which rules version builds level n for this player.
static func rules_version(n: int) -> int:
	var best := 1
	var from := -1
	var r := rules()
	for k in r:
		if int(r[k]) <= n and (int(r[k]) > from or (int(r[k]) == from and int(k) > best)):
			best = int(k)
			from = int(r[k])
	return best


static func _parse(json) -> Dictionary:
	var parsed = JSON.parse_string(str(json))
	return parsed if parsed is Dictionary else {}


## Pacing mark of a main-path level, mirroring beat() in core/src/pack.rs:
## "hard" at 5 of every 10 (from 15), "super_hard" at 10 (from 30; 20 is
## hard), "breather" right after a hard one, else "".
static func beat(n: int) -> String:
	var pos := (n - 1) % 10 + 1
	if pos == 5 and n >= 15:
		return "hard"
	if pos == 6 and n >= 15:
		return "breather"
	if pos == 10 and n >= 30:
		return "super_hard"
	if pos == 10 and n >= 20:
		return "hard"
	return ""


static func get_level(n: int, version := 0) -> Dictionary:
	_init_source()
	# The pre-built pack is the same board the core would make, and big
	# late boards take a moment to generate on a phone, so use it first.
	if n >= 1 and n <= _pack.size():
		return _pack[n - 1]
	if n >= FIRST_ENDLESS and (_core or _web_endless()):
		var l := _endless(n, version if version > 0 else rules_version(n))
		if not l.is_empty():
			return l
	if _core:
		var l := _parse(_core.call("make_level", n))
		if not l.is_empty():
			return l
	elif _web_ready() and n > _pack.size():
		var l := _parse(JavaScriptBridge.eval("ArrowCoreWeb.makeLevel(%d)" % n, true))
		if not l.is_empty():
			return l
	if n >= 1 and n <= _pack.size():
		return _pack[n - 1]
	return {}


## Daily puzzles and friend challenges: a board from any seed.
static func get_seeded(seed: int, name: String) -> Dictionary:
	_init_source()
	var l := {}
	if _core:
		l = _parse(_core.call("make_seeded", seed))
	elif _web_ready():
		l = _parse(JavaScriptBridge.eval("ArrowCoreWeb.makeSeeded(%d, %d)" % [seed >> 32, seed & 0xFFFFFFFF], true))
	if l.is_empty() and not _pack.is_empty():
		# No Rust available: fall back to a pack level picked by the seed.
		l = _pack[30 + seed % maxi(1, _pack.size() - 30)].duplicate(true)
	l["name"] = name
	return l


## Custom free run needs the Rust core live (GDExtension or WebAssembly):
## boards and Infinite refills are built on the spot from the settings.
static func custom_available() -> bool:
	_init_source()
	return _core != null or (_web_ready() and bool(JavaScriptBridge.eval("!!window.ArrowCoreWeb.customBoard", true)))


static func custom_board(params: Dictionary) -> Dictionary:
	_init_source()
	var json := JSON.stringify(params)
	if _core:
		return _parse(_core.call("custom_board", json))
	if _web_ready():
		return _parse(JavaScriptBridge.eval("ArrowCoreWeb.customBoard(%s)" % JSON.stringify(json), true))
	return {}


## New arrows for an Infinite board (see core/src/custom.rs `refill`).
static func custom_refill(state: Dictionary) -> Array:
	_init_source()
	var json := JSON.stringify(state)
	var out = null
	if _core:
		out = JSON.parse_string(str(_core.call("custom_refill", json)))
	elif _web_ready():
		out = JSON.parse_string(str(JavaScriptBridge.eval("ArrowCoreWeb.customRefill(%s)" % JSON.stringify(json), true)))
	return out if out is Array else []


# ------------------------------------------------------------ endless

static var _cache := {}          # "v:n" -> level Dictionary
const CACHE_DIR := "user://endless"


static func _endless(n: int, v: int) -> Dictionary:
	var key := "%d:%d" % [v, n]
	if _cache.has(key):
		return _cache[key]
	var path := "%s/%d_%d.json" % [CACHE_DIR, v, n]
	if FileAccess.file_exists(path):
		var l := _parse(FileAccess.get_file_as_string(path))
		if int(l.get("id", 0)) == n:
			_cache[key] = l
			return l
	var json := ""
	if _core:
		# Built in the background already (or halfway there: wait for it).
		if _core.has_method("take_endless"):
			json = str(_core.call("take_endless", n, v, true))
		if json == "":
			json = str(_core.call("make_endless", n, v))
	elif _web_endless():
		json = str(JavaScriptBridge.eval("ArrowCoreWeb.takeOrMakeEndless(%d, %d)" % [n, v], true))
	var l := _parse(json)
	if not l.is_empty():
		_remember(n, v, l, json)
	return l


static func _remember(n: int, v: int, l: Dictionary, json: String) -> void:
	_cache["%d:%d" % [v, n]] = l
	if _cache.size() > 6:
		var keys := _cache.keys()
		keys.sort_custom(func(a, b): return int(a.split(":")[1]) < int(b.split(":")[1]))
		for k in keys.slice(0, keys.size() - 6):
			_cache.erase(k)
	if OS.has_feature("web"):
		return
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)
	var f := FileAccess.open("%s/%d_%d.json" % [CACHE_DIR, v, n], FileAccess.WRITE)
	if f:
		f.store_string(json)
	# Keep only boards near this one.
	var d := DirAccess.open(CACHE_DIR)
	if d:
		for fn in d.get_files():
			var parts := fn.get_basename().split("_")
			if parts.size() == 2 and absi(int(parts[1]) - n) > 3:
				d.remove(fn)


## Start building level n in the background so it is ready when the player
## gets there (native: a Rust thread; web: a worker running the same wasm).
static func prefetch(n: int) -> void:
	_init_source()
	if n < FIRST_ENDLESS or n <= _pack.size():
		return
	var v := rules_version(n)
	if _cache.has("%d:%d" % [v, n]) or FileAccess.file_exists("%s/%d_%d.json" % [CACHE_DIR, v, n]):
		return
	if _core and _core.has_method("start_endless"):
		_core.call("start_endless", n, v)
	elif _web_endless():
		JavaScriptBridge.eval("ArrowCoreWeb.prefetchEndless(%d, %d)" % [n, v], true)
