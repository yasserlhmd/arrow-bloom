class_name LevelSource
extends RefCounted
## Where levels come from.
##
## Native builds with the Rust GDExtension loaded generate levels on the
## device with arrow_core (same seeds, same boards, no level cap).
## The web build loads the pack that the same Rust code pre-generated.

const PACK_PATH := "res://levels/levels.json"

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


static func backend() -> String:
	_init_source()
	return "Rust core (GDExtension)" if _core else "Rust-built level pack"


static func count() -> int:
	_init_source()
	return 999 if _core else _pack.size()


static func get_level(n: int) -> Dictionary:
	_init_source()
	if _core:
		var parsed = JSON.parse_string(_core.call("make_level", n))
		if parsed is Dictionary:
			return parsed
	if n >= 1 and n <= _pack.size():
		return _pack[n - 1]
	return {}
