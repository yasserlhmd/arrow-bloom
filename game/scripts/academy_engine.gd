class_name AcademyEngine
extends RefCounted
## Academy board rules, a small board generator and the practice question
## builders. Ported from the Arrow School course (training/engine.js) so the
## questions match the lessons. The rules match the game: only the head's
## straight line matters, any piece of another arrow on it blocks, and a
## blocked tap bounces back.
##
## A board here is {w, h, mask: Array[String] (empty = full rectangle),
## arrows: [{c: Array[Vector2i] tail first, d: 0 up/1 right/2 down/3 left,
## two, chain, key (-1 = none), is_key (-1 = none), hue}]}.

const D := [Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0)]
const DIR_NAMES := ["Up", "Right", "Down", "Left"]
const MASKS := {
	"heart": [".##...##.", "####.####", "#########", "#########", ".#######.", "..#####..", "...###...", "....#...."],
	"diamond": ["....#....", "...###...", "..#####..", ".#######.", "#########", ".#######.", "..#####..", "...###...", "....#...."],
	"flower": ["..##.##..", ".#######.", "#########", ".#######.", "..#####..", ".#######.", "#########", ".#######.", "..##.##.."],
	"circle": ["..#####..", ".#######.", "#########", "#########", "####.####", "#########", "#########", ".#######.", "..#####.."],
	"house": ["....#....", "...###...", "..#####..", ".#######.", "#########", ".#######.", ".###.###.", ".###.###.", ".###.###."],
	"rocket": ["....#....", "...###...", "...###...", "..#####..", "..##.##..", "..#####..", "..#####..", ".#######.", "##.###.##", "#..#.#..#"],
}


# ------------------------------------------------------------------ rules

static func head(a: Dictionary) -> Vector2i:
	return a["c"][a["c"].size() - 1]


static func in_b(b: Dictionary, p: Vector2i) -> bool:
	return p.x >= 0 and p.y >= 0 and p.x < int(b["w"]) and p.y < int(b["h"])


static func in_mask(b: Dictionary, p: Vector2i) -> bool:
	if not in_b(b, p):
		return false
	var m: Array = b.get("mask", [])
	return m.is_empty() or String(m[p.y])[p.x] == "#"


static func dir_of(v: Vector2i) -> int:
	return D.find(v)


static func tail_dir(a: Dictionary) -> int:
	if a["c"].size() < 2:
		return -1
	return dir_of(a["c"][0] - a["c"][1])


static func occ(b: Dictionary, rem = null) -> PackedInt32Array:
	var o := PackedInt32Array()
	o.resize(int(b["w"]) * int(b["h"]))
	o.fill(-1)
	for i in b["arrows"].size():
		if rem != null and rem[i]:
			continue
		for p in b["arrows"][i]["c"]:
			o[p.y * int(b["w"]) + p.x] = i
	return o


## Walks from `from` in direction d. hit = first arrow index, or -1 at the edge.
static func ray(b: Dictionary, o: PackedInt32Array, from: Vector2i, d: int) -> Dictionary:
	var cells := []
	var p := from
	while true:
		p += D[d]
		if not in_b(b, p):
			return {"hit": -1, "cells": cells}
		var v := o[p.y * int(b["w"]) + p.x]
		if v >= 0:
			return {"hit": v, "cells": cells, "at": p}
		cells.append(p)
	return {}


## Every arrow on the whole line to the edge, in order.
static func line_arrows(b: Dictionary, o: PackedInt32Array, from: Vector2i, d: int) -> Array:
	var out := []
	var p := from
	while true:
		p += D[d]
		if not in_b(b, p):
			return out
		var v := o[p.y * int(b["w"]) + p.x]
		if v >= 0 and not v in out:
			out.append(v)
	return out


static func head_ray(b: Dictionary, o: PackedInt32Array, i: int) -> Dictionary:
	var a: Dictionary = b["arrows"][i]
	return ray(b, o, head(a), int(a["d"]))


static func tail_ray(b: Dictionary, o: PackedInt32Array, i: int) -> Dictionary:
	var a: Dictionary = b["arrows"][i]
	return ray(b, o, a["c"][0], tail_dir(a))


static func is_locked(b: Dictionary, rem: Array, i: int) -> bool:
	var k := int(b["arrows"][i].get("key", -1))
	return k >= 0 and not rem[k]


