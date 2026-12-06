extends Node
## Tiny synthesized sound effects, so the MVP needs no audio assets.

const RATE := 22050
var _streams := {}
var _players: Array[AudioStreamPlayer] = []
var enabled := true


func _ready() -> void:
	_streams["pop"] = _tone([[520.0, 900.0]], 0.09, 0.35)
	_streams["thud"] = _tone([[140.0, 90.0]], 0.14, 0.55)
	_streams["coin"] = _tone([[1320.0, 1320.0], [1760.0, 1760.0]], 0.12, 0.25)
	_streams["chain"] = _tone([[300.0, 1200.0]], 0.22, 0.4)
	_streams["win"] = _tone([[660.0, 660.0], [830.0, 830.0], [990.0, 990.0]], 0.45, 0.3)
	_streams["lose"] = _tone([[400.0, 200.0]], 0.4, 0.35)
	for i in 6:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)


func play(name: String) -> void:
	if not enabled or not _streams.has(name):
		return
	for p in _players:
		if not p.playing:
			p.stream = _streams[name]
			p.play()
			return


## Build a sound from consecutive [start_hz, end_hz] segments.
func _tone(segments: Array, length: float, volume: float) -> AudioStreamWAV:
	var n := int(RATE * length)
	var bytes := PackedByteArray()
	bytes.resize(n * 2)
	var phase := 0.0
	var seg_len := n / segments.size()
	for i in n:
		var si: int = min(i / seg_len, segments.size() - 1)
		var local := float(i - si * seg_len) / float(seg_len)
		var f: float = lerp(float(segments[si][0]), float(segments[si][1]), local)
		phase += TAU * f / RATE
		var env := minf(1.0, i / (RATE * 0.005)) * pow(1.0 - float(i) / n, 2.0)
		var s := int(clampf(sin(phase) * env * volume, -1.0, 1.0) * 32767.0)
		bytes.encode_s16(i * 2, s)
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = bytes
	return w
