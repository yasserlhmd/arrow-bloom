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
const MUSIC_DB := -15.0

var _streams := {}
var _players: Array[AudioStreamPlayer] = []
var _music: AudioStreamPlayer
var _music_job := {}        # in-progress music render, spread over frames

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
var reduced_motion := false:
	set(v):
		reduced_motion = v
		_store("reduced_motion", v)


func _ready() -> void:
	var s: Dictionary = Save.data.get("settings", {})
	enabled = bool(s.get("sound", true))
	music_on = bool(s.get("music", true))
	haptics = bool(s.get("haptics", true))
	reduced_motion = bool(s.get("reduced_motion", false))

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
		add_child(p)
		_players.append(p)
	_music = AudioStreamPlayer.new()
	_music.volume_db = MUSIC_DB
	add_child(_music)
	if not OS.get_cmdline_user_args().has("--smoke"):
		_start_music_render()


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
	if not enabled or not _streams.has(name):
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
	if not haptics:
		return
	Input.vibrate_handheld(ms, clampf(strength, 0.05, 1.0))


## A short celebratory pattern: three pulses that grow.
func buzz_win() -> void:
	if not haptics:
		return
	buzz(18, 0.35)
	get_tree().create_timer(0.11).timeout.connect(func(): buzz(24, 0.55))
	get_tree().create_timer(0.24).timeout.connect(func(): buzz(45, 0.85))


# ---------------------------------------------------------------- music

## Duck the music under a big moment, then bring it back.
func duck(seconds := 2.2) -> void:
	if not _music.playing:
		return
	var tw := create_tween()
	tw.tween_property(_music, "volume_db", MUSIC_DB - 12.0, 0.15)
	tw.tween_interval(seconds)
	tw.tween_property(_music, "volume_db", MUSIC_DB, 1.2)


func _apply_music() -> void:
	if _music == null:
		return
	if music_on and _music.stream and not _music.playing:
		_music.volume_db = -40.0
		_music.play()
		create_tween().tween_property(_music, "volume_db", MUSIC_DB, 2.5)
	elif not music_on and _music.playing:
		_music.stop()


## A 32-second loop: eight soft seventh chords with slow swells, plus sparse
## pentatonic bell notes. Rendered a slice per frame (pad, then bells, then
## packing to 16-bit) so start-up and the first screens stay smooth.
func _start_music_render() -> void:
	var secs := 32.0
	var n := int(RATE * secs)
	var buf := PackedFloat32Array()
	buf.resize(n)
	# Cmaj7, Am7, Fmaj7, G6, Em7, Am7, Dm7, Gsus (MIDI notes, low to high).
	var chords := [[48, 55, 59, 64], [45, 52, 55, 60], [41, 48, 52, 57], [43, 50, 52, 59],
		[40, 47, 50, 55], [45, 52, 55, 60], [38, 45, 48, 53], [43, 50, 53, 55]]
	var freqs := []
	for c in chords:
		var fs := PackedFloat32Array()
		for m in c:
			# Round so every partial fits a whole number of cycles in the
			# loop: the wrap point is then seamless.
			var f := roundf(440.0 * pow(2.0, (m - 69) / 12.0) * secs) / secs
			fs.append(TAU * f)
		freqs.append(fs)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var bells := []
	var pent := [72, 74, 76, 79, 81, 84, 86, 88]
	var t := 0.5
	while t < secs - 1.0:
		bells.append([int(t * RATE), TAU * 440.0 * pow(2.0, (pent[rng.randi() % pent.size()] - 69) / 12.0), rng.randf_range(0.05, 0.1)])
		t += rng.randf_range(1.4, 3.4)
	_music_job = {"phase": 0, "buf": buf, "n": n, "i": 0, "freqs": freqs, "bells": bells,
		"bi": 0, "chord_len": secs / chords.size(), "bytes": PackedByteArray()}
	set_process(true)


func _process(_delta: float) -> void:
	if _music_job.is_empty():
		set_process(false)
		return
	var j := _music_job
	var buf: PackedFloat32Array = j["buf"]
	var n: int = j["n"]
	const SLICE := 4000
	match int(j["phase"]):
		0:
			var start: int = j["i"]
			var end := mini(n, start + SLICE)
			var clen: float = j["chord_len"]
			var freqs: Array = j["freqs"]
			var nc := freqs.size()
			for i in range(start, end):
				var t := float(i) / RATE
				var ci := int(t / clen)
				var local := fmod(t, clen) / clen
				# Each chord swells over 1.5 chord lengths, so neighbours
				# cross-fade and the pad never drops out or clicks.
				var s := _pad(freqs[ci % nc], (local + 0.25) / 1.5, t)
				if local < 0.25:
					s += _pad(freqs[(ci - 1 + nc) % nc], (local + 1.25) / 1.5, t)
				elif local > 0.75:
					s += _pad(freqs[(ci + 1) % nc], (local - 0.75) / 1.5, t)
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
				var bytes: PackedByteArray = j["bytes"]
				bytes.resize(n * 2)
				return
			var b: Array = bells[j["bi"]]
			var blen := int(1.6 * RATE)
			var k0: int = j["i"]
			var k1 := mini(blen, k0 + SLICE)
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
			var bytes: PackedByteArray = j["bytes"]
			var start: int = j["i"]
			var end := mini(n, start + SLICE * 4)
			for i in range(start, end):
				bytes.encode_s16(i * 2, int(clampf(buf[i], -1.0, 1.0) * 32767.0))
			j["i"] = end
			if end >= n:
				var wav := AudioStreamWAV.new()
				wav.format = AudioStreamWAV.FORMAT_16_BITS
				wav.mix_rate = RATE
				wav.data = bytes
				wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
				wav.loop_begin = 0
				wav.loop_end = n
				_music.stream = wav
				_music_job = {}
				_apply_music()


func _pad(w: PackedFloat32Array, u: float, t: float) -> float:
	var env := sin(PI * u)
	env *= env * 0.05
	var s := 0.0
	for k in 4:
		s += sin(w[k] * t) + 0.18 * sin(w[k] * 2.0 * t)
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
