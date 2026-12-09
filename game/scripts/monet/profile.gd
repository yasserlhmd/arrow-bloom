class_name Profile
extends RefCounted
## Player identity (Phase A, step A6i): a funny automatic name, an avatar,
## and the Profile screen.
##
## Nothing is asked up front. Every player starts as something like
## "Captain Noodle" with a random free avatar. The name is stored as word
## indexes, so it reads right in English and Arabic. At the first social
## moment (Play with friends, Puzzle Hall publish) the game offers to change
## it once. Save.data["profile"] = {t, a, n, custom, avatar, social_asked}.

## Title + silly thing ("Sir Pickle") or silly adjective + animal ("Sneaky Penguin").
## Arabic puts the adjective after the noun, so each part is translated alone.
const TITLES := ["Sir", "Captain", "Professor", "Doctor", "Lord", "Agent", "Chef", "Uncle", "Baron", "Major", "Mister", "Count"]
const THINGS := ["Noodle", "Pickle", "Potato", "Waffle", "Muffin", "Nugget", "Pudding", "Biscuit", "Meatball", "Dumpling",
	"Marshmallow", "Pancake", "Falafel", "Hummus", "Kunafa", "Shawarma", "Mango", "Cucumber", "Eggplant", "Wobbles", "Sprinkles", "Turnip"]
const ADJECTIVES := ["Sneaky", "Sleepy", "Grumpy", "Fluffy", "Wobbly", "Dizzy", "Clumsy", "Cheeky", "Giggly", "Hungry",
	"Speedy", "Lazy", "Fancy", "Bouncy", "Sassy", "Confused"]
const ANIMALS := ["Penguin", "Hedgehog", "Camel", "Raccoon", "Panda", "Rooster", "Frog", "Octopus", "Flamingo", "Lobster",
	"Hippo", "Kangaroo", "Koala", "Hamster", "Pelican", "Yak"]

const MAX_NAME := 14

## Avatars: a face style on a colour. "need" says how to unlock it:
## "" free, "stars:N", "medals:N", "level:N", "pass".
const AVATARS := [
	{"id": "smile", "col": "#FF7A3D", "need": ""},
	{"id": "cool", "col": "#5B6CFF", "need": ""},
	{"id": "tongue", "col": "#22A06B", "need": ""},
	{"id": "googly", "col": "#E5484D", "need": ""},
	{"id": "sleepy", "col": "#14B8A6", "need": ""},
	{"id": "wink", "col": "#A855F7", "need": ""},
	{"id": "arrow", "col": "#FFB020", "need": ""},
	{"id": "bloom", "col": "#EC4899", "need": ""},
	{"id": "mustache", "col": "#8B5E3C", "need": "stars:30"},
	{"id": "party", "col": "#0EA5E9", "need": "stars:75"},
	{"id": "pirate", "col": "#334155", "need": "stars:150"},
	{"id": "alien", "col": "#84CC16", "need": "level:25"},
	{"id": "robot", "col": "#64748B", "need": "level:60"},
	{"id": "ninja", "col": "#111827", "need": "medals:5"},
	{"id": "nerd", "col": "#F97316", "need": "medals:15"},
	{"id": "crown", "col": "#EAB308", "need": "pass"},
	{"id": "starry", "col": "#7C3AED", "need": "pass"},
]


static func _p() -> Dictionary:
	var p = Save.data.get("profile")
	if not p is Dictionary:
		p = {}
		Save.data["profile"] = p
	if not p.has("t"):
		_roll(p)
		var free := []
		for i in AVATARS.size():
			if AVATARS[i]["need"] == "":
				free.append(i)
		p["avatar"] = AVATARS[free[randi() % free.size()]]["id"]
		Save.save()
	return p


## A new random automatic name (kind 0 = title + thing, 1 = adjective + animal).
static func _roll(p: Dictionary) -> void:
	p["t"] = randi() % 2
	if int(p["t"]) == 0:
		p["a"] = randi() % TITLES.size()
		p["n"] = randi() % THINGS.size()
	else:
		p["a"] = randi() % ADJECTIVES.size()
		p["n"] = randi() % ANIMALS.size()


