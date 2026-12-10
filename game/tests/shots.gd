extends Node
## Store screenshots and a share card, rendered by the real game.
## Run with a display (xvfb-run works):
##   godot --path game --resolution 1080x1920 -- --shots /tmp/shots

var dir := ""


func _snap(main, name: String, wait := 0.8) -> void:
	await get_tree().create_timer(wait).timeout
	_hide_chips(main)
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	main.get_viewport().get_texture().get_image().save_png(dir.path_join(name + ".png"))
	print("shot ", name)


func _play_some(main, frac: float) -> void:
	var b: BoardView = main.board
	var s: PuzzleState = b.state
	var goal := int(s.arrows.size() * frac)
	var done := 0
	while done < goal:
		var h := s.best_hint()
		if h < 0:
			break
		b.anims.erase(h)
		b._tap(h)
		done += 1


func run(main, out: String) -> void:
	dir = out
	OS.low_processor_usage_mode = false   # static screens must still draw a frame
	DirAccess.make_dir_recursive_absolute(dir)
	await get_tree().process_frame
	Save.data["level"] = 58
	Save.data["coins"] = 640
	Save.data["streak"] = 4
	for n in range(1, 58):
		Save.data["stars"][str(n)] = 3 if n % 4 else 2
	for shp in ["heart", "house", "fish", "tree", "cat", "diamond", "mushroom", "star", "cup", "rocket", "flower", "umbrella", "crown", "anchor"]:
		Save.data["pictures"][shp] = true
	# A returning player's calm Home: no What's new, welcome card or tips.
	Save.data["news_seen"] = main.tester.version()
	Save.data["welcome_day"] = Time.get_date_string_from_system()
	Save.data["trained"] = true
	main.overlay.visible = false
	main._show(main.home)
	main.overlay.visible = false
	await _snap(main, "1-home")
	main._start_level(56)        # butterfly picture board
	_play_some(main, 0.85)
	await _snap(main, "2-picture-board", 2.6)
	main._start_level(45)        # a Hard level
	_play_some(main, 0.2)
	await _snap(main, "3-hard-board", 2.6)
	main._open_map()
	await _snap(main, "4-levels", 1.2)
	main._open_album()
	await _snap(main, "5-album")
	for shp in ["flower", "cat"]:
		var png: PackedByteArray = await main._render_share_png(shp)
		print("share ", shp, " bytes ", png.size())
		var f := FileAccess.open(dir.path_join("share-%s.png" % shp), FileAccess.WRITE)
		f.store_buffer(png)
		f.close()
	await _review(main)
	print("SHOTS done ", dir)


## The pass-rate pill and first-time tips are for a first look, not the store.
func _hide_chips(main) -> void:
	for c in main.find_children("*", "", true, false):
		if c is PassRateChip:
			c.queue_free()
	main.guide.clear()


## Extra shots of the round 8 screens for review.
func _review(main) -> void:
	main._open_shop()
	await _snap(main, "6-shop")
	main._start_zen()
	var b: BoardView = main.board
	var s: PuzzleState = b.state
	_play_some(main, 0.15)
	for i in s.arrows.size():
		if not s.removed[i] and not s.is_free(i) and not s.is_locked(i):
			b._tap(i)
			break
	await _snap(main, "7-zen-armed", 1.2)
	var saved: Dictionary = Save.data.duplicate(true)
	Save.data["level"] = 1
	Save.data["trained"] = false
	Save.data["stars"] = {}
	main._show(main.home)
	await _snap(main, "8-home-first-time")
	main._start_training(1)
	await _snap(main, "9-training", 1.2)
	main._start_training(Training.count() - 1)
	await get_tree().create_timer(0.6).timeout
	var tb: BoardView = main.board
	tb.peek = 9
	tb._peek_t = 1.0
	await _snap(main, "13-training-peek", 0.4)
	tb.peek = -1
	main._start_level(47)
	main.board.zoom_at(main.board.size / 2, 2.0)
	await _snap(main, "14-zoomed-fit", 0.8)
	main._start_level(12)
	Save.data = saved
	_play_some(main, 0.4)
	await _snap(main, "10-play-header", 1.6)
	main._open_settings()
	await _snap(main, "12-settings", 0.6)
	main.overlay.visible = false
	main._splash()
	await _snap(main, "11-splash", 0.75)
	get_tree().quit()


## Scripted play for a short gameplay clip. Record it with Godot's movie mode:
##   godot --path game --resolution 1080x1920 --write-movie /tmp/demo.avi --fixed-fps 30 -- --demo
func demo(main) -> void:
	await get_tree().process_frame
	Save.data["level"] = 41
	Save.data["coins"] = 640
	for lv in [40, 23]:
		main._start_level(lv)
		await get_tree().create_timer(1.2).timeout
		var b: BoardView = main.board
		var s: PuzzleState = b.state
		var wrong := false
		while s.remaining > 0:
			var h := s.best_hint()
			if not wrong and s.remaining < s.arrows.size() * 0.7:
				for i in s.arrows.size():
					if not s.removed[i] and not s.is_free(i):
						b._tap(i)
						wrong = true
						break
				await get_tree().create_timer(0.7).timeout
				continue
			if h < 0:
				break
			b._tap(h)
			await get_tree().create_timer(0.32).timeout
		await get_tree().create_timer(2.6).timeout
	get_tree().quit()


