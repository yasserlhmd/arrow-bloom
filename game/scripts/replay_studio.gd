class_name ReplayStudio
extends Control
## The share screen: watch your game back and share it in one tap, as a video
## (recorded while the preview plays) or a picture of the result. Clip options
## sit in a sheet on phones and beside the preview on wide screens.
##
## Web: the browser records the replay as a real video (MediaRecorder).
## Android and desktop: the replay is captured frame by frame into a GIF by
## the Rust core. Everywhere: a replay link (the moves packed into the URL)
## opens the same replay in any browser.

const LAST_SECONDS := 10.0
const GIF_SIZE := Vector2i(360, 640)
const GIF_FPS := 15.0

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


## The picture share: the PNG is handed to the page as soon as it is drawn,
## so the Share tap can open the share sheet straight away.
const PNG_JS := """
window.abPng = window.abPng || {
  b64: '', name: 'arrow-bloom.png', text: '',
  set(b64, name, text) { this.b64 = b64; this.name = name; this.text = text; },
  file() { const bin = atob(this.b64); const u = new Uint8Array(bin.length); for (let i = 0; i < bin.length; i++) u[i] = bin.charCodeAt(i); return new File([u], this.name, {type: 'image/png'}); },
  async share() {
    const f = this.file();
    try { if (navigator.canShare && navigator.canShare({files: [f]})) { await navigator.share({files: [f], text: this.text}); return 'shared'; } }
    catch (e) { if (e && e.name === 'AbortError') return 'cancelled'; }
    this.download(); return 'downloaded';
  },
  download() { const a = document.createElement('a'); a.href = URL.createObjectURL(this.file()); a.download = this.name; document.body.appendChild(a); a.click(); a.remove(); return 'downloaded'; }
};
"""

