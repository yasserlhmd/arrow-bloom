class_name PartyScreen
extends Control
## "Play with friends": party lobby (friends, nearby, invites, mode, bots),
## the live match view for every mode, and scoreboards.
## Created by main.gd and freed when the player leaves. Networking is in
## MatchNet and the Online autoload; scoring in RaceRules.

const COLORS := [Color("#FF7A3D"), Color("#0EA5E9"), Color("#22A06B"), Color("#8B5CF6")]
const TEAM_COLORS := {"A": Color("#FF7A3D"), "B": Color("#0EA5E9")}

var main: Node
var net: MatchNet
var pal: Dictionary

var lobby: Control
var game: Control
var popup_layer: Control

# lobby widgets
var name_edit: LineEdit
var conn_label: Label
var members_box: HBoxContainer
var mode_btns := {}
var mode_desc: Label
var bots_btn: Button
var start_btn: Button
var wait_label: Label
var friends_box: VBoxContainer
var nearby_box: VBoxContainer
var requests_box: VBoxContainer
var recent_box: VBoxContainer
var quick_btn: Button
var status_label: Label
var scroll: ScrollContainer

# game widgets
var board: BoardView
var round_label: Label
var timer_label: Label
var rows_box: VBoxContainer
var rows := {}
var count_label: Label
var hint_label: Label

var lan: LanLink
var lan_box: VBoxContainer
var chal_box: VBoxContainer
var pending := {}          # solo run for a challenge: {kind: send|answer, ...}
var local_mode := ""       # "", "turns" (pass the phone), "duel" (alternate taps)
var lp := {}               # local (one phone) match state
var my_c := 0
var my_m := 0
var my_h := RaceRules.HEARTS
var my_fin := -1
var my_out := false
var _counting := -1.0
var _refresh_t := 0.0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	Layout.changed.connect(_fit_board)
	pal = main.pal
	var bg := ColorRect.new()
	bg.color = pal["bg"]
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	net = MatchNet.new()
	add_child(net)
	net.status.connect(func(t):
		status_label.text = t
		status_label.visible = t != "")
	net.party_changed.connect(_refresh_lobby)
	net.round_started.connect(_on_round_started)
	net.updated.connect(_refresh_rows)
	net.remote_tap.connect(_on_remote_tap)
	net.round_finished.connect(_on_round_finished)
	net.match_finished.connect(_on_match_finished)
	net.left_party.connect(func(reason):
		_toast(reason)
		_new_party())
	Online.friends_changed.connect(_refresh_lists)
	Online.nearby_changed.connect(_refresh_lists)
	Online.request_received.connect(func(_f, _n): _refresh_lists())
	Online.challenges_changed.connect(_refresh_lists)
	lan = LanLink.new()
	add_child(lan)
	lan.hosts_changed.connect(_refresh_lists)
	lan.link_lost.connect(func():
		if net.link:
			_toast(tr("Lost the Wi-Fi game"))
			_new_party())
	Online.connection_changed.connect(func(_up):
		_refresh_conn()
		if net.phase == "party" and net.offline and Online.up and net.humans() == 1:
			_new_party())
	_build_lobby()
	_build_game()
	popup_layer = Control.new()
	popup_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	popup_layer.visible = false
	add_child(popup_layer)
	_show_view(lobby)
	Online.connect_relay()
	Online.scan_nearby(true)
	_new_party()


func _exit_tree() -> void:
	Online.scan_nearby(false)


# ---------------------------------------------------------------- helpers

func _ink() -> Color:
	return pal["ink"]


func _btn(kind: String, text: String, cb: Callable, color = null, font := 30) -> Button:
	var b: Button = main._button("", cb, font)
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_theme_constant_override("separation", 10)
	b.add_child(h)
	var fg: Color = pal["button_text"] if color == null else Color.WHITE
	if kind != "":
		var ic := UiKit.Icon.new(kind, fg, font * 1.15)
		ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		h.add_child(ic)
	if text != "":
		var l := Label.new()
		l.text = text
		l.name = "Text"
		l.add_theme_font_size_override("font_size", font)
		l.add_theme_color_override("font_color", fg)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.add_child(l)
	b.custom_minimum_size.y = font * 2.4
	b.custom_minimum_size.x = font * 2.4 if text == "" else h.get_combined_minimum_size().x + 40
	if color != null:
		main._accent_button(b, color)
	return b


func _set_btn_text(b: Button, t: String) -> void:
	var l := b.find_child("Text", true, false) as Label
	if l:
		l.text = t


func _label(t: String, size := 26, left := false) -> Label:
	var l: Label = main._label(t, size)
	if left:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	return l


func _section(parent: Control, title: String, kind: String) -> VBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	parent.add_child(h)
	h.add_child(UiKit.Icon.new(kind, _ink(), 30))
	var l := _label(title, 26, true)
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(l)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	parent.add_child(box)
	return box


func _show_view(v: Control) -> void:
	lobby.visible = v == lobby
	game.visible = v == game


func _toast(t: String) -> void:
	if main.has_method("_toast"):
		main._toast(t)


# ---------------------------------------------------------------- lobby

