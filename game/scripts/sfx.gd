extends Node
## Sound, music and haptics, all synthesized at start-up, so the game ships
## no audio assets and stays fully FOSS.
##
## Design rules (see the feel research report):
## - Every escape plays a note one step higher on a major pentatonic scale, so
##   a run of good taps climbs like a melody. Pentatonic notes never clash.
## - Feedback is graded by success: longer arrows and chains sound and feel
##   bigger. Mistakes get a soft, short, low sound, never a harsh buzzer.
## - Small random pitch drift stops repeated sounds from feeling mechanical.
## - Music is a calm generative pad with sparse bell notes, quiet under the
##   effects, and dips while a win plays.

const RATE := 22050
## Major pentatonic steps in semitones, two octaves. Long combos stay on the
## top note rather than climbing into shrill territory.
const LADDER := [0, 2, 4, 7, 9, 12, 14, 16, 19, 21, 24]
## Music player level. The rendered loop is normalised to MUSIC_PEAK first,
## so the music sits about 8 to 10 dB under the effects: clearly audible on a
## phone speaker, never covering the taps. (Before v0.9.1 the loop peaked near
## -35 dBFS, about 30 dB under the effects, which on a phone sounded like no
## music at all.)
const MUSIC_DB := -6.0
const MUSIC_PEAK := 0.7
## Milliseconds of music rendering per frame. Rendering is spread over frames
## by time, not by sample count, so slow devices (web on a phone) keep their
## frame rate and fast ones finish sooner.
const RENDER_BUDGET_MS := 4.0

var _streams := {}
var _players: Array[AudioStreamPlayer] = []
var _music: AudioStreamPlayer       # the player that is (or will be) audible
var _music_old: AudioStreamPlayer   # the other one, fading out on a switch
var _music_job := {}        # in-progress music render, spread over frames
var _music_cache := {}      # mood index -> AudioStreamWAV
var _music_queue: Array = []  # moods waiting to render
var mood := 0               # the mood that should be playing
var _vol_tw: Tween          # the one tween allowed to move the music level

var hush := false       # a replay is skipping ahead or plays muted
var replaying := false  # a replay is playing: no vibration
var enabled := true:
	set(v):
		enabled = v
		_store("sound", v)
var music_on := true:
	set(v):
		music_on = v
		_store("music", v)
		_apply_music()
var haptics := true:
	set(v):
		haptics = v
		_store("haptics", v)
## Volume sliders, 0..1, applied to the Music and Sfx audio buses (0 = silent).
var music_volume := 0.8:
	set(v):
		music_volume = clampf(v, 0.0, 1.0)
		_store("music_volume", music_volume)
		_apply_volumes()
var sound_volume := 1.0:
	set(v):
		sound_volume = clampf(v, 0.0, 1.0)
		_store("sound_volume", sound_volume)
		_apply_volumes()
## One-tap mute for everything (the speaker icon). Off by default.
var muted := false:
	set(v):
		muted = v
		_store("muted", v)
		AudioServer.set_bus_mute(0, v)
var reduced_motion := false:
	set(v):
		reduced_motion = v
		_store("reduced_motion", v)
## Overall level (the Master bus), 0..1. Audio settings page.
var master_volume := 1.0:
	set(v):
		master_volume = clampf(v, 0.0, 1.0)
		_store("master_volume", master_volume)
		_apply_volumes()
## Vibration strength, 0..1. 0.5 is the designed feel; higher is stronger.
var haptic_strength := 0.5:
	set(v):
		haptic_strength = clampf(v, 0.0, 1.0)
		_store("haptic_strength", haptic_strength)
## Fixed music mood picked in Audio settings, or -1 for the album's own mood.
var music_pick := -1:
	set(v):
		music_pick = clampi(v, -1, MOODS.size() - 1)
		_store("music_pick", music_pick)
		if is_node_ready():
			set_mood(_asked_mood)
var _asked_mood := 0        # the mood the game asked for (before music_pick)
## False on the web until the player's first tap: browsers keep audio off
## until then, and sounds started before it would all burst out at once.
var unlocked := not OS.has_feature("web")