## "h" if the head can leave, "t" if only the tail end can, "" if blocked.
static func free_end(b: Dictionary, o: PackedInt32Array, rem: Array, i: int) -> String:
	if rem[i] or is_locked(b, rem, i):
		return ""
	if head_ray(b, o, i)["hit"] < 0:
		return "h"
	if b["arrows"][i].get("two", false) and tail_ray(b, o, i)["hit"] < 0:
		return "t"
	return ""


static func none_removed(b: Dictionary) -> Array:
	var rem := []
	rem.resize(b["arrows"].size())
	rem.fill(false)
	return rem


static func free_list(b: Dictionary, rem: Array) -> Array:
	var o := occ(b, rem)
	var out := []
	for i in b["arrows"].size():
		if free_end(b, o, rem, i) != "":
			out.append(i)
	return out


static func neighbours(b: Dictionary, rem: Array, i: int) -> Array:
	var o := occ(b, rem)
	var out := []
	for p in b["arrows"][i]["c"]:
		for dv in D:
			var n: Vector2i = p + dv
			if not in_b(b, n):
				continue
			var v := o[n.y * int(b["w"]) + n.x]
			if v >= 0 and v != i and not v in out:
				out.append(v)
	return out


## Greedy solve. Returns each arrow's wave (0 = free now), or [] if stuck.
static func waves(b: Dictionary, chains := false, rem0 = null) -> Array:
	var n: int = b["arrows"].size()
	var rem: Array = rem0.duplicate() if rem0 != null else none_removed(b)
	var w := []
	w.resize(n)
	w.fill(-1)
	var left := rem.count(false)
	var k := 0
	while left > 0:
		var f := free_list(b, rem)
		if f.is_empty():
			return []
		var gone := f.duplicate()
		if chains:
			for i in f:
				if b["arrows"][i].get("chain", false):
					for j in neighbours(b, rem, i):
						if not j in gone:
							gone.append(j)
		for i in gone:
			if not rem[i]:
				rem[i] = true
				w[i] = k
				left -= 1
		k += 1
	return w


static func solvable(b: Dictionary, chains := false) -> bool:
	return b["arrows"].is_empty() or not waves(b, chains).is_empty()


## Arrows that can never leave, and one loop among them. {} if none.
static func knot(b: Dictionary) -> Dictionary:
	var rem := none_removed(b)
	while true:
		var f := free_list(b, rem)
		if f.is_empty():
			break
		for i in f:
			rem[i] = true
	var stuck := []
	for i in b["arrows"].size():
		if not rem[i]:
			stuck.append(i)
	if stuck.is_empty():
		return {}
	var o := occ(b, rem)
	var cur: int = stuck[0]
	var seen := []
	while not cur in seen:
		seen.append(cur)
		cur = int(b["arrows"][cur]["key"]) if is_locked(b, rem, cur) else int(head_ray(b, o, cur)["hit"])
		if cur < 0:
			break
	var loop := seen.slice(seen.find(cur)) if cur >= 0 else seen
	return {"stuck": stuck, "loop": loop}


## Arrows that must leave before i can (exact for boards without two-way arrows).
static func need_set(b: Dictionary, i: int) -> Array:
	var rem := none_removed(b)
	var o := occ(b, rem)
	var need := []
	var stack := [i]
	while not stack.is_empty():
		var j: int = stack.pop_back()
		var a: Dictionary = b["arrows"][j]
		var deps := line_arrows(b, o, head(a), int(a["d"]))
		deps.erase(j)
		if int(a.get("key", -1)) >= 0:
			deps.append(int(a["key"]))
		for x in deps:
			if x != i and not x in need:
				need.append(x)
				stack.append(x)
	return need


# -------------------------------------------------------------- generator

static func _ri(r: RandomNumberGenerator, a: int, b: int) -> int:
	return r.randi_range(a, b) if b >= a else a


static func _pick(r: RandomNumberGenerator, arr: Array):
	return arr[r.randi() % arr.size()]


static func lr(a: float, b: float, t: float) -> int:
	return int(round(lerpf(a, b, t)))