func _build_lobby() -> void:
	lobby = Control.new()
	lobby.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(lobby)
	Layout.column(lobby, main.COLUMN)
	var top := HBoxContainer.new()
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.offset_left = 24
	top.offset_right = -24
	top.offset_top = 24
	top.offset_bottom = 96
	top.add_theme_constant_override("separation", 14)
	lobby.add_child(top)
	top.add_child(_btn("home", "", leave, null, 26))
	var t := _label(tr("Play with friends"), 36)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.autowrap_mode = TextServer.AUTOWRAP_OFF
	top.add_child(t)
	top.add_child(_btn("stats", "", _open_stats, null, 26))
	scroll = ScrollContainer.new()
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.offset_top = 108
	scroll.offset_left = 30
	scroll.offset_right = -30
	scroll.offset_bottom = -20
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	lobby.add_child(scroll)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 16)
	scroll.add_child(v)

	var nr := HBoxContainer.new()
	nr.add_theme_constant_override("separation", 12)
	v.add_child(nr)
	var yn := _label(tr("Your name"), 24)
	yn.autowrap_mode = TextServer.AUTOWRAP_OFF
	nr.add_child(yn)
	name_edit = LineEdit.new()
	name_edit.text = Online.my_name()
	name_edit.max_length = 14
	name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_edit.add_theme_font_size_override("font_size", 28)
	name_edit.add_theme_color_override("font_color", _ink())
	var sb := StyleBoxFlat.new()
	sb.bg_color = pal["panel"]
	sb.border_color = Color(_ink(), 0.25)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(18)
	sb.set_content_margin_all(12)
	name_edit.add_theme_stylebox_override("normal", sb)
	name_edit.add_theme_stylebox_override("focus", sb)
	name_edit.text_changed.connect(func(tx): Online.set_my_name(tx))
	nr.add_child(name_edit)
	conn_label = _label("", 20)
	conn_label.modulate.a = 0.7
	v.add_child(conn_label)

	var party := _section(v, tr("Your party"), "friends")
	members_box = HBoxContainer.new()
	members_box.add_theme_constant_override("separation", 10)
	party.add_child(members_box)

	var modes := _section(v, tr("Mode"), "play")
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 12)
	g.add_theme_constant_override("v_separation", 12)
	modes.add_child(g)
	for m in RaceRules.MODE_ORDER:
		var info: Dictionary = RaceRules.MODES[m]
		var b := _btn(info["icon"], info["title"], func(): net.set_mode(m), null, 26)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.toggle_mode = true
		g.add_child(b)
		mode_btns[m] = b
	mode_desc = _label("", 22)
	mode_desc.modulate.a = 0.8
	modes.add_child(mode_desc)
	bots_btn = _btn("bot", tr("Bots: off"), func(): net.set_bots(not net.bots_on), null, 24)
	modes.add_child(bots_btn)
	start_btn = _btn("play", tr("Start"), func(): net.start_match(), UiKit.CORAL, 34)
	v.add_child(start_btn)
	wait_label = _label("", 24)
	v.add_child(wait_label)
	status_label = _label("", 22)
	status_label.modulate.a = 0.8
	v.add_child(status_label)

	requests_box = _section(v, tr("Friend requests"), "gift")
	friends_box = _section(v, tr("Friends"), "star")
	nearby_box = _section(v, tr("Nearby (same Wi-Fi)"), "map")
	recent_box = _section(v, tr("Played with recently"), "again")
	chal_box = _section(v, tr("Challenges"), "target")
	var local := _section(v, tr("Play on this phone"), "play")
	var lr := HBoxContainer.new()
	lr.add_theme_constant_override("separation", 12)
	local.add_child(lr)
	var tt := _btn("again", tr("Take turns"), func(): _setup_local("turns"), UiKit.GREEN, 24)
	tt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lr.add_child(tt)
	var du := _btn("challenge", tr("Tap duel"), func(): _setup_local("duel"), UiKit.SKY, 24)
	du.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lr.add_child(du)
	var ld := _label(tr("Take turns: each player plays the same board, then pass the phone. Tap duel: players take turns tapping one board."), 20)
	ld.modulate.a = 0.7
	local.add_child(ld)
	if LanLink.available():
		lan_box = _section(v, tr("Same Wi-Fi, no internet"), "map")
	quick_btn = _btn("challenge", tr("Quick match with anyone"), _quick, null, 24)
	v.add_child(quick_btn)
	var how := _btn("hint", tr("How scoring works"), _open_rules, null, 24)
	v.add_child(how)


func _new_party() -> void:
	_close_popup()
	_show_view(lobby)
	local_mode = ""
	pending.clear()
	net.leave()
	net.create_party(Online.up)
	_refresh_all()


## Accepting an invite: leave the current party and join the friend's.
func join(room: String, from: String) -> void:
	_close_popup()
	_show_view(lobby)
	net.leave()
	net.join_party(room, from)
	_refresh_all()


func _quick() -> void:
	if not Online.up:
		_toast(tr("You're offline right now"))
		return
	net.leave()
	net.find_quick()
	_refresh_all()


func _refresh_all() -> void:
	_refresh_conn()
	_refresh_lobby()
	_refresh_lists()


func _refresh_conn() -> void:
	if Online.up:
		conn_label.text = tr("Online")
	else:
		conn_label.text = tr("Offline right now: you can still play with bots")


func _refresh_lobby() -> void:
	if not is_instance_valid(members_box):
		return
	for c in members_box.get_children():
		c.queue_free()
	var ids: Array = net.members.keys()
	ids.sort()
	for id in ids:
		members_box.add_child(_chip(str(net.members[id]["n"]) + (tr(" (you)") if id == net.my_id else ""), id == net._host_now(), false))
	if net.bots_on:
		for i in maxi(0, RaceRules.SEATS - ids.size()):
			members_box.add_child(_chip(tr("Bot"), false, true))
	var host := net.is_host()
	for m in mode_btns:
		var b: Button = mode_btns[m]
		b.button_pressed = m == net.mode
		b.disabled = not host and m != net.mode
		main._accent_button(b, UiKit.PURPLE) if m == net.mode else b.remove_theme_stylebox_override("normal")
	mode_desc.text = RaceRules.MODES[net.mode]["desc"]
	_set_btn_text(bots_btn, tr("Bots: on (fill empty seats)") if net.bots_on else tr("Bots: off"))
	bots_btn.disabled = not host
	start_btn.visible = host and net.phase in ["party", "match_over"]
	start_btn.disabled = not net.can_start()
	if net.phase == "seeking":
		wait_label.text = ""
	elif host:
		wait_label.text = "" if net.can_start() else tr("Invite a friend below, or turn bots on")
	else:
		wait_label.text = tr("Waiting for %s to start…") % net.members.get(net._host_now(), {"n": tr("the host")})["n"]
	quick_btn.visible = net.phase != "seeking"
	wait_label.visible = wait_label.text != ""
	status_label.visible = status_label.text != ""


func _chip(t: String, crown: bool, bot: bool) -> Control:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(_ink(), 0.08)
	sb.set_corner_radius_all(18)
	sb.set_content_margin_all(10)
	p.add_theme_stylebox_override("panel", sb)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	p.add_child(h)
	if crown or bot:
		h.add_child(UiKit.Icon.new("star" if crown else "bot", UiKit.GOLD if crown else Color(_ink(), 0.6), 24))
	var l := _label(t, 20)
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	h.add_child(l)
	return p


func _person_row(n: String, online_dot: int, buttons: Array) -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	if online_dot >= 0:
		var dot := Dot.new()
		dot.col = UiKit.GREEN if online_dot == 1 else Color(_ink(), 0.25)
		dot.custom_minimum_size = Vector2(20, 20)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		h.add_child(dot)
	var l := _label(n, 24, true)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.clip_text = true
	h.add_child(l)
	for b in buttons:
		h.add_child(b)
	return h