static func auto_name() -> String:
	var p := _p()
	return name_of(int(p["t"]), int(p["a"]), int(p["n"]))


## A funny name from word indexes (kind 0 = title + thing, 1 = adjective +
## animal), in the current language. League rivals use it too.
static func name_of(kind: int, a: int, n: int) -> String:
	var tr := func(s): return TranslationServer.translate(s)
	if kind == 0:
		var t: String = tr.call(TITLES[a % TITLES.size()])
		var th: String = tr.call(THINGS[n % THINGS.size()])
		return "%s %s" % [t, th]
	var adj: String = tr.call(ADJECTIVES[a % ADJECTIVES.size()])
	var an: String = tr.call(ANIMALS[n % ANIMALS.size()])
	if TranslationServer.get_locale().begins_with("ar"):
		return "%s %s" % [an, adj]
	return "%s %s" % [adj, an]


static func display_name() -> String:
	var c := str(_p().get("custom", ""))
	if c == "":
		c = str(Save.data.get("mp_name", ""))
	return c if c != "" else auto_name()


## A name the player chose: here, or earlier in Play with friends (mp_name).
static func has_custom() -> bool:
	return str(_p().get("custom", "")) != "" or str(Save.data.get("mp_name", "")) != ""


static func set_custom_name(n: String) -> void:
	var s := n.strip_edges().replace("\n", " ")
	if s.length() > MAX_NAME:
		s = s.substr(0, MAX_NAME)
	_p()["custom"] = s
	Save.data["mp_name"] = s
	Save.save()


## Back to a fresh funny name.
static func reroll() -> void:
	var p := _p()
	_roll(p)
	p["custom"] = ""
	Save.data["mp_name"] = ""
	Save.save()


static func avatar() -> Dictionary:
	var id := str(_p().get("avatar", "smile"))
	for a in AVATARS:
		if a["id"] == id:
			return a
	return AVATARS[0]


static func total_stars() -> int:
	var s := 0
	var st = Save.data.get("stars", {})
	if st is Dictionary:
		for k in st:
			s += int(st[k])
	return s


static func unlocked(a: Dictionary) -> bool:
	var need := str(a["need"])
	if need == "":
		return true
	if need == "pass":
		return Entitlements.has("pass_premium")
	var parts := need.split(":")
	var n := int(parts[1])
	match parts[0]:
		"stars": return total_stars() >= n
		"level": return int(Save.data.get("level", 1)) > n
		"medals": return Academy.medals_in(Save.data.get("academy", {})) >= n
	return false


static func need_text(a: Dictionary) -> String:
	var need := str(a["need"])
	if need == "pass":
		return TranslationServer.translate("Season pass")
	var parts := need.split(":")
	match parts[0]:
		"stars": return TranslationServer.translate("%d stars") % int(parts[1])
		"level": return TranslationServer.translate("Level %d") % int(parts[1])
		"medals": return TranslationServer.translate("%d medals") % int(parts[1])
	return ""


static func set_avatar(id: String) -> void:
	_p()["avatar"] = id
	Save.save()


# ---------------------------------------------------------------- screens

static func _name_edit(main) -> LineEdit:
	var edit := LineEdit.new()
	edit.text = display_name()
	edit.max_length = MAX_NAME
	edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
	edit.add_theme_font_size_override("font_size", 32)
	var ink: Color = main._ink()
	edit.add_theme_color_override("font_color", ink)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(ink, 0.06)
	sb.border_color = Color(ink, 0.25)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(18)
	sb.set_content_margin_all(12)
	edit.add_theme_stylebox_override("normal", sb)
	var fsb := sb.duplicate()
	fsb.border_color = UiKit.CORAL
	edit.add_theme_stylebox_override("focus", fsb)
	return edit


static func _i18n_keys() -> Array:
	var out := []
	for w in TITLES + THINGS + ADJECTIVES + ANIMALS:
		out.append(TranslationServer.translate(w))
	return out