func _ready() -> void:
	var s: Dictionary = Save.data.get("settings", {})
	enabled = bool(s.get("sound", true))
	music_on = bool(s.get("music", true))
	haptics = bool(s.get("haptics", true))
	reduced_motion = bool(s.get("reduced_motion", false))
	for b in ["Music", "Sfx"]:
		if AudioServer.get_bus_index(b) < 0:
			# Grow the bus count instead of add_bus(): on the web (sample
			# playback) Godot 4.7's add_bus() puts the new JS bus in front of
			# Master, so nothing reaches the speakers. set_bus_count appends
			# buses in order and keeps the web and engine bus lists in step.
			AudioServer.bus_count = AudioServer.bus_count + 1
			var i := AudioServer.bus_count - 1
			AudioServer.set_bus_name(i, b)
			AudioServer.set_bus_send(i, "Master")
	# Sound starts on. A volume saved at 0 by mistake comes back audible.
	music_volume = float(s.get("music_volume", 0.8))
	sound_volume = float(s.get("sound_volume", 1.0))
	if music_volume <= 0.01 and sound_volume <= 0.01:
		music_volume = 0.8
		sound_volume = 1.0
	muted = bool(s.get("muted", false))
	master_volume = float(s.get("master_volume", 1.0))
	if master_volume <= 0.01:
		master_volume = 1.0
	haptic_strength = float(s.get("haptic_strength", 0.5))
	music_pick = int(s.get("music_pick", -1))

	# Wooden marimba-like pluck: the escape note. Pitched per ladder step.
	_streams["pop"] = _bell(523.25, 0.32, 0.42, [1.0, 0.0, 0.0, 0.42, 0.0, 0.0, 0.0, 0.0, 0.0, 0.12], 9.0)
	# Soft air rush under longer escapes.
	_streams["whoosh"] = _noise(0.28, 0.22, 2400.0, 600.0)
	# Blocked: a short muted wood knock, low and quiet (not a buzzer).
	_streams["thud"] = _knock(150.0, 0.16, 0.5)
	# Locked arrow: a small metallic tick.
	_streams["tick"] = _bell(1760.0, 0.08, 0.18, [1.0, 0.0, 0.3], 40.0)
	# Coins: two bright bell notes.
	_streams["coin"] = _seq([[1567.98, 0.06], [2093.0, 0.16]], 0.22, [1.0, 0.5, 0.2], 14.0)
	# Chain: a rising glide with a sparkle on top.
	_streams["chain"] = _glide(392.0, 1568.0, 0.3, 0.32)
	# Win: an arpeggio up a major chord that rings out.
	_streams["win"] = _seq([[523.25, 0.09], [659.25, 0.09], [783.99, 0.09], [1046.5, 0.6]], 0.26, [1.0, 0.45, 0.2, 0.1], 4.5)
	# Lose: two gentle falling notes.
	_streams["lose"] = _seq([[392.0, 0.18], [329.63, 0.45]], 0.24, [1.0, 0.3], 5.0)
	# Star on the result panel. Pitched up per star.
	_streams["star"] = _bell(1046.5, 0.5, 0.26, [1.0, 0.6, 0.25, 0.1], 6.0)
	# Picture bloom: a quick shimmer of high pentatonic notes.
	_streams["bloom"] = _seq([[1046.5, 0.05], [1174.66, 0.05], [1318.51, 0.05], [1567.98, 0.05], [1760.0, 0.05], [2093.0, 0.5]], 0.16, [1.0, 0.3], 6.0)
	# Splash sting: a bright rising arpeggio that rings into a held chord.
	_streams["sting"] = _seq([[261.63, 0.07], [392.0, 0.07], [523.25, 0.07], [659.25, 0.07], [783.99, 0.07], [1046.5, 1.2]], 0.26, [1.0, 0.55, 0.3, 0.12], 2.6)
	# Key opens a lock: tick plus a chime.
	_streams["unlock"] = _seq([[1318.51, 0.05], [1975.53, 0.3]], 0.22, [1.0, 0.4], 9.0)
	# UI tap.
	_streams["click"] = _knock(900.0, 0.035, 0.18)
	# Heart lost: a soft low pluck.
	_streams["heart"] = _bell(220.0, 0.3, 0.32, [1.0, 0.25], 10.0)
	# A limiter on the master bus keeps stacked sounds (Magnet, chains) clean.
	var lim := AudioEffectHardLimiter.new()
	lim.ceiling_db = -1.0
	AudioServer.add_bus_effect(0, lim)
	for i in 10:
		var p := AudioStreamPlayer.new()
		p.bus = "Sfx"
		add_child(p)
		_players.append(p)
	_music = AudioStreamPlayer.new()
	_music.volume_db = MUSIC_DB
	_music.bus = "Music"
	add_child(_music)
	_music_old = AudioStreamPlayer.new()
	_music_old.bus = "Music"
	add_child(_music_old)
	if not OS.get_cmdline_user_args().has("--smoke"):
		set_mood(0)


