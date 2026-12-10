class_name Drops
extends Control
## Surprise drops: now and then a "bloom seed" floats past the play screen,
## carried by a little canopy of arrow petals. Tap it to collect it, or let it
## drift away; nothing happens if you ignore it.
##
## Where they fly: they parachute down from the top into the free strip
## above the board (or the title line on phones, or down the HUD column on
## wide screens), sway there, then drift away. Never over the board, so a seed
## can never catch a tap meant for an arrow; that is also why there is only one
## at a time during play.
## Result shower: sometimes a coin seed is kept for the result card instead,
## where three small parachutes fall over the card (nothing to cover there);
## the coins are paid first, so missed parachutes still count (GiftShower).
##
## What they hold:
##   good (green ring)    coins, a free hint, an extra heart, a shield
##   gamble (orange ring) big coins, then a short fog; shown on the seed
##   mystery (purple "?") free surprise: mostly good, sometimes fog or a coin leak
##   sponsored (white)    a partner's logo, always a known good gift, labelled
## Fairness (see the revenue design): bad effects never cost a heart (fog makes
## mis-taps free while it lasts), a leak only takes coins earned on this board,
## never banked coins; no bad or mystery seeds on Hard or Super hard levels; no
## drops in daily, challenges, free run, Zen, training or multiplayer; mystery
## seeds are always free and can never be bought; sponsored seeds are never
## random, are capped per day, and come only from the shared Sponsors module,
## which applies the age gate and consent rules.
## Players turn drops off in the pause panel or in Settings (settings.drops).
## Numbers come from balance.json "drops" when the Balance autoload is present.

const DEFAULTS := {
	"min_level": 8,
	"chance": 0.35,           # chance that a level gets one seed
	"hard_chance": 0.2,       # Hard / Super hard: coins only
	"per_day": 8,
	"mystery_per_day": 3,
	"sponsor_per_day": 3,
	"spawn_min": 5.0,         # seconds of play before the seed appears
	"spawn_max": 20.0,
	"float_seconds": 6.0,
	"coins": 10,
	"sponsor_coins": 15,
	"gamble_coins": 25,
	"mystery_coins": [8, 20],
	"leak": 5,
	"fog_seconds": 4.0,
	"mystery_good": 0.65,
	"weights": {"coins": 25, "hint": 15, "heart": 15, "gamble": 15, "mystery": 20, "shard": 10},
	"shards": 1,              # skin shards per shard seed (A6l arrow skins)
	"shower_chance": 0.4,     # a coin seed comes as a result-card shower instead
	"shower_coins": [5, 5, 5],
}
const SKINS_PATH := "res://scripts/monet/skins.gd"

const GOOD := Color("#22A06B")
const GAMBLE := Color("#FF7A3D")
const MYSTERY := Color("#8B5CF6")
const SPONSOR := Color("#2F80ED")
const PETALS := ["#FF7A3D", "#22A06B", "#2F80ED", "#E9B10A", "#8B5CF6"]

var main
var auto := true            # off in automated test runs; tests spawn by hand
var demo_sponsor := {}      # test/demo only: stands in for Sponsors.pick()
var override := {}          # test/demo only: config values that win over balance.json
var force_outcome := ""     # test/demo only: what the next mystery seed holds
const TEST_FLAGS := ["--smoke", "--mptest", "--tester-test", "--shots", "--academy-shots", "--shots-free",
	"--hall-live", "--demo", "--render-splash", "--layout-shots", "--drops-demo", "--input-test", "--role"]
var rng := RandomNumberGenerator.new()
var pods: Array = []
var fog: FogVeil
var fog_left := 0.0
var shield := false
var _spawn_at := -1.0       # play seconds when this board's seed appears
var _play_t := 0.0
var _plan := {}             # what this board's seed will be
var pending_shower := false # this board's seed falls on the result card instead


