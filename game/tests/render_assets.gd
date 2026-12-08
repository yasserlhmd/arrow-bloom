extends Node
## Renders the boot splash image from the same code as the in-game splash.
## Run with a display:  xvfb-run godot --path game -- --render-splash game/art/splash.png


func run(main, out: String) -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(720, 1280)
	vp.transparent_bg = false
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var bg := ColorRect.new()
	bg.color = Color("#F5F1EA")
	bg.size = Vector2(vp.size)
	vp.add_child(bg)
	var art = main.SplashArt.new()
	art.font = main.ui_theme.default_font
	art.size = Vector2(vp.size)
	art.full = true
	art.bud = true   # boot picture = the loader's first frame (the closed bud)
	vp.add_child(art)
	add_child(vp)
	for i in 4:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png(out)
	print("RENDERED ", out)
	get_tree().quit()
