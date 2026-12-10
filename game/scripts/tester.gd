class_name Tester
extends Node
## Friend testing: feedback, "What's new", app updates and "Add to Home screen".
##
## Feedback: a note plus an optional 1-5 star level rating, with the level,
## version, channel (stable or beta) and device attached. Every note is kept
## on the device (user://feedback.json). The game server isn't live yet, so
## for now "Send" opens the phone's share sheet (WhatsApp, Messages, mail...)
## with the note as text, or copies it. Once Backend has a server address,
## notes go to the "feedback" RPC (server/modules/feedback.lua) instead, and
## notes kept from before are uploaded on the next sync.
##
## Web app parts come from tools/pwa/pwa.js (window.ArrowPWA).

const QUEUE_PATH := "user://feedback.json"
const NOTES_PATH := "res://whats_new.json"
const MAX_QUEUE := 50

var main: Control
var queue: Array = []
var web := OS.has_feature("web")

var _poll := 0.0
var _update_bar: Control
var _news_checked := false
var _waiting_text := false
var _note_label: Label
var _note := ""
var _rating := 0
var _stars: Array = []
var _share_wait := -1.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	if FileAccess.file_exists(QUEUE_PATH):
		var parsed = JSON.parse_string(FileAccess.open(QUEUE_PATH, FileAccess.READ).get_as_text())
		if parsed is Array:
			queue = parsed
	if web:
		JavaScriptBridge.eval("window.__abGameStarted = true", true)
	Backend.synced.connect(func(ok: bool):
		if ok:
			flush())


# ---------------------------------------------------------------- web helpers

static func _js(expr: String, fallback = null):
	if not OS.has_feature("web"):
		return fallback
	var v = JavaScriptBridge.eval("(function(){try{var P=window.ArrowPWA;return P?(%s):null}catch(e){return null}})()" % expr, true)
	return fallback if v == null else v


## "stable", "beta", "dev" (a local web build) or "app" (Android / desktop).
static func channel() -> String:
	return str(_js("P.channel", "dev")) if OS.has_feature("web") else "app"


static func build() -> String:
	return str(_js("P.build", "local"))


static func version() -> String:
	return str(ProjectSettings.get_setting("application/config/version", "0.8"))


## Shown on the home screen and attached to feedback.
static func version_text() -> String:
	var t := TranslationServer.translate("Version %s") % version()
	var ch := channel()
	if ch == "beta":
		t += " beta"
	var b := build()
	if b != "local":
		t += " (%s)" % b
	return t


static func device() -> String:
	if OS.has_feature("web"):
		return str(_js("P.device()", "web"))
	var s := DisplayServer.screen_get_size()
	return "%s %s, %s, %dx%d, %s" % [OS.get_name(), OS.get_version(), OS.get_model_name(), s.x, s.y, OS.get_locale()]


## True when the "Add to Home screen" button makes sense here.
func can_install() -> bool:
	if not web or bool(_js("P.installed || P.isStandalone()", true)):
		return false
	return bool(_js("P.canInstall", false)) or bool(_js("P.isIOS", false))


func install() -> void:
	if bool(_js("P.install()", false)):
		return
	if bool(_js("P.isIOS", false)):
		main._panel(tr("Add to Home Screen"), tr("In Safari, tap the Share button (the square with an arrow), then \"Add to Home Screen\".\n\nOpened from WhatsApp or another app? Open the link in Safari first."), -1, "", [
			[tr("Got it"), func(): main.overlay.visible = false, UiKit.CORAL],
		])
	else:
		main._panel(tr("Add to Home screen"), tr("Open your browser's menu and pick \"Install app\" or \"Add to Home screen\"."), -1, "", [
			[tr("Got it"), func(): main.overlay.visible = false, UiKit.CORAL],
		])


# ---------------------------------------------------------------- loop

func _process(delta: float) -> void:
	if _waiting_text:
		# "open" while the text box is up; then the text, or "" if cancelled.
		var t := str(_js("P.textOpen ? 'open' : ('=' + (P.text || ''))", "="))
		if t != "open":
			_waiting_text = false
			if t.length() > 1:
				_set_note(t.substr(1).strip_edges())
	if _share_wait >= 0.0:
		_share_wait += delta
		var s := int(_js("P.shared", -1))
		if s != 0 or _share_wait > 90.0:
			_share_wait = -1.0
			if s == 1:
				main._toast(tr("Thanks for the feedback!"))
			elif s == 2:
				main._toast(tr("Copied. Paste it in a chat to send it"))
	_poll -= delta
	if _poll > 0.0:
		return
	_poll = 1.0
	if not _quiet_home():
		return
	if not _news_checked:
		_news_checked = true
		if _maybe_whats_new():
			return
		if _maybe_install_tip():
			return
		if Reminders.maybe_ask(main):
			return
	if _update_bar == null and bool(_js("P.updateReady", false)):
		_show_update_bar()