## Builds a board where each new arrow's line is clear of everything placed
## before it, so clearing in reverse order always works. free = false lets
## arrows look any way (the board may then be unsolvable).
static func gen(r: RandomNumberGenerator, o: Dictionary) -> Dictionary:
	var b := {"w": int(o["w"]), "h": int(o["h"]), "mask": o.get("mask_rows", []), "arrows": []}
	var w: int = b["w"]
	var occ_ := PackedInt32Array()
	occ_.resize(w * int(b["h"]))
	occ_.fill(-1)
	var cap := 0
	for y in b["h"]:
		for x in w:
			if in_mask(b, Vector2i(x, y)):
				cap += 1
	var target := int(round(cap * float(o.get("fill", 0.85))))
	var min_l := int(o.get("minLen", 1))
	var max_l := int(o.get("maxLen", 1))
	var max_n := int(o.get("maxArrows", 999))
	var turn := float(o.get("turn", 0.35))
	var strict: bool = o.get("free", true)
	var used := 0
	for _t in int(o.get("tries", 600)):
		if used >= target or b["arrows"].size() >= max_n:
			break
		var empt := []
		for y in b["h"]:
			for x in w:
				if in_mask(b, Vector2i(x, y)) and occ_[y * w + x] < 0:
					empt.append(Vector2i(x, y))
		if empt.is_empty():
			break
		var length := _ri(r, min_l, max_l)
		var cells: Array = [_pick(r, empt)]
		var own := {cells[0]: true}
		var dir := _ri(r, 0, 3)
		while cells.size() < length:
			var last: Vector2i = cells[cells.size() - 1]
			var opts := []
			for d in 4:
				var n: Vector2i = last + D[d]
				if in_mask(b, n) and occ_[n.y * w + n.x] < 0 and not own.has(n):
					opts.append(d)
			if opts.is_empty():
				break
			dir = dir if (dir in opts and r.randf() > turn) else _pick(r, opts)
			var nc: Vector2i = last + D[dir]
			cells.append(nc)
			own[nc] = true
		if cells.size() < min_l:
			continue
		var clear := func(from: Vector2i, d: int, st: bool) -> bool:
			var p := from
			while true:
				p += D[d]
				if not in_b(b, p):
					return true
				if own.has(p):
					return false
				if st and occ_[p.y * w + p.x] >= 0:
					return false
			return true
		var hd: Vector2i = cells[cells.size() - 1]
		var valid := []
		for d in 4:
			if clear.call(hd, d, strict):
				valid.append(d)
		if o.get("straight", false):
			valid = valid.filter(func(x): return x == dir or cells.size() == 1)
		var two := false
		var d := 0
		if valid.is_empty() and o.get("allowTwo", false) and cells.size() >= 2 and r.randf() < 0.8:
			var td := dir_of(cells[0] - cells[1])
			if clear.call(cells[0], td, true):
				var hv := []
				for x in 4:
					if clear.call(hd, x, false):
						hv.append(x)
				if not hv.is_empty():
					two = true
					d = _pick(r, hv)
		if not two:
			if valid.is_empty():
				continue
			d = dir if (dir in valid and r.randf() < 0.6) else _pick(r, valid)
		var idx: int = b["arrows"].size()
		b["arrows"].append({"c": cells, "d": d, "two": two, "chain": false, "key": -1, "is_key": -1, "hue": 0})
		used += cells.size()
		for p in cells:
			occ_[p.y * w + p.x] = idx
	return b


## The tail's line must not run into its own body.
static func tail_clear(b: Dictionary, i: int) -> bool:
	var a: Dictionary = b["arrows"][i]
	var td := tail_dir(a)
	if td < 0:
		return false
	var p: Vector2i = a["c"][0]
	while true:
		p += D[td]
		if not in_b(b, p):
			return true
		if p in a["c"]:
			return false
	return true