## The Profile screen: avatar, name (edit or roll a new funny one), avatar grid.
static func open(main) -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	var big := AvatarView.new(avatar(), 140)
	big.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(big)
	var edit := _name_edit(main)
	edit.text_submitted.connect(func(tx):
		set_custom_name(tx)
		edit.release_focus())
	edit.focus_exited.connect(func():
		if edit.text.strip_edges() != display_name():
			set_custom_name(edit.text))
	box.add_child(edit)
	box.add_child(main._button(main.tr("Give me a new silly name"), func():
		reroll()
		edit.text = display_name()
		Sfx.play("click"), 24))
	box.add_child(main._button(main.tr("Arrow skins"), func(): Skins.open(main), 24))
	var hint: Label = main._label(main.tr("Pick an avatar. Earn more with stars, medals and the season pass."), 20)
	hint.modulate.a = 0.7
	box.add_child(hint)
	var grid := GridContainer.new()
	grid.columns = 5 if Layout.size.x < 900 else 9
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	grid.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(grid)
	var cur := str(avatar()["id"])
	for a in AVATARS:
		var av: Dictionary = a
		var cell := AvatarView.new(av, 84)
		cell.locked = not unlocked(av)
		cell.selected = av["id"] == cur
		cell.mouse_filter = Control.MOUSE_FILTER_STOP
		cell.tooltip_text = need_text(av) if cell.locked else ""
		cell.gui_input.connect(func(ev):
			if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
				if cell.locked:
					main._toast(main.tr("Unlocks at: %s") % need_text(av))
					return
				set_avatar(str(av["id"]))
				Sfx.play("click")
				big.avatar = av
				big.queue_redraw()
				for c in grid.get_children():
					c.selected = c.avatar["id"] == av["id"]
					c.queue_redraw()
				main._refresh_profile_button())
		grid.add_child(cell)
	main._panel(main.tr("Your profile"), "", -1, "", [[main.tr("Done"), func():
		if edit.text.strip_edges() != display_name() and edit.text.strip_edges() != "":
			set_custom_name(edit.text)
		main.overlay.visible = false
		main._refresh_profile_button(), UiKit.CORAL]], box)


## First social moment: offer once to change the automatic name, then go on.
static func social_moment(main, done: Callable) -> void:
	var p := _p()
	if p.get("social_asked", false) or has_custom():
		done.call()
		return
	p["social_asked"] = true
	Save.save()
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	var av := AvatarView.new(avatar(), 110)
	av.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(av)
	var edit := _name_edit(main)
	box.add_child(edit)
	box.add_child(main._button(main.tr("Another silly name"), func():
		reroll()
		p["social_asked"] = true
		edit.text = display_name(), 24))
	main._panel(main.tr("Other players will see you as"), main.tr("Keep it, roll a new one or type your own. You can change it any time in your profile."), -1, "", [
		[main.tr("Let's go"), func():
			if edit.text.strip_edges() != "" and edit.text.strip_edges() != auto_name():
				set_custom_name(edit.text)
			main.overlay.visible = false
			main._refresh_profile_button()
			done.call(), UiKit.CORAL],
	], box)


## Around day 3: one optional card asking country and play style, for coins.
static func help_card_due() -> bool:
	var p := _p()
	if p.get("help_done", false) or p.get("help_skipped", false):
		return false
	var first := int(Save.data.get("first_day_t", 0))
	if first == 0:
		Save.data["first_day_t"] = int(Time.get_unix_time_from_system())
		Save.save()
		return false
	return int(Time.get_unix_time_from_system()) - first >= 3 * 86400 and int(Save.data.get("level", 1)) > 8


const STYLES := ["A few minutes a day", "Long relaxing sessions", "I love hard puzzles", "I play with friends and family"]
const REGIONS := ["Gulf", "Other Arab country", "Europe", "North America", "Asia", "Somewhere else"]


