extends Node
## Screenshots of the Academy: godot --path game -- --academy-shots <dir>


func _snap(path: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	print("shot ", path)


func run(main, dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	var ac: Academy = main.academy
	await get_tree().create_timer(0.5).timeout
	ac.unlock("lock")
	ac.unlock("fdir")
	ac._s("can")["medal"] = 2
	ac._s("dir")["medal"] = 3
	ac._s("head")["medal"] = 1
	main._refresh_home()
	main._show(main.home)
	await get_tree().create_timer(0.4).timeout
	await _snap(dir + "/a0-home.png")
	ac.open()
	await get_tree().create_timer(0.4).timeout
	await _snap(dir + "/a1-hub.png")
	ac.open_lesson("dir")
	await get_tree().create_timer(2.2).timeout
	await _snap(dir + "/a2-lesson-dir.png")
	ac.open_lesson("fdir")
	await get_tree().create_timer(0.2).timeout
	ac._show_step(3)
	await get_tree().create_timer(4.5).timeout
	await _snap(dir + "/a3-lesson-scan.png")
	ac.open_lesson("solve")
	await get_tree().create_timer(0.2).timeout
	ac._show_step(2)
	await get_tree().create_timer(1.6).timeout
	await _snap(dir + "/a4-lesson-waves.png")
	ac.open_lesson("head")
	await get_tree().create_timer(0.2).timeout
	ac._show_step(1)
	await get_tree().create_timer(2.0).timeout
	await _snap(dir + "/a5-lesson-trace.png")
	var n := 6
	for id in ["dir", "head", "can", "blk", "free", "new", "two", "lock", "chn", "tgt"]:
		ac.start_session("practice", id)
		ac._t[id] = 0.5
		await get_tree().create_timer(0.3).timeout
		ac._qi = 0
		ac._next_question()
		await get_tree().create_timer(0.3).timeout
		await _snap(dir + "/b%d-q-%s.png" % [n, id])
		ac._check(false)
		await get_tree().create_timer(0.6).timeout
		await _snap(dir + "/b%d-q-%s-explain.png" % [n, id])
		n += 1
	ac.start_session("practice", "dir")
	await get_tree().create_timer(0.2).timeout
	for k in 10:
		ac._check(true)
		ac._qi += 1
		ac._next_question()
	await get_tree().create_timer(0.4).timeout
	await _snap(dir + "/c1-results.png")
	get_tree().quit()