static func add_specials(r: RandomNumberGenerator, b: Dictionary, s: Dictionary) -> Dictionary:
	var idx := range(b["arrows"].size())
	idx.shuffle()
	var n := 0
	for i in idx:
		if n >= int(s.get("two", 0)):
			break
		var a: Dictionary = b["arrows"][i]
		if a["c"].size() >= 2 and not a["two"] and tail_clear(b, i):
			a["two"] = true
			n += 1
	n = 0
	var rev := idx.duplicate()
	rev.reverse()
	for i in rev:
		if n >= int(s.get("chain", 0)):
			break
		var a: Dictionary = b["arrows"][i]
		if a["c"].size() >= 2 and not a["two"] and not a["chain"]:
			a["chain"] = true
			n += 1
	if int(s.get("lock", 0)) > 0:
		var w := waves(b)
		if w.is_empty():
			return b
		var used := []
		var cand := idx.filter(func(i): return w[i] >= 1 and not b["arrows"][i]["two"] and not b["arrows"][i]["chain"])
		var hue := 0
		for l in cand:
			if hue >= int(s["lock"]):
				break
			if l in used:
				continue
			var keys := []
			for k in b["arrows"].size():
				if k != l and w[k] < w[l] and not k in used and int(b["arrows"][k]["key"]) < 0 and not b["arrows"][k]["chain"]:
					keys.append(k)
			if keys.is_empty():
				continue
			var hl := head(b["arrows"][l])
			var best: int = keys[0]
			for k in keys:
				var dk := head(b["arrows"][k]) - hl
				var db := head(b["arrows"][best]) - hl
				if absi(dk.x) + absi(dk.y) > absi(db.x) + absi(db.y):
					best = k
			b["arrows"][l]["key"] = best
			b["arrows"][l]["hue"] = hue
			b["arrows"][best]["is_key"] = hue
			used.append_array([l, best])
			hue += 1
	return b


## Board options for a difficulty t in 0..1.
static func board_opts(t: float, extra := {}) -> Dictionary:
	var s := lr(3, 8, t)
	var o := {"w": s, "h": s, "minLen": 1, "maxLen": lr(1, 6, t), "fill": lerpf(0.55, 0.9, t), "turn": lerpf(0.2, 0.45, t)}
	o.merge(extra, true)
	return o


## Calls fn(rng, attempt) with fresh seeds until it returns a question.
static func tries(seed: int, fn: Callable, n := 400) -> Dictionary:
	for k in n:
		var r := RandomNumberGenerator.new()
		r.seed = seed * 7919 + k * 104729 + 13
		var ex = fn.call(r, k)
		if ex is Dictionary and not ex.is_empty():
			return ex
	return {}


static func coin(seed: int, salt: int) -> float:
	var h := hash(seed * 2654435761 + salt * 40503)
	return float(absi(h) % 100000) / 100000.0


static func near_miss(b: Dictionary, o: PackedInt32Array, i: int) -> int:
	var n := 0
	for p in head_ray(b, o, i)["cells"]:
		for dv in D:
			var q: Vector2i = p + dv
			if in_b(b, q):
				var v := o[q.y * int(b["w"]) + q.x]
				if v >= 0 and v != i:
					n += 1
	return n


## A board from a lesson step: either fixed arrows or a generator recipe.
static func lesson_board(spec: Dictionary) -> Dictionary:
	if spec.has("gen"):
		var g: Dictionary = spec["gen"].duplicate()
		if g.has("mask"):
			var m: Array = MASKS.get(String(g["mask"]), [])
			g["mask_rows"] = m
			g["w"] = String(m[0]).length()
			g["h"] = m.size()
		var r := RandomNumberGenerator.new()
		r.seed = int(g.get("seed", 1)) * 7919 + 13
		var b := gen(r, g)
		if int(g.get("lock", 0)) > 0 or g.get("allowTwo", false):
			add_specials(r, b, {"lock": int(g.get("lock", 0))})
		return b
	var b := {"w": int(spec["w"]), "h": int(spec["h"]), "mask": spec["mask"] if spec.get("mask") is Array else [], "arrows": []}
	for a in spec["arrows"]:
		var cells := []
		for c in a["c"]:
			cells.append(Vector2i(int(c[0]), int(c[1])))
		b["arrows"].append({"c": cells, "d": int(a["d"]), "two": bool(a.get("two", false)), "chain": bool(a.get("chain", false)),
			"key": int(a["key"]) if a.get("key") != null else -1, "is_key": int(a["isKey"]) if a.get("isKey") != null else -1, "hue": int(a.get("hue", 0))})
	return b


