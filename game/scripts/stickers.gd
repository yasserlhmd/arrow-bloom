class_name Stickers
extends RefCounted
## Sticker book: sets of 9 stickers, EARNED ONLY.
##
## Where stickers come from: weekly event rewards (weekly_events.gd) and one
## sticker every Nth level clear (stickers.json "level_every"). Nothing in the
## shop, no offer and no paid pack ever gives a sticker (fairness rule: no
## paid random prizes). A finished set pays a fixed reward shown in the book.
##
## Duplicates become spares. Spares are never wasted: swap_cost spares buy any
## missing sticker the player picks, and after pity_after duplicates in a row
## the next sticker is always a new one. Gifting spares to friends needs the
## game server (accounts): gift() is a stub until then.
##
## Save.data["stickers"] = {got: {sticker id: times received}, used: spares
##   spent, paid: {set id: true}, book: bool, dups: duplicates in a row,
##   clears: level clears counted for "level_every", new: [ids not seen yet]}
## got and used only grow, so merge() takes the larger of each (no device
## ever loses a sticker and spent spares never come back).

const PATH := "res://stickers.json"

static var _cfg: Dictionary = {}


static func cfg() -> Dictionary:
	if _cfg.is_empty():
		var f := FileAccess.open(PATH, FileAccess.READ)
		if f:
			var d = JSON.parse_string(f.get_as_text())
			if d is Dictionary:
				_cfg = d
	return _cfg


static func sets() -> Array:
	return cfg().get("sets", [])


static func _t(s: String) -> String:
	return TranslationServer.translate(s)


static func _p() -> Dictionary:
	var p = Save.data.get("stickers")
	if not p is Dictionary:
		p = {}
		Save.data["stickers"] = p
	for k in ["got", "paid"]:
		if not p.get(k) is Dictionary:
			p[k] = {}
	if not p.get("new") is Array:
		p["new"] = []
	return p


static func find(sid: String) -> Dictionary:
	for s in sets():
		for st in s["stickers"]:
			if str(st["id"]) == sid:
				return st
	return {}


static func set_of(sid: String) -> Dictionary:
	for s in sets():
		if sid.begins_with(str(s["id"]) + "."):
			return s
	return {}


static func count(sid: String) -> int:
	return int(_p()["got"].get(sid, 0))


static func has(sid: String) -> bool:
	return count(sid) > 0


static func set_count(s: Dictionary) -> int:
	var n := 0
	for st in s["stickers"]:
		if has(str(st["id"])):
			n += 1
	return n


static func set_done(s: Dictionary) -> bool:
	return set_count(s) >= s["stickers"].size()


static func total() -> int:
	var n := 0
	for s in sets():
		n += s["stickers"].size()
	return n


static func owned() -> int:
	var n := 0
	for s in sets():
		n += set_count(s)
	return n


## Duplicates not yet swapped.
static func spares() -> int:
	var n := 0
	for k in _p()["got"]:
		n += maxi(0, int(_p()["got"][k]) - 1)
	return maxi(0, n - int(_p().get("used", 0)))


static func swap_cost() -> int:
	return int(cfg().get("swap_cost", 3))


static func set_reward() -> Dictionary:
	return cfg().get("set_reward", {"coins": 100, "hints": 1})


static func book_reward() -> Dictionary:
	return cfg().get("book_reward", {"coins": 300})


## Stickers that can drop now: every sticker of the first two unfinished sets.
static func _pool() -> Array:
	var out := []
	var open := 0
	for s in sets():
		if set_done(s):
			continue
		for st in s["stickers"]:
			out.append(str(st["id"]))
		open += 1
		if open >= 2:
			break
	return out


static func _missing(pool: Array) -> Array:
	return pool.filter(func(id): return not has(id))