func _refresh_lists() -> void:
	if not is_instance_valid(friends_box):
		return
	for box in [requests_box, friends_box, nearby_box, recent_box]:
		for c in box.get_children():
			c.queue_free()
	var can_invite: bool = Online.up and not net.offline and net.phase in ["party", "match_over"]
	# Requests.
	for id in Online.requests:
		var fid: String = id
		requests_box.add_child(_person_row(Online.requests[id], -1, [
			_btn("play", tr("Accept"), func(): Online.accept(fid), UiKit.GREEN, 20),
			_btn("close", "", func():
				Online.decline(fid)
				_refresh_lists(), null, 20)]))
	requests_box.get_parent().get_child(requests_box.get_index() - 1).visible = not Online.requests.is_empty()
	requests_box.visible = not Online.requests.is_empty()
	# Friends, online first.
	var fr: Dictionary = Online.friends()
	var ids: Array = fr.keys()
	ids.sort_custom(func(a, b):
		var oa := Online.online_friends.has(a)
		var ob := Online.online_friends.has(b)
		return oa and not ob if oa != ob else str(fr[a]["n"]) < str(fr[b]["n"]))
	for id in ids:
		var fid: String = id
		var on := Online.online_friends.has(id)
		var bs: Array = []
		if on and can_invite and not net.members.has(id):
			bs.append(_btn("friends", tr("Invite"), func():
				Online.invite(fid, net.room, net.mode)
				_toast(tr("Invite sent to %s") % fr[fid]["n"]), UiKit.CORAL, 20))
		elif net.members.has(id):
			bs.append(_label(tr("In party"), 20))
		if Online.up:
			var fname: String = fr[id]["n"]
			bs.append(_btn("target", "", func(): _challenge(fid, fname), UiKit.GOLD, 20))
		friends_box.add_child(_person_row(str(fr[id]["n"]) + ("" if on else tr("  · offline")), 1 if on else 0, bs))
	if ids.is_empty():
		var l := _label(tr("No friends yet. Add people from Nearby or from your last match."), 20)
		l.modulate.a = 0.7
		friends_box.add_child(l)
	# Nearby.
	var near_ids: Array = Online.nearby.keys()
	for id in near_ids:
		var nid: String = id
		var nm: String = Online.nearby[id]["n"]
		var bs: Array = []
		if can_invite and not net.members.has(id):
			bs.append(_btn("friends", tr("Invite"), func():
				Online.invite(nid, net.room, net.mode)
				_toast(tr("Invite sent to %s") % nm), UiKit.CORAL, 20))
		if not Online.is_friend(id):
			if Online.outgoing.has(id):
				bs.append(_label(tr("Asked"), 20))
			else:
				bs.append(_btn("star", tr("Add"), func():
					Online.add_friend(nid, nm)
					_refresh_lists(), null, 20))
		nearby_box.add_child(_person_row(nm, 1, bs))
	if near_ids.is_empty():
		var l := _label(tr("Nobody nearby yet. Friends on your Wi-Fi show up here when they open this screen.") if Online.up else tr("Connect to the internet to see players near you."), 20)
		l.modulate.a = 0.7
		nearby_box.add_child(l)
	_refresh_challenges()
	_refresh_lan()
	# Recent players not yet friends.
	var shown := 0
	for r in Online.recent():
		var rid := str(r["id"])
		if Online.is_friend(rid) or shown >= 5:
			continue
		shown += 1
		var rn := str(r["n"])
		var bs: Array = []
		if Online.outgoing.has(rid):
			bs.append(_label(tr("Asked"), 20))
		else:
			bs.append(_btn("star", tr("Add"), func():
				Online.add_friend(rid, rn)
				_refresh_lists(), null, 20))
		recent_box.add_child(_person_row(rn, -1, bs))
	recent_box.visible = shown > 0
	recent_box.get_parent().get_child(recent_box.get_index() - 1).visible = shown > 0


func _open_rules() -> void:
	var t := tr("RACE\n") \
		+ tr("+%d per arrow, %d per mis-tap (and a heart)\n") % [RaceRules.PER_ARROW, RaceRules.PER_MISS] \
		+ tr("Finish bonus +50 / 30 / 20 / 10 for 1st / 2nd / 3rd / 4th\n") \
		+ tr("+1 per second left on the %d s clock, +%d with no mis-taps\n\n") % [RaceRules.ROUND_SECONDS, RaceRules.CLEAN_BONUS] \
		+ tr("CO-OP\nOne team score: +10 per arrow, -5 per mis-tap, +%d for clearing the board, +1 per second left, +%d with no mis-taps. %d shared hearts. Up to 3 stars per round.\n\n") % [RaceRules.COOP_CLEAR, RaceRules.CLEAN_BONUS, RaceRules.TEAM_HEARTS] \
		+ tr("GRAB\nEach arrow scores +10 for whoever taps it first. -5 per mis-tap, 3 hearts each. +%d for the most arrows in a round.\n\n") % RaceRules.TOP_GRABBER \
		+ tr("TEAM RACE\nScored like Race, but per team, with %d shared hearts per team.\n\n") % RaceRules.TEAM_HEARTS \
		+ tr("Every match is %d rounds. Highest total wins. Ties: more round wins, then fewer mis-taps. Hints and boosters are off.") % RaceRules.ROUNDS
	popup(tr("How scoring works"), t, [[tr("Got it"), func(): _close_popup(), UiKit.CORAL, "play"]])


func _open_stats() -> void:
	popup(tr("My stats"), RaceRules.stats_text(), [[tr("Close"), func(): _close_popup(), null, "close"]])


# ---------------------------------------------------------------- game view

func _build_game() -> void:
	game = Control.new()
	game.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(game)
	var top := HBoxContainer.new()
	game_top = top
	top.add_theme_constant_override("separation", 16)
	game.add_child(top)
	top.add_child(_btn("close", "", _confirm_leave, null, 26))
	round_label = _label("", 28)
	round_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	round_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	round_label.clip_text = true
	top.add_child(round_label)
	timer_label = _label("2:00", 32)
	timer_label.autowrap_mode = TextServer.AUTOWRAP_OFF
	timer_label.custom_minimum_size.x = 100
	top.add_child(timer_label)
	rows_box = VBoxContainer.new()
	rows_box.set_anchors_preset(Control.PRESET_TOP_WIDE)
	rows_box.offset_left = 24
	rows_box.offset_right = -24
	rows_box.offset_top = ROWS_TOP
	rows_box.offset_bottom = 380
	rows_box.add_theme_constant_override("separation", 6)
	game.add_child(rows_box)
	board = BoardView.new()
	board.full_celebration = false
	board.set_anchors_preset(Control.PRESET_FULL_RECT)
	board.offset_top = 390
	board.offset_bottom = -76
	game.add_child(board)
	board.escaped.connect(_on_escaped)
	board.wrong_tap.connect(_on_wrong)
	board.locked_tap.connect(func(_i): hint_label.text = tr("Locked: clear the arrow with the key first"))
	hint_label = _label("", 24)
	hint_label.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	hint_label.offset_top = -80
	hint_label.offset_bottom = -30
	hint_label.modulate.a = 0.8
	game.add_child(hint_label)
	count_label = _label("", 160)
	count_label.set_anchors_preset(Control.PRESET_FULL_RECT)
	count_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	count_label.offset_top = 390
	count_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	count_label.add_theme_color_override("font_color", UiKit.CORAL)
	count_label.add_theme_constant_override("outline_size", 18)
	count_label.add_theme_color_override("font_outline_color", pal["bg"])
	game.add_child(count_label)


func _on_round_started(n: int, level: Dictionary) -> void:
	_close_popup()
	_show_view(game)
	var info: Dictionary = RaceRules.MODES[net.mode]
	round_label.text = tr("%s · Round %d of %d") % [info["title"], n, net.rounds_total]
	if not pending.is_empty():
		round_label.text = tr("Challenge") if pending["kind"] == "send" else tr("Beat %s: %d") % [pending["n"], pending["score"]]
	timer_label.text = "%d:%02d" % [RaceRules.ROUND_SECONDS / 60, RaceRules.ROUND_SECONDS % 60]
	my_c = 0
	my_m = 0
	my_h = RaceRules.HEARTS
	my_fin = -1
	my_out = false
	board.load_level(level, pal)
	board.locked = true
	match net.mode:
		"race": hint_label.text = tr("Same board for everyone. Clear it first!")
		"coop": hint_label.text = tr("One board, all together. Watch the shared hearts!")
		"grab": hint_label.text = tr("Grab arrows before the others do!")
		"team": hint_label.text = tr("Team %s: clear your board before the other team!") % net.racers[net.my_id]["team"]
	Sfx.set_mood((n + int(level.get("seed", 0))) % Sfx.MOODS.size())
	_build_rows()
	_counting = MatchNet.COUNTDOWN