var main: Node
var rep: Replay
var viewer := false        # opened from a replay link
var last_only := false
var opts := ReplayStage.DEFAULT_OPTS
var tab := "video"         # "video" / "picture"
var vp: SubViewport
var stage: ReplayStage
var card_vp: SubViewport
var card: ShareCard
var preview: TextureRect
var badge: Label
var bar: Bar
var status: Label
var body: BoxContainer
var side: VBoxContainer
var preview_box: PanelContainer
var preview_fit: AspectRatioContainer
var tabs := {}             # "video"/"picture" -> Button
var chips := {}            # "full"/"last" -> Button
var len_row: Control
var share_btn: Button
var watch_btn: Button
var opts_row: Button
var inline_opts: Control
var sheet: Control = null
var switches := {}         # bit -> [Switch, ...]
var busy := ""             # recording now: "", "video", "gif"
var made := ""             # "video" / "gif" once a clip for the current settings exists
var gif_bytes := PackedByteArray()
var gif_path := ""
var png := PackedByteArray()
var _gif: Object = null
var _gif_t := 0.0
var _poll := 0.0
var _rec_gen := 0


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
	var st: Dictionary = Save.data.get("settings", {})
	var saved = st.get("clip_opts", ReplayStage.DEFAULT_OPTS)
	s.opts = r.link_opts if from_link and r.link_opts > 0 else int(saved)
	if not from_link:
		# Your own game: your name and face (as they are now) and the day it
		# was played. Older saved choices had no name switch: it starts on.
		if not st.has("clip_name_v"):
			s.opts |= ReplayStage.SHOW_NAME
		if r.player == "":
			r.player = Profile.display_name()
			r.avatar = str(Profile.avatar().get("id", ""))
		if r.day <= 0:
			r.day = Replay.today()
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
	# The clip is a picture: never mirrored (Arabic text still reads right).
	stage.layout_direction = Control.LAYOUT_DIRECTION_LTR
	vp.add_child(stage)
	stage.finished.connect(_on_finished)

	card_vp = SubViewport.new()
	card_vp.size = Vector2i(ShareCard.SIZE)
	card_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	card_vp.transparent_bg = false
	add_child(card_vp)
	card = ShareCard.new()
	card.pal = pal
	card.font = main.ui_theme.default_font
	card.theme = main.ui_theme
	card.rep = rep
	card.layout_direction = Control.LAYOUT_DIRECTION_LTR
	card.show_name = opts & ReplayStage.SHOW_NAME
	if not viewer and str(rep.source.get("kind", "")) == "level":
		card.stars = Save.stars_for(int(rep.source["n"]))
	card_vp.add_child(card)

	var frame := MarginContainer.new()
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side_name in ["left", "right"]:
		frame.add_theme_constant_override("margin_" + side_name, 28)
	frame.add_theme_constant_override("margin_top", 22)
	frame.add_theme_constant_override("margin_bottom", 26)
	add_child(frame)
	Layout.column(frame, main.COLUMN, 1560)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 16)
	frame.add_child(v)

	# Header: back, title.
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 14)
	v.add_child(top)
	var back := _btn("back", "", close, null, 26)
	back.custom_minimum_size = Vector2(76, 64)
	top.add_child(back)
	var tl := Label.new()
	tl.text = tr("Replay") if viewer else (tr("Share your win") if card.cleared() else tr("Your replay"))
	tl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tl.add_theme_font_size_override("font_size", 38)
	top.add_child(tl)
	var pad := Control.new()
	pad.custom_minimum_size = Vector2(76, 0)
	top.add_child(pad)

	body = BoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 18)
	v.add_child(body)

	# Preview: the clip (or picture) exactly as it will be shared.
	preview_box = PanelContainer.new()
	var pb := StyleBoxFlat.new()
	pb.bg_color = pal["panel"]
	pb.set_corner_radius_all(26)
	pb.set_content_margin_all(12)
	preview_box.add_theme_stylebox_override("panel", pb)
	# The card hugs the clip's shape; spare room goes around it.
	preview_fit = AspectRatioContainer.new()
	preview_fit.ratio = (ReplayStage.SIZE.x + 24.0) / (ReplayStage.SIZE.y + 36.0)
	preview_fit.stretch_mode = AspectRatioContainer.STRETCH_FIT
	preview_fit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_fit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_fit.add_child(preview_box)
	body.add_child(preview_fit)
	var pv := Control.new()
	pv.custom_minimum_size = Vector2(200, 300)
	preview_box.add_child(pv)
	preview = TextureRect.new()
	preview.texture = vp.get_texture()
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	preview.offset_bottom = -12
	preview.mouse_filter = Control.MOUSE_FILTER_STOP
	preview.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT and tab == "video":
			_watch_again())
	pv.add_child(preview)
	badge = Label.new()
	badge.add_theme_font_size_override("font_size", 20)
	badge.add_theme_color_override("font_color", Color.WHITE)
	var bb := StyleBoxFlat.new()
	bb.bg_color = Color(0.13, 0.14, 0.2, 0.8)
	bb.set_corner_radius_all(14)
	bb.content_margin_left = 12
	bb.content_margin_right = 12
	bb.content_margin_top = 4
	bb.content_margin_bottom = 4
	badge.add_theme_stylebox_override("normal", bb)
	badge.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	badge.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	badge.position = Vector2(-8, 4)
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pv.add_child(badge)
	bar = Bar.new()
	bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	bar.offset_top = -6
	bar.ink = pal["ink"]
	pv.add_child(bar)

	side = VBoxContainer.new()
	side.add_theme_constant_override("separation", 14)
	body.add_child(side)

	# Video or picture.
	var seg := _segmented([["video", "video", tr("Video")], ["picture", "album", tr("Picture")]], tabs, _set_tab, 26)
	side.add_child(seg)
	# Whole level or the last moments.
	len_row = _segmented([["full", "clock", tr("Whole level")], ["last", "bolt", tr("Last %d s") % int(LAST_SECONDS)]], chips,
		func(k): _set_length(k == "last"), 22)
	side.add_child(len_row)

	share_btn = _btn("share", tr("Share"), _share, UiKit.CORAL, 32)
	share_btn.custom_minimum_size.y = 92
	side.add_child(share_btn)

	var mini := HBoxContainer.new()
	mini.add_theme_constant_override("separation", 10)
	side.add_child(mini)
	var save_btn := _btn("download", tr("Save"), _save, null, 22)
	var link_btn := _btn("link", tr("Copy link"), _copy_link, null, 22)
	watch_btn = _btn("replay", tr("Watch again"), _watch_again, null, 22)
	for b in [save_btn, link_btn, watch_btn]:
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size.y = 70
		mini.add_child(b)
	link_btn.visible = rep.can_link()

	if viewer:
		side.add_child(_btn("play", tr("Play this board"), _play_board, UiKit.GREEN))

	status = Label.new()
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.add_theme_font_size_override("font_size", 22)
	status.add_theme_color_override("font_color", Color(pal["ink"], 0.7))
	status.visible = false
	side.add_child(status)

	# Clip options: a row that opens a sheet on phones, the list itself when
	# there is room beside the preview.
	opts_row = Button.new()
	opts_row.flat = true
	opts_row.focus_mode = Control.FOCUS_NONE
	opts_row.custom_minimum_size.y = 56
	opts_row.pressed.connect(_open_sheet)
	var orow := HBoxContainer.new()
	orow.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	orow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	orow.add_theme_constant_override("separation", 10)
	orow.add_child(ReplayStage.Icon.new("gear", Color(pal["ink"], 0.75), 28))
	var ol := Label.new()
	ol.text = tr("Clip options")
	ol.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ol.add_theme_font_size_override("font_size", 24)
	ol.add_theme_color_override("font_color", Color(pal["ink"], 0.75))
	orow.add_child(ol)
	var chev := Label.new()
	chev.text = "‹" if _rtl() else "›"
	chev.add_theme_font_size_override("font_size", 30)
	chev.add_theme_color_override("font_color", Color(pal["ink"], 0.5))
	orow.add_child(chev)
	opts_row.add_child(orow)
	side.add_child(opts_row)

	inline_opts = _options_panel(false)
	side.add_child(inline_opts)

	Layout.changed.connect(_relayout)
	_relayout()
	_refresh()
	_restart_preview.call_deferred()


