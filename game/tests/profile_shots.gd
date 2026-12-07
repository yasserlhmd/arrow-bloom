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
	I18n.set_lang("ar")
	main.overlay.visible = false
	Profile.open(main)
	await get_tree().create_timer(0.5).timeout
	await _snap(dir + "/p6-profile-ar.png")
	get_tree().quit()
