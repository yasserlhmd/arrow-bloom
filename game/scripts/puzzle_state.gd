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


# ---------------------------------------------------------------- Slide booster
# Mirrors Board::slide_distance / slide / solvable / slide_options in
# core/src/solver.rs. A slide moves one blocked arrow forward until it touches
# the arrow in its way: the head (or a two-way tail) goes straight on and the
# body follows its own path. Nothing leaves the board and nothing is crossed.

## Free cells the arrow would travel before touching its blocker, or 0 when it
## can't slide: gone, locked, free to leave, blocked by its own body, or
## already touching the blocker.
func slide_distance(i: int, tail := false) -> int:
	if i < 0 or i >= arrows.size() or removed[i] or is_locked(i) or is_free(i):
		return 0
	if tail and not arrows[i]["two_way"]:
		return 0
	var b := blocker(i, tail)
	if b.is_empty() or int(b[0]) == i:
		return 0
	return int(b[1])


## The cells the arrow would hold after sliding `dist` cells.
func slid_cells(i: int, tail: bool, dist: int) -> Array[Vector2i]:
	var a: Dictionary = arrows[i]
	var path: Array[Vector2i] = []
	path.assign(a["cells"])
	if tail:
		path.reverse()
	var n := path.size()
	var d: Vector2i = a["tail_dir"] if tail else a["dir"]
	var c: Vector2i = path[-1]
	for k in dist:
		c += d
		path.append(c)
	var out: Array[Vector2i] = []
	out.assign(path.slice(path.size() - n))
	if tail:
		out.reverse()
	return out


## Moves the arrow up to its blocker. Returns the cells travelled (0 = none).
func slide(i: int, tail := false) -> int:
	var dist := slide_distance(i, tail)
	if dist <= 0:
		return 0
	place(i, slid_cells(i, tail, dist))
	return dist


## Puts an arrow on new cells (a slide, or undoing one) and refreshes the
## directions its ends point.
func place(i: int, cells: Array) -> void:
	var a: Dictionary = arrows[i]
	if not removed[i]:
		for c in a["cells"]:
			if occ[c.y * w + c.x] == i:
				occ[c.y * w + c.x] = -1
	var nc: Array[Vector2i] = []
	for c in cells:
		nc.append(Vector2i(c))
	a["cells"] = nc
	if not removed[i]:
		for c in nc:
			occ[c.y * w + c.x] = i
	if nc.size() >= 2:
		a["tail_dir"] = nc[0] - nc[1]
		var hd: Vector2i = nc[-1] - nc[-2]
		if hd.length_squared() == 1:
			a["dir"] = hd


## The first arrow on a ray over a scratch occupancy grid, or -1 at the edge.
func _ray(o: PackedInt32Array, from: Vector2i, d: Vector2i) -> int:
	var c := from + d
	while in_bounds(c):
		var v := o[c.y * w + c.x]
		if v >= 0:
			return v
		c += d
	return -1


## True if every arrow still on the board can be cleared from here. Removing
## an arrow only frees space, so clearing whatever is free, in any order,
## decides it. Arrows wait on their blocker and recheck only when it leaves.
func can_clear() -> bool:
	var o := occ.duplicate()
	var gone := removed.duplicate()
	var left := remaining
	var waiters := {}
	var queue: Array[int] = []
	for i in arrows.size():
		if not gone[i]:
			queue.append(i)
	while not queue.is_empty():
		var i: int = queue.pop_back()
		if gone[i]:
			continue
		var a: Dictionary = arrows[i]
		var k: int = a["key"]
		if k >= 0 and not gone[k]:
			if not waiters.has(k):
				waiters[k] = []
			waiters[k].append(i)
			continue
		var bh := _ray(o, a["cells"][-1], a["dir"])
		var free := bh < 0
		var bt := -1
		if not free and a["two_way"]:
			bt = _ray(o, a["cells"][0], a["tail_dir"])
			free = bt < 0
		if not free:
			for b in [bh, bt]:
				if b >= 0:
					if not waiters.has(b):
						waiters[b] = []
					waiters[b].append(i)
			continue
		gone[i] = true
		left -= 1
		for c in a["cells"]:
			o[c.y * w + c.x] = -1
		if waiters.has(i):
			queue.append_array(waiters[i])
			waiters.erase(i)
	return left == 0


## What the Slide booster may offer: {arrow: [ends]} (0 = head, 1 = tail) for
## arrows that move at least one cell and leave the board solvable.
func slide_options() -> Dictionary:
	var out := {}
	for i in arrows.size():
		for end in [0, 1]:
			if slide_distance(i, end == 1) <= 0:
				continue
			var a: Dictionary = arrows[i]
			var keep: Array = a["cells"].duplicate()
			var keep_dir: Vector2i = a["dir"]
			var keep_tail: Vector2i = a["tail_dir"]
			slide(i, end == 1)
			var ok := can_clear()
			place(i, keep)
			a["dir"] = keep_dir
			a["tail_dir"] = keep_tail
			if ok:
				if not out.has(i):
					out[i] = []
				out[i].append(end)
	return out