func _say(t: String) -> void:
	status.text = t
	status.visible = t != ""


func _rtl() -> bool:
	return TranslationServer.get_locale().begins_with("ar")


## Phones: preview on top, controls below. Wide screens: side by side, with
## the clip options open (there is room, so nothing needs a sheet).
func _relayout() -> void:
	if not is_inside_tree():
		return
	var wide: bool = Layout.wide
	body.vertical = not wide
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side.size_flags_stretch_ratio = 0.9 if wide else 1.0
	side.size_flags_vertical = Control.SIZE_SHRINK_CENTER if wide else Control.SIZE_FILL
	preview_fit.size_flags_stretch_ratio = 1.1
	var near_side := AspectRatioContainer.ALIGNMENT_BEGIN if _rtl() else AspectRatioContainer.ALIGNMENT_END
	preview_fit.alignment_horizontal = near_side if wide else AspectRatioContainer.ALIGNMENT_CENTER
	inline_opts.visible = wide and tab == "video"
	opts_row.visible = not wide and tab == "video"
	if wide and sheet:
		_close_sheet()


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
	var ic := ReplayStage.Icon.new(kind, fc, fs + 6)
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


func _set_text(b: Button, t: String) -> void:
	var l: Label = b.get_child(0).get_node_or_null("Text")
	if l:
		l.text = t


## Two choices side by side in a soft track; the chosen one is a raised card.
func _segmented(items: Array, store: Dictionary, cb: Callable, fs: int) -> Control:
	var ink: Color = main.pal["ink"]
	var track := PanelContainer.new()
	var tb := StyleBoxFlat.new()
	tb.bg_color = Color(ink, 0.08)
	tb.set_corner_radius_all(20)
	tb.set_content_margin_all(5)
	track.add_theme_stylebox_override("panel", tb)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 5)
	track.add_child(h)
	for it in items:
		var key: String = it[0]
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.custom_minimum_size.y = fs * 2.3
		b.pressed.connect(func(): Sfx.play("click", 1.0, -6.0, 0.06))
		b.pressed.connect(func(): cb.call(key))
		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		row.alignment = BoxContainer.ALIGNMENT_CENTER
		row.add_theme_constant_override("separation", 8)
		var ic := ReplayStage.Icon.new(it[1], ink, fs + 2)
		ic.name = "Icon"
		ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(ic)
		var l := Label.new()
		l.name = "Text"
		l.text = it[2]
		l.add_theme_font_size_override("font_size", fs)
		row.add_child(l)
		b.add_child(row)
		store[key] = b
		h.add_child(b)
	return track


