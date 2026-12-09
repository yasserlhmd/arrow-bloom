extends Node
## Slide booster checks, run from the smoke test: the rules in PuzzleState
## (mirror of core/src/solver.rs), the glow only on safe blocked arrows, no
## heart or mistake, cancel is free, the music mood, quick shop at 0, replays,
## undo, and Slide is hidden where boosters are off or play is competitive.


func check(ok: bool, what: String) -> int:
	if not ok:
		print("SLIDE FAIL ", what)
	return 0 if ok else 1


func _lvl(w: int, h: int, arrows: Array) -> Dictionary:
	var rows := []
	for y in h:
		rows.append("#".repeat(w))
	return {"width": w, "height": h, "mask": rows, "arrows": arrows, "shape": "rect", "name": "slide test"}


## Plain greedy solve, the slow obvious way, to check can_clear against.
func _greedy(s: PuzzleState) -> bool:
	var t := PuzzleState.new()
	t.w = s.w
	t.h = s.h
	t.arrows = s.arrows.duplicate(true)
	t.occ = s.occ.duplicate()
	t.removed = s.removed.duplicate()
	t.remaining = s.remaining
	while t.remaining > 0:
		var free := t.free_arrows()
		if free.is_empty():
			return false
		for f in free:
			t.remove(f)
	return true


func _as_level(s: PuzzleState) -> Dictionary:
	const NAMES := {Vector2i(0, -1): "Up", Vector2i(1, 0): "Right", Vector2i(0, 1): "Down", Vector2i(-1, 0): "Left"}
	var arrows := []
	var keymap := {}
	for i in s.arrows.size():
		if not s.removed[i]:
			keymap[i] = arrows.size()
			arrows.append(i)
	var out := []
	for i in arrows:
		var a: Dictionary = s.arrows[i]
		var cells := []
		for c in a["cells"]:
			cells.append([c.x, c.y])
		var d := {"cells": cells, "dir": NAMES[a["dir"]], "kind": a["kind"]}
		if a["two_way"]:
			d["two_way"] = true
		if a["key"] >= 0 and keymap.has(a["key"]):
			d["key"] = keymap[a["key"]]
		out.append(d)
	var rows := []
	for y in s.h:
		rows.append("#".repeat(s.w))
	return {"id": 0, "name": "", "shape": "rect", "seed": 0, "width": s.w, "height": s.h, "mask": rows,
		"arrows": out, "difficulty": 0.0, "stats": {"arrows": 0, "cells": 0, "fill": 0.0, "initial_free": 0, "depth": 0, "tight_steps": 0.0, "avg_len": 0.0}}


