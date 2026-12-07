class_name LevelSource
extends RefCounted
## Where levels come from.
##
## Native builds with the Rust GDExtension loaded generate levels on the
## device with arrow_core (same seeds, same boards, no level cap).
## The web build loads the pack that the same Rust code pre-generated.

const PACK_PATH := "res://levels/levels.json"
## Main path: 15 albums of 20 levels. Keep in step with core/src/pack.rs.
const MAIN_LEVELS := 300
const ALBUM_SIZE := 20
const ALBUMS := [
	"First Steps", "Meadow", "Harbour", "Orchard", "Old Town",
	"Night Sky", "Tea House", "Snowfield", "Lighthouse", "Market",
	"Canyon", "Lagoon", "Observatory", "Bazaar", "Summit",
]


static func album_of(n: int) -> String:
	return TranslationServer.translate(ALBUMS[((n - 1) / ALBUM_SIZE) % ALBUMS.size()])

static var _pack: Array = []
static var _core: Object = null
static var _checked := false


static func _init_source() -> void:
	if _checked:
		return
	_checked = true
	if ClassDB.class_exists("ArrowCore"):
		_core = ClassDB.instantiate("ArrowCore")
	var f := FileAccess.open(PACK_PATH, FileAccess.READ)
	if f:
		var parsed = JSON.parse_string(f.get_as_text())
		if parsed is Array:
			_pack = parsed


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
	return MAIN_LEVELS if (_core or _web_ready()) else mini(_pack.size(), MAIN_LEVELS)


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


static func get_level(n: int) -> Dictionary:
	_init_source()
	# The pre-built pack is the same board the core would make, and big
	# late boards take a moment to generate on a phone, so use it first.
	if n >= 1 and n <= _pack.size():
		return _pack[n - 1]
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
