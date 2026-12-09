class_name ReplayStudio
extends Control
## The clip screen: watch your game back, pick the whole level or just the
## last moments, choose what the clip shows, then share or save it.
##
## Web: the browser records the replay as a real video (MediaRecorder).
## Android and desktop: the replay is captured frame by frame into a GIF by
## the Rust core. Everywhere: a replay link (the moves packed into the URL)
## opens the same replay in any browser.

const LAST_SECONDS := 10.0
const GIF_SIZE := Vector2i(360, 640)
const GIF_FPS := 15.0
const PREVIEW_H := 560.0

const REC_JS := """
window.abRec = window.abRec || {
  start(x, y, w, h, gw, ow, oh, audio) {
    const src = document.getElementById('canvas') || document.querySelector('canvas');
    const k = src.width / gw;
    const c = document.createElement('canvas'); c.width = ow; c.height = oh;
    const g = c.getContext('2d');
    this.on = true; this.blob = null; this.chunks = []; this.state = 'rec';
    const draw = () => { if (!this.on) return; try { g.drawImage(src, x * k, y * k, w * k, h * k, 0, 0, ow, oh); } catch (e) {} requestAnimationFrame(draw); };
    draw();
    const stream = c.captureStream(30);
    if (audio && window.__abAudioTap) { try { window.__abAudioTap.stream.getAudioTracks().forEach(t => stream.addTrack(t)); } catch (e) {} }
    const types = ['video/mp4;codecs=avc1.42E01E,mp4a.40.2', 'video/mp4;codecs=avc1', 'video/mp4', 'video/webm;codecs=vp9,opus', 'video/webm;codecs=vp8,opus', 'video/webm'];
    let type = '';
    for (const t of types) { if (MediaRecorder.isTypeSupported(t)) { type = t; break; } }
    const o = {videoBitsPerSecond: 3000000}; if (type) o.mimeType = type;
    this.rec = new MediaRecorder(stream, o);
    this.rec.ondataavailable = e => { if (e.data && e.data.size) this.chunks.push(e.data); };
    this.rec.onstop = () => { const t = (this.rec.mimeType || type || 'video/webm').split(';')[0]; this.blob = new Blob(this.chunks, {type: t}); this.state = 'done'; };
    this.rec.start(250);
    return type || 'default';
  },
  stop() { this.on = false; if (this.rec && this.rec.state !== 'inactive') this.rec.stop(); else this.state = 'done'; },
  ext() { return this.blob && this.blob.type.indexOf('mp4') >= 0 ? 'mp4' : 'webm'; },
  size() { return this.blob ? this.blob.size : 0; },
  async share(name, text) {
    const f = new File([this.blob], name + '.' + this.ext(), {type: this.blob.type});
    try { if (navigator.canShare && navigator.canShare({files: [f]})) { await navigator.share({files: [f], text}); return 'shared'; } }
    catch (e) { if (e && e.name === 'AbortError') return 'cancelled'; }
    this.download(name); return 'downloaded';
  },
  download(name) {
    const a = document.createElement('a'); a.href = URL.createObjectURL(this.blob); a.download = name + '.' + this.ext();
    document.body.appendChild(a); a.click(); a.remove(); return 'downloaded';
  }
};
window.abRecReady = !!(window.MediaRecorder && HTMLCanvasElement.prototype.captureStream);
"""

var main: Node
var rep: Replay
var viewer := false        # opened from a replay link
var last_only := false
var opts := ReplayStage.DEFAULT_OPTS
var vp: SubViewport
var stage: ReplayStage
var preview: TextureRect
var status: Label
var chips := {}            # "full"/"last" -> Button
var toggles := {}          # bit -> Button
var actions: VBoxContainer
var busy := ""             # "", "video", "gif"
var made := ""             # "video" / "gif" once a clip for the current settings exists
var gif_path := ""
var _gif: Object = null
var _gif_t := 0.0
var _poll := 0.0