static func open_help_card(main) -> void:
	var reward := Balance.i("rewards.help_card", 50)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	var region := OptionButton.new()
	region.add_theme_font_size_override("font_size", 26)
	region.add_item(main.tr("Where do you play from?"))
	for r in REGIONS:
		region.add_item(main.tr(r))
	box.add_child(region)
	var style := OptionButton.new()
	style.add_theme_font_size_override("font_size", 26)
	style.add_item(main.tr("How do you like to play?"))
	for s in STYLES:
		style.add_item(main.tr(s))
	box.add_child(style)
	var p := _p()
	main._panel(main.tr("Help us improve"), main.tr("Two quick questions, both optional. +%d coins as a thank you.") % reward, -1, "", [
		[main.tr("Send"), func():
			if region.selected <= 0 and style.selected <= 0:
				main._toast(main.tr("Pick at least one answer"))
				return
			p["help_done"] = true
			Save.next_reason = "help_card"
			Save.add_coins(reward)
			Save.save()
			Analytics.track("help_card", {"region": REGIONS[region.selected - 1] if region.selected > 0 else "",
				"style": STYLES[style.selected - 1] if style.selected > 0 else ""})
			main.overlay.visible = false
			main._toast(main.tr("Thank you! +%d coins") % reward), UiKit.CORAL],
		[main.tr("Not now"), func():
			p["help_skipped"] = true
			Save.save()
			main.overlay.visible = false, null],
	], box)


# ---------------------------------------------------------------- the avatar picture

## Draws a face on a coloured circle. No images, no emoji (the web font
## can't draw them), so every avatar is a few shapes.
class AvatarView extends Control:
	var avatar: Dictionary
	var locked := false
	var selected := false

	func _init(a: Dictionary, px := 84.0) -> void:
		avatar = a
		custom_minimum_size = Vector2(px, px)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var r := minf(size.x, size.y) * 0.5
		var c := size / 2
		var col := Color(str(avatar.get("col", "#FF7A3D")))
		if locked:
			col = Color(col, 0.25)
		if selected:
			draw_circle(c, r, Color.WHITE)
			draw_arc(c, r - 2, 0, TAU, 48, UiKit.CORAL, 4, true)
		draw_circle(c, r * (0.86 if selected else 0.96), col)
		if locked:
			_lock(c, r)
			return
		Profile.draw_face(self, str(avatar["id"]), c, r * 0.8)

	func _lock(c: Vector2, r: float) -> void:
		var ink := Color(0, 0, 0, 0.45)
		draw_rect(Rect2(c + Vector2(-r * 0.28, -r * 0.05), Vector2(r * 0.56, r * 0.42)), ink)
		draw_arc(c + Vector2(0, -r * 0.05), r * 0.18, PI, TAU, 16, ink, r * 0.08, true)