## Home screen showing, splash gone and no panel open.
func _quiet_home() -> bool:
	return main.home.visible and not main.overlay.visible and main.get_node_or_null("Splash") == null \
		and not (main.guide and main.guide.busy())


# ---------------------------------------------------------------- updates

func _show_update_bar() -> void:
	var b: Button = main._button(tr("New version ready. Tap to update"), func():
		Save.save()
		_js("P.applyUpdate()"), 26)
	main._icon_label(b, "sparkle", true)
	main._accent_button(b, UiKit.GREEN)
	b.set_anchors_preset(Control.PRESET_CENTER_TOP)
	b.grow_horizontal = Control.GROW_DIRECTION_BOTH
	b.custom_minimum_size.x = 600
	b.position.y = 110
	main.home.add_child(b)
	_update_bar = b


# ---------------------------------------------------------------- what's new

static func _newer(a: String, b: String) -> bool:
	var x := a.split(".")
	var y := b.split(".")
	for i in maxi(x.size(), y.size()):
		var p := int(x[i]) if i < x.size() else 0
		var q := int(y[i]) if i < y.size() else 0
		if p != q:
			return p > q
	return false


static func notes() -> Array:
	if not FileAccess.file_exists(NOTES_PATH):
		return []
	var parsed = JSON.parse_string(FileAccess.open(NOTES_PATH, FileAccess.READ).get_as_text())
	return parsed if parsed is Array else []


## Notes for versions after `seen`, up to the running version, newest first.
static func notes_since(seen: String) -> Array:
	var out := []
	for e in notes():
		var v := str(e.get("version", ""))
		if v != "" and (seen == "" or _newer(v, seen)) and not _newer(v, version()):
			out.append(e)
	return out


func _maybe_whats_new() -> bool:
	var seen := str(Save.data.get("news_seen", ""))
	var cur := version()
	if seen == cur:
		return false
	var returning: bool = seen != "" or int(Save.data.get("level", 1)) > 1 or bool(Save.data.get("trained", false))
	Save.data["news_seen"] = cur
	Save.save()
	if not returning:
		return false   # a brand-new player has nothing to compare with
	var list := notes_since(seen)
	if seen == "":
		# Played before these notes existed: show just the current version.
		list = notes().filter(func(e): return str(e.get("version", "")) == cur)
	if list.is_empty():
		return false
	show_whats_new(list)
	return true


func show_whats_new(list: Array = []) -> void:
	if list.is_empty():
		list = notes().slice(0, 1)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	for e in list.slice(0, 3):
		if list.size() > 1:
			var h: Label = main._label(tr("Version %s") % e.get("version", ""), 26)
			h.modulate.a = 0.7
			box.add_child(h)
		for line in e.get("notes", []):
			var l: Label = main._label("•  " + tr(str(line)), 26)
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			l.custom_minimum_size.x = 520
			box.add_child(l)
	main._panel(tr("What's new"), "", -1, "", [
		[tr("Nice!"), func(): main.overlay.visible = false, UiKit.CORAL, "sparkle"],
		[tr("Send feedback"), func(): open_feedback(), null, "feedback"],
	], box)


# ---------------------------------------------------------------- install tip

func _maybe_install_tip() -> bool:
	var opens := int(Save.data.get("opens", 0)) + 1
	Save.data["opens"] = opens
	Save.save()
	if opens != 2 or not can_install():
		return false
	main._panel(tr("Play it like an app"), tr("Add Arrow Bloom to your home screen. It opens faster and works with no internet."), -1, "", [
		[tr("Add to Home screen"), func():
			main.overlay.visible = false
			install(), UiKit.CORAL, "install"],
		[tr("Not now"), func(): main.overlay.visible = false, null],
	])
	return true


# ---------------------------------------------------------------- feedback

## Level the player is on, or where they are, for the feedback note.
func _context() -> Dictionary:
	if main.play.visible:
		return {"level": main._level_key(), "mode": main.mode, "in_level": true}
	return {"level": "", "mode": "home", "in_level": false, "progress": int(Save.data.get("level", 1))}