static func open(m: Node, r: Replay, last := false, from_link := false) -> ReplayStudio:
	var old := m.get_node_or_null("ReplayStudio")
	if old:
		old.queue_free()
	var s := ReplayStudio.new()
	s.name = "ReplayStudio"
	s.main = m
	s.rep = r
	s.viewer = from_link
	s.last_only = last and r.duration() > LAST_SECONDS + 2.0
	var saved = Save.data.get("settings", {}).get("clip_opts", ReplayStage.DEFAULT_OPTS)
	s.opts = r.link_opts if from_link and r.link_opts > 0 else int(saved)
	m.add_child(s)
	if m.get("toast"):
		m.move_child(s, m.toast.get_index())
	return s


static func web_video_ok() -> bool:
	if not OS.has_feature("web"):
		return false
	JavaScriptBridge.eval(REC_JS, true)
	return bool(JavaScriptBridge.eval("window.abRecReady", true))


static func gif_ok() -> bool:
	return ClassDB.class_exists("GifWriter") and DisplayServer.get_name() != "headless"


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	var pal: Dictionary = main.pal
	var bgr := ColorRect.new()
	bgr.color = pal["bg"]
	bgr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bgr)

	vp = SubViewport.new()
	vp.size = Vector2i(ReplayStage.SIZE)
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.transparent_bg = false
	add_child(vp)
	stage = ReplayStage.new()
	stage.pal = pal
	stage.font = main.ui_theme.default_font
	stage.theme = main.ui_theme
	vp.add_child(stage)
	stage.finished.connect(_on_finished)

	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	Layout.column(scroll, main.COLUMN)
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for side in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 36)
	margin.add_theme_constant_override("margin_top", 24)
	margin.add_theme_constant_override("margin_bottom", 30)
	scroll.add_child(margin)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	margin.add_child(v)

	# Header: back, title.
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 14)
	v.add_child(top)
	var back := _btn("back", "", close, null, 26)
	back.custom_minimum_size = Vector2(76, 64)
	top.add_child(back)
	var title := HBoxContainer.new()
	title.alignment = BoxContainer.ALIGNMENT_CENTER
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_constant_override("separation", 10)
	title.add_child(ReplayStage.Icon.new("replay", pal["ink"], 40))
	var tl := Label.new()
	tl.text = tr("Replay") if viewer else tr("Your replay")
	tl.add_theme_font_size_override("font_size", 38)
	title.add_child(tl)
	top.add_child(title)
	var pad := Control.new()
	pad.custom_minimum_size = Vector2(76, 0)
	top.add_child(pad)

	# Preview: the clip exactly as it will be shared. Tap to watch again.
	preview = TextureRect.new()
	preview.texture = vp.get_texture()
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview.custom_minimum_size = Vector2(PREVIEW_H * ReplayStage.SIZE.x / ReplayStage.SIZE.y, PREVIEW_H)
	preview.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	preview.mouse_filter = Control.MOUSE_FILTER_STOP
	preview.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT and busy == "":
			_restart_preview())
	v.add_child(preview)

	# Length.
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	v.add_child(row)
	var watch := _btn("replay", tr("Watch"), func(): _restart_preview(), null, 24)
	watch.custom_minimum_size = Vector2(150, 68)
	row.add_child(watch)
	chips["full"] = _btn("clock", tr("Whole level"), func(): _set_length(false), null, 24)
	chips["last"] = _btn("bolt", tr("Last %d s") % int(LAST_SECONDS), func(): _set_length(true), null, 24)
	for k in chips:
		chips[k].size_flags_horizontal = Control.SIZE_EXPAND_FILL
		chips[k].custom_minimum_size.y = 68
		row.add_child(chips[k])
	chips["last"].visible = rep.duration() > LAST_SECONDS + 2.0

	# What the clip shows.
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	head.add_child(ReplayStage.Icon.new("xray", pal["ink"], 30))
	var hl := Label.new()
	hl.text = tr("Show in the clip")
	hl.add_theme_font_size_override("font_size", 26)
	head.add_child(hl)
	v.add_child(head)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 10)
	v.add_child(grid)
	for t in [
		[ReplayStage.SHOW_TAPS, "tap", tr("Taps")],
		[ReplayStage.SHOW_MISTAKES, "heart", tr("Mis-taps")],
		[ReplayStage.SHOW_TIMER, "clock", tr("Timer")],
		[ReplayStage.SHOW_HINTS, "hint", tr("Hints")],
		[ReplayStage.SOUND, "sound", tr("Sound")],
		[ReplayStage.SKIP_PAUSES, "skip", tr("Skip pauses")],
	]:
		var bit: int = t[0]
		var b := _btn(t[1], t[2], func(): _toggle(bit), null, 24)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size.y = 64
		var box := ReplayStage.Icon.new("box", pal["button_text"], 26)
		box.name = "Box"
		b.get_child(0).add_child(box)
		toggles[bit] = b
		grid.add_child(b)

	status = Label.new()
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.add_theme_font_size_override("font_size", 24)
	v.add_child(status)

	actions = VBoxContainer.new()
	actions.add_theme_constant_override("separation", 12)
	v.add_child(actions)

	_refresh()
	_restart_preview.call_deferred()