func _init(m) -> void:
	main = m
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	rng.randomize()
	for a in OS.get_cmdline_user_args():
		if a in TEST_FLAGS:
			auto = false
	fog = FogVeil.new()
	fog.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fog.visible = false
	add_child(fog)


# ---------------------------------------------------------------- settings + rules

static func enabled() -> bool:
	return bool(Save.data.get("settings", {}).get("drops", true))


static func set_enabled(on: bool) -> void:
	var st: Dictionary = Save.data.get("settings", {})
	st["drops"] = on
	Save.data["settings"] = st
	Save.save()
	Analytics.track("drops_toggle", {"on": on})


func cfg(key: String):
	if override.has(key):
		return override[key]
	var b = get_node_or_null("/root/Balance")
	if b and b.has_method("value"):
		return b.value("drops." + key, DEFAULTS[key])
	return DEFAULTS[key]


## Today's counters: {day, n, mystery, sponsor}.
func _today() -> Dictionary:
	var day := Time.get_date_string_from_system()
	var d: Dictionary = Save.data.get("drops", {})
	if str(d.get("day", "")) != day:
		d = {"day": day, "n": 0, "mystery": 0, "sponsor": 0}
		Save.data["drops"] = d
	return d


func _count(key: String) -> void:
	var d := _today()
	d[key] = int(d.get(key, 0)) + 1
	Save.data["drops"] = d
	Save.save()


## Can this board get a seed at all?
func eligible() -> bool:
	if not enabled() or main.mode != "level":
		return false
	if main.level_no < int(cfg("min_level")) or main.tour_pending:
		return false
	return int(_today().get("n", 0)) < int(cfg("per_day"))


func _hard() -> bool:
	return main.level_peak != ""


## A sponsor campaign for a drop, or {} (none, capped, child or unknown age,
## no consent, or an edition without ads). The Sponsors module decides.
func _sponsor() -> Dictionary:
	if int(_today().get("sponsor", 0)) >= int(cfg("sponsor_per_day")):
		return {}
	if not demo_sponsor.is_empty():
		return demo_sponsor
	return Sponsors.pick("drop")


## Picks what this board's seed will be (or {} for none).
func plan() -> Dictionary:
	if not eligible():
		return {}
	var hard := _hard()
	if rng.randf() >= float(cfg("hard_chance" if hard else "chance")):
		return {}
	var sp := _sponsor()
	if not sp.is_empty() and rng.randf() < 0.5:
		return {"kind": "sponsor", "gift": "hint" if rng.randf() < 0.3 and not hard else "coins", "sponsor": sp}
	if hard:
		return {"kind": "coins"}
	var w: Dictionary = cfg("weights")
	if int(_today().get("mystery", 0)) >= int(cfg("mystery_per_day")):
		w = w.duplicate()
		w.erase("mystery")
	if not skins_ready():
		w = w.duplicate()
		w.erase("shard")
	var kind := _weighted(w)
	return {} if kind == "" else {"kind": kind}


## Skin shards need the arrow skins module (A6l); until it lands, no shard seeds.
static func skins_ready() -> bool:
	return ResourceLoader.exists(SKINS_PATH)


func _weighted(w: Dictionary) -> String:
	var total := 0.0
	for k in w:
		total += float(w[k])
	if total <= 0.0:
		return ""
	var r := rng.randf() * total
	for k in w:
		r -= float(w[k])
		if r <= 0.0:
			return str(k)
	return ""


# ---------------------------------------------------------------- board lifecycle

## Called by main whenever a board starts.
func on_board_start() -> void:
	clear()
	shield = false
	_play_t = 0.0
	_spawn_at = -1.0
	_plan = plan() if auto else {}
	pending_shower = false
	if str(_plan.get("kind", "")) == "coins" and rng.randf() < float(cfg("shower_chance")):
		pending_shower = true
		_plan = {}
	if not _plan.is_empty():
		_spawn_at = rng.randf_range(float(cfg("spawn_min")), float(cfg("spawn_max")))