## The board as a game level that BoardView can draw and play.
static func to_level(b: Dictionary) -> Dictionary:
	var mask: Array = b.get("mask", [])
	if mask.is_empty():
		for y in b["h"]:
			mask.append("#".repeat(int(b["w"])))
	var arrows := []
	for a in b["arrows"]:
		var cells := []
		for p in a["c"]:
			cells.append([p.x, p.y])
		var e := {"cells": cells, "dir": DIR_NAMES[int(a["d"])], "kind": "Chain" if a["chain"] else "Normal"}
		if a["two"]:
			e["two_way"] = true
		if int(a["key"]) >= 0:
			e["key"] = int(a["key"])
		arrows.append(e)
	return {"name": "Academy", "width": b["w"], "height": b["h"], "shape": "rect", "mask": mask, "arrows": arrows}


# ------------------------------------------------------- question builders
## Each returns {b, ask, ...}. ask is one of: choice (pick a direction),
## tap_head (tap the arrow that owns the ringed cell), yn (yes or no),
## tap_arrow (tap one arrow), multi (tap a set of arrows, then Done),
## two4 (which end of a two-way arrow can leave), play (clear or target).

static func build(skill: String, seed: int, t: float) -> Dictionary:
	t = clampf(t, 0.0, 1.0)
	match skill:
		"dir": return _q_dir(seed, t)
		"head": return _q_head(seed, t)
		"can": return _q_can(seed, t)
		"blk": return _q_blk(seed, t)
		"fdir": return _q_fdir(seed, t)
		"free": return _q_free(seed, t)
		"cmb": return _q_cmb(seed, t)
		"new": return _q_new(seed, t)
		"tgt": return _q_tgt(seed, t)
		"solve": return _q_solve(seed, t)
		"cyc": return _q_cyc(seed, t)
		"two": return _q_two(seed, t)
		"lock": return _q_lock(seed, t)
		"chn": return _q_chn(seed, t)
		"exam": return _q_exam(seed, t)
	return {}


static func _q_dir(seed: int, t: float) -> Dictionary:
	return tries(seed, func(r: RandomNumberGenerator, k: int):
		var lone := t < 0.12
		var o := {"w": 3, "h": 3, "minLen": 1, "maxLen": 1 if t < 0.05 else 3, "maxArrows": 1} if lone else board_opts(t, {"minLen": 1, "maxLen": lr(2, 8, t)})
		var b := gen(r, o)
		if b["arrows"].is_empty():
			return {}
		var want := lr(1, 7, t)
		var cand := range(b["arrows"].size()).filter(func(i): return lone or absi(b["arrows"][i]["c"].size() - want) <= 2)
		if t > 0.45 and k < 300:
			var tricky := cand.filter(func(i):
				var a: Dictionary = b["arrows"][i]
				if a["c"].size() < 2:
					return false
				return dir_of(head(a) - a["c"][a["c"].size() - 2]) != int(a["d"]))
			if r.randf() < 0.6:
				cand = tricky
		if cand.is_empty():
			return {}
		var i: int = _pick(r, cand)
		return {"b": b, "hl": i, "ask": "choice", "ans": int(b["arrows"][i]["d"])})


static func _q_head(seed: int, t: float) -> Dictionary:
	return tries(seed, func(r: RandomNumberGenerator, _k: int):
		var s := lr(4, 9, t)
		var b := gen(r, {"w": s, "h": s, "minLen": lr(3, 6, t), "maxLen": lr(4, 14, t), "fill": lerpf(0.6, 0.95, t), "turn": lerpf(0.35, 0.7, t), "tries": 900})
		var want := lr(3, 12, t)
		var cand := range(b["arrows"].size()).filter(func(i):
			var n: int = b["arrows"][i]["c"].size()
			return n >= mini(want, 4) and absi(n - want) <= 3)
		if cand.is_empty():
			return {}
		var i: int = _pick(r, cand)
		var a: Dictionary = b["arrows"][i]
		var pos := 0 if t < 0.3 else _ri(r, 0, maxi(0, a["c"].size() - 3))
		return {"b": b, "ring": a["c"][pos], "ans": i, "ask": "tap_head"})