## Give n earned stickers. `why` is only for analytics. Returns
## [{id, new: bool, set_done: set id or ""}] and pays any finished set.
static func grant(n: int, why := "event", rng: RandomNumberGenerator = null) -> Array:
	var out := []
	if n <= 0 or sets().is_empty():
		return out
	if rng == null:
		rng = RandomNumberGenerator.new()
		rng.randomize()
	var p := _p()
	for i in n:
		var pool := _pool()
		if pool.is_empty():
			# The whole book is full: every further sticker is a spare.
			var all := []
			for s in sets():
				for st in s["stickers"]:
					all.append(str(st["id"]))
			pool = all
		var miss := _missing(pool)
		var id: String = pool[rng.randi() % pool.size()]
		if int(p.get("dups", 0)) >= int(cfg().get("pity_after", 2)) and not miss.is_empty():
			id = miss[rng.randi() % miss.size()]
		var was_new := not has(id)
		p["got"][id] = count(id) + 1
		p["dups"] = 0 if was_new else int(p.get("dups", 0)) + 1
		if was_new:
			p["new"].append(id)
		out.append({"id": id, "new": was_new, "set_done": _pay_sets()})
	Analytics.track("stickers", {"n": n, "why": why})
	Save.save()
	return out


## Pays once for each newly finished set (and the whole book). Returns the
## id of a set finished just now, or "".
static func _pay_sets() -> String:
	var p := _p()
	var done := ""
	for s in sets():
		var sid := str(s["id"])
		if set_done(s) and not p["paid"].has(sid):
			p["paid"][sid] = true
			var r := set_reward()
			Save.next_key = "stickers:" + sid
			Save.add_coins(int(r.get("coins", 0)))
			Save.data["hints"] = int(Save.data.get("hints", 0)) + int(r.get("hints", 0))
			done = sid
	if owned() >= total() and total() > 0 and not bool(p.get("book", false)):
		p["book"] = true
		var b := book_reward()
		Save.next_key = "stickers:book"
		Save.add_coins(int(b.get("coins", 0)))
	return done


## A level was cleared on the main path: every Nth clear gives a sticker.
static func on_level_clear() -> Array:
	var p := _p()
	p["clears"] = int(p.get("clears", 0)) + 1
	var every := int(cfg().get("level_every", 5))
	if every > 0 and int(p["clears"]) % every == 0:
		return grant(1, "level")
	Save.save()
	return []


## Clears until the next level sticker.
static func clears_to_next() -> int:
	var every := int(cfg().get("level_every", 5))
	return every - int(_p().get("clears", 0)) % every


## Swap spares for a missing sticker the player picked.
static func swap(sid: String) -> bool:
	if has(sid) or find(sid).is_empty() or spares() < swap_cost():
		return false
	var p := _p()
	p["used"] = int(p.get("used", 0)) + swap_cost()
	p["got"][sid] = 1
	p["new"].append(sid)
	_pay_sets()
	Analytics.track("sticker_swap", {"id": sid})
	Save.save()
	return true


## Gifting spares to a friend needs accounts on the game server (Phase B).
## Until then it refuses and the book says so.
static func gift_available() -> bool:
	return false


static func gift(_sid: String, _friend: String) -> Dictionary:
	return {"ok": false, "reason": "server"}


static func unseen() -> int:
	return _p()["new"].size()


static func mark_seen() -> void:
	_p()["new"] = []
	Save.save()


## Cloud merge: both counters only grow, so take the larger of each.
static func merge(a, b) -> Dictionary:
	var out := {"got": {}, "paid": {}, "used": 0, "clears": 0, "dups": 0, "new": [], "book": false}
	for src in [a, b]:
		if not src is Dictionary:
			continue
		if src.get("got") is Dictionary:
			for k in src["got"]:
				out["got"][k] = maxi(int(out["got"].get(k, 0)), int(src["got"][k]))
		if src.get("paid") is Dictionary:
			for k in src["paid"]:
				if src["paid"][k]:
					out["paid"][k] = true
		for k in ["used", "clears", "dups"]:
			out[k] = maxi(int(out[k]), int(src.get(k, 0)))
		out["book"] = out["book"] or bool(src.get("book", false))
		if src.get("new") is Array:
			for id in src["new"]:
				if not id in out["new"]:
					out["new"].append(id)
	return out


## One line for the result card, e.g. "New sticker: Rose (First blooms 3/9)".
static func lines(got: Array) -> Array:
	var out := []
	for g in got:
		var st := find(str(g["id"]))
		var s := set_of(str(g["id"]))
		if st.is_empty():
			continue
		var name := _t(str(st["name"]))
		if g["new"]:
			out.append(_t("New sticker: %s (%s %d/9)") % [name, _t(str(s["name"])), set_count(s)])
		else:
			out.append(_t("Spare sticker: %s") % name)
		if str(g.get("set_done", "")) != "":
			var r := set_reward()
			out.append(_t("Sticker set finished: +%d coins.") % int(r.get("coins", 0)))
	return out


