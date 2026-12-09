extends "res://tests/shots.gd"

func run(main, out: String) -> void:
	dir = out
	DirAccess.make_dir_recursive_absolute(dir)
	Save.data["trained"] = true
	await get_tree().process_frame
	var fr: FreeRun = main.free_run
	fr.settings = fr.DEFAULTS.duplicate()
	fr.settings.merge({"two_way": true, "chain": true, "coin": true, "difficulty": 3, "infinite": true}, true)
	fr.open()
	await _snap(main, "setup")
	for d in [0, 3]:
		fr.settings["difficulty"] = d
		fr.run_seed = 4242
		fr.start(false)
		await _snap(main, "play-d%d" % d, 1.8)
	# Expert after 20 clears in Infinite.
	for k in 20:
		main.board._tap(main.board.state.best_hint())
		await get_tree().create_timer(0.2).timeout
	await _snap(main, "play-d3-after20", 1.0)
	get_tree().quit()