static func _q_can(seed: int, t: float) -> Dictionary:
	return tries(seed, func(r: RandomNumberGenerator, _k: int):
		var b := gen(r, board_opts(t))
		if b["arrows"].size() < 2:
			return {}
		var o := occ(b)
		var yes := r.randf() < 0.5
		var cand := range(b["arrows"].size()).filter(func(i): return (head_ray(b, o, i)["hit"] < 0) == yes)
		if cand.is_empty():
			return {}
		if t > 0.35:
			var score := func(i: int) -> int:
				var hr := head_ray(b, o, i)
				return near_miss(b, o, i) if yes else hr["cells"].size() * 2
			cand.sort_custom(func(p, q): return score.call(p) > score.call(q))
			cand = cand.slice(0, maxi(1, ceili(cand.size() * (1.1 - t))))
		var i: int = _pick(r, cand)
		return {"b": b, "hl": i, "ask": "yn", "ans": yes})


static func _q_blk(seed: int, t: float) -> Dictionary:
	return tries(seed, func(r: RandomNumberGenerator, k: int):
		var b := gen(r, board_opts(t, {"maxLen": lr(1, 7, t)}))
		var o := occ(b)
		var cand := range(b["arrows"].size()).filter(func(i): return head_ray(b, o, i)["hit"] >= 0)
		if cand.is_empty():
			return {}
		if t > 0.4 and k < 250:
			var multi := cand.filter(func(i):
				var a: Dictionary = b["arrows"][i]
				var la := line_arrows(b, o, head(a), int(a["d"]))
				la.erase(i)
				return la.size() >= 2)
			if not multi.is_empty():
				cand = multi
			cand.sort_custom(func(p, q): return head_ray(b, o, p)["cells"].size() > head_ray(b, o, q)["cells"].size())
			cand = cand.slice(0, maxi(1, ceili(cand.size() * (1.1 - t))))
		var i: int = _pick(r, cand)
		return {"b": b, "hl": i, "ask": "tap_arrow", "ans": int(head_ray(b, o, i)["hit"])})


static func _q_fdir(seed: int, t: float) -> Dictionary:
	return tries(seed, func(r: RandomNumberGenerator, _k: int):
		var b := gen(r, board_opts(t, {"w": lr(4, 9, t), "h": lr(4, 9, t)}))
		var free := free_list(b, none_removed(b))
		var d := _ri(r, 0, 3)
		var set := free.filter(func(i): return int(b["arrows"][i]["d"]) == d)
		if set.is_empty() or set.size() > 6:
			return {}
		if free.size() - set.size() < mini(2, lr(0, 3, t)):
			return {}
		return {"b": b, "ask": "multi", "set": set, "dir": d, "show_count": t < 0.5})


static func _q_free(seed: int, t: float) -> Dictionary:
	return tries(seed, func(r: RandomNumberGenerator, _k: int):
		var b := gen(r, board_opts(t, {"w": lr(3, 9, t), "h": lr(3, 9, t), "maxLen": lr(1, 7, t)}))
		var set := free_list(b, none_removed(b))
		if set.is_empty() or set.size() > lr(3, 9, t) or b["arrows"].size() - set.size() < 1:
			return {}
		return {"b": b, "ask": "multi", "set": set, "show_count": t < 0.5})


## Combo practice: clear arrows in a row, each within Combo.WINDOW seconds,
## until the combo reaches "need" (x3 when easy, up to x8). Boards are
## solvable and start with a few free arrows, so a fast eye can do it.
static func _q_cmb(seed: int, t: float) -> Dictionary:
	return tries(seed, func(r: RandomNumberGenerator, _k: int):
		var need := lr(3, 8, t)
		var b := gen(r, board_opts(t, {"w": lr(4, 8, t), "h": lr(4, 8, t), "maxLen": lr(1, 4, t), "fill": lerpf(0.5, 0.8, t)}))
		if b["arrows"].size() < need + 1 or not solvable(b):
			return {}
		if free_list(b, none_removed(b)).size() < mini(need, 3):
			return {}
		return {"b": b, "ask": "play", "mode": "combo", "need": need})


static func _q_new(seed: int, t: float) -> Dictionary:
	return tries(seed, func(r: RandomNumberGenerator, _k: int):
		var b := gen(r, board_opts(t, {"w": lr(4, 9, t), "h": lr(4, 9, t)}))
		var rem := none_removed(b)
		var before := free_list(b, rem)
		var zero := t > 0.5 and r.randf() < 0.15
		var opts := []
		for x in before:
			var r2 := rem.duplicate()
			r2[x] = true
			var after := free_list(b, r2).filter(func(i): return not i in before)
			if (after.is_empty() if zero else after.size() >= 1):
				opts.append({"x": x, "set": after})
		if opts.is_empty():
			return {}
		opts.sort_custom(func(p, q): return p["set"].size() > q["set"].size())
		var p: Dictionary = opts[0] if t > 0.5 else _pick(r, opts)
		return {"b": b, "ask": "multi", "x": p["x"], "set": p["set"], "show_count": t < 0.5, "allow_none": true})


