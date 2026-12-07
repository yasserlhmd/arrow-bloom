extends Node
## Combo screenshots and a short demo, rendered by the real game:
##   xvfb-run godot --path game --resolution 720x1280 -- --combo-shots /tmp/combo
##   xvfb-run godot --path game --fixed-fps 30 --write-movie /tmp/combo.avi -- --combo-demo
## Add --lang ar for Arabic.

var dir := ""


func _snap(main, name: String, wait := 0.5) -> void:
	await get_tree().create_timer(wait).timeout
	await RenderingServer.frame_post_draw
	main.get_viewport().get_texture().get_image().save_png(dir.path_join(name + ".png"))
	print("shot ", name)


## Taps the next free arrow every `gap` seconds, `n` times.
func _quick(main, n: int, gap := 0.45) -> void:
	for k in n:
		var b: BoardView = main.board
		var h := b.state.best_hint()
		if h < 0:
			return
		b.anims.erase(h)
		b._tap(h)
		await get_tree().create_timer(gap).timeout


func _seed() -> void:
	Save.data["level"] = 40
	Save.data["trained"] = true
	Save.data["tips"] = {}
	for k in ["chain", "coin", "help", "hint", "key", "lock", "magnet", "peek", "picture", "two_way", "undo", "xray", "zoom", "legend"]:
		Save.data["tips"][k] = true
	for n in range(1, 40):
		Save.data["stars"][str(n)] = 3
	Save.data["combo"] = {"best": 9, "runs": 37, "levels": {"12": 9, "7": 8, "21": 6, "3": 5},
		"tiers": {"great": 14, "super": 3}, "medals": {"5": true, "8": true}}


func _level(main) -> int:
	for n in range(14, 40):
		var l := LevelSource.get_level(n)
		var s := PuzzleState.new()
		s.setup(l)
		if s.free_arrows().size() >= 4 and l.get("peak", "") == "":
			return n
	return 14


func run(main, out: String) -> void:
	dir = out
	DirAccess.make_dir_recursive_absolute(dir)
	await get_tree().process_frame
	_seed()
	var lv := _level(main)
	# 1. The counter while a combo builds.
	main._start_level(lv)
	await get_tree().create_timer(1.6).timeout
	main.overlay.visible = false
	await _quick(main, 6, 0.4)
	await _snap(main, "1-combo-meter", 0.15)
	# 2. Beating your best combo.
	Save.data["combo"]["best"] = 4
	main._start_level(lv)
	await get_tree().create_timer(1.6).timeout
	main.overlay.visible = false
	await _quick(main, 5, 0.35)
	await _snap(main, "2-new-best", 0.1)
	# 3. The result card line.
	_seed()
	main._start_level(lv)
	await get_tree().create_timer(1.6).timeout
	main.overlay.visible = false
	while main.board.state.remaining > 0:
		await _quick(main, 1, 0.3)
	await _snap(main, "3-result", 3.5)
	# 4. The Combos card (Stats > Combos).
	main.overlay.visible = false
	main._show(main.home)
	main._open_combos()
	await _snap(main, "4-combos-card", 0.6)
	main.overlay.visible = false
	# 5. Training's combo board.
	for i in Training.count():
		if int(Training.board(i).get("combo", 0)) > 0:
			main._start_training(i)
	await get_tree().create_timer(1.2).timeout
	await _quick(main, 3, 0.4)
	await _snap(main, "5-training-combo", 0.1)
	# 6. Academy lesson and practice.
	main.academy.unlock("cmb")
	main.academy.open_lesson("cmb")
	await get_tree().create_timer(0.3).timeout
	main.academy._show_step(4)
	await _snap(main, "6-academy-lesson", 4.2)
	main.academy.start_session("practice", "cmb")
	await get_tree().create_timer(0.6).timeout
	await _quick(main.academy, 2, 0.4)
	await _snap(main, "7-academy-practice", 0.1)
	get_tree().quit()


## A short clip: a combo building through the tiers, the new-best moment,
## a blocked tap ending one, then the card.
func demo(main) -> void:
	await get_tree().process_frame
	_seed()
	Save.data["combo"]["best"] = 5
	var lv := _level(main)
	main._start_level(lv)
	await get_tree().create_timer(1.8).timeout
	main.overlay.visible = false
	await _quick(main, 4, 0.5)
	await get_tree().create_timer(2.2).timeout   # let it run out
	await _quick(main, 8, 0.45)
	var b: BoardView = main.board
	for i in b.state.arrows.size():
		if not b.state.removed[i] and not b.state.blocker(i).is_empty() and not b.state.arrows[i]["two_way"] and not b.state.is_locked(i):
			b._tap(i)
			break
	await get_tree().create_timer(1.6).timeout
	main.overlay.visible = false
	main._open_combos()
	await get_tree().create_timer(2.5).timeout
	get_tree().quit()