## The level-clear celebration: a new picture level at full length into
## "Next level", then a replay of a beaten level (quick) with a tap to skip.
## With a folder, saves stills of the card instead.
##   godot --path game --resolution 1080x1920 --write-movie /tmp/win.avi --fixed-fps 30 -- --win-demo
func win_demo(main, out: String) -> void:
	await get_tree().process_frame
	Save.data["trained"] = true
	Save.data["coins"] = 640
	if out != "":
		dir = out
		DirAccess.make_dir_recursive_absolute(dir)
		if OS.get_environment("WIN_THEME") != "":
			Save.data["theme"] = OS.get_environment("WIN_THEME")
			main.pal = Palette.get_theme(Save.data["theme"])
			main._apply_theme()
		if OS.get_environment("WIN_CALM") != "":
			Sfx.reduced_motion = true
		Save.data["level"] = 36
		# First board of the day on a 5-day streak: "Day 6 kept!" on the card,
		# and this board's seed kept for a result-card shower.
		Save.data["play_days"] = [Save._date(-5), Save._date(-4), Save._date(-3), Save._date(-2), Save._date(-1)]
		Save.data["streak"] = 5
		main._start_level(36)
		main.drops.pending_shower = OS.get_environment("WIN_SHOWER") != ""
		await get_tree().create_timer(1.0).timeout
		await _clear(main, 0.05)
		await _snap(main, "win-1-wave", 0.75)
		await _snap(main, "win-2-card", 1.9)
		if main.drops.pending_shower or OS.get_environment("WIN_SHOWER") != "":
			for i in 5:
				await _snap(main, "win-3-shower-%d" % i, 0.35)
		get_tree().quit()
		return
	Save.data["level"] = 52
	main._start_level(52)
	await get_tree().create_timer(1.3).timeout
	await _clear(main, 0.2)
	await get_tree().create_timer(4.2).timeout
	main._win_transition(main._next_level)
	await get_tree().create_timer(2.0).timeout
	main._start_level(4)
	await get_tree().create_timer(1.1).timeout
	await _clear(main, 0.18)
	await get_tree().create_timer(2.6).timeout
	main._start_level(8)
	await get_tree().create_timer(1.1).timeout
	await _clear(main, 0.14)
	await get_tree().create_timer(0.35).timeout
	# A tap during the celebration jumps straight to the card.
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = main.size / 2
	main.get_viewport().push_input(ev)
	await get_tree().create_timer(2.2).timeout
	get_tree().quit()


func _clear(main, gap: float) -> void:
	var b: BoardView = main.board
	var s: PuzzleState = b.state
	while s.remaining > 0:
		var h := s.best_hint()
		if h < 0:
			break
		b._tap(h)
		await get_tree().create_timer(gap if s.remaining > 2 else gap * 2.2).timeout


## Free run setup, Infinite play, the editor and its share panel.
##   godot --path game -- --shots-free /tmp/free
func free_run(main, out: String) -> void:
	dir = out
	DirAccess.make_dir_recursive_absolute(dir)
	Save.data["level"] = 20
	Save.data["trained"] = true
	await get_tree().process_frame
	main._show(main.home)
	await _snap(main, "f1-home", 1.0)
	var fr: FreeRun = main.free_run
	fr.settings.merge({"width": 8, "height": 10, "arrows": 22, "two_way": true, "lock": true, "coin": false, "chain": true, "difficulty": 2, "infinite": true}, true)
	fr.open()
	await _snap(main, "f2-setup")
	fr.start(true)
	await get_tree().create_timer(1.6).timeout
	for k in 6:
		var h: int = main.board.state.best_hint()
		main.board._tap(h)
		await get_tree().create_timer(0.25).timeout
	await _snap(main, "f3-infinite", 0.35)
	fr.open_editor()
	var ed: BoardEditor = fr.editor
	ed.w = 7
	ed.h = 8
	ed.autofill()
	ed.tool = "erase"
	ed.tap_cell(Vector2i(3, 3))
	ed.tool = "draw"
	ed.add_path([Vector2i(0, 7), Vector2i(1, 7)])
	await _snap(main, "f4-editor")
	ed.beaten(ed.level())
	ed._changed()
	ed.share()
	await _snap(main, "f5-share", 0.5)
	main.overlay.visible = false
	# Puzzle Hall with sample boards (offline shot, no server).
	var hall: PuzzleHall = fr.hall
	hall.open(3)
	await _snap(main, "f7-classics", 1.0)
	var now := int(Time.get_unix_time_from_system())
	var names := [["Spiral Garden", "Lina", 60, 44, 12, 25], ["Lock and Key", "Omar", 34, 26, 6, 15], ["Blue Maze", "Sara", 22, 18, 9, 4], ["First try", "Yousef", 12, 7, 2, 3]]
	hall.items = []
	for k in names.size():
		var p := fr.params()
		p.merge({"width": 6 + k, "height": 7 + k, "arrows": 12 + k * 4, "two_way": k % 2 == 0, "lock": k == 1, "seed": 50 + k}, true)
		var l := LevelSource.custom_board(p)
		var n: Array = names[k]
		var agg := {"players": n[2], "plays": n[2] + n[3], "finishers": n[3], "first_try": n[4], "likes": n[5], "reports": 0, "replays": n[3], "shares": 2}
		agg["week"] = HallRank.week_id(now)
		agg["wk"] = agg.duplicate()
		hall.items.append({"id": "s%d" % k, "code": BoardCode.encode(l), "name": n[0], "by": n[1], "by_id": n[1], "t": now - k * 86400, "agg": agg})
	var fake := FakeOnline.new()
	fake.reply = {"boards": hall.items, "now": now}
	hall.backend = fake
	hall.open(0)
	await _snap(main, "f6-hall", 1.0)
	get_tree().quit()


class FakeOnline extends RefCounted:
	var online := true
	var reply := {}

	func hall_rpc(_id: String, _p: Dictionary) -> Dictionary:
		await Engine.get_main_loop().process_frame
		return reply
