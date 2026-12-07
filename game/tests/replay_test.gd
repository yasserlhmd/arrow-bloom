extends Node
## Replay checks, run from the smoke test: the moves recorded while playing
## rebuild the same game, survive the link round trip, and the clip screen
## opens and closes.

func run(main) -> int:
	var failures := 0
	for n in [3, 31, 64]:
		main._start_level(n)
		var b: BoardView = main.board
		var s: PuzzleState = b.state
		var wrong := false
		var guard := 0
		main.elapsed = 0.0
		while s.remaining > 0 and guard < 500:
			guard += 1
			main.elapsed += 0.7
			if not wrong:
				for i in s.arrows.size():
					if not s.removed[i] and not s.is_free(i) and not s.is_locked(i):
						b._tap(i)
						wrong = true
						break
				main._undo()
			var h := s.best_hint()
			if h < 0:
				break
			b.anims.erase(h)
			b._tap(h)
		var r: Replay = b.replay
		var info := r.analyze()
		if r.is_empty() or info.is_empty() or not info[-1]["cleared"]:
			failures += 1
			print("FAIL replay analyze level ", n)
		if info.filter(func(x): return x["wrong"]).size() < 1:
			failures += 1
			print("FAIL replay saw no wrong tap, level ", n)
		# Link round trip.
		var code := r.encode(ReplayStage.DEFAULT_OPTS ^ ReplayStage.SHOW_MISTAKES)
		var back := Replay.decode(Replay.LINK_PREFIX + code)
		if back == null or back.events.size() != r.events.size() or back.level.get("arrows", []).size() != r.level.get("arrows", []).size():
			failures += 1
			print("FAIL replay link level ", n, " len ", code.length())
		else:
			for k in r.events.size():
				var e1: Array = r.events[k]
				var e2: Array = back.events[k]
				if e1[1] != e2[1] or e1[2] != e2[2] or e1[3] != e2[3] or absf(e1[0] - e2[0]) > 0.011:
					failures += 1
					print("FAIL replay event ", k, " ", e1, " vs ", e2)
					break
			if back.link_opts != ReplayStage.DEFAULT_OPTS ^ ReplayStage.SHOW_MISTAKES or back.title != r.title:
				failures += 1
				print("FAIL replay link meta ", back.link_opts, " ", back.title)
		print("replay level ", n, ": ", r.events.size(), " events, link ", code.length(), " chars")
		# The clip screen: whole level and last moments, then skip to the end.
		var st: ReplayStudio = ReplayStudio.open(main, r)
		await get_tree().process_frame
		await get_tree().process_frame
		st._set_length(true)
		st._toggle(ReplayStage.SHOW_MISTAKES)
		st._toggle(ReplayStage.SHOW_MISTAKES)
		st.stage.prepare(r, ReplayStage.DEFAULT_OPTS, r.duration() + 1.0)
		st.stage.play()
		if st.stage.board.state.remaining != 0:
			failures += 1
			print("FAIL replay fast-forward level ", n, " left ", st.stage.board.state.remaining)
		st.stage.prepare(r, ReplayStage.DEFAULT_OPTS & ~ReplayStage.SHOW_MISTAKES)
		var wrong_left := 0
		for e in st.stage.timeline:
			if st.stage.info[e["k"]]["wrong"]:
				wrong_left += 1
		if wrong_left > 0:
			failures += 1
			print("FAIL hidden mistakes still in clip, level ", n)
		st.close()
		await get_tree().process_frame
		if Sfx.hush or Sfx.replaying:
			failures += 1
			print("FAIL sound left muted after the clip screen")
	# A broken link must not crash.
	if Replay.decode("#r-garbage!!") != null:
		failures += 1
		print("FAIL bad link decoded")
	main._show(main.home)
	print("REPLAY failures=", failures)
	return failures