# ---------------------------------------------------------------- widgets

## A button with an icon before its label (every button here has one).
func _btn(kind: String, text: String, cb: Callable, color = null, fs := 26) -> Button:
	var b: Button = main._button("", cb, fs)
	b.custom_minimum_size.y = 76
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.set_anchors_preset(Control.PRESET_FULL_RECT)
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_theme_constant_override("separation", 10)
	b.add_child(h)
	var fc: Color = main.pal["button_text"] if color == null else Color.WHITE
	var ic := ReplayStage.Icon.new(kind, fc, 32)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(ic)
	if text != "":
		var l := Label.new()
		l.name = "Text"
		l.text = text
		l.add_theme_font_size_override("font_size", fs)
		l.add_theme_color_override("font_color", fc)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.add_child(l)
	if color != null:
		main._accent_button(b, color)
	return b


func _set_color(b: Button, color) -> void:
	for st in ["normal", "hover", "pressed"]:
		b.remove_theme_stylebox_override(st)
	if color != null:
		main._accent_button(b, color)


func _refresh() -> void:
	_set_color(chips["full"], null if last_only else UiKit.CORAL)
	_set_color(chips["last"], UiKit.CORAL if last_only else null)
	for bit in toggles:
		var on: bool = opts & bit
		var b: Button = toggles[bit]
		_set_color(b, UiKit.GREEN if on else null)
		var box: ReplayStage.Icon = b.get_child(0).get_node("Box")
		box.kind = "check" if on else "box"
		box.queue_redraw()
		b.disabled = busy != ""
	for k in chips:
		chips[k].disabled = busy != ""
	_build_actions()


func _build_actions() -> void:
	for c in actions.get_children():
		c.queue_free()
	if busy != "":
		var stop := _btn("pause", tr("Stop"), _cancel, null)
		actions.add_child(stop)
		return
	var web := web_video_ok()
	if made == "video":
		actions.add_child(_btn("share", tr("Share video"), _share_video, UiKit.CORAL))
		actions.add_child(_btn("download", tr("Save video"), _save_video, null))
	elif made == "gif":
		actions.add_child(_btn("share", tr("Open GIF to share"), _open_gif, UiKit.CORAL))
	elif web:
		actions.add_child(_btn("video", tr("Make video"), _make_video, UiKit.CORAL))
	elif gif_ok():
		actions.add_child(_btn("gif", tr("Make GIF"), _make_gif, UiKit.CORAL))
	if rep.can_link():
		actions.add_child(_btn("link", tr("Copy replay link"), _copy_link, null))
	if viewer:
		actions.add_child(_btn("play", tr("Play this board"), _play_board, UiKit.GREEN))
	if not web and not gif_ok() and not rep.can_link():
		status.text = tr("Clips need the full game build.")


# ---------------------------------------------------------------- settings

func _set_length(last: bool) -> void:
	if last_only == last:
		return
	last_only = last
	_changed()