func _build_rows() -> void:
	for c in rows_box.get_children():
		c.queue_free()
	rows.clear()
	var keys: Array = []
	match net.mode:
		"coop":
			keys = ["all"]
		"team":
			keys = ["A", "B"]
			if net.racers[net.my_id]["team"] == "B":
				keys = ["B", "A"]
		_:
			keys = net.racers.keys()
			keys.sort_custom(func(a, b): return a == net.my_id or (b != net.my_id and str(a) < str(b)))
	var i := 0
	for k in keys:
		var row := RacerRow.new()
		row.custom_minimum_size.y = 50 if keys.size() > 2 else 64
		row.ink = _ink()
		row.panel = pal["panel"]
		row.color = TEAM_COLORS.get(k, COLORS[i % COLORS.size()])
		row.me = k == net.my_id or k == net.my_board()
		rows_box.add_child(row)
		rows[k] = row
		i += 1
	if net.mode in ["coop", "team"]:
		# Who is on each board, and how many arrows each has cleared.
		var who := _label("", 20)
		who.name = "Who"
		who.modulate.a = 0.75
		rows_box.add_child(who)
	_refresh_rows()
	_fit_board()


## The board starts right under the score rows, so a 1- or 2-row match
## (co-op, duel) gets the space a 4-player race needs for its rows.
const ROWS_TOP := 92.0

## Wide screens: header and score rows in a left column, board beside them.
const WIDE_SIDE := 420.0
var game_top: HBoxContainer

func _fit_board() -> void:
	if not is_instance_valid(rows_box):
		return
	var h := rows_box.get_combined_minimum_size().y
	if Layout.wide:
		_put(game_top, Control.PRESET_TOP_LEFT, 24, 16, WIDE_SIDE - 16, 84)
		_put(rows_box, Control.PRESET_TOP_LEFT, 24, ROWS_TOP, WIDE_SIDE - 16, ROWS_TOP + h)
		_put(board, Control.PRESET_FULL_RECT, WIDE_SIDE, 20, -20, -76)
		_put(hint_label, Control.PRESET_BOTTOM_WIDE, WIDE_SIDE, -80, -20, -30)
		_put(count_label, Control.PRESET_FULL_RECT, WIDE_SIDE, 0, -20, 0)
		return
	_put(game_top, Control.PRESET_TOP_WIDE, 24, 16, -24, 84)
	_put(rows_box, Control.PRESET_TOP_WIDE, 24, ROWS_TOP, -24, ROWS_TOP + h)
	_put(board, Control.PRESET_FULL_RECT, 0, ROWS_TOP + h + 10.0, 0, -76)
	_put(hint_label, Control.PRESET_BOTTOM_WIDE, 0, -80, 0, -30)
	_put(count_label, Control.PRESET_FULL_RECT, 0, ROWS_TOP + h + 10.0, 0, 0)


func _put(c: Control, preset: int, l: float, t: float, r: float, b: float) -> void:
	c.set_anchors_preset(preset)
	c.offset_left = l
	c.offset_top = t
	c.offset_right = r
	c.offset_bottom = b


func _name_of(id: String) -> String:
	return tr("You") if id == net.my_id else str(net.racers.get(id, {"n": tr("Player")})["n"])


func _refresh_rows() -> void:
	if rows.is_empty() or not net.racers.has(net.my_id):
		return
	match net.mode:
		"race", "grab":
			var data := {}
			for id in net.racers:
				var r: Dictionary = net.racers[id]
				data[id] = {"c": r["c"], "tot": r["tot"], "m": r["m"], "fin": r["fin"]}
			var live: Array = RaceRules.score_round(data) if net.mode == "race" else RaceRules.score_grab(data)
			var finishers: Array = []
			for id in net.racers:
				if int(net.racers[id]["fin"]) >= 0:
					finishers.append(id)
			finishers.sort_custom(func(a, b): return int(net.racers[a]["fin"]) < int(net.racers[b]["fin"]))
			for row in live:
				var id: String = row["id"]
				if not rows.has(id):
					continue
				var r: Dictionary = net.racers[id]
				var rr: RacerRow = rows[id]
				rr.label = _name_of(id)
				rr.bot = r["bot"]
				rr.frac = 0.0 if int(r["tot"]) == 0 else float(r["c"]) / float(r["tot"])
				rr.hearts = int(r["h"])
				rr.max_hearts = RaceRules.HEARTS
				var gone: bool = id != net.my_id and not r["bot"] and net._now - float(r["seen"]) > MatchNet.SILENT_OUT
				if net.mode == "race" and int(r["fin"]) >= 0:
					rr.state = _ordinal(finishers.find(id) + 1)
				elif r["out"]:
					rr.state = "Out"
				elif gone:
					rr.state = "Left"
				else:
					rr.state = str(row["score"])
				rr.queue_redraw()
		"coop", "team":
			var who_lines: Array = []
			for bid in rows:
				var b: Dictionary = net.boards.get(bid, {})
				if b.is_empty():
					continue
				var rr: RacerRow = rows[bid]
				var st: PuzzleState = b["state"]
				var names: Array = []
				for id in net.racers:
					if net._board_of(id) == bid:
						names.append(tr("%s %d") % [_name_of(id), net.racers[id]["c"]])
				rr.label = tr("Team") if bid == "all" else (tr("Your team") if bid == net.my_board() else tr("Team %s") % bid)
				rr.frac = 1.0 - float(st.remaining) / maxf(1.0, float(b["tot"]))
				rr.hearts = net.board_hearts(bid)
				rr.max_hearts = RaceRules.TEAM_HEARTS
				rr.state = "Cleared" if int(b["fin"]) >= 0 else ("Out" if net.board_out(bid) else tr("%d left") % st.remaining)
				rr.queue_redraw()
				who_lines.append(("" if bid == "all" else tr("%s: ") % rr.label) + ", ".join(names))
			var who := rows_box.get_node_or_null("Who") as Label
			if who:
				who.text = "\n".join(who_lines)


static func _ordinal(n: int) -> String:
	return ["1st", "2nd", "3rd", "4th"][clampi(n - 1, 0, 3)]


func _on_escaped(ids: Array, _cells: int, _coins: int, _chain: bool) -> void:
	if board.remote:
		return
	if local_mode != "":
		_local_escaped(ids)
		return
	if net.mode == "race":
		my_c += ids.size()
		if board.state.remaining == 0 and my_fin < 0:
			my_fin = int(net.clock * 1000)
			hint_label.text = tr("Cleared in %.1f s!") % (my_fin / 1000.0)
		net.report(my_c, board.state.arrows.size(), my_m, my_h, my_fin, my_out)
	else:
		net.tap(ids, board.last_tail)
		if board.state.remaining == 0:
			hint_label.text = tr("Board cleared!")


