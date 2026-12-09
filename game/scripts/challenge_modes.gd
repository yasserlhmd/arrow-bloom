class_name ChallengeModes
extends RefCounted
## Two quick challenge modes from the process map (map 11, plan step A3):
##
##   Time attack  ("timeattack"): clear as many boards as you can before the
##                clock runs out. Each cleared board adds time; a mis-tap
##                takes a little away. No hearts.
##   Puzzle rush  ("rush"): quick boards one after another until the third
##                mis-tap. Hearts carry over from board to board.
##
## Boards come from the fixed level pack (works on every build, no Rust
## needed) and get a little bigger as the run goes on. Boosters are off so
## a score means the same for everyone. Coins: a few per board cleared, and
## a bonus for a new personal best. Owned coins are never taken.

const MODES := ["timeattack", "rush"]
const ACCENT_TIME := Color("#F97316")
const ACCENT_RUSH := Color("#E11D48")

var kind := ""
var boards := 0          # boards cleared in this run
var hearts := 3          # Puzzle rush: lives left for the whole run
var time_left := 0.0     # Time attack: seconds left
var _seed := 0
var _shown := -1


static func owns(mode: String) -> bool:
	return mode in MODES


static func title(k: String) -> String:
	return TranslationServer.translate("Time attack") if k == "timeattack" else TranslationServer.translate("Puzzle rush")


static func best(k: String) -> int:
	return int(Save.data.get("best_" + k, 0))


static func start_seconds() -> float:
	return Balance.f("modes.time_attack_seconds", 90.0)


static func bonus_seconds() -> float:
	return Balance.f("modes.time_attack_bonus", 15.0)


static func penalty_seconds() -> float:
	return Balance.f("modes.time_attack_penalty", 3.0)


static func coins_for(cleared: int, new_best: bool) -> int:
	return cleared * Balance.i("rewards.rush_board", 3) + (Balance.i("rewards.rush_best", 10) if new_best and cleared > 0 else 0)


## Pack level number for board k of a run: small boards first, growing.
static func level_for(k: String, board_no: int, seed: int) -> int:
	var lo := (4 + 3 * board_no) if k == "timeattack" else (12 + 4 * board_no)
	var hi := (16 + 5 * board_no) if k == "timeattack" else (30 + 7 * board_no)
	lo = mini(lo, 200)
	hi = clampi(hi, lo + 4, 240)
	var r := RandomNumberGenerator.new()
	r.seed = hash([seed, board_no])
	return r.randi_range(lo, hi)


## Starts a new run.
func start(main, k: String) -> void:
	kind = k
	boards = 0
	hearts = int(main.MAX_HEARTS)
	time_left = start_seconds()
	_seed = int(Time.get_unix_time_from_system()) ^ randi()
	Analytics.track("mode_start", {"mode": k})
	_next(main)


func _next(main) -> void:
	var n := level_for(kind, boards, _seed)
	var l: Dictionary = LevelSource.get_level(n).duplicate(true)
	if l.is_empty():
		l = LevelSource.get_seeded(_seed + boards * 7919, "")
	main.overlay.visible = false
	main.mode = kind
	main._start_board(l, "%s · %s" % [title(kind), TranslationServer.translate("board %d") % (boards + 1)])


## Called by main._start_board once the board is up.
func on_board_start(main) -> void:
	if kind == "rush":
		main.hearts = hearts
		main.hearts_view.queue_redraw()
	main.board.celebrate_quick = true
	_shown = -1
	refresh(main)


## Status line under the title.
func refresh(main) -> void:
	if kind == "timeattack":
		var s := int(ceil(maxf(0.0, time_left)))
		if s == _shown:
			return
		_shown = s
		main.coach.text = TranslationServer.translate("%d:%02d left · %d cleared") % [s / 60, s % 60, boards]
	else:
		main.coach.text = TranslationServer.translate("%d cleared · best %d") % [boards, best(kind)]


func tick(main, delta: float) -> void:
	if kind != "timeattack":
		return
	time_left -= delta
	refresh(main)
	if time_left <= 0.0:
		main.board.locked = true
		finish(main, TranslationServer.translate("Time's up!"))


func on_wrong(main, repeated: bool) -> void:
	if repeated:
		main._toast(TranslationServer.translate("Still blocked: no heart lost"))
		return
	Sfx.play("heart", 1.2, -6.0)
	if kind == "timeattack":
		time_left -= penalty_seconds()
		_shown = -1
		main._toast(TranslationServer.translate("-%d seconds") % int(penalty_seconds()))
		refresh(main)
		return
	hearts -= 1
	main.hearts = hearts
	main.hearts_view.lose(hearts)
	main._refresh_hud()
	if hearts <= 0:
		main.board.locked = true
		Sfx.play("lose")
		main.get_tree().create_timer(0.4).timeout.connect(finish.bind(main, TranslationServer.translate("Out of hearts")))


func on_cleared(main) -> void:
	boards += 1
	if kind == "timeattack":
		time_left += bonus_seconds()
		_shown = -1
	refresh(main)
	main._after_win(func(): _next(main))


## Ends the run: score, personal best, coins, and the way on.
func finish(main, why: String) -> void:
	var prev := best(kind)
	var new_best := boards > prev
	if new_best:
		Save.data["best_" + kind] = boards
	var coins := coins_for(boards, new_best)
	if coins > 0:
		Save.add_coins(coins)
	Save.save()
	Analytics.track("mode_end", {"mode": kind, "boards": boards, "best": maxi(prev, boards)})
	var body := TranslationServer.translate("Boards cleared: %d") % boards
	body += "\n" + (TranslationServer.translate("New personal best!") if new_best else TranslationServer.translate("Your best: %d") % prev)
	var extra := TranslationServer.translate("+%d coins") % coins if coins > 0 else ""
	var k := kind
	main._refresh_hud()
	main._panel(why, body, -1, extra, [
		[TranslationServer.translate("Play again"), func(): start(main, k), ACCENT_TIME if k == "timeattack" else ACCENT_RUSH, "again"],
		[TranslationServer.translate("Modes"), func(): main._open_modes(), null],
	])


## Mode card texts in main's Modes list, listed so the translation check sees them.
static func _i18n_cards() -> Array:
	return [TranslationServer.translate("Clear boards before the clock runs out."), TranslationServer.translate("Quick boards until your third mis-tap.")]