## Web: the first tap anywhere (PLAY included) turns sound on. The browser
## resumes audio on that same tap; the music then fades in gently.
func _input(ev: InputEvent) -> void:
	if unlocked:
		set_process_input(false)
		return
	if (ev is InputEventMouseButton or ev is InputEventScreenTouch or ev is InputEventKey) and ev.pressed:
		unlocked = true
		set_process_input(false)
		if OS.has_feature("web"):
			JavaScriptBridge.eval("(function(){var c=window.__abAudioCtx;if(c&&c.state!=='running'){c.resume();}})()", true)
		if _music and _music.playing:
			_music.volume_db = -40.0
			_music_tween().tween_property(_music, "volume_db", MUSIC_DB, 2.5)


func _store(key: String, v) -> void:
	if not is_node_ready() and not Save.data.has("settings"):
		return
	var s: Dictionary = Save.data.get("settings", {})
	if s.get(key) == v:
		return
	s[key] = v
	Save.data["settings"] = s
	Save.save()


## Play a sound. pitch is a ratio (1.0 = as made), vol in dB.
func play(name: String, pitch := 1.0, vol := 0.0, drift := 0.02) -> void:
	if not enabled or hush or not _streams.has(name) or not unlocked:
		return
	var p := _free_player()
	p.stream = _streams[name]
	p.pitch_scale = pitch * (1.0 + randf_range(-drift, drift))
	p.volume_db = vol
	p.play()


## The escape note: climbs the pentatonic ladder with each combo step.
## Bigger arrows ring a little louder and add an air rush.
func escape(step: int, cells: int, chain := false) -> void:
	var semis: int = LADDER[clampi(step, 0, LADDER.size() - 1)]
	var weight := clampf(float(cells) / 8.0, 0.0, 1.0)
	play("pop", pow(2.0, semis / 12.0), lerpf(-4.0, 1.0, weight), 0.0)
	if cells >= 4 or chain:
		play("whoosh", lerpf(1.2, 0.8, weight), lerpf(-12.0, -5.0, weight), 0.08)
	if chain:
		play("chain", 1.0, -2.0)


func step_pitch(step: int) -> float:
	return pow(2.0, LADDER[clampi(step, 0, LADDER.size() - 1)] / 12.0)


func _free_player() -> AudioStreamPlayer:
	for p in _players:
		if not p.playing:
			return p
	# All busy: steal the one that has played longest.
	var best := _players[0]
	for p in _players:
		if p.get_playback_position() > best.get_playback_position():
			best = p
	return best


# ---------------------------------------------------------------- haptics

## Light, graded vibration. strength 0..1. Positive moments get rounder, longer
## pulses than mistakes, so the hand learns "good" as the stronger feeling.
func buzz(ms: int, strength := 0.5) -> void:
	if not haptics or replaying:
		return
	if haptic_strength <= 0.01:
		return
	var k := haptic_strength / 0.5
	Input.vibrate_handheld(int(ms * clampf(k, 0.6, 1.6)), clampf(strength * k, 0.05, 1.0))


## A short celebratory pattern: three pulses that grow.
func buzz_win() -> void:
	if not haptics or replaying:
		return
	buzz(18, 0.35)
	get_tree().create_timer(0.11).timeout.connect(func(): buzz(24, 0.55))
	get_tree().create_timer(0.24).timeout.connect(func(): buzz(45, 0.85))