func _on_remote_tap(bid: String, ids: Array, tail: bool, by: String) -> void:
	if bid != net.my_board():
		return
	board.force_escape(ids, tail)
	if net.mode == "grab":
		hint_label.text = tr("%s grabbed %d") % [_name_of(by), ids.size()]


func _on_wrong(_arrow: int, repeated: bool) -> void:
	if repeated:
		hint_label.text = tr("Still blocked: no heart lost")
		return
	if local_mode != "":
		_local_wrong()
		return
	Sfx.play("heart", 1.0, -3.0)
	if net.mode == "race":
		my_m += 1
		my_h -= 1
		if my_h <= 0:
			my_out = true
		net.report(my_c, board.state.arrows.size(), my_m, my_h, my_fin, my_out)
	else:
		net.miss()
	_check_out()


func _check_out() -> void:
	var out := false
	var left := 0
	match net.mode:
		"race":
			out = my_out
			left = my_h
		"grab":
			out = bool(net.racers[net.my_id]["out"]) or int(net.racers[net.my_id]["m"]) >= RaceRules.HEARTS
			left = RaceRules.HEARTS - int(net.racers[net.my_id]["m"])
		_:
			out = net.board_out(net.my_board())
			left = net.board_hearts(net.my_board())
	if out:
		if not board.locked:
			board.locked = true
			Sfx.play("lose")
		hint_label.text = tr("Out of hearts. Points so far still count.")
	else:
		hint_label.text = tr("Blocked! Hearts left: %d") % left


func _process(delta: float) -> void:
	if local_mode != "":
		_local_process(delta)
		return
	if _counting > -1.0:
		var before := ceili(_counting)
		_counting -= delta
		var now := ceili(_counting)
		if _counting > 0.0:
			count_label.text = str(now)
			if now != before:
				Sfx.play("tick")
		elif _counting > -0.7:
			if count_label.text != "GO!":
				count_label.text = tr("GO!")
				board.locked = false
				Sfx.play("unlock")
				net.go()
		else:
			count_label.text = ""
			_counting = -1.0
	if game.visible and net.phase == "racing":
		var left := maxf(0.0, RaceRules.ROUND_SECONDS - net.clock)
		timer_label.text = "%d:%02d" % [int(ceil(left)) / 60, int(ceil(left)) % 60]
		timer_label.add_theme_color_override("font_color", Color("#E5484D") if left < 15.0 else _ink())
		if left <= 0.0 and not board.locked:
			board.locked = true
			hint_label.text = tr("Time's up!")
			if net.mode == "race" and my_fin < 0:
				my_out = true
				net.report(my_c, board.state.arrows.size(), my_m, my_h, my_fin, my_out)
		# Shared hearts can run out from someone else's mis-tap.
		if net.shared() and not board.locked and net.board_out(net.my_board()):
			_check_out()
		_refresh_t -= delta
		if _refresh_t <= 0.0:
			_refresh_t = 1.0
			_refresh_rows()


# ---------------------------------------------------------------- results

func _on_round_finished(n: int, res: Dictionary) -> void:
	board.locked = true
	if not pending.is_empty():
		return
	if n >= net.rounds_total:
		return
	var box := _table(res, false)
	var next := _label(tr("Next round starting…"), 24)
	next.modulate.a = 0.7
	box.add_child(next)
	popup(tr("Round %d results") % n, "", [], box)


func _on_match_finished(res: Dictionary) -> void:
	if not pending.is_empty():
		_challenge_done()
		return
	var title := ""
	var place := int(res["my_place"])
	if res["mode"] == "coop":
		title = tr("Team score %d") % res["total"]
	else:
		title = tr("You won!") if place == 1 else tr("%s place") % tr(_ordinal(place))
		if res["mode"] == "team":
			title = tr("Your team won!") if place == 1 else tr("Your team came 2nd")
	if place == 1:
		Sfx.play("bloom")
		board.confetti(80)
	var box := _table(res, true)
	var bs := [[tr("Back to party"), _back_to_party, UiKit.CORAL, "friends"], [tr("Leave"), leave, null, "home"]]
	if net.is_host():
		bs.push_front([tr("Play again"), func():
			_close_popup()
			net.start_match(), UiKit.GREEN, "again"])
	popup(title, "", bs, box)


func _back_to_party() -> void:
	_close_popup()
	_show_view(lobby)
	if net.phase == "match_over" and net.is_host():
		net.phase = "party"
	_refresh_all()


## Scoreboard for a round or a whole match.
func _table(res: Dictionary, final: bool) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	var mode: String = res["mode"]
	if mode == "coop":
		if final:
			box.add_child(_stars_line(int(res["stars"]), RaceRules.ROUNDS * 3))
			box.add_child(_label(tr("%d of %d boards cleared") % [res["cleared"], RaceRules.ROUNDS], 24))
		else:
			var r: Dictionary = res["rows"][0]
			box.add_child(_stars_line(int(r["stars"]), 3))
			var parts := ["%d arrows +%d" % [r["arrows"], r["arrows"] * RaceRules.PER_ARROW]]
			if r["misses"] > 0:
				parts.append(tr("mis-taps %d") % (r["misses"] * RaceRules.PER_MISS))
			if r["clear"] > 0:
				parts.append(tr("cleared +%d") % r["clear"])
			if r["speed"] > 0:
				parts.append(tr("speed +%d") % r["speed"])
			if r["clean"] > 0:
				parts.append(tr("clean +%d") % r["clean"])
			box.add_child(_label(" · ".join(parts) + tr("  =  %d") % r["score"], 22))
		box.add_child(_contrib(res["arrows"] if final else _players_c(res)))
		return box
	var data: Array = res["rows"]
	for r in data:
		var id: String = str(r["id"])
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 12)
		box.add_child(line)
		var place := _label(str(r["place"]), 34)
		place.custom_minimum_size.x = 44
		place.add_theme_color_override("font_color", UiKit.GOLD if int(r["place"]) == 1 else _ink())
		line.add_child(place)
		var is_bot := false
		var nm := ""
		if mode == "team":
			var names: Array = []
			for pid in net.racers:
				if net.racers[pid]["team"] == id:
					names.append(_name_of(pid))
			nm = (tr("Your team") if id == str(net.racers[net.my_id]["team"]) else tr("Team %s") % id) + ": " + ", ".join(names)
		else:
			var info: Dictionary = net.racers.get(id, {"n": tr("Player"), "bot": false})
			is_bot = info["bot"]
			nm = _name_of(id) + (tr("  (bot)") if is_bot else "")
		if int(r["place"]) == 1:
			line.add_child(UiKit.Icon.new("trophy", UiKit.GOLD, 34))
		elif is_bot:
			line.add_child(UiKit.Icon.new("bot", Color(_ink(), 0.6), 34))
		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_theme_constant_override("separation", 0)
		line.add_child(col)
		var nl := _label(nm, 26, true)
		col.add_child(nl)
		var detail := ""
		if final:
			detail = tr("Round wins: %d · mis-taps: %d") % [r["wins"], r["misses"]]
		else:
			var parts := ["%d arrows +%d" % [r["arrows"], r["arrows"] * RaceRules.PER_ARROW]]
			if r["misses"] > 0:
				parts.append(tr("mis-taps %d") % (r["misses"] * RaceRules.PER_MISS))
			if r.get("place_bonus", 0) > 0:
				parts.append(tr("finish +%d") % r["place_bonus"])
			if r.get("speed", 0) > 0:
				parts.append(tr("speed +%d") % r["speed"])
			if r.get("clean", 0) > 0:
				parts.append(tr("clean +%d") % r["clean"])
			if r.get("top", 0) > 0:
				parts.append(tr("most arrows +%d") % r["top"])
			detail = " · ".join(parts)
		var dl := _label(detail, 19, true)
		dl.modulate.a = 0.7
		col.add_child(dl)
		var sc := _label(str(r["total"] if final else r["score"]), 36)
		sc.autowrap_mode = TextServer.AUTOWRAP_OFF
		line.add_child(sc)
	if mode == "team":
		box.add_child(_contrib(res["arrows"] if final else _players_c(res)))
	return box


