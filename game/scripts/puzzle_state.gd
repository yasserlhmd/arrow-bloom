class_name PuzzleState
extends RefCounted
## Runtime rules, mirroring arrow_core::solver::Board in Rust.

const DIRS := {"Up": Vector2i(0, -1), "Right": Vector2i(1, 0), "Down": Vector2i(0, 1), "Left": Vector2i(-1, 0)}

var w := 0
var h := 0
var arrows: Array = []   # {cells: Array[Vector2i], dir: Vector2i, kind: String, len: int}
var occ := PackedInt32Array()
var removed: Array[bool] = []
var remaining := 0


func setup(level: Dictionary) -> void:
	w = int(level["width"])
	h = int(level["height"])
	arrows.clear()
	occ.resize(w * h)
	occ.fill(-1)
	removed.clear()
	remaining = 0
	for a in level["arrows"]:
		add_arrow(a)


## Puts one arrow (level JSON form) on the board and returns its index.
## Infinite free run adds arrows this way while the board is in play.
func add_arrow(a: Dictionary) -> int:
	var cells: Array[Vector2i] = []
	for c in a["cells"]:
		cells.append(Vector2i(int(c[0]), int(c[1])))
	var idx := arrows.size()
	var tail_dir := Vector2i.ZERO
	if cells.size() >= 2:
		tail_dir = cells[0] - cells[1]
	var key = a.get("key", null)
	arrows.append({
		"cells": cells, "dir": DIRS[a["dir"]], "kind": a.get("kind", "Normal"), "len": cells.size(),
		"two_way": bool(a.get("two_way", false)) and cells.size() >= 2, "tail_dir": tail_dir,
		"key": -1 if key == null else int(key),
	})
	for c in cells:
		occ[c.y * w + c.x] = idx
	removed.append(false)
	remaining += 1
	return idx


func in_bounds(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < w and c.y < h


func occupant(c: Vector2i) -> int:
	if not in_bounds(c):
		return -1
	return occ[c.y * w + c.x]


## Returns [blocker_index, free_cells_before_it], or [] if the path is clear.
## tail = true checks the tail end of a two-way arrow.
func blocker(i: int, tail := false) -> Array:
	var a: Dictionary = arrows[i]
	var d: Vector2i = a["tail_dir"] if tail else a["dir"]
	var c: Vector2i = a["cells"][0] if tail else a["cells"][-1]
	var dist := 0
	while true:
		c += d
		if not in_bounds(c):
			return []
		var o := occupant(c)
		if o >= 0:
			return [o, dist]
		dist += 1
	return []


func is_locked(i: int) -> bool:
	var k: int = arrows[i]["key"]
	return k >= 0 and not removed[k]


## Free cells from the head (or tail) to the board edge.
func exit_distance(i: int, tail := false) -> int:
	var a: Dictionary = arrows[i]
	var d: Vector2i = a["tail_dir"] if tail else a["dir"]
	var c: Vector2i = a["cells"][0] if tail else a["cells"][-1]
	var n := 0
	while in_bounds(c + d):
		c += d
		n += 1
	return n


func is_free(i: int) -> bool:
	if removed[i] or is_locked(i):
		return false
	return blocker(i).is_empty() or (arrows[i]["two_way"] and blocker(i, true).is_empty())


func free_arrows() -> Array[int]:
	var out: Array[int] = []
	for i in arrows.size():
		if is_free(i):
			out.append(i)
	return out


func remove(i: int) -> void:
	if removed[i]:
		return
	removed[i] = true
	remaining -= 1
	for c in arrows[i]["cells"]:
		occ[c.y * w + c.x] = -1


func neighbours(i: int) -> Array[int]:
	var out: Array[int] = []
	for c in arrows[i]["cells"]:
		for d in DIRS.values():
			var o := occupant(c + d)
			if o >= 0 and o != i and not out.has(o):
				out.append(o)
	return out


## The free arrow whose removal unblocks the most others (keys count too).
func best_hint() -> int:
	var free := free_arrows()
	if free.is_empty():
		return -1
	var counts := {}
	for f in free:
		counts[f] = 0
	for j in arrows.size():
		if removed[j]:
			continue
		var b := blocker(j)
		if not b.is_empty() and counts.has(b[0]):
			counts[b[0]] += 1
		var k: int = arrows[j]["key"]
		if counts.has(k):
			counts[k] += 2
	var best := free[0]
	for f in free:
		if counts[f] > counts[best]:
			best = f
	return best
