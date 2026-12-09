extends Node
## Screenshots of Words to know and the clear bloom:
## godot --path game --resolution 720x1440 -- --words-shots <dir> [--lang ar]


func _snap(path: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	print("shot ", path)


func run(main, dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	await get_tree().create_timer(0.6).timeout
	Save.data["level"] = 12
	main.academy.open()
	await get_tree().create_timer(0.4).timeout
	await _snap(dir + "/w1-academy-hub.png")
	main.academy.open_words(main.academy.open)
	await get_tree().create_timer(0.5).timeout
	await _snap(dir + "/w2-words-page.png")
	main.academy.open_words(main.academy.open, "Helpers")
	await get_tree().create_timer(0.5).timeout
	await _snap(dir + "/w3-words-helpers.png")
	# A level: petals where arrows left, then the bloom on clear.
	main._start_level(11)
	await get_tree().create_timer(1.6).timeout
	main.overlay.visible = false
	main._open_legend()
	await get_tree().create_timer(0.3).timeout
	await _snap(dir + "/w4-legend.png")
	main._open_words_panel()
	await get_tree().create_timer(0.5).timeout
	await _snap(dir + "/w5-legend-words.png")
	main.overlay.visible = false
	var b: BoardView = main.board
	var n := b.state.arrows.size()
	for k in n:
		var i: int = b.state.best_hint()
		if i < 0:
			break
		b._tap(i)
		await get_tree().create_timer(0.25).timeout
		if k == n / 2:
			await get_tree().create_timer(0.5).timeout
			await _snap(dir + "/w6-petals.png")
	# The board clears 0.55 s after the last tap; the result card comes 0.9 s later.
	await get_tree().create_timer(0.55 + 0.45).timeout
	await _snap(dir + "/w7-bloom.png")
	await get_tree().create_timer(2.5).timeout
	await _snap(dir + "/w8-result.png")
	get_tree().quit()
