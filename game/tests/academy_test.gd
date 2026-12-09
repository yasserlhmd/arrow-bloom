extends Node
## Academy checks, run from the smoke test:
## - every lesson board loads, and every demo step points at real arrows;
## - every skill makes questions at every difficulty, and their answers agree
##   with the game's own rules (PuzzleState);
## - "Why did I lose?" names a real skill;
## - the screens open, a lesson steps through, practice gives Bronze, the
##   mastery check gives Gold, the daily quiz pays once;
## - Words to know opens from the hub and the legend, at the asked group.


func check(ok: bool, what: String) -> int:
	if not ok:
		print("ACADEMY FAIL ", what)
	return 0 if ok else 1


func run(main) -> int:
	var f := 0
	var ac: Academy = main.academy
	f += check(ac.skills.size() == 15, "15 skills loaded")
	var saved: Dictionary = Save.data.duplicate(true)

	# Lesson boards and demo targets.
	for s in ac.skills:
		for st in s["steps"]:
			var b := AcademyEngine.lesson_board(st["b"])
			f += check(b["arrows"].size() > 0, "%s lesson board has arrows" % s["id"])
			var lvl := AcademyEngine.to_level(b)
			var ps := PuzzleState.new()
			ps.setup(lvl)
			for c in st.get("demo", []):
				if c.size() > 1 and String(c[0]) not in ["scan", "scanAll"]:
					f += check(int(c[1]) < b["arrows"].size(), "%s demo %s targets a real arrow" % [s["id"], c[0]])
			for i in st.get("hl", []):
				f += check(int(i) < b["arrows"].size(), "%s highlight is a real arrow" % s["id"])

	# Questions at every difficulty, checked against PuzzleState.
	var made := 0
	for s in ac.skills:
		var id: String = s["id"]
		for t in [0.0, 0.3, 0.6, 0.9]:
			for seed in [3, 11]:
				var q := AcademyEngine.build(id, seed, t)
				if q.is_empty():
					f += check(false, "%s makes a question at t=%.1f seed %d" % [id, t, seed])
					continue
				made += 1
				var b: Dictionary = q["b"]
				var ps := PuzzleState.new()
				ps.setup(AcademyEngine.to_level(b))
				var eng_free := AcademyEngine.free_list(b, AcademyEngine.none_removed(b))
				var game_free := ps.free_arrows()
				eng_free.sort()
				var gf := Array(game_free)
				gf.sort()
				f += check(eng_free == gf, "%s free arrows match the game rules" % id)
				match q["ask"]:
					"yn":
						if id == "can":
							f += check(bool(q["ans"]) == ps.blocker(int(q["hl"])).is_empty(), "can answer matches the game")
					"tap_arrow":
						f += check(int(q["ans"]) == int(ps.blocker(int(q["hl"]))[0]), "blk answer matches the game")
					"multi":
						f += check(q.get("allow_none", false) or not q["set"].is_empty(), "%s multi has answers" % id)
					"play":
						f += check(AcademyEngine.solvable(b, q.get("chains", false)), "%s play board can be cleared" % id)
	print("ACADEMY questions=", made)

	# Why did I lose?
	var q2 := AcademyEngine.build("blk", 5, 0.5)
	var ps2 := PuzzleState.new()
	ps2.setup(AcademyEngine.to_level(q2["b"]))
	var d := ac.diagnose(ps2, int(q2["hl"]), false)
	f += check(ac.by_id.has(d[0]) and String(d[1]) != "", "diagnose names a skill")

	# Screens.
	Save.data.erase("academy")
	ac.open()
	await get_tree().process_frame
	f += check(ac.screen != null and ac.screen.visible, "academy hub opens")
	f += check(ac.is_unlocked("dir") and not ac.is_unlocked("lock"), "first chapter open, special arrows closed")
	var lock_level := {"tags": [], "arrows": []}
	var ps3 := PuzzleState.new()
	ps3.setup(AcademyEngine.to_level(AcademyEngine.build("lock", 7, 0.8)["b"]))
	ac.on_board(lock_level, ps3)
	f += check(ac.is_unlocked("lock") and ac.has_news(), "a level with locks unlocks the lock lesson")
	ac.on_board({"tags": ["spiral"], "arrows": []}, ps2)
	ac.open_lesson("dir")
	await get_tree().create_timer(0.3).timeout
	for k in 7:
		ac._show_step(k)
		await get_tree().process_frame
	f += check(ac._step == 6, "lesson steps through")
	ac._next_step()  # last step: lesson done, practice starts
	await get_tree().create_timer(0.2).timeout
	f += check(ac._kind == "practice" and ac._s("dir")["lesson"], "lesson leads to practice")
	for k in Academy.PRACTICE_N:
		await get_tree().process_frame
		ac._check(true)
		ac._qi += 1
		ac._next_question()
	f += check(ac.medal("dir") == 1, "8+ of 10 gives Bronze")
	ac.start_session("mastery", "dir")
	await get_tree().create_timer(0.2).timeout
	for k in Academy.MASTERY_N:
		await get_tree().process_frame
		ac._check(true)
		ac._qi += 1
		ac._next_question()
	f += check(ac.medal("dir") == 3, "5 of 5 quickly gives Gold")
	var coins := Save.coins()
	ac.start_session("daily", "")
	await get_tree().create_timer(0.2).timeout
	for k in Academy.DAILY_N:
		await get_tree().process_frame
		ac._check(k != 2)
		ac._qi += 1
		ac._next_question()
	f += check(Save.coins() == coins + Academy.daily_coins() and not ac.daily_ready(), "daily quiz pays once")
	ac.note_fail("L5", 0, false)
	ac.note_fail("L5", 0, false)
	f += check(ac.fails_for("L5") == 2, "fails are counted per level")
	var m := Academy.merge({"daily": "2026-12-01", "skills": {"dir": {"medal": 3, "lesson": true}}},
		{"daily": "2026-12-05", "skills": {"dir": {"medal": 1, "box": 2}, "lock": {"unlocked": true}}}, true)
	f += check(m["daily"] == "2026-12-05" and m["skills"]["dir"]["medal"] == 3 and m["skills"]["dir"]["lesson"] and m["skills"]["lock"]["unlocked"], "cloud merge keeps the best of both")
	# Words to know: the glossary page, its legend panel, and level gating.
	f += check(Words.data().size() == 5 and Words.count() >= 50, "words.json has 5 groups and every word")
	for g in Words.data():
		for w in g["words"]:
			f += check(w["w"] != "" and w["d"] != "" and w["icon"] != "", "word %s is complete" % w["w"])
	Save.data["level"] = 1
	f += check(not Words.is_open({"needs": "level:5"}) and Words.is_open({"needs": ""}), "Hard words wait for level 5")
	ac.open(); await get_tree().process_frame
	f += check(ac.screen.find_child("WordsButton", true, false) != null, "hub shows Words to know")
	ac.open_words(ac.open, "Arrow types")
	await get_tree().create_timer(0.2).timeout
	var wl: ScrollContainer = ac.screen.find_child("Words", true, false)
	f += check(wl != null and wl.get_child(0).get_child_count() >= 55, "Words to know page lists the words")
	f += check(wl != null and wl.scroll_vertical > 0, "page opens at the asked group")
	main._open_words_panel()
	await get_tree().process_frame
	f += check(main.overlay.visible and main.overlay.find_child("Words", true, false) != null, "? legend opens the words panel")
	main.overlay.visible = false
	main._show(main.home)
	Save.data = saved
	Save.save()
	print("ACADEMY failures=", f)
	return f