func _players_c(res: Dictionary) -> Dictionary:
	var out := {}
	for id in res["players"]:
		out[id] = int(res["players"][id]["c"])
	return out


## "Arrows cleared" per player, best first (MVP gets a star).
func _contrib(tally: Dictionary) -> Control:
	var ids: Array = tally.keys()
	ids.sort_custom(func(a, b): return int(tally[a]) > int(tally[b]))
	var parts: Array = []
	for i in ids.size():
		parts.append(tr("%s %d") % [_name_of(ids[i]), tally[ids[i]]])
	var h := HBoxContainer.new()
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_theme_constant_override("separation", 8)
	h.add_child(UiKit.Icon.new("star", UiKit.GOLD, 26))
	var l := _label(tr("Arrows cleared: ") + ", ".join(parts), 20)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(l)
	return h


func _stars_line(n: int, of: int) -> Control:
	var h := HBoxContainer.new()
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_theme_constant_override("separation", 4)
	for i in of:
		h.add_child(UiKit.Icon.new("star", UiKit.GOLD if i < n else Color(_ink(), 0.2), 34 if of <= 3 else 26))
	return h


## Modal panel on top of this screen. buttons: [text, callable, color, icon]
func popup(title: String, body: String, buttons: Array, custom: Control = null) -> void:
	_close_popup()
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.45)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	popup_layer.add_child(dim)
	var p := PanelContainer.new()
	p.set_anchors_preset(Control.PRESET_CENTER)
	p.grow_horizontal = Control.GROW_DIRECTION_BOTH
	p.grow_vertical = Control.GROW_DIRECTION_BOTH
	p.custom_minimum_size.x = 640
	popup_layer.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 18)
	p.add_child(v)
	v.add_child(_label(title, 40))
	if body != "":
		v.add_child(_label(body, 22, true))
	if custom:
		v.add_child(custom)
	for b in buttons:
		var bb := _btn(b[3], b[0], b[1], b[2], 28)
		bb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		v.add_child(bb)
	popup_layer.visible = true


func _close_popup() -> void:
	for c in popup_layer.get_children():
		c.queue_free()
	popup_layer.visible = false


func _confirm_leave() -> void:
	popup(tr("Leave the match?"), tr("Your score for this match won't count."), [
		[tr("Keep playing"), func(): _close_popup(), UiKit.GREEN, "play"],
		[tr("Back to lobby"), func():
			local_mode = ""
			pending.clear()
			_new_party(), null, "friends"],
		[tr("Leave"), leave, null, "home"],
	])


## Android back button.
func back() -> void:
	if local_mode != "" or not pending.is_empty():
		_confirm_leave()
		return
	if popup_layer.visible and net.phase not in ["round_over", "match_over"]:
		_close_popup()
	elif game.visible and net.phase in ["countdown", "racing", "round_over"]:
		_confirm_leave()
	elif game.visible:
		_back_to_party()
	else:
		leave()


func leave() -> void:
	net.leave()
	lan.stop()
	main.close_online()


# ---------------------------------------------------------------- challenges

func _challenge(fid: String, fname: String) -> void:
	popup(tr("Challenge %s") % fname, tr("Play one board. %s gets the same board and tries to beat your score, whenever they're free.") % fname, [
		[tr("Play my board"), func():
			pending = {"kind": "send", "to": fid, "n": fname, "seed": Online.new_seed()}
			net.start_solo(pending["seed"]), UiKit.GOLD, "target"],
		["Cancel", func(): _close_popup(), null, "close"]])


func _play_challenge(id: String) -> void:
	var c: Dictionary = Online.challenges_in()[id]
	pending = {"kind": "answer", "id": id, "n": c["n"], "score": int(c["score"])}
	net.start_solo(int(c["seed"]))


func _challenge_done() -> void:
	var row: Dictionary = net.rounds[0]["rows"][0]
	var p := pending.duplicate()
	pending.clear()
	var body := tr("%d points: %d arrows, mis-taps: %d") % [row["score"], row["arrows"], row["misses"]]
	if int(row["fin"]) >= 0:
		body += tr(", cleared in %.1f s") % (int(row["fin"]) / 1000.0)
	if p["kind"] == "send":
		Online.send_challenge(p["to"], p["n"], int(p["seed"]), row)
		popup(tr("Challenge sent"), body + tr(".\n\n%s will see it the next time they open the game.") % p["n"], [
			[tr("Back to lobby"), _new_party, UiKit.CORAL, "friends"]])
	else:
		Online.answer_challenge(p["id"], row)
		var mine := int(row["score"])
		var theirs := int(p["score"])
		var title := tr("You beat %s!") % p["n"] if mine > theirs else (tr("A draw!") if mine == theirs else tr("%s wins this one") % p["n"])
		if mine > theirs:
			Sfx.play("bloom")
			board.confetti(60)
		popup(title, tr("You %d  vs  %s %d\n%s") % [mine, p["n"], theirs, body], [
			[tr("Back to lobby"), _new_party, UiKit.CORAL, "friends"]])


func _refresh_challenges() -> void:
	if not is_instance_valid(chal_box):
		return
	for c in chal_box.get_children():
		c.queue_free()
	var any := false
	for id in Online.challenges_in():
		var c: Dictionary = Online.challenges_in()[id]
		var cid: String = id
		any = true
		chal_box.add_child(_person_row(tr("%s: beat %d") % [c["n"], c["score"]], -1, [
			_btn("play", tr("Play"), func(): _play_challenge(cid), UiKit.GOLD, 20)]))
	for id in Online.challenges_sent():
		var c: Dictionary = Online.challenges_sent()[id]
		var cid: String = id
		any = true
		var t := ""
		var bs: Array = []
		if c.has("reply"):
			var r: Dictionary = c["reply"]
			var won := int(c["score"]) > int(r["score"])
			t = tr("You %d vs %s %d: %s") % [c["score"], c["n"], r["score"], tr("you won") if won else (tr("draw") if int(c["score"]) == int(r["score"]) else tr("%s won") % c["n"])]
			bs.append(_btn("close", "", func(): Online.dismiss_result(cid), null, 20))
		else:
			t = tr("Sent to %s: %d, waiting") % [c["n"], c["score"]]
		chal_box.add_child(_person_row(t, -1, bs))
	if not any:
		var l := _label(tr("Tap the gold target next to a friend to send a challenge. It waits for them even when they're offline."), 20)
		l.modulate.a = 0.7
		chal_box.add_child(l)