func _toggle(bit: int) -> void:
	opts ^= bit
	if not viewer:
		var s: Dictionary = Save.data.get("settings", {})
		s["clip_opts"] = opts
		Save.data["settings"] = s
		Save.save()
	_changed()


func _changed() -> void:
	made = ""
	_refresh()
	_restart_preview()


func _range() -> Array:
	if viewer and rep.link_from >= 0.0 and not last_only:
		return [rep.link_from, rep.link_to]
	var end := rep.link_to if viewer and rep.link_to >= 0.0 else rep.duration()
	if last_only:
		return [maxf(0.0, end - LAST_SECONDS), end]
	return [0.0, -1.0]


func _restart_preview() -> void:
	var r := _range()
	stage.prepare(rep, opts, r[0], r[1])
	stage.play()
	if busy == "":
		var secs := int(ceil(stage.clip_length()))
		status.text = tr("%s · %d:%02d") % ["Last moments" if last_only else tr("Whole level"), secs / 60, secs % 60]


# ---------------------------------------------------------------- recording

func _make_video() -> void:
	busy = "video"
	_refresh()
	_restart_preview()
	# Let the first replay frame draw before the recorder starts.
	await get_tree().process_frame
	await get_tree().process_frame
	var xf: Transform2D = get_viewport().get_final_transform() * preview.get_global_transform_with_canvas()
	var rect: Rect2 = xf * Rect2(Vector2.ZERO, preview.size)
	var gw: float = DisplayServer.window_get_size().x
	var call := "window.abRec.start(%f, %f, %f, %f, %f, %d, %d, %s)" % [
		rect.position.x, rect.position.y, rect.size.x, rect.size.y, gw,
		int(ReplayStage.SIZE.x), int(ReplayStage.SIZE.y), "true" if (opts & ReplayStage.SOUND) else "false"]
	JavaScriptBridge.eval(call, true)
	status.text = tr("Recording… keep this screen open")


func _make_gif() -> void:
	busy = "gif"
	_gif = ClassDB.instantiate("GifWriter")
	_gif.call("begin", GIF_SIZE.x, GIF_SIZE.y)
	_gif_t = 1.0 / GIF_FPS
	_refresh()
	_restart_preview()
	status.text = tr("Making GIF… keep this screen open")


func _process(delta: float) -> void:
	if busy == "gif" and _gif:
		_gif_t += delta
		if _gif_t >= 1.0 / GIF_FPS:
			var img := vp.get_texture().get_image()
			if img and not img.is_empty():
				img.convert(Image.FORMAT_RGBA8)
				img.resize(GIF_SIZE.x, GIF_SIZE.y, Image.INTERPOLATE_BILINEAR)
				_gif.call("add_frame", img.get_data(), _gif_t)
			_gif_t = 0.0
	if busy != "":
		var secs := int(stage.t)
		var total := int(ceil(stage.clip_length()))
		status.text = tr("%s %d:%02d / %d:%02d") % ["Recording" if busy == "video" else tr("Making GIF"), secs / 60, secs % 60, total / 60, total % 60]
	if busy == "" and made == "" and _poll > 0.0:
		_poll -= delta
		if _poll <= 0.0:
			_check_video()


func _on_finished() -> void:
	if busy == "video":
		await get_tree().create_timer(0.3).timeout
		JavaScriptBridge.eval("window.abRec.stop()", true)
		busy = ""
		status.text = tr("Finishing video…")
		_poll = 0.3
		_refresh()
	elif busy == "gif":
		var bytes: PackedByteArray = _gif.call("finish")
		_gif = null
		busy = ""
		_save_gif(bytes)
		_refresh()


func _check_video() -> void:
	if str(JavaScriptBridge.eval("window.abRec.state", true)) != "done":
		_poll = 0.3
		return
	var kb := int(JavaScriptBridge.eval("window.abRec.size()", true)) / 1024
	if kb <= 0:
		status.text = tr("This browser couldn't record. Try the replay link instead.")
		_refresh()
		return
	made = "video"
	status.text = tr("Video ready (%s, %d KB)") % [str(JavaScriptBridge.eval("window.abRec.ext()", true)).to_upper(), kb]
	Analytics.track("clip_made", {"kind": "video", "last": last_only})
	_refresh()