# ---------------------------------------------------------------- music

## Duck the music under a big moment, then bring it back.
func duck(seconds := 2.2) -> void:
	if not _music.playing:
		return
	var tw := _music_tween()
	tw.tween_property(_music, "volume_db", MUSIC_DB - 12.0, 0.15)
	tw.tween_interval(seconds)
	tw.tween_property(_music, "volume_db", MUSIC_DB, 1.2)


## Starts the single music-level tween, stopping any earlier one (a duck, a
## fade-in or a cross-fade), so two tweens never fight over the level and
## leave the music stuck quiet.
func _music_tween() -> Tween:
	if _vol_tw and _vol_tw.is_valid():
		_vol_tw.kill()
		if _music_old.playing:
			_music_old.stop()   # a cross-fade was cut short
	_vol_tw = create_tween()
	return _vol_tw


func _apply_volumes() -> void:
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(0.0001, master_volume)))
	for pair in [["Music", music_volume], ["Sfx", sound_volume]]:
		var i := AudioServer.get_bus_index(pair[0])
		if i >= 0:
			AudioServer.set_bus_volume_db(i, linear_to_db(maxf(0.0001, pair[1])))
			AudioServer.set_bus_mute(i, pair[1] <= 0.01)


func _apply_music() -> void:
	if _music == null:
		return
	if music_on and _music.stream and not _music.playing:
		_music.volume_db = -40.0
		_music.play()
		_music_tween().tween_property(_music, "volume_db", MUSIC_DB, 2.5)
	elif not music_on:
		_music.stop()
		_music_old.stop()


## Each album has a musical mood. The first time a mood is needed it renders
## in the background while the current one keeps playing, then they
## cross-fade.
## MIDI notes; chords low to high. secs must equal 8 x chord length.
const MOODS := [
	{"name": "Bright", "secs": 32.0, "seed": 7, "gap": [1.4, 3.4], "echo": 0.0, "shine": 0.18,
		"chords": [[48, 55, 59, 64], [45, 52, 55, 60], [41, 48, 52, 57], [43, 50, 52, 59],
			[40, 47, 50, 55], [45, 52, 55, 60], [38, 45, 48, 53], [43, 50, 53, 55]],
		"bells": [72, 74, 76, 79, 81, 84, 86, 88]},
	{"name": "Night", "secs": 40.0, "seed": 11, "gap": [2.6, 5.0], "echo": 0.35, "shine": 0.08,
		"chords": [[45, 52, 55, 60], [41, 48, 52, 57], [48, 55, 59, 64], [43, 50, 52, 59],
			[45, 52, 55, 60], [38, 45, 48, 53], [41, 48, 52, 57], [40, 47, 50, 55]],
		"bells": [69, 72, 74, 76, 79, 81, 84]},
	{"name": "Water", "secs": 32.0, "seed": 23, "gap": [0.8, 2.2], "echo": 0.45, "shine": 0.14,
		"chords": [[48, 55, 59, 64], [48, 54, 57, 62], [48, 55, 59, 64], [48, 54, 57, 62],
			[45, 52, 55, 60], [47, 54, 57, 62], [48, 55, 59, 64], [50, 54, 57, 62]],
		"bells": [74, 76, 78, 81, 83, 86, 88]},
	{"name": "Snow", "secs": 40.0, "seed": 31, "gap": [1.8, 4.0], "echo": 0.3, "shine": 0.1,
		"chords": [[38, 45, 48, 53], [43, 50, 52, 57], [38, 45, 48, 53], [43, 50, 52, 59],
			[41, 48, 52, 57], [40, 47, 50, 55], [38, 45, 48, 53], [48, 55, 59, 64]],
		"bells": [74, 76, 77, 79, 81, 84, 86]},
	{"name": "Warm", "secs": 32.0, "seed": 43, "gap": [1.2, 3.0], "echo": 0.0, "shine": 0.24,
		"chords": [[41, 48, 52, 57], [48, 55, 59, 64], [38, 45, 48, 53], [45, 52, 55, 60],
			[46, 53, 57, 62], [41, 48, 52, 57], [43, 50, 53, 55], [48, 52, 55, 60]],
		"bells": [72, 74, 77, 79, 81, 84, 86]},
]
## Slide booster mood: a dreamy, floaty loop that plays only while slide mode
## is on. Kept out of MOODS so modes that pick "seed % MOODS.size()" never land
## on it.
const SLIDE_MOOD := 5
const GLIDE := {"name": "Glide", "secs": 24.0, "seed": 59, "gap": [0.45, 1.1], "echo": 0.55, "shine": 0.3,
	"chords": [[50, 57, 62, 64], [48, 55, 60, 62], [46, 53, 58, 60], [48, 55, 60, 65],
		[50, 57, 62, 64], [53, 60, 65, 67], [46, 53, 58, 60], [48, 55, 60, 62]],
	"bells": [74, 76, 79, 81, 83, 86, 88, 91]}


