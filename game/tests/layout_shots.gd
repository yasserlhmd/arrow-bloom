extends Node
## Screenshots of every screen at the current window size, for checking the
## layout on phones, foldables, tablets, monitors and TVs.
##   xvfb-run -s "-screen 0 4000x2400x24" godot --path game --resolution 2208x1840 -- --layout-shots /tmp/l/fold-open
## Add --live to also resize the window mid-game (folded -> unfolded).

var dir := ""
var max_w := 900


func _snap(main, name: String, wait := 0.7) -> void:
	await get_tree().create_timer(wait).timeout
	main.guide.clear()
	await RenderingServer.frame_post_draw
	var img: Image = main.get_viewport().get_texture().get_image()
	if img.get_width() > max_w:
		img.resize(max_w, int(img.get_height() * float(max_w) / img.get_width()), Image.INTERPOLATE_LANCZOS)
	img.save_png(dir.path_join(name + ".png"))
	print("shot ", name, " ", main.get_viewport().get_visible_rect().size)


func _play_some(main, frac: float) -> void:
	var b: BoardView = main.board
	var s: PuzzleState = b.state
	var goal := int(s.arrows.size() * frac)
	for k in goal:
		var h := s.best_hint()
		if h < 0:
			break
		b.anims.erase(h)
		b._tap(h)


func run(main, out: String, live: bool) -> void:
	dir = out
	DirAccess.make_dir_recursive_absolute(dir)
	await get_tree().process_frame
	Save.data["level"] = 58
	Save.data["coins"] = 640
	Save.data["streak"] = 4
	Save.data["trained"] = true
	var args := OS.get_cmdline_user_args()
	var st: Dictionary = Save.data.get("settings", {})
	st["text_size"] = int(args[args.find("--text-size") + 1]) if "--text-size" in args else 0
	Save.data["settings"] = st
	Layout._update()
	await get_tree().create_timer(0.3).timeout
	for n in range(1, 58):
		Save.data["stars"][str(n)] = 3 if n % 4 else 2
	if live:
		await _live(main)
		return
	if "--play-only" in args:
		await _play_only(main, args)
		return
	if "--popups-only" in args:
		await _popups(main)
		return
	main._splash()
	await _snap(main, "00-splash", 3.0)
	await _snap(main, "00b-splash-ready", 2.5)
	if "--splash-only" in args:
		get_tree().quit()
		return
	if main.has_node("Splash"):
		main.get_node("Splash").free()   # the loader waits for a tap
	main._show(main.home)
	await _snap(main, "01-home", 3.0)
	main._open_map()
	await _snap(main, "02-map", 1.0)
	main._open_shop()
	await _snap(main, "03-shop")
	main._open_album()
	await _snap(main, "04-album")
	main._show(main.home)
	main._open_settings()
	await _snap(main, "05-settings")
	for sec in ["audio", "gameplay", "display", "controls", "account", "privacy", "help", "about", "danger"]:
		main.settings_screen._open_section(sec)
		await _snap(main, "05-settings-" + sec, 0.9)
	main.settings_screen._set_query("zoom")
	await _snap(main, "05-settings-search")
	main.settings_screen.close()
	if "--settings-only" in args:
		get_tree().quit()
		return
	main.overlay.visible = false
	main._start_level(47)
	_play_some(main, 0.25)
	await _snap(main, "06-play", 2.4)
	main._pause()
	await _snap(main, "07-pause")
	main.overlay.visible = false
	main._start_training(1)
	await _snap(main, "08-training", 1.2)
	main._start_level(3)
	var s: PuzzleState = main.board.state
	while s.remaining > 0:
		var h := s.best_hint()
		if h < 0:
			break
		main.board._tap(h)
		await get_tree().create_timer(0.05).timeout
	await _snap(main, "09-win", 2.5)
	if main.board.replay and not main.board.replay.is_empty():
		ReplayStudio.open(main, main.board.replay)
		await _snap(main, "10-clips", 1.5)
		for c in main.get_children():
			if c is ReplayStudio:
				c.close()
	main.overlay.visible = false
	var fr: FreeRun = main.free_run
	fr.open()
	await _snap(main, "11-free-run")
	fr.open_editor()
	var ed: BoardEditor = fr.editor
	ed.w = 7
	ed.h = 8
	ed.autofill()
	await _snap(main, "12-editor")
	fr.hall.open(3)
	await _snap(main, "13-hall", 1.0)
	main.open_online()
	await _snap(main, "14-online", 1.2)
	if main.online_screen:
		main.online_screen.queue_free()
		main.online_screen = null
	main._show(main.home)
	main.academy.open()
	await _snap(main, "15-academy", 1.0)
	main.academy.open_lesson("dir")
	await _snap(main, "16-academy-lesson", 1.5)
	get_tree().quit()


## Inbox and What's new over Home (add --popups-only).
func _popups(main) -> void:
	if main.has_node("Splash"):
		main.get_node("Splash").free()
	main._show(main.home)
	await get_tree().create_timer(1.0).timeout
	Inbox.open(main, "news")
	await _snap(main, "17-inbox-news", 1.0)
	Inbox.open(main, "gifts")
	await _snap(main, "17b-inbox-gifts", 1.0)
	main.tester.show_whats_new(Tester.notes().slice(0, 3))
	await _snap(main, "18-whats-new", 1.0)
	main.tester.whats_new._turn(1)
	await _snap(main, "18b-whats-new-next", 0.6)
	main.tester.whats_new.show_all(true)
	await _snap(main, "19-all-updates", 1.0)
	get_tree().quit()


## Folded phone -> unfolded -> landscape, all mid-game.
func _live(main) -> void:
	var win := get_window()
	main._start_level(47)
	_play_some(main, 0.2)
	var sizes := [Vector2i(540, 1200), Vector2i(1100, 920), Vector2i(1600, 900), Vector2i(700, 1240)]
	for k in sizes.size():
		win.size = sizes[k]
		await _snap(main, "live-%d-play-%dx%d" % [k, sizes[k].x, sizes[k].y], 1.0)
	main._show(main.home)
	for k in sizes.size():
		win.size = sizes[k]
		await _snap(main, "live-%d-home-%dx%d" % [k, sizes[k].x, sizes[k].y], 1.0)
	get_tree().quit()


## Just the play screen: --play-only [--theme dark] [--level 16]. Also shows
## a combo popup so its contrast can be checked.
func _play_only(main, args: PackedStringArray) -> void:
	if "--theme" in args:
		var key: String = args[args.find("--theme") + 1]
		Save.data["theme"] = key
		main.pal = Palette.get_theme(key)
		main._apply_theme()
	var lv := int(args[args.find("--level") + 1]) if "--level" in args else 47
	main._start_level(lv)
	_play_some(main, 0.25)
	await get_tree().create_timer(1.6).timeout
	var b: BoardView = main.board
	var p := b.size / 2
	b.floaters.append({"text": tr("Combo x%d") % 4, "p": p, "life": 0.7})
	await _snap(main, "06-play", 0.05)
	main._leave_play(func(): main._show(main.home))
	await _snap(main, "06b-leave-confirm", 0.6)
	get_tree().quit()