func run(main) -> int:
	var f := 0
	var saved: Dictionary = Save.data.duplicate(true)

	# Rules: same boards as the Rust tests in core/src/solver.rs.
	var s := PuzzleState.new()
	s.setup(_lvl(6, 3, [{"cells": [[0, 1], [0, 0], [1, 0]], "dir": "Right"}, {"cells": [[4, 0]], "dir": "Up"}]))
	f += check(s.slide_distance(0) == 2 and s.slide_distance(1) == 0, "distance to the blocker; free arrows can't slide")
	f += check(s.slide(0) == 2 and s.arrows[0]["cells"] == [Vector2i(1, 0), Vector2i(2, 0), Vector2i(3, 0)], "body follows the head")
	f += check(s.occupant(Vector2i(0, 1)) == -1 and s.occupant(Vector2i(3, 0)) == 0 and s.remaining == 2, "board updated, nothing left")
	f += check(s.slide(0) == 0, "a second slide has nowhere to go")
	s.setup(_lvl(5, 5, [{"cells": [[0, 2]], "dir": "Right"}, {"cells": [[3, 2]], "dir": "Down"}, {"cells": [[3, 4], [2, 4]], "dir": "Up"}]))
	var opts := s.slide_options()
	f += check(not opts.has(0) and opts.has(1), "a slide that would trap the board is not offered (%s)" % opts)
	f += check(s.arrows[0]["cells"] == [Vector2i(0, 2)] and s.can_clear(), "checking options leaves the board as it was")
	var tw := {"cells": [[1, 2], [1, 3], [2, 3]], "dir": "Right", "two_way": true}
	s.setup(_lvl(5, 5, [tw, {"cells": [[4, 3]], "dir": "Down"}, {"cells": [[1, 0]], "dir": "Left"}]))
	f += check(s.slide(0, true) == 1 and s.arrows[0]["cells"] == [Vector2i(1, 1), Vector2i(1, 2), Vector2i(1, 3)] and s.arrows[0]["dir"] == Vector2i(0, 1), "tail-first slide turns the head end")

	# Real levels: slide whatever is offered, then clear one free arrow; the
	# board always stays solvable, can_clear agrees with plain greedy and
	# with the Rust solver.
	var core = ClassDB.instantiate("ArrowCore") if ClassDB.class_exists("ArrowCore") else null
	for n in [6, 25, 48, 90, 150]:
		s.setup(LevelSource.get_level(n))
		var slides := 0
		var guard := 0
		while s.remaining > 0 and guard < 3000:
			guard += 1
			var o := s.slide_options()
			if not o.is_empty():
				var i: int = o.keys()[guard % o.size()]
				if s.slide(i, int(o[i][0]) == 1) > 0:
					slides += 1
				if not s.can_clear() or not _greedy(s):
					f += check(false, "level %d unsolvable after a slide" % n)
					break
				if core and guard % 7 == 0 and not core.is_solvable(JSON.stringify(_as_level(s))):
					f += check(false, "Rust disagrees on level %d" % n)
			var free := s.free_arrows()
			if free.is_empty():
				f += check(false, "level %d stuck" % n)
				break
			s.remove(free[0])
		f += check(s.remaining == 0 and slides > 0, "level %d cleared with %d slides" % [n, slides])

	# Nothing to slide: no glow, nothing used.
	main._start_level(30)
	if main.board.state.slide_options().is_empty():
		Save.data["slides"] = 2
		main._use_slide()
		f += check(main.board.slide_mode and main.board.slide_opts.is_empty() and not main.board.slide_stuck.is_empty(), "nothing can move: blocked arrows still glow, mode on")
		var st0: int = main.board.slide_stuck.keys()[0]
		var hearts_a: int = main.hearts
		main.board._tap(st0)
		f += check(main.hearts == hearts_a and not main.board.anims.has(st0) and main.board.slide_mode, "tapping one never bounces or costs a heart")
		main._use_slide()
		f += check(not main.board.slide_mode and Save.item("slides") == 2 and Sfx.mood != Sfx.SLIDE_MOOD, "closing it uses nothing and brings the music back")
	# The booster in play, on the first level from 30 on with something to slide.
	var ln := 30
	main._start_level(ln)
	var b: BoardView = main.board
	while b.state.slide_options().is_empty() and ln < 60:
		ln += 1
		main._start_level(ln)
	f += check(main.slide_btn.visible, "Slide shows in levels")
	Save.data["coins"] = 1000
	Save.data["slides"] = 0
	main._use_slide()
	f += check(main.overlay.visible and Save.coins() == 1000 and not b.slide_mode, "at 0 a tap opens the quick shop, no coins taken")
	main.overlay.visible = false
	Save.data["slides"] = 2
	var mood_before: int = Sfx.mood
	var hearts0: int = main.hearts
	main._use_slide()
	f += check(b.slide_mode and not b.slide_opts.is_empty() and Sfx.mood == Sfx.SLIDE_MOOD, "slide mode glows and switches the music")
	var glowing_free := false
	for i in b.slide_opts:
		if b.state.is_free(i):
			glowing_free = true
	f += check(not glowing_free, "free arrows never glow")
	var all_blocked := true
	for i in b.state.arrows.size():
		if b.state.removed[i] or b.state.is_locked(i) or b.state.is_free(i):
			continue
		var bl := b.state.blocker(i)
		if not bl.is_empty() and int(bl[0]) != i and not (b.slide_opts.has(i) or b.slide_stuck.has(i)):
			all_blocked = false
	f += check(all_blocked, "every arrow that would hit another one glows")
	for i in b.slide_stuck:
		f += check(not b.slide_opts.has(i) and not b.state.is_free(i), "faint arrows are blocked and not slidable")
	if not b.slide_stuck.is_empty():
		var st: int = b.slide_stuck.keys()[0]
		var cells_st: Array = b.state.arrows[st]["cells"].duplicate()
		b._tap(st)
		f += check(b.slide_mode and b.state.arrows[st]["cells"] == cells_st and Save.item("slides") == 2, "tapping a faint arrow explains, moves nothing, uses nothing")
	var free := b.state.free_arrows()
	if not free.is_empty():
		var left := b.state.remaining
		b._tap(free[0])
		f += check(b.state.remaining == left and b.slide_mode and main.hearts == hearts0, "a free arrow can't be picked in slide mode")
	main._use_slide()
	f += check(not b.slide_mode and Save.item("slides") == 2 and Sfx.mood == mood_before, "tapping Slide again cancels for free")
	main._use_slide()
	if b.slide_opts.is_empty():
		f += check(false, "slide mode came back on")
		Save.data = saved
		return f
	var pick: int = b.slide_opts.keys()[0]
	var cells_before: Array = b.state.arrows[pick]["cells"].duplicate()
	var left2 := b.state.remaining
	b._tap(pick)
	f += check(b.state.arrows[pick]["cells"] != cells_before and b.state.remaining == left2, "the arrow moved forward and stayed on the board")
	f += check(not b.slide_mode and Save.item("slides") == 1 and main.hearts == hearts0, "one slide used, no heart lost")
	f += check(Sfx.mood == mood_before, "music back to the level's mood")
	f += check(b.state.slide_distance(pick) == 0 or not b.state.blocker(pick).is_empty(), "stopped against the blocker")
	# Undo still returns a heart after a slide.
	for i in b.state.arrows.size():
		if not b.state.removed[i] and not b.state.is_free(i) and not b.state.is_locked(i):
			b.anims.erase(i)
			b._tap(i)
			break
	f += check(main.hearts == hearts0 - 1, "a blocked tap still costs a heart")
	main._undo()
	f += check(main.hearts == hearts0, "undo returns it")
	# Finish the board and check the replay.
	var guard2 := 0
	while b.state.remaining > 0 and guard2 < 500:
		guard2 += 1
		var h := b.state.best_hint()
		if h < 0:
			break
		b.anims.erase(h)
		b._tap(h)
	f += check(b.state.remaining == 0, "board cleared after a slide")
	var r: Replay = b.replay
	var info := r.analyze()
	var has_slide := r.events.any(func(e): return e[1] == Replay.SLIDE)
	f += check(has_slide and not info.is_empty() and info[-1]["cleared"], "replay records the slide and still ends cleared")
	var back := Replay.decode(Replay.LINK_PREFIX + r.encode())
	f += check(back != null and back.events.any(func(e): return e[1] == Replay.SLIDE), "slide survives the replay link")
	if back:
		var info2 := back.analyze()
		f += check(not info2.is_empty() and info2[-1]["cleared"], "linked replay plays back to a clear")

	# Hidden where boosters are off or play is competitive.
	main._start_challenge(123456)
	f += check(not main.slide_btn.visible, "no Slide in friend challenges (no pay-to-win)")
	main._start_zen()
	f += check(not main.slide_btn.visible, "no Slide in Zen")
	main._show(main.home)
	Save.data = saved
	Save.save()
	print("SLIDE failures=", f)
	return f