static func draw_face(ci: CanvasItem, id: String, c: Vector2, r: float) -> void:
	var ink := Color("#1F2430")
	var w := Color.WHITE
	var lw := maxf(2.0, r * 0.09)
	var le := c + Vector2(-r * 0.35, -r * 0.15)
	var re := c + Vector2(r * 0.35, -r * 0.15)
	var eye := r * 0.12
	var smile := func(open := false):
		if open:
			ci.draw_arc(c + Vector2(0, r * 0.12), r * 0.38, 0.15, PI - 0.15, 20, ink, lw, true)
			ci.draw_line(c + Vector2(-r * 0.37, r * 0.2), c + Vector2(r * 0.37, r * 0.2), ink, lw, true)
		else:
			ci.draw_arc(c + Vector2(0, r * 0.1), r * 0.38, 0.3, PI - 0.3, 20, ink, lw, true)
	var dots := func():
		ci.draw_circle(le, eye, ink)
		ci.draw_circle(re, eye, ink)
	match id:
		"smile":
			dots.call()
			smile.call()
		"cool":
			ci.draw_rect(Rect2(le - Vector2(r * 0.25, r * 0.15), Vector2(r * 0.5, r * 0.3)), ink)
			ci.draw_rect(Rect2(re - Vector2(r * 0.25, r * 0.15), Vector2(r * 0.5, r * 0.3)), ink)
			ci.draw_line(le, re, ink, lw, true)
			ci.draw_line(c + Vector2(-r * 0.25, r * 0.35), c + Vector2(r * 0.3, r * 0.28), ink, lw, true)
		"tongue":
			ci.draw_line(le + Vector2(-eye, -eye), le + Vector2(eye, eye), ink, lw, true)
			ci.draw_line(le + Vector2(-eye, eye), le + Vector2(eye, -eye), ink, lw, true)
			ci.draw_circle(re, eye, ink)
			smile.call(true)
			ci.draw_circle(c + Vector2(r * 0.1, r * 0.42), r * 0.16, Color("#FF6B8A"))
		"googly":
			ci.draw_circle(le, r * 0.24, w)
			ci.draw_circle(re + Vector2(0, -r * 0.05), r * 0.3, w)
			ci.draw_circle(le + Vector2(r * 0.08, r * 0.1), r * 0.1, ink)
			ci.draw_circle(re + Vector2(-r * 0.1, -r * 0.15), r * 0.12, ink)
			ci.draw_arc(c + Vector2(0, r * 0.45), r * 0.2, PI + 0.4, TAU - 0.4, 12, ink, lw, true)
		"sleepy":
			ci.draw_arc(le, eye * 1.4, 0.2, PI - 0.2, 10, ink, lw, true)
			ci.draw_arc(re, eye * 1.4, 0.2, PI - 0.2, 10, ink, lw, true)
			ci.draw_circle(c + Vector2(0, r * 0.38), r * 0.1, ink)
			ci.draw_string(ThemeDB.fallback_font, c + Vector2(r * 0.45, -r * 0.45), "z", HORIZONTAL_ALIGNMENT_LEFT, -1, int(r * 0.5), w)
		"wink":
			ci.draw_circle(le, eye, ink)
			ci.draw_line(re + Vector2(-eye * 1.3, 0), re + Vector2(eye * 1.3, 0), ink, lw, true)
			smile.call()
		"arrow":
			dots.call()
			smile.call()
			var tip := c + Vector2(0, -r * 1.05)
			ci.draw_line(c + Vector2(0, -r * 0.55), tip, w, lw * 1.4, true)
			ci.draw_colored_polygon(PackedVector2Array([tip + Vector2(0, -r * 0.2), tip + Vector2(-r * 0.2, r * 0.05), tip + Vector2(r * 0.2, r * 0.05)]), w)
		"bloom":
			for k in 5:
				var a := TAU * k / 5.0 - PI / 2
				ci.draw_circle(c + Vector2(cos(a), sin(a)) * r * 0.95 + Vector2(0, -r * 0.6), r * 0.14, Color("#FFE066"))
			dots.call()
			smile.call()
		"mustache":
			dots.call()
			ci.draw_arc(c + Vector2(-r * 0.2, r * 0.22), r * 0.2, 0, PI, 12, ink, lw * 1.8, true)
			ci.draw_arc(c + Vector2(r * 0.2, r * 0.22), r * 0.2, 0, PI, 12, ink, lw * 1.8, true)
		"party":
			dots.call()
			smile.call(true)
			var top := c + Vector2(r * 0.1, -r * 1.25)
			ci.draw_colored_polygon(PackedVector2Array([top, c + Vector2(-r * 0.35, -r * 0.55), c + Vector2(r * 0.5, -r * 0.5)]), Color("#FFE066"))
			ci.draw_circle(top, r * 0.1, Color("#FF6B8A"))
		"pirate":
			ci.draw_circle(re, eye, ink)
			ci.draw_circle(le, r * 0.2, ink)
			ci.draw_line(c + Vector2(-r * 0.9, -r * 0.55), c + Vector2(r * 0.6, -r * 0.2), ink, lw * 0.7, true)
			ci.draw_arc(c + Vector2(r * 0.05, r * 0.15), r * 0.3, 0.4, PI - 0.9, 16, ink, lw, true)
		"alien":
			ci.draw_circle(le, r * 0.2, ink)
			ci.draw_circle(re, r * 0.2, ink)
			ci.draw_circle(le + Vector2(-r * 0.05, -r * 0.06), r * 0.06, w)
			ci.draw_circle(re + Vector2(-r * 0.05, -r * 0.06), r * 0.06, w)
			ci.draw_line(c + Vector2(-r * 0.3, -r * 0.75), c + Vector2(-r * 0.5, -r * 1.15), ink, lw, true)
			ci.draw_line(c + Vector2(r * 0.3, -r * 0.75), c + Vector2(r * 0.5, -r * 1.15), ink, lw, true)
			ci.draw_circle(c + Vector2(-r * 0.5, -r * 1.15), r * 0.1, Color("#FFE066"))
			ci.draw_circle(c + Vector2(r * 0.5, -r * 1.15), r * 0.1, Color("#FFE066"))
			ci.draw_arc(c + Vector2(0, r * 0.25), r * 0.15, 0.2, PI - 0.2, 10, ink, lw, true)
		"robot":
			ci.draw_rect(Rect2(le - Vector2(eye, eye), Vector2(eye * 2, eye * 2)), Color("#7CFFCB"))
			ci.draw_rect(Rect2(re - Vector2(eye, eye), Vector2(eye * 2, eye * 2)), Color("#7CFFCB"))
			ci.draw_rect(Rect2(c + Vector2(-r * 0.35, r * 0.25), Vector2(r * 0.7, r * 0.18)), ink, false, lw)
			for k in 3:
				ci.draw_line(c + Vector2(-r * 0.17 + k * r * 0.17, r * 0.25), c + Vector2(-r * 0.17 + k * r * 0.17, r * 0.43), ink, lw * 0.6)
			ci.draw_line(c + Vector2(0, -r * 0.8), c + Vector2(0, -r * 1.1), ink, lw, true)
			ci.draw_circle(c + Vector2(0, -r * 1.1), r * 0.09, Color("#E5484D"))
		"ninja":
			ci.draw_rect(Rect2(c + Vector2(-r, -r * 0.35), Vector2(r * 2, r * 0.4)), Color("#E5484D"))
			ci.draw_line(le + Vector2(-eye, -eye * 0.6), le + Vector2(eye, 0), w, lw, true)
			ci.draw_line(re + Vector2(eye, -eye * 0.6), re + Vector2(-eye, 0), w, lw, true)
			ci.draw_circle(le + Vector2(0, eye * 0.3), eye * 0.6, w)
			ci.draw_circle(re + Vector2(0, eye * 0.3), eye * 0.6, w)
		"nerd":
			ci.draw_arc(le, r * 0.22, 0, TAU, 20, ink, lw, true)
			ci.draw_arc(re, r * 0.22, 0, TAU, 20, ink, lw, true)
			ci.draw_line(le + Vector2(r * 0.22, 0), re - Vector2(r * 0.22, 0), ink, lw, true)
			dots.call()
			smile.call(true)
			ci.draw_rect(Rect2(c + Vector2(-r * 0.12, r * 0.2), Vector2(r * 0.24, r * 0.14)), w)
		"crown":
			dots.call()
			smile.call()
			var b := c + Vector2(0, -r * 0.7)
			ci.draw_colored_polygon(PackedVector2Array([b + Vector2(-r * 0.5, 0), b + Vector2(-r * 0.5, -r * 0.4), b + Vector2(-r * 0.25, -r * 0.15),
				b + Vector2(0, -r * 0.5), b + Vector2(r * 0.25, -r * 0.15), b + Vector2(r * 0.5, -r * 0.4), b + Vector2(r * 0.5, 0)]), Color("#FFD43B"))
		"starry":
			for e in [le, re]:
				var pts := PackedVector2Array()
				for k in 10:
					var a := TAU * k / 10.0 - PI / 2
					pts.append(e + Vector2(cos(a), sin(a)) * (r * 0.2 if k % 2 == 0 else r * 0.08))
				ci.draw_colored_polygon(pts, Color("#FFE066"))
			smile.call(true)
		_:
			dots.call()
			smile.call()