func _seg_pick(store: Dictionary, key: String) -> void:
	var ink: Color = main.pal["ink"]
	for k in store:
		var b: Button = store[k]
		var on: bool = k == key
		for st in ["normal", "hover", "pressed", "disabled"]:
			var sb := StyleBoxFlat.new()
			sb.set_corner_radius_all(16)
			if on:
				sb.bg_color = main.pal["panel"]
				sb.shadow_color = Color(0, 0, 0, 0.12)
				sb.shadow_size = 3
				sb.shadow_offset = Vector2(0, 1)
			else:
				sb.bg_color = Color(ink, 0.05) if st == "hover" else Color(0, 0, 0, 0)
			b.add_theme_stylebox_override(st, sb)
		var row: Control = b.get_child(0)
		var l: Label = row.get_node("Text")
		l.add_theme_color_override("font_color", ink if on else Color(ink, 0.6))
		var ic: ReplayStage.Icon = row.get_node("Icon")
		ic.color = ink if on else Color(ink, 0.6)
		ic.queue_redraw()


func _option_list() -> Array:
	var out := [
		[ReplayStage.SHOW_TAPS, tr("Taps")],
		[ReplayStage.SHOW_MISTAKES, tr("Mistakes")],
		[ReplayStage.SHOW_TIMER, tr("Timer")],
		[ReplayStage.SHOW_HINTS, tr("Hints")],
		[ReplayStage.SOUND, tr("Sound")],
		[ReplayStage.SKIP_PAUSES, tr("Skip pauses")],
	]
	if rep.player != "":
		out.append([ReplayStage.SHOW_NAME, tr("My name and date") if not viewer else tr("Name and date")])
	return out


## The clip options as rows with switches. `in_sheet` adds a title + Done.
func _options_panel(in_sheet: bool) -> Control:
	var pal: Dictionary = main.pal
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = pal["panel"]
	if in_sheet:
		sb.corner_radius_top_left = 30
		sb.corner_radius_top_right = 30
		sb.content_margin_left = 30
		sb.content_margin_right = 30
		sb.content_margin_top = 16
		sb.content_margin_bottom = 30
		sb.shadow_color = Color(0, 0, 0, 0.25)
		sb.shadow_size = 18
	else:
		sb.set_corner_radius_all(20)
		sb.content_margin_left = 20
		sb.content_margin_right = 20
		sb.content_margin_top = 6
		sb.content_margin_bottom = 6
	panel.add_theme_stylebox_override("panel", sb)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	panel.add_child(v)
	if in_sheet:
		var grab := ColorRect.new()
		grab.color = Color(pal["ink"], 0.2)
		grab.custom_minimum_size = Vector2(64, 7)
		grab.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		v.add_child(grab)
		var gap := Control.new()
		gap.custom_minimum_size.y = 14
		v.add_child(gap)
		var t := Label.new()
		t.text = tr("Clip options")
		t.add_theme_font_size_override("font_size", 32)
		v.add_child(t)
	for o in _option_list():
		var bit: int = o[0]
		var row := Button.new()
		row.flat = true
		row.focus_mode = Control.FOCUS_NONE
		row.custom_minimum_size.y = 74 if in_sheet else 58
		row.pressed.connect(func(): Sfx.play("click", 1.0, -6.0, 0.06))
		row.pressed.connect(func(): _toggle(bit))
		var h := HBoxContainer.new()
		h.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var l := Label.new()
		l.text = o[1]
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.add_theme_font_size_override("font_size", 26 if in_sheet else 23)
		h.add_child(l)
		var sw := Switch.new()
		sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		sw.rtl = _rtl()
		h.add_child(sw)
		row.add_child(h)
		v.add_child(row)
		if not switches.has(bit):
			switches[bit] = []
		switches[bit].append(sw)
	if in_sheet:
		var gap2 := Control.new()
		gap2.custom_minimum_size.y = 16
		v.add_child(gap2)
		var done := _btn("check", tr("Done"), _close_sheet, UiKit.CORAL, 28)
		v.add_child(done)
	return panel


func _open_sheet() -> void:
	if sheet:
		return
	# The video is recorded from the screen, so stop recording while the
	# sheet covers the preview; it starts again on Done.
	_cancel_rec()
	sheet = Control.new()
	sheet.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(sheet)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.4)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.pressed:
			_close_sheet())
	sheet.add_child(dim)
	var holder := Control.new()
	holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sheet.add_child(holder)
	Layout.column(holder, main.COLUMN)
	var p := _options_panel(true)
	p.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	p.grow_vertical = Control.GROW_DIRECTION_BEGIN
	holder.add_child(p)
	_refresh()


