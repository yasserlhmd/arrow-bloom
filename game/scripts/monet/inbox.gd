class_name Inbox
extends RefCounted
## The Inbox (Phase A, step A6j): an envelope on the home screen with a red
## badge and four tabs.
##   friends  invites, friend requests, challenge results
##   gifts    daily gift, streak and event rewards, compensation coins (one tap)
##   news     What's new, new albums, events
##   replies  answers to tester feedback (server-fed in Phase B)
## plus at most one labelled sponsor message (Sponsors) with a real reward.
## Local parts work now; server-fed parts use Inbox.add() when the server is on.
##
## Save.data["inbox"] = [{id, tab, title, body, reward: {coins, hints}, t, read, claimed, sponsor}]

const TABS := ["friends", "gifts", "news", "replies"]
const MAX := 60
const WIDE_WIDTH := 760.0   # card width on wide screens (units)


static func _list() -> Array:
	var l = Save.data.get("inbox")
	if not l is Array:
		l = []
		Save.data["inbox"] = l
	return l


static func find(id: String) -> Dictionary:
	for m in _list():
		if m is Dictionary and str(m.get("id", "")) == id:
			return m
	return {}


## Adds a message once (same id never twice). Returns it.
static func add(tab: String, id: String, title: String, body := "", reward := {}, sponsor := "") -> Dictionary:
	var have := find(id)
	if not have.is_empty():
		return have
	var m := {"id": id, "tab": tab, "title": title, "body": body, "reward": reward, "t": int(Time.get_unix_time_from_system()),
		"read": false, "claimed": reward.is_empty(), "sponsor": sponsor}
	var l := _list()
	l.push_front(m)
	while l.size() > MAX:
		l.pop_back()
	Save.save()
	return m


static func messages(tab: String) -> Array:
	return _list().filter(func(m): return m is Dictionary and m.get("tab", "") == tab)


static func badge(tab := "") -> int:
	var n := 0
	for m in _list():
		if not m is Dictionary or (tab != "" and m.get("tab", "") != tab):
			continue
		if not m.get("read", false) or not m.get("claimed", true):
			n += 1
	return n


## Local sources: today's gift, What's new, one sponsor message.
static func refresh(main) -> void:
	var day := Time.get_date_string_from_system()
	var gift := find("gift:" + day)
	if main._gift_ready():
		if gift.is_empty():
			add("gifts", "gift:" + day, "Daily gift", "A new gift every day.", {"coins": main.GIFT_COINS})
	elif not gift.is_empty() and not gift.get("claimed", false):
		gift["claimed"] = true
		gift["read"] = true
	var notes: Array = Tester.notes()
	if not notes.is_empty():
		var e: Dictionary = notes[0]
		var v := str(e.get("version", ""))
		if v != "" and find("news:" + v).is_empty():
			var m := add("news", "news:" + v, "What's new in %s", "\n".join(e.get("notes", [])))
			m["arg"] = v
	Plus.daily_gift()
	_refresh_sponsor()
	# A sponsor message disappears when sponsors are switched off or not allowed.
	if not Sponsors.allowed():
		Save.data["inbox"] = _list().filter(func(m): return not (m is Dictionary and str(m.get("sponsor", "")) != "" and not m.get("claimed", false)))


static func _refresh_sponsor() -> void:
	var active := 0
	for m in _list():
		if m is Dictionary and str(m.get("sponsor", "")) != "" and not m.get("claimed", false):
			active += 1
	if active >= Balance.i("sponsors.max_inbox_active", 1):
		return
	var c := Sponsors.pick("inbox")
	if c.is_empty():
		return
	var id := "sp:%s:%s" % [c["id"], Time.get_date_string_from_system()]
	if not find(id).is_empty():
		return
	add("gifts", id, str(c.get("title", "A gift from our sponsor")), str(c.get("body", "")), c.get("reward", {}), str(c["id"]))
	Sponsors.shown(c, "inbox")


## Claims a message's reward. Returns the coins added.
static func claim(main, m: Dictionary) -> int:
	if m.get("claimed", false):
		return 0
	var id := str(m["id"])
	if id.begins_with("gift:"):
		main._claim_gift()
		m["claimed"] = true
		m["read"] = true
		Save.save()
		return main.GIFT_COINS
	var r: Dictionary = m.get("reward", {})
	var coins := int(r.get("coins", 0))
	Save.next_key = "inbox:" + id
	Save.next_reason = "sponsor" if str(m.get("sponsor", "")) != "" else "inbox"
	if coins > 0:
		Save.add_coins(coins)
	if r.has("hints"):
		Save.data["hints"] = Save.hints() + int(r["hints"])
	if r.has("skin") and ResourceLoader.exists("res://scripts/monet/skins.gd"):
		load("res://scripts/monet/skins.gd").unlock(str(r["skin"]), "sponsor")
	m["claimed"] = true
	m["read"] = true
	if str(m.get("sponsor", "")) != "":
		for c in Sponsors.campaigns():
			if c is Dictionary and str(c.get("id", "")) == str(m["sponsor"]):
				Sponsors.clicked(c, "inbox")
	Save.save()
	Analytics.track("inbox_claim", {"id": id.get_slice(":", 0), "coins": coins})
	return coins