func _mood_def(m: int) -> Dictionary:
	return GLIDE if m == SLIDE_MOOD else MOODS[m]


## Album index (LevelSource.ALBUMS order) -> mood.
const ALBUM_MOODS := [0, 4, 2, 4, 0, 1, 4, 3, 2, 4, 3, 2, 1, 4, 0]


func mood_for_album(album: int) -> int:
	return ALBUM_MOODS[album % ALBUM_MOODS.size()]


func set_mood(m: int, fade := 2.0) -> void:
	if m == SLIDE_MOOD:
		# Slide mode plays its own mood even over a picked mood, and leaves
		# _asked_mood alone so end_slide_mood() returns to the level's music.
		m = SLIDE_MOOD
	else:
		_asked_mood = clampi(m, 0, MOODS.size() - 1)
		m = music_pick if music_pick >= 0 else _asked_mood
		m = clampi(m, 0, MOODS.size() - 1)
	mood = m
	if _music_cache.has(m):
		_switch_to(_music_cache[m], fade)
		return
	if _music_job.get("mood", -1) == m or m in _music_queue:
		return
	_music_queue.push_front(m)
	if _music_job.is_empty():
		_start_music_render(_music_queue.pop_front())


## Back to the level's music (or the picked mood) after slide mode.
func end_slide_mood(fade := 0.8) -> void:
	set_mood(_asked_mood, fade)


func _switch_to(stream: AudioStreamWAV, fade := 2.0) -> void:
	if _music.stream == stream:
		_apply_music()
		return
	if _music.stream == null or not _music.playing:
		_music.stream = stream
		_apply_music()
		return
	# Cross-fade: the current player becomes the old one and fades out.
	var tmp := _music_old
	_music_old = _music
	_music = tmp
	_music.stream = stream
	if not music_on:
		return
	_music.volume_db = -40.0
	_music.play()
	var old := _music_old
	var tw := _music_tween().set_parallel(true)
	tw.tween_property(_music, "volume_db", MUSIC_DB, fade)
	tw.tween_property(old, "volume_db", -40.0, fade)
	tw.chain().tween_callback(old.stop)


## One mood's loop: eight soft seventh chords with slow swells, plus sparse
## pentatonic bell notes (with an optional echo). Rendered a slice per frame
## (pad, then bells, then packing to 16-bit) so play stays smooth.
func _start_music_render(m: int) -> void:
	var md: Dictionary = _mood_def(m)
	var secs: float = md["secs"]
	var n := int(RATE * secs)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var chords: Array = md["chords"]
	var freqs := []
	for c in chords:
		var fs := PackedFloat32Array()
		for note in c:
			# Round so every partial fits a whole number of cycles in the
			# loop: the wrap point is then seamless.
			var f := roundf(440.0 * pow(2.0, (note - 69) / 12.0) * secs) / secs
			fs.append(TAU * f)
		freqs.append(fs)
	var rng := RandomNumberGenerator.new()
	rng.seed = md["seed"]
	var bells := []
	var pent: Array = md["bells"]
	var gap: Array = md["gap"]
	var echo: float = md["echo"]
	var t := 0.5
	while t < secs - 1.0:
		var w := TAU * 440.0 * pow(2.0, (pent[rng.randi() % pent.size()] - 69) / 12.0)
		var v := rng.randf_range(0.05, 0.1)
		bells.append([int(t * RATE), w, v])
		if echo > 0.0:
			bells.append([int((t + 0.36) * RATE), w, v * echo])
		t += rng.randf_range(gap[0], gap[1])
	_music_job = {"mood": m, "phase": 0, "buf": buf, "n": n, "i": 0, "freqs": freqs, "bells": bells,
		"bi": 0, "chord_len": secs / chords.size(), "shine": md["shine"], "bytes": PackedByteArray()}
	set_process(true)


