extends Node
## Screenshots of profile, age question and privacy: godot --path game -- --profile-shots <dir>


func _snap(path: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	print("shot ", path)


func run(main, dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	await get_tree().create_timer(0.5).timeout
	Save.data["trained"] = true
	main._refresh_home()
	main._show(main.home)
	await get_tree().create_timer(0.4).timeout
	await _snap(dir + "/p0-home.png")
	Profile.open(main)
	await get_tree().create_timer(0.5).timeout
	await _snap(dir + "/p1-profile.png")
	Profile._p()["social_asked"] = false
	Profile.social_moment(main, func(): pass)
	await get_tree().create_timer(0.5).timeout
	await _snap(dir + "/p2-social.png")
	Save.data.erase("privacy")
	Privacy.open_age_gate(main, func(): pass)
	await get_tree().create_timer(0.5).timeout
	await _snap(dir + "/p3-age.png")
	Privacy.open_settings(main)
	await get_tree().create_timer(0.5).timeout
	await _snap(dir + "/p4-privacy.png")
	Profile.open_help_card(main)
	await get_tree().create_timer(0.5).timeout
	await _snap(dir + "/p5-help.png")
	Privacy.set_answer(1990, 1, true)
	Save.data["gift_day"] = ""
	main._refresh_home()
	Inbox.open(main, "gifts")
	await get_tree().create_timer(0.5).timeout
	await _snap(dir + "/p10-inbox.png")
	Save.data["coins"] = 800
	Skins.open(main)
	await get_tree().create_timer(0.5).timeout
	await _snap(dir + "/p11-skins.png")
	Skins.unlock("teal")
	Skins.set_current("outline")
	Skins.unlock("outline")
	main.overlay.visible = false
	main._start_level(25)
	await get_tree().create_timer(0.6).timeout
	await _snap(dir + "/p12-skin-play.png")
	main._show(main.home)
	for k in 30:
		SeasonPass.earn("level_win")
	SeasonPass.open(main)
	await get_tree().create_timer(0.5).timeout
	await _snap(dir + "/p13-pass.png")
	Plus.open(main)
	await get_tree().create_timer(0.5).timeout
	await _snap(dir + "/p14-plus.png")
	I18n.set_lang("ar")
	main.overlay.visible = false
	Profile.open(main)
	await get_tree().create_timer(0.5).timeout
	await _snap(dir + "/p6-profile-ar.png")
	I18n.set_lang("en")
	main.overlay.visible = false
	Save.data["magnets"] = 0
	Save.data["xrays"] = 2
	Save.data["hints"] = 4
	main._start_level(19)
	await get_tree().create_timer(0.8).timeout
	main.board.floaters.append({"text": main.tr("Combo x%d") % 5, "p": main.board.size / 2, "life": 0.8})
	main.board.queue_redraw()
	await get_tree().create_timer(0.05).timeout
	await _snap(dir + "/p7-play.png")
	main._use_magnet()
	await get_tree().create_timer(0.5).timeout
	await _snap(dir + "/p8-quickshop.png")
	main.overlay.visible = false
	main.elapsed = 48.0
	main.combos_hit = 3
	main.aids_used = 1
	main._on_cleared()
	await get_tree().create_timer(1.4).timeout
	await _snap(dir + "/p9-win.png")
	get_tree().quit()