func _snap(path: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	print("shot ", path)


## Pictures for the PR: `xvfb-run godot --path game --resolution 720x1440 -- --slide-shots <dir> [--lang ar]`.
func shots(main, dir: String, lang := "en") -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	await get_tree().create_timer(3.0).timeout
	if lang != "en":
		I18n.set_lang(lang)
	var t: Dictionary = Save.data.get("tips", {})
	for k in ["slide", "magnet", "xray", "help", "peek", "zoom", "lock", "key", "two_way", "chain", "coin", "picture"]:
		t[k] = true
	Save.data["tips"] = t
	Save.data["slides"] = 3
	Save.data["trained"] = true
	var ln := 12
	main._start_level(ln)
	while main.board.state.slide_options().size() < 2 and ln < 60:
		ln += 1
		main._start_level(ln)
	await get_tree().create_timer(2.5).timeout
	main._clear_toast()
	var chip: Node = main.play.get_node_or_null("PassRateChip")
	if chip:
		chip.queue_free()
	var b: BoardView = main.board
	await _snap(dir + "/%s-0-board.png" % lang)
	main._use_slide()
	await get_tree().create_timer(0.9).timeout
	await _snap(dir + "/%s-1-slide-mode.png" % lang)
	var pick: int = b.slide_opts.keys()[0]
	b._tap(pick)
	await get_tree().create_timer(0.12).timeout
	await _snap(dir + "/%s-2-sliding.png" % lang)
	await get_tree().create_timer(0.9).timeout
	await _snap(dir + "/%s-3-after.png" % lang)
	Save.data["slides"] = 0
	main._refresh_hud()
	main._use_slide()
	await get_tree().create_timer(0.4).timeout
	await _snap(dir + "/%s-4-quick-shop.png" % lang)
	main.overlay.visible = false
	main._open_legend()
	await get_tree().create_timer(0.4).timeout
	await _snap(dir + "/%s-5-legend.png" % lang)
	get_tree().quit()