func clear() -> void:
	for p in pods:
		if is_instance_valid(p):
			p.queue_free()
	pods.clear()
	fog_left = 0.0
	fog.visible = false


## A wrong tap is forgiven while fog is up, or once by a shield.
func absorb_wrong() -> bool:
	if fog_left > 0.0:
		main._toast(tr("Foggy: no heart lost"))
		return true
	if shield:
		shield = false
		main._toast(tr("Shield used: no heart lost"))
		Sfx.play("coin", 0.7, -6.0)
		return true
	return false


func _process(delta: float) -> void:
	var active: bool = main.play.visible and not main.board.locked and enabled()
	if not active:
		if not pods.is_empty() or fog_left > 0.0:
			clear()
		return
	if main.overlay.visible:
		return
	if fog_left > 0.0:
		fog_left -= delta
		fog.t += delta
		fog.left = fog_left
		_place_fog()
		fog.queue_redraw()
		if fog_left <= 0.0:
			fog.visible = false
	_play_t += delta
	if _spawn_at >= 0.0 and _play_t >= _spawn_at and not main.guide.busy():
		var s: PuzzleState = main.board.state
		if s.remaining * 4 >= s.arrows.size():
			spawn(_plan)
		_spawn_at = -1.0
	for p in pods.duplicate():
		_move(p, delta)


# ---------------------------------------------------------------- seeds

## Sends a seed across the HUD lane now. Returns it (tests tap it directly).
func spawn(info: Dictionary) -> Pod:
	if info.is_empty():
		return null
	var p := Pod.new()
	p.info = info
	p.ink = main.pal["ink"]
	p.card = main.pal.get("card", Color.WHITE)
	p.dur = float(cfg("float_seconds"))
	p.still = Sfx.reduced_motion
	p.pressed.connect(_collect.bind(p))
	add_child(p)
	pods.append(p)
	_lane(p)
	_move(p, 0.0)
	_count("n")
	if info["kind"] == "mystery":
		_count("mystery")
	if info["kind"] == "sponsor":
		_count("sponsor")
		if demo_sponsor.is_empty():
			Sponsors.shown(info["sponsor"], "drop")
	Analytics.track("drop_shown", {"kind": info["kind"], "level": main._level_key(), "sponsor": str(info.get("sponsor", {}).get("id", ""))})
	Sfx.play("pop", 1.5, -12.0)
	if not Save.data.get("tips", {}).has("drops"):
		var tips: Dictionary = Save.data.get("tips", {})
		tips["drops"] = true
		Save.data["tips"] = tips
		Save.save()
		main._toast(tr("A bloom seed! Tap it to collect it"))
	return p


## The empty strip between the HUD and the drawn grid (or under the grid),
## in this layer's coordinates. Rect2() when neither is tall enough.
func free_strip() -> Rect2:
	var me := get_global_rect().position
	var br: Rect2 = main.board.get_global_rect()
	br.position -= me
	var b: BoardView = main.board
	var grid := Rect2(br.position + b.origin, Vector2(b.state.w, b.state.h) * b.cell).intersection(br)
	var need := Pod.R * 4.8
	var top := Rect2(br.position.x, br.position.y, br.size.x, grid.position.y - br.position.y)
	var bot := Rect2(br.position.x, grid.end.y, br.size.x, br.end.y - grid.end.y)
	var best := top if top.size.y >= bot.size.y else bot
	return best if best.size.y >= need and best.size.x > need * 2.0 else Rect2()