# ---------------------------------------------------------------- screen

static func _i18n_keys() -> Array:
	return [TranslationServer.translate("Friends"), TranslationServer.translate("Gifts"), TranslationServer.translate("News"),
		TranslationServer.translate("Replies"), TranslationServer.translate("Daily gift"), TranslationServer.translate("A new gift every day."),
		TranslationServer.translate("What's new in %s"), TranslationServer.translate("A gift from our sponsor")]


const TAB_NAMES := {"friends": "Friends", "gifts": "Gifts", "news": "News", "replies": "Replies"}
const EMPTY := {"friends": "Invites, friend requests and challenge results show up here.",
	"gifts": "Gifts and rewards show up here.", "news": "News about the game shows up here.",
	"replies": "When we answer your feedback, the reply shows up here."}


static func _i18n_empty() -> Array:
	return [TranslationServer.translate("Invites, friend requests and challenge results show up here."),
		TranslationServer.translate("Gifts and rewards show up here."), TranslationServer.translate("News about the game shows up here."),
		TranslationServer.translate("When we answer your feedback, the reply shows up here.")]


static func open(main, tab := "") -> void:
	refresh(main)
	if tab == "":
		tab = "gifts"
		for t in TABS:
			if badge(t) > 0:
				tab = t
				break
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	# Wider card on unfolded foldables, tablets and TVs so lines stay readable.
	if Layout.wide:
		box.custom_minimum_size.x = WIDE_WIDTH
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 6)
	box.add_child(tabs)
	for t in TABS:
		var tt: String = t
		var n := badge(t)
		var b: Button = main._button(main.tr(TAB_NAMES[t]) + (" · %d" % n if n > 0 else ""), func(): open(main, tt), 24)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if t == tab:
			main._accent_button(b, UiKit.CORAL)
		tabs.add_child(b)
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var max_h := minf(680.0, Layout.size.y * 0.55)
	sc.custom_minimum_size = Vector2(0, 160)
	box.add_child(sc)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 12)
	sc.add_child(list)
	# The list is only as tall as its messages (no big empty gap), up to max_h,
	# then it scrolls.
	list.resized.connect(func():
		if is_instance_valid(sc):
			sc.custom_minimum_size.y = clampf(list.size.y, 160.0, max_h), CONNECT_DEFERRED)
	var msgs := messages(tab)
	if msgs.is_empty():
		var e: Label = main._label(main.tr(EMPTY[tab]), 26)
		e.modulate.a = 0.6
		e.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		list.add_child(e)
	for m in msgs:
		list.add_child(_card(main, m, tab))
		m["read"] = true
	Save.save()
	main._panel(main.tr("Inbox"), "", -1, "", [[main.tr("Close"), func():
		main.overlay.visible = false
		main._refresh_inbox_button(), null]], box)
	main._refresh_inbox_button()


static func _card(main, m: Dictionary, tab: String) -> Control:
	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	var ink: Color = main._ink()
	var sponsored := str(m.get("sponsor", "")) != ""
	sb.bg_color = Color(ink, 0.05)
	sb.set_corner_radius_all(18)
	sb.set_content_margin_all(18)
	if sponsored:
		sb.border_color = Color("#E9B10A")
		sb.set_border_width_all(2)
	card.add_theme_stylebox_override("panel", sb)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	card.add_child(v)
	if sponsored:
		var tag: Label = main._label(Sponsors.label(), 22)
		tag.add_theme_color_override("font_color", Color("#B08800"))
		tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		v.add_child(tag)
	var title: String = main.tr(str(m.get("title", "")))
	if m.has("arg"):
		title = title % str(m["arg"])
	elif m.has("args"):
		title = title % m["args"]
	var t: Label = main._label(title, 30)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(t)
	var body := str(m.get("body", ""))
	if body != "":
		var lines: PackedStringArray = body.split("\n", false)
		for line in lines:
			# Several lines (like release notes) read as a bullet list.
			var txt: String = main.tr(line)
			if lines.size() > 1:
				txt = "•  " + txt
			var b: Label = main._label(txt, 26)
			b.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			b.modulate.a = 0.82
			v.add_child(b)
	var r: Dictionary = m.get("reward", {})
	if not r.is_empty():
		var what := []
		if int(r.get("coins", 0)) > 0:
			what.append(main.tr("+%d coins") % int(r["coins"]))
		if int(r.get("hints", 0)) > 0:
			what.append(main.tr("+%d hints") % int(r["hints"]))
		if r.has("skin"):
			what.append(main.tr("a new arrow skin"))
		var claimed: bool = m.get("claimed", false)
		var btn: Button = main._button(main.tr("Claimed") if claimed else main.tr("Claim %s") % ", ".join(what), func():
			var c := claim(main, m)
			if c > 0:
				Sfx.play("coin")
				main._toast(main.tr("+%d coins") % c)
			open(main, tab), 26)
		btn.disabled = claimed
		if not claimed:
			main._accent_button(btn, Color("#E9B10A") if not sponsored else UiKit.CORAL)
		v.add_child(btn)
	return card