func _process(_delta: float) -> void:
	if _music_job.is_empty():
		set_process(false)
		return
	var until := Time.get_ticks_usec() + int(RENDER_BUDGET_MS * 1000.0)
	while not _music_job.is_empty() and Time.get_ticks_usec() < until:
		_render_step()


## Renders music for the job until finished, without spreading over frames
## (tests and tools).
func render_now() -> void:
	while not _music_job.is_empty():
		_render_step()


## One small slice of the current music render (a few milliseconds at most).
func _render_step() -> void:
	var j := _music_job
	var buf: PackedFloat32Array = j["buf"]
	var n: int = j["n"]
	const SLICE := 1024
	match int(j["phase"]):
		0:
			var start: int = j["i"]
			var end := mini(n, start + SLICE)
			var clen: float = j["chord_len"]
			var freqs: Array = j["freqs"]
			var nc := freqs.size()
			var shine: float = j["shine"]
			for i in range(start, end):
				var t := float(i) / RATE
				var ci := int(t / clen)
				var local := fmod(t, clen) / clen
				# Each chord swells over 1.5 chord lengths, so neighbours
				# cross-fade and the pad never drops out or clicks.
				var s := _pad(freqs[ci % nc], (local + 0.25) / 1.5, t, shine)
				if local < 0.25:
					s += _pad(freqs[(ci - 1 + nc) % nc], (local + 1.25) / 1.5, t, shine)
				elif local > 0.75:
					s += _pad(freqs[(ci + 1) % nc], (local - 0.75) / 1.5, t, shine)
				buf[i] = s
			j["i"] = end
			if end >= n:
				j["phase"] = 1
				j["i"] = 0
		1:
			var bells: Array = j["bells"]
			if int(j["bi"]) >= bells.size():
				j["phase"] = 2
				j["i"] = 0
				j["peak"] = 0.0001
				return
			var b: Array = bells[j["bi"]]
			var blen := int(1.6 * RATE)
			var k0: int = j["i"]
			var k1 := mini(blen, k0 + SLICE * 2)
			var w: float = b[1]
			for k in range(k0, k1):
				var tt := float(k) / RATE
				var e: float = minf(1.0, tt / 0.004) * exp(-tt * 2.6) * b[2]
				buf[(b[0] + k) % n] += (sin(w * tt) + 0.3 * sin(w * 3.0 * tt) * exp(-tt * 6.0)) * e
			j["i"] = k1
			if k1 >= blen:
				j["bi"] = int(j["bi"]) + 1
				j["i"] = 0
		2:
			# Normalise: find the loudest sample, then pack with that gain.
			var start: int = j["i"]
			var end := mini(n, start + SLICE * 8)
			var peak: float = j["peak"]
			for i in range(start, end):
				peak = maxf(peak, absf(buf[i]))
			j["peak"] = peak
			j["i"] = end
			if end >= n:
				j["gain"] = MUSIC_PEAK / peak
				j["phase"] = 3
				j["i"] = 0
				var bytes: PackedByteArray = j["bytes"]
				bytes.resize(n * 2)
		3:
			var bytes: PackedByteArray = j["bytes"]
			var gain: float = j["gain"]
			var start: int = j["i"]
			var end := mini(n, start + SLICE * 8)
			for i in range(start, end):
				bytes.encode_s16(i * 2, int(clampf(buf[i] * gain, -1.0, 1.0) * 32767.0))
			j["i"] = end
			if end >= n:
				var wav := AudioStreamWAV.new()
				wav.format = AudioStreamWAV.FORMAT_16_BITS
				wav.mix_rate = RATE
				wav.data = bytes
				wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
				wav.loop_begin = 0
				wav.loop_end = n
				var m: int = j["mood"]
				_music_cache[m] = wav
				_music_job = {}
				if m == mood:
					_switch_to(wav)
				if not _music_queue.is_empty():
					_start_music_render(_music_queue.pop_front())
				elif _music_cache.size() < SLIDE_MOOD + 1:
					# Idle: render the other moods ahead of time, so starting
					# a level in another album (or Slide) switches music at once.
					for k in SLIDE_MOOD + 1:
						if not _music_cache.has(k):
							_start_music_render(k)
							break