static func _q_tgt(seed: int, t: float) -> Dictionary:
	return tries(seed, func(r: RandomNumberGenerator, _k: int):
		var b := gen(r, board_opts(t, {"w": lr(4, 9, t), "h": lr(4, 9, t), "fill": lerpf(0.6, 0.92, t)}))
		if b["arrows"].size() < 3:
			return {}
		var want := lr(1, 12, t)
		var cand := []
		for i in b["arrows"].size():
			var n := need_set(b, i).size()
			if n >= 1 and absi(n - want) <= maxi(1, want / 4) and n < b["arrows"].size() - 1:
				cand.append(i)
		if cand.is_empty():
			return {}
		var i: int = _pick(r, cand)
		return {"b": b, "ask": "play", "mode": "target", "star": i, "need": need_set(b, i), "show_count": t < 0.6})


static func _q_solve(seed: int, t: float) -> Dictionary:
	return tries(seed, func(r: RandomNumberGenerator, k: int):
		var o := board_opts(t, {"w": lr(3, 9, t), "h": lr(3, 10, t), "maxLen": lr(2, 9, t), "fill": lerpf(0.6, 0.95, t)})
		if t > 0.6 and r.randf() < 0.5:
			var names := MASKS.keys()
			var m: Array = MASKS[names[seed % names.size()]]
			o.merge({"mask_rows": m, "w": String(m[0]).length(), "h": m.size(), "fill": 0.95}, true)
		var b := gen(r, o)
		var w := waves(b)
		if w.is_empty() or b["arrows"].size() < 2:
			return {}
		if w.max() + 1 < lr(1, 7, t) and k < 300:
			return {}
		return {"b": b, "ask": "play", "mode": "clear", "hearts": 3})


static func _q_cyc(seed: int, t: float) -> Dictionary:
	return tries(seed, func(r: RandomNumberGenerator, k: int):
		var yes := coin(seed, 17) < 0.5
		var s := lr(3, 8, t)
		var use_free := yes and r.randf() < 0.5
		var b := gen(r, {"w": s, "h": s, "minLen": 1, "maxLen": lr(1, 5, t), "fill": lerpf(0.45, 0.85, t), "turn": 0.4, "free": use_free})
		if b["arrows"].size() < 2:
			return {}
		var kn := knot(b)
		if yes != kn.is_empty():
			return {}
		if not kn.is_empty():
			var want := 2 if t < 0.4 else lr(2, 4, t)
			if kn["loop"].size() > want + 1 and k < 300:
				return {}
			if t > 0.5 and kn["stuck"].size() > b["arrows"].size() / 2 and k < 300:
				return {}
		elif waves(b).max() + 1 < lr(1, 5, t) and k < 300:
			return {}
		return {"b": b, "ask": "yn", "ans": yes, "knot": kn})


static func _q_two(seed: int, t: float) -> Dictionary:
	if t < 0.45:
		return tries(seed, func(r: RandomNumberGenerator, _k: int):
			var b := gen(r, board_opts(minf(1.0, t * 1.6), {"minLen": 2, "maxLen": lr(2, 5, t * 2), "allowTwo": true}))
			add_specials(r, b, {"two": 3})
			var o := occ(b)
			var want: String = ["h", "t", "b", "n"][r.randi() % 4]
			var cand := range(b["arrows"].size()).filter(func(i):
				if not b["arrows"][i]["two"] or not tail_clear(b, i):
					return false
				var h: bool = head_ray(b, o, i)["hit"] < 0
				var tt: bool = tail_ray(b, o, i)["hit"] < 0
				return ("b" if h and tt else ("h" if h else ("t" if tt else "n"))) == want)
			if cand.is_empty():
				return {}
			return {"b": b, "hl": _pick(r, cand), "ask": "two4", "ans": want})
	return tries(seed, func(r: RandomNumberGenerator, _k: int):
		var tt := (t - 0.45) / 0.55
		var b := gen(r, board_opts(0.3 + tt * 0.7, {"minLen": 2, "maxLen": lr(3, 7, tt), "allowTwo": true, "fill": lerpf(0.7, 0.92, tt)}))
		var n_two: int = b["arrows"].filter(func(a): return a["two"]).size()
		if n_two < 1 or n_two > lr(2, 6, tt) or waves(b).is_empty():
			return {}
		return {"b": b, "ask": "play", "mode": "clear", "hearts": 3})