# ---------------------------------------------------------------- same Wi-Fi

func _refresh_lan() -> void:
	if lan_box == null or not is_instance_valid(lan_box):
		return
	for c in lan_box.get_children():
		c.queue_free()
	if net.link and lan.role == "host":
		lan_box.add_child(_label(tr("You're hosting. Friends on this Wi-Fi tap Join on their phone."), 20))
		lan_box.add_child(_btn("close", tr("Stop hosting"), _new_party, null, 22))
		return
	if net.link and lan.role == "guest":
		lan_box.add_child(_label(tr("Connected to a Wi-Fi game."), 20))
		return
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", 12)
	lan_box.add_child(r)
	var hb := _btn("map", tr("Host"), _lan_host, UiKit.SKY, 22)
	hb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_child(hb)
	var sb := _btn("hint", tr("Look for games") if lan.role != "scan" else tr("Looking…"), func():
		lan.scan()
		_refresh_lan(), null, 22)
	sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_child(sb)
	for ip in lan.hosts:
		var h: Dictionary = lan.hosts[ip]
		var hip: String = ip
		lan_box.add_child(_person_row(tr("%s's game") % h["n"], 1, [_btn("friends", tr("Join"), func(): _lan_join(hip), UiKit.CORAL, 20)]))


func _lan_host() -> void:
	net.leave()
	if not lan.host({"n": Online.my_name(), "id": net.my_id, "room": "lan"}):
		_toast(tr("Couldn't start a Wi-Fi game on this device"))
		_new_party()
		return
	net.create_party(false, lan)
	net.room = "lan"
	_refresh_all()


func _lan_join(ip: String) -> void:
	var h: Dictionary = lan.hosts.get(ip, {})
	net.leave()
	if not lan.join(ip):
		_toast(tr("Couldn't reach that game"))
		return
	net.join_lan(lan, str(h.get("id", "")), str(h.get("room", "lan")))
	_refresh_all()


# ---------------------------------------------------------------- one phone

func _setup_local(kind: String) -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	var edits: Array = []
	var defaults := [Online.my_name(), tr("Player 2"), tr("Player 3"), tr("Player 4")]
	for i in 4:
		var e := LineEdit.new()
		e.text = defaults[i] if i < 2 else ""
		e.placeholder_text = tr("Player %d (optional)") % (i + 1) if i >= 2 else ""
		e.max_length = 14
		e.add_theme_font_size_override("font_size", 26)
		box.add_child(e)
		edits.append(e)
	var title := tr("Take turns") if kind == "turns" else tr("Tap duel")
	var desc := tr("Everyone plays the same board, one after another. Pass the phone when it's your turn. 3 rounds.") if kind == "turns" \
		else tr("Everyone shares one board and taps one arrow per turn. Each arrow you clear scores for you; a blocked tap costs a heart and your turn. 3 rounds.")
	popup(title, desc, [
		["Start", func():
			var names: Array = []
			for e in edits:
				var n := Online.clean_name(e.text) if e.text.strip_edges() != "" else ""
				if n != "":
					names.append(n)
			if names.size() < 2:
				_toast(tr("Enter at least 2 names"))
				return
			_start_local(kind, names), UiKit.GREEN, "play"],
		["Cancel", func(): _close_popup(), null, "close"]], box)


func _start_local(kind: String, names: Array) -> void:
	net.leave()
	local_mode = kind
	var players := {}
	for i in names.size():
		players["p%d" % i] = {"n": names[i]}
	lp = {"players": players, "order": players.keys(), "round": 0, "rounds": [], "turn": 0,
		"res": {}, "level": {}, "clock": 0.0, "playing": false, "count": -1.0}
	_local_round()


func _local_round() -> void:
	lp["round"] += 1
	lp["turn"] = 0
	lp["res"] = {}
	for id in lp["players"]:
		lp["res"][id] = {"c": 0, "m": 0, "h": RaceRules.HEARTS, "fin": -1, "out": false}
	lp["level"] = LevelSource.get_seeded(Online.new_seed() * 7919 + 7, tr("Round %d") % lp["round"])
	_show_view(game)
	_close_popup()
	round_label.text = tr("%s · Round %d of %d") % ["Take turns" if local_mode == "turns" else tr("Tap duel"), lp["round"], RaceRules.ROUNDS]
	board.load_level(lp["level"], pal)
	board.locked = true
	_local_rows()
	if local_mode == "turns":
		_local_pass()
	else:
		board.locked = false
		timer_label.text = ""
		_local_hint()


## Take turns: hand the phone to the next player.
func _local_pass() -> void:
	var id: String = lp["order"][lp["turn"]]
	board.load_level(lp["level"], pal)
	board.locked = true
	timer_label.text = "%d:%02d" % [RaceRules.ROUND_SECONDS / 60, RaceRules.ROUND_SECONDS % 60]
	_local_rows()
	popup(tr("%s's turn") % lp["players"][id]["n"], tr("Pass the phone to %s. Everyone else, no peeking!") % lp["players"][id]["n"], [
		[tr("I'm ready"), func():
			_close_popup()
			lp["clock"] = 0.0
			lp["count"] = MatchNet.COUNTDOWN
			hint_label.text = tr("%s, clear it as fast as you can!") % lp["players"][id]["n"], UiKit.GREEN, "play"]])


func _cur() -> String:
	return lp["order"][lp["turn"]]


func _local_hint() -> void:
	var r: Dictionary = lp["res"][_cur()]
	hint_label.text = tr("%s's turn · hearts: %d") % [lp["players"][_cur()]["n"], r["h"]]
	_local_rows()


func _local_escaped(ids: Array) -> void:
	var r: Dictionary = lp["res"][_cur()]
	r["c"] += ids.size()
	if local_mode == "turns":
		if board.state.remaining == 0:
			r["fin"] = int(lp["clock"] * 1000)
			_local_turn_over()
		_local_rows()
		return
	if board.state.remaining == 0:
		_local_rows()
		get_tree().create_timer(1.0).timeout.connect(_local_round_over)
		return
	_local_next()


func _local_wrong() -> void:
	var r: Dictionary = lp["res"][_cur()]
	r["m"] += 1
	r["h"] -= 1
	Sfx.play("heart", 1.0, -3.0)
	if r["h"] <= 0:
		r["out"] = true
	if local_mode == "turns":
		if r["out"]:
			_local_turn_over()
		_local_rows()
		return
	_local_next()


## Tap duel: next player who still has hearts.
func _local_next() -> void:
	var n: int = lp["order"].size()
	for k in n:
		lp["turn"] = (lp["turn"] + 1) % n
		if not lp["res"][_cur()]["out"]:
			_local_hint()
			return
	_local_round_over()


func _local_turn_over() -> void:
	board.locked = true
	lp["playing"] = false
	lp["turn"] += 1
	if lp["turn"] >= lp["order"].size():
		get_tree().create_timer(0.8).timeout.connect(_local_round_over)
	else:
		get_tree().create_timer(0.8).timeout.connect(_local_pass)