## Every name in stickers.json, so check_i18n.py sees them.
static func _i18n_keys() -> Array:
	return [_t("First blooms"), _t("Rose"), _t("Tulip"), _t("Lotus"), _t("Daisy"), _t("Iris"), _t("Lavender"),
		_t("Sunflower"), _t("Orchid"), _t("Jasmine"),
		_t("Arrow tricks"), _t("Chain arrow"), _t("Two-way arrow"), _t("Slide"), _t("Magnet"), _t("X-ray"), _t("Hint"),
		_t("Target arrow"), _t("Undo"), _t("Combo"),
		_t("Treasures"), _t("Treasure chest"), _t("Coin"), _t("Star"), _t("Trophy"), _t("Gift"), _t("Heart"),
		_t("Streak flame"), _t("Flag"), _t("Map"),
		_t("Play time"), _t("Zen"), _t("Daily puzzle"), _t("Challenge"), _t("Friends"), _t("Bot"), _t("Dice"),
		_t("Palette"), _t("Academy"), _t("Forever")]


# ---------------------------------------------------------------- drawing

## Draws one sticker: a white die-cut edge, a coloured disc and its art.
## Missing stickers are a faint outline with the slot number.
static func draw_sticker(ci: CanvasItem, st: Dictionary, c: Vector2, r: float, owned_it: bool, ink: Color, slot := 0, font: Font = null) -> void:
	if not (r >= 0.5):   # nothing to draw (also NaN); a zero size makes degenerate polygons
		return
	var col := Color(str(st.get("color", "#E5487A")))
	if not owned_it:
		ci.draw_circle(c, r, Color(ink, 0.06))
		ci.draw_arc(c, r, 0, TAU, 48, Color(ink, 0.22), 3.0, true)
		if font:
			var s := str(slot)
			var fs := maxi(1, int(r * 0.7))
			var w := font.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			ci.draw_string(font, c + Vector2(-w / 2.0, fs * 0.35), s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(ink, 0.35))
		return
	ci.draw_circle(c + Vector2(0, r * 0.06), r, Color(0, 0, 0, 0.18))
	ci.draw_circle(c, r, Color.WHITE)
	ci.draw_circle(c, r * 0.86, col)
	var art := str(st.get("art", "flower:5"))
	if art.begins_with("flower:"):
		UiKit.draw_flower(ci, c, r * 0.62, Color.WHITE, int(art.split(":")[1]), 1.0, 0.0)
		ci.draw_circle(c, r * 0.2, Color("#FFD24A"))
	else:
		UiKit.draw_icon(ci, art.trim_prefix("icon:"), c, r * 0.5, Color.WHITE)


## One set as a 3x3 grid. Tap a missing sticker to swap spares for it.
class SetGrid extends Control:
	signal picked(sid: String)
	var set_def := {}
	var ink := Color.WHITE
	var font: Font
	var highlight := {}   # sticker id -> true (just earned)
	var t := 0.0

	func _init() -> void:
		custom_minimum_size = Vector2(0, 330)
		mouse_filter = Control.MOUSE_FILTER_STOP

	func _process(d: float) -> void:
		if highlight.is_empty() or not is_visible_in_tree():
			return
		t += d
		queue_redraw()

	func _cell() -> float:
		return minf(size.x / 3.0, size.y / 3.0)

	func _center(i: int) -> Vector2:
		var cell := _cell()
		var x := i % 3
		if I18n.is_rtl():
			x = 2 - x
		var o := Vector2((size.x - cell * 3) / 2.0, (size.y - cell * 3) / 2.0)
		return o + Vector2((x + 0.5) * cell, (i / 3 + 0.5) * cell)

	func _draw() -> void:
		var cell := _cell()
		var arr: Array = set_def.get("stickers", [])
		for i in arr.size():
			var st: Dictionary = arr[i]
			var sid := str(st["id"])
			var c := _center(i)
			var r := cell * 0.36
			if highlight.has(sid):
				r *= 1.0 + 0.06 * sin(t * 5.0)
				ci_glow(c, r)
			Stickers.draw_sticker(self, st, c, r, Stickers.has(sid), ink, i + 1, font)
			var n := Stickers.count(sid)
			if n > 1 and font:
				var s := "x%d" % n
				draw_string(font, c + Vector2(r * 0.45, r * 0.95), s, HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(1, int(cell * 0.14)), Color(ink, 0.7))

	func ci_glow(c: Vector2, r: float) -> void:
		draw_circle(c, r * 1.22, Color("#FFD24A", 0.35))

	func _gui_input(e: InputEvent) -> void:
		var press: bool = (e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT) or (e is InputEventScreenTouch and e.pressed)
		if not press:
			return
		var arr: Array = set_def.get("stickers", [])
		for i in arr.size():
			if e.position.distance_to(_center(i)) < _cell() * 0.42:
				picked.emit(str(arr[i]["id"]))
				accept_event()
				return