func open_feedback() -> void:
	var ctx := _context()
	_note = ""
	_rating = 0
	_stars.clear()
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	if ctx["in_level"]:
		box.add_child(main._label(tr("Rate this level (optional)"), 26))
		var row := HBoxContainer.new()
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		row.add_theme_constant_override("separation", 8)
		for i in 5:
			var b: Button = main._button("", func(): _rate(i + 1), 24)
			b.custom_minimum_size = Vector2(84, 84)
			b.flat = true
			var ic := UiKit.Icon.new("star", Color(0.6, 0.6, 0.65, 0.5), 60)
			ic.position = Vector2(12, 12)
			ic.size = Vector2(60, 60)
			b.add_child(ic)
			_stars.append(ic)
			row.add_child(b)
		box.add_child(row)
	if web:
		var write: Button = main._button(tr("Write a note"), func():
			_waiting_text = true
			_js("P.askText('Your feedback', 'What was fun, confusing, too hard or broken?', %s, 'Done', 'Cancel')" % JSON.stringify(_note)), 28)
		main._icon_label(write, "pencil", false)
		box.add_child(write)
		_note_label = main._label("", 24)
		_note_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_note_label.custom_minimum_size.x = 520
		_note_label.modulate.a = 0.75
		_note_label.visible = false
		box.add_child(_note_label)
	else:
		var te := TextEdit.new()
		te.placeholder_text = tr("What was fun, confusing, too hard or broken?")
		te.custom_minimum_size = Vector2(520, 180)
		te.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		te.add_theme_font_size_override("font_size", 26)
		te.text_changed.connect(func(): _note = te.text.strip_edges())
		box.add_child(te)
	var info: Label = main._label("%s\n%s" % [(tr("Level %d") % int(ctx["level"])) if ctx["in_level"] else tr("Sent with your version and device"), version_text()], 20)
	info.modulate.a = 0.5
	box.add_child(info)
	main._panel(tr("Send feedback"), "", -1, "", [
		[tr("Send"), func(): _submit(ctx), UiKit.CORAL, "share"],
		[tr("Cancel"), func():
			_js("P.closeText()")
			main.overlay.visible = false, null],
	], box)


func _rate(n: int) -> void:
	_rating = 0 if _rating == n else n
	for i in _stars.size():
		var ic: UiKit.Icon = _stars[i]
		ic.color = UiKit.GOLD if i < _rating else Color(0.6, 0.6, 0.65, 0.5)
		ic.queue_redraw()


func _set_note(t: String) -> void:
	_note = t.substr(0, 1000)
	if _note_label and is_instance_valid(_note_label):
		_note_label.text = "\"%s\"" % (_note if _note.length() < 160 else _note.substr(0, 157) + "...")
		_note_label.visible = _note != ""


func make_item(ctx: Dictionary, note: String, rating: int) -> Dictionary:
	return {
		"id": "%d-%d" % [int(Time.get_unix_time_from_system()), randi() % 100000],
		"t": int(Time.get_unix_time_from_system()),
		"note": note,
		"rating": rating,
		"level": str(ctx.get("level", "")),
		"mode": str(ctx.get("mode", "")),
		"progress": int(Save.data.get("level", 1)),
		"version": version(),
		"channel": channel(),
		"build": build(),
		"device": device(),
		"sent": false,
	}


static func as_text(item: Dictionary) -> String:
	var lines := ["Arrow Bloom feedback"]
	if str(item.get("level", "")) != "":
		var l := "Level: %s" % item["level"]
		if int(item.get("rating", 0)) > 0:
			l += " (rated %d/5)" % int(item["rating"])
		lines.append(l)
	else:
		lines.append("Reached level %d" % int(item.get("progress", 1)))
	if str(item.get("note", "")) != "":
		lines.append(str(item["note"]))
	var v := "Version %s %s" % [item.get("version", ""), item.get("channel", "")]
	if str(item.get("build", "local")) != "local":
		v += " (%s)" % item["build"]
	lines.append(v)
	lines.append("Device: %s" % item.get("device", ""))
	return "\n".join(lines)


func _submit(ctx: Dictionary) -> void:
	if _note == "" and _rating == 0:
		main._toast(tr("Write a note or pick stars first"))
		return
	_js("P.closeText()")
	var item := make_item(ctx, _note, _rating)
	queue.append(item)
	while queue.size() > MAX_QUEUE:
		queue.pop_front()
	_save_queue()
	main.overlay.visible = false
	Analytics.track("feedback", {"rating": _rating, "level": item["level"]})
	if Backend.enabled() and await _upload(item):
		main._toast(tr("Thanks! Your feedback was sent"))
		return
	_share(item)


func _share(item: Dictionary) -> void:
	var text := as_text(item)
	if web:
		_share_wait = 0.0
		JavaScriptBridge.eval("window.ArrowPWA && ArrowPWA.share('Arrow Bloom feedback', %s)" % JSON.stringify(text), true)
	else:
		DisplayServer.clipboard_set(text)
		main._toast(tr("Copied. Paste it in a chat to send it"))


func _upload(item: Dictionary) -> bool:
	var payload := item.duplicate()
	payload.erase("sent")
	var r: Dictionary = await Backend.call_rpc("feedback", payload)
	if r.get("ok", false):
		item["sent"] = true
		_save_queue()
		return true
	return false


## Uploads notes kept on the device while there was no server.
func flush() -> void:
	if not Backend.enabled():
		return
	for item in queue.duplicate():
		if not item.get("sent", false):
			if not await _upload(item):
				return


func _save_queue() -> void:
	var f := FileAccess.open(QUEUE_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(queue))