func _local_round_over() -> void:
	if local_mode == "":
		return
	board.locked = true
	var data := {}
	for id in lp["res"]:
		var r: Dictionary = lp["res"][id]
		data[id] = {"c": r["c"], "tot": board.state.arrows.size(), "m": r["m"], "fin": r["fin"]}
	var rows: Array = RaceRules.score_round(data) if local_mode == "turns" else RaceRules.score_grab(data)
	lp["rounds"].append(rows)
	var final: bool = lp["round"] >= RaceRules.ROUNDS
	var table := _local_table(RaceRules.score_match(lp["rounds"]) if final else rows, final)
	if final:
		var best: Dictionary = RaceRules.score_match(lp["rounds"])[0]
		Sfx.play("bloom")
		board.confetti(60)
		popup(tr("%s wins!") % lp["players"][best["id"]]["n"], "", [
			[tr("Play again"), func(): _start_local(local_mode, _local_names()), UiKit.GREEN, "again"],
			[tr("Back to lobby"), _new_party, UiKit.CORAL, "friends"]], table)
	else:
		popup(tr("Round %d results") % lp["round"], "", [[tr("Next round"), _local_round, UiKit.GREEN, "play"]], table)


func _local_names() -> Array:
	var out: Array = []
	for id in lp["order"]:
		out.append(lp["players"][id]["n"])
	return out


func _local_table(rows: Array, final: bool) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	for r in rows:
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 12)
		box.add_child(h)
		var pl := _label(str(r["place"]), 32)
		pl.custom_minimum_size.x = 40
		h.add_child(pl)
		if int(r["place"]) == 1:
			h.add_child(UiKit.Icon.new("trophy", UiKit.GOLD, 30))
		var nl := _label(lp["players"][r["id"]]["n"], 26, true)
		nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_child(nl)
		var dl := _label((tr("%d round wins") % r["wins"]) if final else (tr("%d arrows") % r["arrows"]), 20)
		dl.modulate.a = 0.7
		h.add_child(dl)
		h.add_child(_label(str(r["total"] if final else r["score"]), 32))
	return box


func _local_rows() -> void:
	for c in rows_box.get_children():
		c.queue_free()
	rows.clear()
	var i := 0
	for id in lp["order"]:
		var r: Dictionary = lp["res"][id]
		var row := RacerRow.new()
		row.custom_minimum_size.y = 60
		row.ink = _ink()
		row.panel = pal["panel"]
		row.color = COLORS[i % COLORS.size()]
		row.me = lp["turn"] < lp["order"].size() and id == lp["order"][lp["turn"]]
		row.label = lp["players"][id]["n"]
		row.frac = float(r["c"]) / maxf(1.0, float(board.state.arrows.size()))
		row.hearts = r["h"]
		var sc: int = r["c"] * RaceRules.PER_ARROW + r["m"] * RaceRules.PER_MISS
		row.state = "Out" if r["out"] else (("%.1f s" % (r["fin"] / 1000.0)) if r["fin"] >= 0 else str(sc))
		rows_box.add_child(row)
		rows[id] = row
		i += 1


func _local_process(delta: float) -> void:
	if local_mode != "turns":
		return
	if lp["count"] > -1.0:
		var before := ceili(lp["count"])
		lp["count"] -= delta
		if lp["count"] > 0.0:
			count_label.text = str(ceili(lp["count"]))
			if ceili(lp["count"]) != before:
				Sfx.play("tick")
		elif lp["count"] > -0.7:
			if count_label.text != "GO!":
				count_label.text = tr("GO!")
				board.locked = false
				lp["playing"] = true
				Sfx.play("unlock")
		else:
			count_label.text = ""
			lp["count"] = -1.0
	if lp["playing"]:
		lp["clock"] += delta
		var left := maxf(0.0, RaceRules.ROUND_SECONDS - lp["clock"])
		timer_label.text = "%d:%02d" % [int(ceil(left)) / 60, int(ceil(left)) % 60]
		if left <= 0.0:
			lp["res"][_cur()]["out"] = true
			hint_label.text = tr("Time's up!")
			_local_turn_over()


# ---------------------------------------------------------------- widgets

class Dot extends Control:
	var col := Color.GREEN

	func _draw() -> void:
		draw_circle(size / 2, minf(size.x, size.y) * 0.4, col)


class RacerRow extends Control:
	var label := ""
	var bot := false
	var me := false
	var frac := 0.0
	var hearts := 3
	var max_hearts := 3
	var state := ""
	var color := Color.ORANGE
	var ink := Color.BLACK
	var panel := Color.WHITE
	var _shown := 0.0

	func _process(delta: float) -> void:
		if absf(_shown - frac) > 0.001:
			_shown = move_toward(_shown, frac, delta * 1.5)
			queue_redraw()

	func _draw() -> void:
		var f := get_theme_default_font()
		draw_style_box(_box(Color(panel, 1.0) if me else Color(panel, 0.6), Color(color, 0.9) if me else Color(0, 0, 0, 0)), Rect2(Vector2.ZERO, size))
		var x := 16.0
		if bot:
			UiKit.draw_icon(self, "bot", Vector2(x + 14, size.y / 2), 14, Color(ink, 0.6))
			x += 36
		draw_string(f, Vector2(x, size.y / 2 + 9), label, HORIZONTAL_ALIGNMENT_LEFT, 190 - x, 24, ink)
		var hw := max_hearts * 20.0
		var bar := Rect2(Vector2(200, size.y / 2 - 9), Vector2(maxf(40, size.x - 200 - hw - 140), 18))
		draw_style_box(_box(Color(ink, 0.12), Color(0, 0, 0, 0), 9), bar)
		if _shown > 0.0:
			draw_style_box(_box(color, Color(0, 0, 0, 0), 9), Rect2(bar.position, Vector2(maxf(18, bar.size.x * _shown), bar.size.y)))
		for i in max_hearts:
			var c := Vector2(bar.end.x + 22 + i * 20, size.y / 2)
			var col := Color("#E5484D") if i < hearts else Color(ink, 0.2)
			draw_circle(c + Vector2(-3.5, -2), 4.5, col)
			draw_circle(c + Vector2(3.5, -2), 4.5, col)
			draw_colored_polygon(PackedVector2Array([c + Vector2(-8, -0.5), c + Vector2(8, -0.5), c + Vector2(0, 8)]), col)
		var col2 := ink
		if state in ["1st", "2nd", "3rd", "4th", "Cleared"]:
			col2 = UiKit.GREEN
		elif state in ["Out", "Left"]:
			col2 = Color(ink, 0.5)
		draw_string(f, Vector2(size.x - 124, size.y / 2 + 10), tr(state), HORIZONTAL_ALIGNMENT_RIGHT, 108, 24, col2)

	func _box(bg: Color, border: Color, radius := 16) -> StyleBoxFlat:
		var sb := StyleBoxFlat.new()
		sb.bg_color = bg
		sb.border_color = border
		sb.set_border_width_all(3 if border.a > 0 else 0)
		sb.set_corner_radius_all(radius)
		return sb
