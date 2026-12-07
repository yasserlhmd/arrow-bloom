class_name BoardCode
extends RefCounted
## Share codes for player-made boards, and the solvability check the editor
## uses. Plain GDScript, so it works in every build (no Rust needed).
##
## Code layout (bytes, then base64url without padding):
##   version, width, height, arrow count,
##   per arrow: tail cell (x * 16 + y), length (6 bits) + type (2 bits),
##              then 2-bit moves from tail to head plus the head direction,
##              packed four to a byte,
##   lock count, then (locked arrow, key arrow) pairs,
##   checksum.

const VERSION := 1
const LINK_PREFIX := "#b-"
const MAX_SIDE := 16
const DIRS := ["Up", "Right", "Down", "Left"]
const STEP := [Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0)]


static func _dir_index(v: Vector2i) -> int:
	return STEP.find(v)


static func _checksum(bytes: PackedByteArray) -> int:
	var c := 0x5A
	for b in bytes:
		c = (c * 31 + b) & 0xFF
	return c


## Board (level JSON form) -> share code. Empty if it can't be encoded.
static func encode(level: Dictionary) -> String:
	var w := int(level["width"])
	var h := int(level["height"])
	var arrows: Array = level["arrows"]
	if w < 1 or h < 1 or w > MAX_SIDE or h > MAX_SIDE or arrows.size() > 255:
		return ""
	var out := PackedByteArray([VERSION, w, h, arrows.size()])
	var locks := []
	for i in arrows.size():
		var a: Dictionary = arrows[i]
		var cells: Array = a["cells"]
		if cells.is_empty() or cells.size() > 63:
			return ""
		var t := Vector2i(int(cells[0][0]), int(cells[0][1]))
		out.append(t.x * 16 + t.y)
		var kind := 0
		match str(a.get("kind", "Normal")):
			"Chain": kind = 1
			"Coin": kind = 2
		if bool(a.get("two_way", false)):
			kind = 3
		out.append(cells.size() | (kind << 6))
		var moves := []
		for k in range(1, cells.size()):
			var d := Vector2i(int(cells[k][0]), int(cells[k][1])) - Vector2i(int(cells[k - 1][0]), int(cells[k - 1][1]))
			var di := _dir_index(d)
			if di < 0:
				return ""
			moves.append(di)
		moves.append(DIRS.find(str(a["dir"])))
		for k in range(0, moves.size(), 4):
			var byte := 0
			for j in 4:
				if k + j < moves.size():
					byte |= int(moves[k + j]) << (j * 2)
			out.append(byte)
		var key = a.get("key", null)
		if key != null:
			locks.append([i, int(key)])
	out.append(locks.size())
	for l in locks:
		out.append(l[0])
		out.append(l[1])
	out.append(_checksum(out))
	return Marshalls.raw_to_base64(out).replace("+", "-").replace("/", "_").replace("=", "")


## Share code (or a whole link containing one) -> board in level JSON form.
## Returns {} when the code is damaged or describes an impossible board.
static func decode(text: String) -> Dictionary:
	var code := text.strip_edges()
	var at := code.find(LINK_PREFIX)
	if at >= 0:
		code = code.substr(at + LINK_PREFIX.length())
	code = code.split(" ")[0].replace("-", "+").replace("_", "/")
	if code.is_empty():
		return {}
	while code.length() % 4 != 0:
		code += "="
	var raw := Marshalls.base64_to_raw(code)
	if raw.size() < 6 or raw[0] != VERSION:
		return {}
	if _checksum(raw.slice(0, raw.size() - 1)) != raw[raw.size() - 1]:
		return {}
	var w: int = raw[1]
	var h: int = raw[2]
	var n: int = raw[3]
	if w < 1 or h < 1 or w > MAX_SIDE or h > MAX_SIDE:
		return {}
	var p := 4
	var arrows := []
	var used := {}
	for i in n:
		if p + 2 > raw.size():
			return {}
		var t := Vector2i(raw[p] / 16, raw[p] % 16)
		var length: int = raw[p + 1] & 63
		var kind: int = raw[p + 1] >> 6
		p += 2
		if length < 1:
			return {}
		var moves := []
		for k in range(0, length, 4):
			if p >= raw.size():
				return {}
			for j in 4:
				moves.append((raw[p] >> (j * 2)) & 3)
			p += 1
		var cells := [[t.x, t.y]]
		var c := t
		for k in length - 1:
			c += STEP[moves[k]]
			cells.append([c.x, c.y])
		for cc in cells:
			if cc[0] < 0 or cc[1] < 0 or cc[0] >= w or cc[1] >= h or used.has(Vector2i(cc[0], cc[1])):
				return {}
			used[Vector2i(cc[0], cc[1])] = true
		arrows.append({
			"cells": cells, "dir": DIRS[moves[length - 1]],
			"kind": ["Normal", "Chain", "Coin", "Normal"][kind], "two_way": kind == 3 and length >= 2,
		})
	if p >= raw.size():
		return {}
	var nl: int = raw[p]
	p += 1
	for k in nl:
		if p + 2 > raw.size() - 1:
			return {}
		var li: int = raw[p]
		var ki: int = raw[p + 1]
		p += 2
		if li >= n or ki >= n or li == ki:
			return {}
		arrows[li]["key"] = ki
	return make_level(w, h, arrows)


static func make_level(w: int, h: int, arrows: Array, name := TranslationServer.translate("Custom board")) -> Dictionary:
	var row := "#".repeat(w)
	var mask := []
	for y in h:
		mask.append(row)
	return {"id": 0, "name": name, "shape": "rect", "seed": 0, "width": w, "height": h, "mask": mask, "arrows": arrows}


## Greedy solve (exact for this puzzle: clearing an arrow only frees space).
## Returns {ok, waves, stuck: arrow indices that can never leave}.
static func check(level: Dictionary) -> Dictionary:
	var s := PuzzleState.new()
	s.setup(level)
	var waves := 0
	while s.remaining > 0:
		var free := s.free_arrows()
		if free.is_empty():
			break
		for f in free:
			s.remove(f)
		waves += 1
	var stuck := []
	for i in s.arrows.size():
		if not s.removed[i]:
			stuck.append(i)
	return {"ok": stuck.is_empty() and s.arrows.size() > 0, "waves": waves, "stuck": stuck}