func _close_sheet() -> void:
	if not sheet:
		return
	for bit in switches:
		switches[bit] = switches[bit].filter(func(sw): return is_instance_valid(sw) and not sheet.is_ancestor_of(sw))
	sheet.queue_free()
	sheet = null
	if tab == "video" and made == "":
		_restart_preview()


# ---------------------------------------------------------------- state

func _refresh() -> void:
	_seg_pick(tabs, tab)
	_seg_pick(chips, "last" if last_only else "full")
	len_row.visible = tab == "video" and rep.duration() > LAST_SECONDS + 2.0
	watch_btn.visible = tab == "video"
	inline_opts.visible = Layout.wide and tab == "video"
	opts_row.visible = not Layout.wide and tab == "video"
	for bit in switches:
		for sw in switches[bit]:
			if is_instance_valid(sw):
				sw.on = (opts & bit) != 0
				sw.queue_redraw()
	var label := tr("Share")
	if tab == "video" and made == "":
		if busy != "":
			label = tr("Video ready in %d s") % maxi(1, int(ceil(stage.clip_length() - stage.t)))
		elif not web_video_ok() and not gif_ok():
			label = tr("Share link")
	_set_text(share_btn, label)
	share_btn.modulate.a = 0.6 if (tab == "video" and busy != "") else 1.0
	_update_badge()


func _update_badge() -> void:
	if tab == "picture":
		badge.visible = false
		bar.visible = false
		return
	badge.visible = true
	bar.visible = true
	if made != "":
		badge.text = tr("Ready") + " ✓"
		bar.value = 1.0
		bar.done = true
	elif busy != "":
		var u := clampf(stage.t / maxf(stage.clip_length(), 0.1), 0.0, 1.0)
		badge.text = tr("Getting video ready… %d%%") % int(u * 100.0)
		bar.value = u
		bar.done = false
	elif _poll > 0.0:
		badge.text = tr("Finishing video…")
		bar.value = 1.0
		bar.done = false
	else:
		badge.visible = false
		bar.value = stage.t / maxf(stage.clip_length(), 0.1)
		bar.done = false
	bar.queue_redraw()


func _set_tab(k: String) -> void:
	if tab == k:
		return
	tab = k
	if tab == "picture":
		# The video is recorded from the screen: stop while the picture shows.
		if busy == "video":
			_cancel_rec()
		card_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		preview.texture = card_vp.get_texture()
		_render_png()
	else:
		card_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		preview.texture = vp.get_texture()
		if made == "" and busy == "":
			_restart_preview()
	_refresh()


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
		s["clip_name_v"] = 1
		Save.data["settings"] = s
		Save.save()
	if bit == ReplayStage.SHOW_NAME:
		card.show_name = opts & bit
		card.queue_redraw()
		if tab == "picture":
			_render_png()
	if sheet:
		# The sheet covers the preview: just remember; Done replays it.
		made = ""
		_refresh()
		return
	_changed()


func _changed() -> void:
	made = ""
	gif_bytes = PackedByteArray()
	_refresh()
	if tab == "video":
		_restart_preview()


func _range() -> Array:
	if viewer and rep.link_from >= 0.0 and not last_only:
		return [rep.link_from, rep.link_to]
	var end := rep.link_to if viewer and rep.link_to >= 0.0 else rep.duration()
	if last_only:
		return [maxf(0.0, end - LAST_SECONDS), end]
	return [0.0, -1.0]


func _watch_again() -> void:
	if tab != "video":
		return
	if busy != "":
		_cancel_rec()
	_restart_preview()


## Plays the clip from the start. While it plays the first time with these
## settings it is also recorded, so Share is one tap once it ends.
func _restart_preview() -> void:
	var r := _range()
	stage.prepare(rep, opts, r[0], r[1])
	stage.play()
	if tab == "video" and made == "" and busy == "" and sheet == null:
		_start_rec()
	_refresh()


# ---------------------------------------------------------------- recording