## The seed's path: across the free strip above or below the grid when there
## is one, else across the title line on phones or down the HUD column when
## wide. Never over the grid itself.
func _lane(p: Pod) -> void:
	var sr: Rect2 = main.play_status.get_global_rect()
	sr.position -= get_global_rect().position
	var rtl: bool = main.is_layout_rtl()
	var strip := free_strip()
	var across := sr.size.x > size.x * 0.6 and sr.size.x > sr.size.y * 2.5
	if strip.size.y > 0.0 or across:
		# Centre so the canopy (above) and the label (below) both fit.
		var y := sr.get_center().y + 4.0
		var x0 := -60.0
		var x1 := size.x + 60.0
		if strip.size.y > 0.0:
			y = strip.get_center().y + Pod.R * 1.1
			# Stay inside the strip: on open foldables the tools sit beside it.
			if strip.size.x < size.x * 0.9:
				x0 = strip.position.x + Pod.R
				x1 = strip.end.x - Pod.R
		var a := Vector2(x0, y)
		var b := Vector2(x1, y)
		p.rest = a.lerp(b, 0.3 if rtl else 0.7)
		# Parachute in from above (or from the strip's top edge when the
		# strip is under the board), sway, then drift off sideways.
		var top := -Pod.R * 3.0
		if strip.size.y > 0.0 and strip.get_center().y > main.board.get_global_rect().get_center().y - get_global_rect().position.y:
			top = strip.position.y + Pod.R * 0.4
		p.from = Vector2(p.rest.x, top)
		p.to = a if rtl else b
		p.sway = Vector2(14, 0)
		p.fall = true
	else:
		# Down the HUD column, under the title and progress.
		var x := sr.get_center().x
		p.from = Vector2(x, sr.end.y + Pod.R * 3.6)
		p.to = Vector2(x, size.y - Pod.R * 1.8)
		p.sway = Vector2(14, 0)
		p.rest = p.from.lerp(p.to, 0.25)


func _move(p: Pod, delta: float) -> void:
	if not is_instance_valid(p):
		pods.erase(p)
		return
	if p.popped >= 0.0:
		p.popped += delta
		p.queue_redraw()
		if p.popped > Pod.POP:
			pods.erase(p)
			p.queue_free()
		return
	p.t += delta
	var k := clampf(p.t / p.dur, 0.0, 1.0)
	var c: Vector2
	if p.still:
		c = p.rest
	elif p.fall:
		if k < 0.35:
			var u := k / 0.35
			c = p.from.lerp(p.rest, 1.0 - (1.0 - u) * (1.0 - u))
		elif k < 0.75:
			c = p.rest + Vector2(0, sin((k - 0.35) * 12.0) * 4.0)
		else:
			var u := (k - 0.75) / 0.25
			c = p.rest.lerp(p.to, u * u)
		c += p.sway * sin(p.t * 2.4)
		p.rotation = sin(p.t * 2.4 + 0.6) * 0.12
	else:
		c = p.from.lerp(p.to, k) + p.sway * sin(p.t * 2.4)
	p.position = c - p.size / 2.0
	p.modulate.a = clampf(minf(p.t / 0.3, (p.dur - p.t) / 0.5), 0.0, 1.0)
	p.queue_redraw()
	if p.t >= p.dur:
		pods.erase(p)
		p.queue_free()
		Analytics.track("drop_missed", {"kind": p.info["kind"], "level": main._level_key()})


func _collect(p: Pod) -> void:
	if p.popped >= 0.0 or main.board.locked:
		return
	var info: Dictionary = p.info
	var outcome := _apply(info)
	p.outcome = outcome
	p.popped = 0.0
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if info["kind"] == "sponsor":
		if demo_sponsor.is_empty():
			Sponsors.clicked(info["sponsor"], "drop")
	Analytics.track("drop_tap", {"kind": info["kind"], "outcome": outcome, "level": main._level_key(), "sponsor": str(info.get("sponsor", {}).get("id", ""))})
	main._refresh_hud()