func _pad(w: PackedFloat32Array, u: float, t: float, shine: float) -> float:
	var env := sin(PI * u)
	env *= env * 0.05
	var s := 0.0
	for k in 4:
		s += sin(w[k] * t) + shine * sin(w[k] * 2.0 * t)
	return s * env


# ---------------------------------------------------------------- synthesis

func _wav(buf: PackedFloat32Array) -> AudioStreamWAV:
	var bytes := PackedByteArray()
	bytes.resize(buf.size() * 2)
	for i in buf.size():
		bytes.encode_s16(i * 2, int(clampf(buf[i], -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = bytes
	return w


## Additive bell/marimba: partials[k] is the level of harmonic k+1. Higher
## partials die faster, which is what makes it sound struck, not beeped.
func _bell(f: float, length: float, volume: float, partials: Array, decay: float) -> AudioStreamWAV:
	var n := int(RATE * length)
	var buf := PackedFloat32Array()
	buf.resize(n)
	_add_bell(buf, 0, f, volume, partials, decay)
	return _wav(buf)


func _add_bell(buf: PackedFloat32Array, start: int, f: float, volume: float, partials: Array, decay: float) -> void:
	var n := buf.size()
	for i in range(start, n):
		var t := float(i - start) / RATE
		var s := 0.0
		for k in partials.size():
			var a: float = partials[k]
			if a == 0.0:
				continue
			s += a * sin(TAU * f * (k + 1) * t) * exp(-t * decay * (1.0 + k * 0.6))
		var attack := minf(1.0, t / 0.003)
		var tail := minf(1.0, float(n - i) / (RATE * 0.01))
		buf[i] += s * volume * attack * tail


## Notes one after another: steps = [[hz, seconds], ...]. Each note rings on
## under the next one, like a struck instrument.
func _seq(steps: Array, volume: float, partials: Array, decay: float) -> AudioStreamWAV:
	var total := 0.0
	for st in steps:
		total += st[1]
	var n := int(RATE * (total + 0.05))
	var buf := PackedFloat32Array()
	buf.resize(n)
	var at := 0.0
	for st in steps:
		_add_bell(buf, int(at * RATE), st[0], volume, partials, decay)
		at += st[1]
	return _wav(buf)


## A low knock: a sine that drops in pitch fast, with a click of noise.
func _knock(f: float, length: float, volume: float) -> AudioStreamWAV:
	var n := int(RATE * length)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var phase := 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for i in n:
		var t := float(i) / RATE
		var ff := f * (1.0 + 0.8 * exp(-t * 60.0))
		phase += TAU * ff / RATE
		var env := minf(1.0, t / 0.002) * exp(-t * 28.0)
		var click := rng.randf_range(-1.0, 1.0) * exp(-t * 400.0) * 0.3
		buf[i] = (sin(phase) * env + click) * volume
	return _wav(buf)


## Filtered noise whose brightness sweeps from f0 to f1: an air rush.
func _noise(length: float, volume: float, f0: float, f1: float) -> AudioStreamWAV:
	var n := int(RATE * length)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var lp := 0.0
	var lp2 := 0.0
	for i in n:
		var u := float(i) / n
		var fc := lerpf(f0, f1, u)
		var a := clampf(TAU * fc / RATE, 0.0, 1.0)
		lp += a * (rng.randf_range(-1.0, 1.0) - lp)
		lp2 += a * (lp - lp2)
		var env := sin(PI * minf(1.0, u * 1.6)) if u < 0.62 else pow(1.0 - (u - 0.62) / 0.38, 2.0)
		buf[i] = lp2 * env * volume * 3.0
	return _wav(buf)


## A sine glide from f0 to f1 with a bell-like tail.
func _glide(f0: float, f1: float, length: float, volume: float) -> AudioStreamWAV:
	var n := int(RATE * length)
	var buf := PackedFloat32Array()
	buf.resize(n)
	var phase := 0.0
	for i in n:
		var u := float(i) / n
		var f := f0 * pow(f1 / f0, minf(1.0, u * 1.5))
		phase += TAU * f / RATE
		var env := minf(1.0, u / 0.02) * pow(1.0 - u, 1.5)
		buf[i] = (sin(phase) + 0.25 * sin(phase * 2.0)) * env * volume
	return _wav(buf)


# ---------------------------------------------------------------- audio check

## A short, clear test tone through the effects channel (ignores "hush").
func test_sound() -> void:
	unlocked = true
	var was := hush
	hush = false
	var was_on := enabled
	enabled = true
	play("win", 1.0, 0.0, 0.0)
	enabled = was_on
	hush = was


## Starts the music now (turning it on if needed) from the top of the loop.
func test_music() -> void:
	if not music_on:
		music_on = true
	if _music and _music.stream:
		_music.stop()
		_apply_music()


## 0..1: how far the first music mood is from ready (the loader's bar).
func load_progress() -> float:
	if _music_cache.has(mood) or _music_cache.size() > 0:
		return 1.0
	if _music_job.is_empty():
		return 1.0 if _music_queue.is_empty() else 0.0
	var phase := int(_music_job.get("phase", 0))
	var n := maxf(1.0, float(_music_job.get("n", 1)))
	var part := clampf(float(_music_job.get("i", 0)) / n, 0.0, 1.0)
	return clampf((phase + part) / 3.0, 0.0, 0.99)


## Is the music actually playing, still being made, or off?
func music_state() -> String:
	if not music_on:
		return "off"
	if _music and _music.playing:
		return "playing %s" % MOODS[mood]["name"]
	if not _music_job.is_empty():
		return "preparing %s" % MOODS[int(_music_job.get("mood", mood))]["name"]
	return "stopped"


## Bus routing: every channel must lead to Master, and Master to the speakers.
func routing_ok() -> bool:
	if AudioServer.get_bus_name(0) != "Master":
		return false
	for b in ["Music", "Sfx"]:
		var i := AudioServer.get_bus_index(b)
		if i <= 0 or AudioServer.get_bus_send(i) != "Master":
			return false
	return true


## Browser audio state on the web ("running 48000 Hz", "suspended"...),
## "" elsewhere. The page's head script keeps the context in __abAudioCtx.
func web_state() -> String:
	if not OS.has_feature("web"):
		return ""
	var r = JavaScriptBridge.eval("(function(){var c=window.__abAudioCtx;return c?(c.state+' '+c.sampleRate+' Hz'):'not started';})()", true)
	return str(r)


## One line for the Audio settings page.
func diagnostics() -> String:
	var parts: Array[String] = []
	var w := web_state()
	if w != "":
		parts.append("Browser audio: " + w)
	parts.append("Engine %d Hz, %d channels" % [int(AudioServer.get_mix_rate()), AudioServer.bus_count])
	parts.append("Routing " + ("OK" if routing_ok() else "BROKEN"))
	parts.append("Music " + music_state())
	if muted:
		parts.append("All sound muted")
	return " · ".join(parts)


## "Fix audio": wake the browser audio, repair the channel routing, re-apply
## levels and restart the music, then play a test sound.
func fix_audio() -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("(function(){var c=window.__abAudioCtx;if(c&&c.state!=='running'){c.resume();}})()", true)
	for b in ["Music", "Sfx"]:
		var i := AudioServer.get_bus_index(b)
		if i < 0:
			AudioServer.bus_count = AudioServer.bus_count + 1
			i = AudioServer.bus_count - 1
			AudioServer.set_bus_name(i, b)
		AudioServer.set_bus_send(i, "Master")
	if muted:
		muted = false
	if not enabled:
		enabled = true
	_apply_volumes()
	set_mood(_asked_mood)
	test_music()
	test_sound()