func _start_rec() -> void:
	_rec_gen += 1
	var gen := _rec_gen
	if web_video_ok():
		busy = "video"
		# Let the first replay frame draw before the recorder starts.
		await get_tree().process_frame
		await get_tree().process_frame
		if gen != _rec_gen or busy != "video" or not is_inside_tree():
			return
		var rect := _shown_rect()
		var gw: float = DisplayServer.window_get_size().x
		var call := "window.abRec.start(%f, %f, %f, %f, %f, %d, %d, %s)" % [
			rect.position.x, rect.position.y, rect.size.x, rect.size.y, gw,
			int(ReplayStage.SIZE.x), int(ReplayStage.SIZE.y), "true" if (opts & ReplayStage.SOUND) else "false"]
		JavaScriptBridge.eval(call, true)
	elif gif_ok():
		busy = "gif"
		_gif = ClassDB.instantiate("GifWriter")
		_gif.call("begin", GIF_SIZE.x, GIF_SIZE.y)
		_gif_t = 1.0 / GIF_FPS


## Where the clip is drawn inside the preview, in window pixels.
func _shown_rect() -> Rect2:
	var ps := preview.size
	var k := minf(ps.x / ReplayStage.SIZE.x, ps.y / ReplayStage.SIZE.y)
	var sz := ReplayStage.SIZE * k
	var local := Rect2((ps - sz) / 2, sz)
	var xf: Transform2D = get_viewport().get_final_transform() * preview.get_global_transform_with_canvas()
	return xf * local


func _cancel_rec() -> void:
	_rec_gen += 1
	if busy == "video":
		JavaScriptBridge.eval("window.abRec.stop()", true)
	_gif = null
	busy = ""
	_poll = 0.0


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
	if busy != "" or tab == "video":
		_refresh_light()
	if busy == "" and made == "" and _poll > 0.0:
		_poll -= delta
		if _poll <= 0.0:
			_check_video()


## Per-frame: the badge, the bar and the "ready in" count only.
func _refresh_light() -> void:
	_update_badge()
	if tab == "video" and busy != "" and made == "":
		_set_text(share_btn, tr("Video ready in %d s") % maxi(1, int(ceil(stage.clip_length() - stage.t))))


func _on_finished() -> void:
	if busy == "video":
		var gen := _rec_gen
		await get_tree().create_timer(0.3).timeout
		if gen != _rec_gen or busy != "video":
			return
		JavaScriptBridge.eval("window.abRec.stop()", true)
		busy = ""
		_poll = 0.3
		_refresh()
	elif busy == "gif" and _gif:
		gif_bytes = _gif.call("finish")
		_gif = null
		busy = ""
		if not gif_bytes.is_empty():
			made = "gif"
			gif_path = ""
			Analytics.track("clip_made", {"kind": "gif", "last": last_only})
		else:
			_say(tr("Couldn't make the GIF."))
		_refresh()


func _check_video() -> void:
	if str(JavaScriptBridge.eval("window.abRec.state", true)) != "done":
		_poll = 0.3
		return
	var kb := int(JavaScriptBridge.eval("window.abRec.size()", true)) / 1024
	if kb <= 0:
		_say(tr("This browser couldn't record. Try the replay link instead."))
		_refresh()
		return
	made = "video"
	Analytics.track("clip_made", {"kind": "video", "last": last_only})
	_refresh()


# ---------------------------------------------------------------- sharing

func _share() -> void:
	if tab == "picture":
		_share_png()
		return
	match made:
		"video":
			_share_video()
		"gif":
			if gif_path == "" and not _save_gif():
				return
			var p := ProjectSettings.globalize_path(gif_path)
			if OS.shell_open(p) != OK:
				main._toast(tr("Find it in your Pictures"))
			Analytics.track("clip_shared", {"kind": "gif"})
		_:
			if busy != "" or _poll > 0.0:
				main._toast(tr("Your video is almost ready"))
			elif not web_video_ok() and not gif_ok():
				_copy_link()
			else:
				_restart_preview()


func _save() -> void:
	if tab == "picture":
		if png.is_empty():
			main._toast(tr("The picture is still being drawn"))
			return
		if OS.has_feature("web"):
			JavaScriptBridge.eval("window.abPng.download()", true)
			main._toast(tr("Picture saved to downloads"))
		else:
			var path := _save_file(png, "png")
			main._toast(tr("Picture saved to %s") % _where(path) if path != "" else tr("Couldn't save the picture."))
		return
	match made:
		"video":
			JavaScriptBridge.eval("window.abRec.download(%s)" % JSON.stringify(_file_name()), true)
			main._toast(tr("Video saved to downloads"))
		"gif":
			if gif_path == "":
				_save_gif()
			else:
				main._toast(tr("GIF saved to %s") % _where(gif_path))
		_:
			main._toast(tr("Your video is almost ready"))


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