## A few small parachutes over the result card (called by main once the card
## is up). Pays the coins first, then shows them falling to the coin line.
## Returns the shower, or null when this board has none.
func result_shower(card: Control, target: Control = null) -> GiftShower:
	if not pending_shower or not is_instance_valid(card):
		return null
	pending_shower = false
	var amounts: Array = cfg("shower_coins")
	var total := 0
	for a in amounts:
		total += int(a)
	Save.next_reason = "drop"
	Save.add_coins(total)
	_count("n")
	Analytics.track("drop_shower", {"level": main._level_key(), "coins": total})
	if Sfx.reduced_motion:
		main._toast(tr("+%d coins") % total)
		main._refresh_hud()
		return null
	var r := card.get_global_rect()
	var to := (target.get_global_rect().get_center() if is_instance_valid(target) else r.get_center())
	var s := GiftShower.make(main, amounts, Rect2(r.position, Vector2(r.size.x, 1)), to, card.scale.x)
	s.done.connect(func():
		if is_instance_valid(main):
			main._refresh_hud())
	return s


## Gives what the seed holds. Returns the outcome name.
func _apply(info: Dictionary) -> String:
	match str(info["kind"]):
		"coins":
			return _coins(int(cfg("coins")))
		"hint":
			return _hint()
		"heart":
			return _heart()
		"shard":
			return _shard()
		"gamble":
			_coins(int(cfg("gamble_coins")))
			_fog()
			main._toast(tr("+%d coins, but here comes the fog!") % int(cfg("gamble_coins")))
			return "gamble"
		"sponsor":
			var who := str(info["sponsor"].get("name", ""))
			var out := _hint() if info.get("gift", "coins") == "hint" else _coins(int(cfg("sponsor_coins")))
			if who != "":
				main._toast(tr("A gift from %s") % who + ("  ·  " + (tr("free hint") if out == "hint" else tr("+%d coins") % int(cfg("sponsor_coins")))))
			return out
		"mystery":
			var fo := force_outcome
			force_outcome = ""
			if fo == "fog":
				_fog()
				main._toast(tr("Oops, fog! Mis-taps are free until it clears"))
				return "fog"
			if fo == "" and rng.randf() < float(cfg("mystery_good")) or fo in ["coins", "hint", "shield"]:
				match ["coins", "hint", "shield"].find(fo) if fo != "" else rng.randi_range(0, 2):
					0:
						var mc: Array = cfg("mystery_coins")
						return _coins(rng.randi_range(int(mc[0]), int(mc[1])))
					1:
						return _hint()
					_:
						return _shield()
			if (fo == "leak" or (fo == "" and rng.randf() < 0.5)) and int(main.earned) > 0:
				var n := mini(int(cfg("leak")), int(main.earned))
				main.earned -= n
				Sfx.play("heart", 1.4, -8.0)
				main._toast(tr("Oops, a leaky seed: -%d coins from this board") % n)
				return "leak"
			_fog()
			main._toast(tr("Oops, fog! Mis-taps are free until it clears"))
			return "fog"
	return ""


func _coins(n: int) -> String:
	# Paid out at once, so a later loss on this board can't take it back.
	Save.add_coins(n)
	Sfx.play("coin")
	main._toast(tr("+%d coins") % n)
	return "coins"


func _hint() -> String:
	main.free_hints += 1
	Sfx.play("coin", 1.2)
	main._toast(tr("Free hint for this board"))
	return "hint"


func _heart() -> String:
	if main.hearts >= main.MAX_HEARTS:
		return _shield()
	main.hearts += 1
	Sfx.play("coin", 0.9)
	main._toast(tr("+1 heart"))
	return "heart"


func _shard() -> String:
	var n := int(cfg("shards"))
	Skins.add_shards(n)
	Sfx.play("coin", 1.3)
	main._toast(tr("+%d skin shard") % n if n == 1 else tr("+%d skin shards") % n)
	return "shard"


func _shield() -> String:
	shield = true
	Sfx.play("coin", 0.8)
	main._toast(tr("Shield: your next mis-tap is free"))
	return "shield"


func _fog() -> void:
	fog_left = float(cfg("fog_seconds"))
	fog.t = 0.0
	fog.total = fog_left
	fog.still = Sfx.reduced_motion
	fog.base = main.pal.get("bg", Color("#F5F1EA"))
	fog.visible = true
	_place_fog()
	Sfx.play("whoosh", 0.7, -6.0)