static func _q_lock(seed: int, t: float) -> Dictionary:
	if t < 0.4:
		return tries(seed, func(r: RandomNumberGenerator, k: int):
			var b := gen(r, board_opts(0.25 + t, {"maxLen": 4}))
			add_specials(r, b, {"lock": 2})
			var rem := none_removed(b)
			var o := occ(b, rem)
			var cats := ["locked_clear", "key", "locked_blocked", "normal"]
			var want: String = cats[k % 4] if k > 900 else cats[r.randi() % 4]
			var cand := range(b["arrows"].size()).filter(func(i):
				var a: Dictionary = b["arrows"][i]
				var clear: bool = head_ray(b, o, i)["hit"] < 0
				match want:
					"locked_clear": return int(a["key"]) >= 0 and clear
					"locked_blocked": return int(a["key"]) >= 0 and not clear
					"key": return int(a["is_key"]) >= 0
				return int(a["key"]) < 0 and int(a["is_key"]) < 0)
			if cand.is_empty():
				return {}
			var i: int = _pick(r, cand)
			return {"b": b, "hl": i, "ask": "yn", "ans": free_end(b, o, rem, i) != ""}, 1500)
	return tries(seed, func(r: RandomNumberGenerator, _k: int):
		var tt := (t - 0.4) / 0.6
		var b := gen(r, board_opts(0.35 + tt * 0.65))
		add_specials(r, b, {"lock": lr(1, 3, tt)})
		if not b["arrows"].any(func(a): return int(a["key"]) >= 0) or waves(b).is_empty():
			return {}
		return {"b": b, "ask": "play", "mode": "clear", "hearts": 3})


static func _q_chn(seed: int, t: float) -> Dictionary:
	if t < 0.35:
		return tries(seed, func(r: RandomNumberGenerator, _k: int):
			var b := gen(r, board_opts(0.3 + t, {"minLen": 1, "maxLen": 5}))
			add_specials(r, b, {"chain": 1})
			var i := -1
			for j in b["arrows"].size():
				if b["arrows"][j]["chain"]:
					i = j
					break
			if i < 0:
				return {}
			var set := neighbours(b, none_removed(b), i)
			if set.is_empty() or set.size() > lr(2, 6, t * 3):
				return {}
			return {"b": b, "hl": i, "ask": "multi", "set": set, "show_count": t < 0.2, "chain_q": true})
	return tries(seed, func(r: RandomNumberGenerator, k: int):
		var tt := (t - 0.35) / 0.65
		var s := lr(4, 8, tt)
		var b := gen(r, {"w": s, "h": s, "minLen": 1, "maxLen": lr(2, 5, tt), "fill": lerpf(0.55, 0.85, tt), "free": false})
		add_specials(r, b, {"chain": lr(1, 3, tt)})
		if not b["arrows"].any(func(a): return a["chain"]) or not solvable(b, true):
			return {}
		if solvable(b, false) and k < 600:
			return {}  # a knot only the chain can untie
		return {"b": b, "ask": "play", "mode": "clear", "hearts": 3, "chains": true}, 1500)


static func _q_exam(seed: int, t: float) -> Dictionary:
	return tries(seed, func(r: RandomNumberGenerator, _k: int):
		var names := MASKS.keys()
		var m: Array = MASKS[names[seed % names.size()]]
		var b := gen(r, {"mask_rows": m, "w": String(m[0]).length(), "h": m.size(), "minLen": 1, "maxLen": lr(4, 8, t), "fill": 0.95, "turn": 0.45, "allowTwo": true})
		add_specials(r, b, {"lock": lr(1, 2, t), "chain": 1 if t > 0.5 else 0})
		if waves(b, true).is_empty() or b["arrows"].size() < 8:
			return {}
		return {"b": b, "ask": "play", "mode": "clear", "hearts": 3, "chains": true, "timed": true})