func _picture_text() -> String:
	var t := (tr("I cleared %s in Arrow Bloom. Can you beat my time?") if card.cleared() else tr("I played %s in Arrow Bloom. Can you clear it?")) % rep.title
	return t + " " + (_link() if rep.can_link() else main.SHARE_URL)


func _share_video() -> void:
	# The share sheet (or a download where sharing files isn't supported).
	JavaScriptBridge.eval("window.abRec.share(%s, %s)" % [JSON.stringify(_file_name()), JSON.stringify(_share_text())], true)
	Analytics.track("clip_shared", {"kind": "video"})


func _render_png() -> void:
	if DisplayServer.get_name() == "headless":
		return
	png = PackedByteArray()
	card.queue_redraw()
	var img: Image = null
	for attempt in 3:
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
		if not is_inside_tree():
			return
		img = card_vp.get_texture().get_image()
		if img and not img.is_empty():
			break
	if img == null or img.is_empty():
		return
	png = img.save_png_to_buffer()
	if OS.has_feature("web"):
		JavaScriptBridge.eval(PNG_JS, true)
		JavaScriptBridge.eval("window.abPng.set(%s, %s, %s)" % [JSON.stringify(Marshalls.raw_to_base64(png)),
			JSON.stringify(_file_name() + ".png"), JSON.stringify(_picture_text())], true)


func _share_png() -> void:
	if png.is_empty():
		main._toast(tr("The picture is still being drawn"))
		return
	Analytics.track("clip_shared", {"kind": "picture"})
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.abPng.share()", true)
		return
	DisplayServer.clipboard_set(_picture_text())
	var path := _save_file(png, "png")
	if path == "" or OS.shell_open(ProjectSettings.globalize_path(path)) != OK:
		main._toast(tr("Picture saved. Share text copied"))


## Pictures/Arrow Bloom (or the game's own folder). Returns the path or "".
func _save_file(bytes: PackedByteArray, ext: String) -> String:
	var name := "%s-%d.%s" % [_file_name(), int(Time.get_unix_time_from_system()), ext]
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
			return d.path_join(name)
	return ""


func _where(path: String) -> String:
	return tr("the game's folder") if path.begins_with("user://") else tr("Pictures › Arrow Bloom")


func _save_gif() -> bool:
	if gif_bytes.is_empty():
		_say(tr("Couldn't make the GIF."))
		return false
	gif_path = _save_file(gif_bytes, "gif")
	if gif_path == "":
		_say(tr("Couldn't save the GIF."))
		return false
	main._toast(tr("GIF saved to %s") % _where(gif_path))
	return true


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
	_cancel_rec()
	stage.stop()
	queue_free()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST and is_inside_tree():
		if sheet:
			_close_sheet()
		else:
			close()


## An on/off switch (drawn; follows the reading direction).
class Switch extends Control:
	var on := true
	var rtl := false

	func _init() -> void:
		custom_minimum_size = Vector2(68, 40)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var h := size.y
		var box := StyleBoxFlat.new()
		box.bg_color = UiKit.GREEN if on else Color(0.6, 0.6, 0.65, 0.45)
		box.set_corner_radius_all(int(h / 2))
		draw_style_box(box, Rect2(Vector2.ZERO, size))
		var right := on != rtl
		var cx := size.x - h / 2 if right else h / 2
		draw_circle(Vector2(cx, h / 2), h / 2 - 4, Color.WHITE)


## The thin progress line under the preview (orange while recording, green
## once the video is ready).
class Bar extends Control:
	var value := 0.0
	var done := false
	var ink := Color.BLACK

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var box := StyleBoxFlat.new()
		box.set_corner_radius_all(3)
		box.bg_color = Color(ink, 0.08)
		draw_style_box(box, Rect2(Vector2.ZERO, size))
		var w := size.x * clampf(value, 0.0, 1.0)
		if w > 1.0:
			box.bg_color = UiKit.GREEN if done else UiKit.CORAL
			draw_style_box(box, Rect2(Vector2.ZERO, Vector2(w, size.y)))