func _place_fog() -> void:
	var r: Rect2 = main.board.get_global_rect()
	fog.position = r.position - get_global_rect().position
	fog.size = r.size


# ---------------------------------------------------------------- drawing

## One seed: a canopy of arrow petals on threads, over a round badge.
class Pod extends Control:
	signal pressed
	const R := 34.0
	const POP := 0.5
	var info := {}
	var ink := Color("#2B2D42")
	var card := Color.WHITE
	var t := 0.0
	var dur := 6.0
	var from := Vector2.ZERO
	var to := Vector2.ZERO
	var rest := Vector2.ZERO
	var sway := Vector2.ZERO
	var still := false
	var fall := false        # down to rest, sway, then off to the side
	var popped := -1.0
	var outcome := ""

	func _init() -> void:
		size = Vector2(R * 2.4, R * 2.4)
		custom_minimum_size = size
		mouse_filter = Control.MOUSE_FILTER_STOP

	func _has_point(p: Vector2) -> bool:
		return p.distance_to(size / 2.0) <= R * 1.1

	func _gui_input(e: InputEvent) -> void:
		if (e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT) or (e is InputEventScreenTouch and e.pressed):
			accept_event()
			pressed.emit()

	func ring() -> Color:
		match str(info.get("kind", "")):
			"gamble": return Drops.GAMBLE
			"mystery": return Drops.MYSTERY
			"sponsor":
				var c = info["sponsor"].get("color", "")
				return Color(c) if c is String and c != "" else Drops.SPONSOR
		return Drops.GOOD

	func _draw() -> void:
		var c := size / 2.0
		var k := 0.0 if popped < 0.0 else clampf(popped / POP, 0.0, 1.0)
		var fade := 1.0 - k
		var hub := c + Vector2(0, -R * 2.05)
		# Threads from the badge to the canopy hub.
		var thread := Color(ink, 0.35 * fade)
		if k == 0.0:
			draw_line(c + Vector2(-R * 0.7, -R * 0.7), hub + Vector2(-R * 0.25, R * 0.15), thread, 1.6, true)
			draw_line(c + Vector2(R * 0.7, -R * 0.7), hub + Vector2(R * 0.25, R * 0.15), thread, 1.6, true)
			draw_line(c + Vector2(0, -R), hub, thread, 1.6, true)
		# Canopy: five arrow petals fanned upward; they burst outward when tapped.
		var flutter := 0.0 if still else sin(t * 3.1) * 0.06
		for i in 5:
			var a := -PI / 2.0 + (i - 2) * 0.42 + flutter
			if k > 0.0:
				a = -PI / 2.0 + (i - 2) * (0.42 + k * 0.9)
			var d := Vector2(cos(a), sin(a))
			var col := Color(Drops.PETALS[i], fade)
			var inner := R * (0.2 + k * 1.2)
			var outer := R * (0.95 + k * 1.6)
			var o := hub if k == 0.0 else c
			draw_line(o + d * inner, o + d * outer, col, R * 0.16, true)
			var perp := d.orthogonal()
			UiKit.poly(self, PackedVector2Array([o + d * (outer + R * 0.26), o + d * outer + perp * R * 0.19, o + d * outer - perp * R * 0.19]), col)
		if k == 0.0:
			draw_circle(hub, R * 0.13, Color("#FF7A3D"))
		# Badge.
		var br := R * (1.0 + k * 0.5)
		var rc := ring()
		draw_circle(c + Vector2(0, 3), br, Color(0, 0, 0, 0.18 * fade))
		draw_circle(c, br, Color(card, fade))
		draw_arc(c, br - 2.5, 0, TAU, 40, Color(rc, fade), 5.0, true)
		var font := ThemeDB.fallback_font
		match str(info.get("kind", "")):
			"coins":
				UiKit.draw_icon(self, "coin", c, br * 0.62, Color.WHITE)
			"hint":
				UiKit.draw_icon(self, "hint", c, br * 0.62, Color(Drops.GOOD, fade))
			"heart":
				UiKit.draw_icon(self, "heart", c, br * 0.62, Color("#E5484D", fade))
			"shard":
				var h := br * 0.6
				UiKit.poly(self, PackedVector2Array([c + Vector2(0, -h), c + Vector2(h * 0.7, 0), c + Vector2(0, h), c + Vector2(-h * 0.7, 0)]), Color(UiKit.SKY, fade))
				UiKit.poly(self, PackedVector2Array([c + Vector2(0, -h), c + Vector2(h * 0.7, 0), c]), Color(1, 1, 1, 0.35 * fade))
			"gamble":
				UiKit.draw_icon(self, "coin", c + Vector2(-br * 0.18, -br * 0.1), br * 0.5, Color.WHITE)
				for q in [Vector2(0.28, 0.42), Vector2(0.5, 0.36), Vector2(0.4, 0.22)]:
					draw_circle(c + q * br, br * 0.2, Color("#9AA3B2", fade))
			"mystery":
				draw_string(font, c + Vector2(-br, br * 0.36), "?", HORIZONTAL_ALIGNMENT_CENTER, br * 2.0, maxi(1, int(br * 1.15)), Color(Drops.MYSTERY, fade))
			"sponsor":
				var sp: Dictionary = info["sponsor"]
				var logo = sp.get("logo", null)
				if logo is Texture2D:
					var s := br * 1.3
					draw_texture_rect(logo, Rect2(c - Vector2(s, s) / 2.0, Vector2(s, s)), false, Color(1, 1, 1, fade))
				else:
					var initials := str(sp.get("short", str(sp.get("name", "?")).substr(0, 2)))
					draw_string(font, c + Vector2(-br, br * 0.3), initials, HORIZONTAL_ALIGNMENT_CENTER, br * 2.0, maxi(1, int(br * 0.8)), Color(rc, fade))
				# Always labelled.
				var tag := TranslationServer.translate("Sponsored")
				var fs := 15
				var tw := font.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + 14.0
				var tr_ := Rect2(c + Vector2(-tw / 2.0, br + 4.0), Vector2(tw, 21))
				draw_rect(tr_, Color(0.1, 0.1, 0.16, 0.8 * fade))
				draw_string(font, tr_.position + Vector2(7, 16), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1, 1, 1, fade))