func _cancel() -> void:
	if busy == "video":
		JavaScriptBridge.eval("window.abRec.stop()", true)
	_gif = null
	busy = ""
	made = ""
	stage.stop()
	_refresh()
	_restart_preview()


func _file_name() -> String:
	var t := rep.title.to_lower()
	var out := ""
	for ch in t:
		out += ch if (ch >= "a" and ch <= "z") or (ch >= "0" and ch <= "9") else "-"
	while out.contains("--"):
		out = out.replace("--", "-")
	return "arrow-bloom-" + out.trim_prefix("-").trim_suffix("-")


func _share_text() -> String:
	var t := tr("My Arrow Bloom replay: %s.") % rep.title
	if rep.can_link():
		t += tr(" Watch it here: ") + _link()
	else:
		t += tr(" Play free: ") + main.SHARE_URL
	return t


func _share_video() -> void:
	# The share sheet (or a download where sharing files isn't supported).
	JavaScriptBridge.eval("window.abRec.share(%s, %s)" % [JSON.stringify(_file_name()), JSON.stringify(_share_text())], true)
	Analytics.track("clip_shared", {"kind": "video"})


func _save_video() -> void:
	JavaScriptBridge.eval("window.abRec.download(%s)" % JSON.stringify(_file_name()), true)
	main._toast(tr("Video saved to downloads"))


func _save_gif(bytes: PackedByteArray) -> void:
	if bytes.is_empty():
		status.text = tr("Couldn't make the GIF.")
		return
	var name := "%s-%d.gif" % [_file_name(), int(Time.get_unix_time_from_system())]
	var dirs: Array = []
	var pics := OS.get_system_dir(OS.SYSTEM_DIR_PICTURES)
	if pics != "":
		dirs.append(pics.path_join("Arrow Bloom"))
	dirs.append("user://clips")
	for d in dirs:
		DirAccess.make_dir_recursive_absolute(d)
		var f := FileAccess.open(d.path_join(name), FileAccess.WRITE)
		if f:
			f.store_buffer(bytes)
			f.close()
			gif_path = d.path_join(name)
			made = "gif"
			var where := tr("Pictures › Arrow Bloom") if d != "user://clips" else tr("the game's folder")
			status.text = tr("GIF saved to %s (%d KB)") % [where, bytes.size() / 1024]
			Analytics.track("clip_made", {"kind": "gif", "last": last_only})
			return
	status.text = tr("Couldn't save the GIF.")


func _open_gif() -> void:
	if gif_path == "":
		return
	var p := ProjectSettings.globalize_path(gif_path)
	if OS.shell_open(p) != OK:
		main._toast(tr("Find it in your Pictures"))


# ---------------------------------------------------------------- links

func _link() -> String:
	var r := _range()
	var code := rep.encode(opts, r[0] if last_only or viewer else -1.0, r[1] if last_only or viewer else -1.0)
	return main.SHARE_URL + Replay.LINK_PREFIX + code


func _copy_link() -> void:
	DisplayServer.clipboard_set(_share_text())
	Analytics.track("clip_shared", {"kind": "link"})
	main._toast(tr("Replay link copied. Paste it anywhere"))


func _play_board() -> void:
	var src := rep.source
	close()
	match str(src.get("kind", "")):
		"level":
			var n := int(src["n"])
			if n <= int(Save.data.get("level", 1)):
				main._start_level(n)
			else:
				main._toast(tr("That level unlocks as you play: level %d") % n)
		"challenge":
			main._start_challenge(int(src["code"]))
		"daily":
			if int(src["seed"]) == main._today_seed():
				main._start_daily()
			else:
				main._toast(tr("That daily puzzle has passed. Try today's!"))
		_:
			main._toast(tr("Try Zen mode from the home screen"))


func close() -> void:
	if busy == "video":
		JavaScriptBridge.eval("window.abRec.stop()", true)
	stage.stop()
	queue_free()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST and is_inside_tree():
		close()