# ---------------------------------------------------------------- book screen

## The sticker book: every set as a 3x3 grid with its reward. Tapping a
## missing sticker swaps spares for it (asks first). `back` reopens the
## screen it came from (events panel) or closes.
static func open(main, back := Callable()) -> void:
	var fresh := {}
	for id in _p()["new"]:
		fresh[id] = true
	mark_seen()
	var box := ScrollContainer.new()
	box.name = "StickerScroll"
	box.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.custom_minimum_size = Vector2(520, minf(780.0, main.size.y - 420.0))
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 10)
	box.add_child(v)
	var how: Label = main._label(_t("Earn stickers in weekly events and every %d levels you clear. Stickers are never sold.") % int(cfg().get("level_every", 5)), 21)
	how.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(how)
	var r := set_reward()
	for s in sets():
		var head: Label = main._label("%s  %d/9" % [_t(str(s["name"])), set_count(s)], 28)
		head.add_theme_color_override("font_color", Color(str(s["color"])).darkened(0.1))
		v.add_child(head)
		var g := SetGrid.new()
		g.name = "Set_" + str(s["id"])
		g.set_def = s
		g.ink = main._ink()
		g.font = main.ui_theme.default_font
		g.highlight = fresh
		g.picked.connect(func(sid: String): _tap(main, sid, back))
		v.add_child(g)
		var rl: Label = main._label(_t("Set done!") if set_done(s) else _t("Finish the set: +%d coins and %d hint.") % [int(r.get("coins", 0)), int(r.get("hints", 0))], 20)
		rl.add_theme_color_override("font_color", Color("#C99700"))
		v.add_child(rl)
	var close := func():
		if back.is_valid():
			back.call()
		else:
			main.overlay.visible = false
	main._panel(_t("Sticker book"), "", -1, _t("%d of %d stickers · %d spares") % [owned(), total(), spares()], [
		[_t("Gift spares to friends"), func(): main._toast(_t("Gifting spares to friends comes with online accounts.")), null, "gift"],
		[_t("Close"), close, Color("#FF7A3D")],
	], box)


static func _tap(main, sid: String, back: Callable) -> void:
	var st := find(sid)
	if st.is_empty():
		return
	var name := _t(str(st["name"]))
	if has(sid):
		main._toast(name)
		return
	if spares() < swap_cost():
		main._toast(_t("Swap %d spares for any sticker you pick. You have %d.") % [swap_cost(), spares()])
		return
	var art := StickerArt.new()
	art.st = st
	art.ink = main._ink()
	main._panel(_t("Swap for %s?") % name, _t("Trade %d spare stickers for this one.") % swap_cost(), -1, _t("You have %d spares") % spares(), [
		[_t("Swap"), func():
			if swap(sid):
				Sfx.play("unlock")
			open(main, back), Color("#FF7A3D")],
		[_t("Not now"), func(): open(main, back), null],
	], art)


class StickerArt extends Control:
	var st := {}
	var ink := Color.WHITE

	func _init() -> void:
		custom_minimum_size = Vector2(0, 150)

	func _draw() -> void:
		Stickers.draw_sticker(self, st, size / 2, 60.0, true, ink)