## Fog: soft clouds over the board for a few seconds. Arrows are hidden, but
## mis-taps cost no heart while it lasts (Drops.absorb_wrong).
class FogVeil extends Control:
	var t := 0.0
	var left := 0.0
	var total := 4.0
	var still := false
	var base := Color("#F5F1EA")

	func _init() -> void:
		clip_contents = true

	func _draw() -> void:
		var a := clampf(minf(t / 0.35, left / 0.6), 0.0, 1.0)
		if a <= 0.0:
			return
		draw_rect(Rect2(Vector2.ZERO, size), Color(base, 0.72 * a))
		var drift := 0.0 if still else t * 26.0
		var r := minf(size.x, size.y) * 0.16
		var cols := 5
		for j in 4:
			for i in cols + 1:
				var x := fposmod(i * size.x / cols + drift * (1.0 if j % 2 == 0 else -0.7), size.x + r * 2.0) - r
				var y := (j + 0.5) * size.y / 4.0 + (sin(i * 1.7 + j) * r * 0.3)
				var rr := r * (1.0 + 0.25 * sin(i + j * 2.0))
				var cc := base.lerp(Color("#C9CED8"), 0.3)
				for ring in 3:
					draw_circle(Vector2(x, y), rr * (1.0 - ring * 0.22), Color(cc, 0.22 * a))
		var font := ThemeDB.fallback_font
		var msg := TranslationServer.translate("Fog! Mis-taps are free")
		draw_string(font, Vector2(0, size.y / 2.0), msg, HORIZONTAL_ALIGNMENT_CENTER, size.x, 30, Color(0.17, 0.18, 0.26, 0.8 * a))
