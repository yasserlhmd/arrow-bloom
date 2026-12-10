class_name Replay
extends RefCounted
## A recorded game: the board plus every move with its time. Boards are
## deterministic, so the moves are enough to play the game back exactly,
## render a clip from it, or pack it into a short link.

const TAP := 0      # a: arrow, b: end (-1 auto, 0 head, 1 tail)
const AUTO := 1     # an armed arrow left by itself (Zen)
const HINT := 2     # a: hinted arrow
const XRAY := 3     # a: tenths of a second
const UNDO := 4     # heart given back
const REVIVE := 5   # continued with one heart
const SLIDE := 6    # Slide booster: a: arrow, b: end (0 head, 1 tail)

const LINK_VERSION := 1
const LINK_PREFIX := "#r-"
const TRAILER := 0xAB
const NAME_BIT := 64      # ReplayStage.SHOW_NAME

var level: Dictionary = {}
var title := ""
var mode := "level"
var source := {}          # how to rebuild the board from a link; empty = not linkable
var max_hearts := 3
var events: Array = []    # [t, kind, a, b]
var link_opts := 0        # hide flags carried by a link (see ReplayStage)
var link_from := -1.0     # clip range carried by a link
var link_to := -1.0
var player := ""          # who played (Profile name), shown on shared clips
var avatar := ""          # Profile avatar id
var day := 0              # the day it was played (days since 1970), 0 = unknown


func _init(l: Dictionary = {}) -> void:
	level = l
	day = today()


static func today() -> int:
	return int(Time.get_unix_time_from_system() / 86400.0)


## "8 Dec 2026" (month name translated).
static func date_text(d: int) -> String:
	if d <= 0:
		return ""
	const MONTHS := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
	var dd := Time.get_date_dict_from_unix_time(d * 86400)
	return "%d %s %d" % [dd["day"], TranslationServer.translate(MONTHS[dd["month"] - 1]), dd["year"]]


func add(t: float, kind: int, a := -1, b := -1) -> void:
	events.append([maxf(t, 0.0), kind, a, b])


func duration() -> float:
	return float(events[-1][0]) if not events.is_empty() else 0.0


func is_empty() -> bool:
	return events.is_empty()


## Plays the moves through a bare PuzzleState and returns, for each event:
## {wrong, hearts, cleared, removed}. Same rules as BoardView._tap and the
## heart rules in main.gd.
func analyze() -> Array:
	var out: Array = []
	var s := PuzzleState.new()
	if level.is_empty():
		return out
	s.setup(level)
	var hearts := max_hearts
	var last_wrong := -1
	var calm := mode == "zen" or mode == "training"
	for e in events:
		var kind: int = e[1]
		var i: int = e[2]
		var info := {"wrong": false, "hearts": hearts, "cleared": false, "removed": 0}
		match kind:
			TAP, AUTO:
				if i < 0 or i >= s.arrows.size() or s.removed[i]:
					pass
				elif s.is_locked(i):
					info["wrong"] = true
				else:
					var a: Dictionary = s.arrows[i]
					var tail := false
					if a["two_way"]:
						var end: int = e[3]
						if end == -1:
							tail = s.blocker(i).size() > 0 and s.blocker(i, true).is_empty()
						else:
							tail = end == 1
					if not s.blocker(i, tail).is_empty():
						info["wrong"] = true
						if not calm and last_wrong != i:
							hearts -= 1
						last_wrong = i
					else:
						last_wrong = -1
						var gone: Array[int] = [i]
						if a["kind"] == "Chain":
							gone.append_array(s.neighbours(i))
						for g in gone:
							s.remove(g)
						info["removed"] = gone.size()
			SLIDE:
				if i >= 0 and i < s.arrows.size():
					s.slide(i, int(e[3]) == 1)
					if last_wrong == i:
						last_wrong = -1
			UNDO:
				hearts = mini(max_hearts, hearts + 1)
				last_wrong = -1
			REVIVE:
				hearts = 1
		info["hearts"] = hearts
		info["cleared"] = s.remaining == 0
		out.append(info)
	return out


## Rebuilds the board for a link source.
static func level_for(src: Dictionary) -> Dictionary:
	match str(src.get("kind", "")):
		"level":
			return LevelSource.get_level(int(src["n"]), int(src.get("v", 0)))
		"daily":
			return LevelSource.get_seeded(int(src["seed"]), TranslationServer.translate("Daily %d") % int(src["seed"]))
		"challenge":
			return LevelSource.get_seeded(int(src["code"]) * 7919 + 13, TranslationServer.translate("Challenge %d") % int(src["code"]))
		"zen":
			return LevelSource.get_seeded(900000 + int(src["n"]) * 104729, TranslationServer.translate("Zen · board %d") % int(src["n"]))
	return {}


static func title_for(src: Dictionary, l: Dictionary) -> String:
	match str(src.get("kind", "")):
		"level":
			return "%d · %s" % [int(src["n"]), l.get("name", "")]
		"daily":
			var sd := int(src["seed"])
			const MONTHS := ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
			return TranslationServer.translate("Daily · %s %d") % [TranslationServer.translate(MONTHS[clampi((sd / 100) % 100, 1, 12) - 1]), sd % 100]
		"challenge":
			return TranslationServer.translate("Challenge %d") % int(src["code"])
		"zen":
			return TranslationServer.translate("Zen · board %d") % int(src["n"])
	return str(l.get("name", ""))


# ---------------------------------------------------------------- link codec

const _KINDS := ["", "level", "daily", "challenge", "zen"]


func can_link() -> bool:
	return not source.is_empty() and not events.is_empty()


## Packs the replay into a URL-safe string: version, board source, options,
## clip range, then each event as (time step in 1/100 s, kind+end, arrow).
func encode(opts := 0, from_t := -1.0, to_t := -1.0) -> String:
	if not can_link():
		return ""
	var b := PackedByteArray()
	b.append(LINK_VERSION)
	var k := _KINDS.find(str(source["kind"]))
	b.append(k)
	var id := 0
	match source["kind"]:
		"level", "zen": id = int(source["n"])
		"daily": id = int(source["seed"])
		"challenge": id = int(source["code"])
	# Endless levels carry their rules version above bit 24 (old links have
	# none, so they still decode the same).
	if source["kind"] == "level" and int(source.get("v", 0)) > 0:
		id |= int(source["v"]) << 24
	_varint(b, id)
	_varint(b, opts)
	_varint(b, int(maxf(from_t, 0.0) * 100.0) if from_t >= 0.0 else 0)
	_varint(b, int(to_t * 100.0) + 1 if to_t >= 0.0 else 0)
	_varint(b, events.size())
	var last := 0
	for e in events:
		var cs := int(round(float(e[0]) * 100.0))
		_varint(b, maxi(0, cs - last))
		last = maxi(last, cs)
		b.append(int(e[1]) | ((clampi(int(e[3]) + 1, 0, 3)) << 3))
		_varint(b, int(e[2]) + 1)
	# Optional trailer (older games stop reading after the events): the day
	# it was played and, when the clip shows it, the player's name and face.
	b.append(TRAILER)
	_varint(b, maxi(day, 0))
	var nm := player.strip_edges() if opts & NAME_BIT else ""
	var ai := 0
	if nm != "":
		for i in Profile.AVATARS.size():
			if Profile.AVATARS[i]["id"] == avatar:
				ai = i + 1
		var raw := nm.substr(0, 20).to_utf8_buffer()
		_varint(b, ai)
		_varint(b, raw.size())
		b.append_array(raw)
	return Marshalls.raw_to_base64(b).replace("+", "-").replace("/", "_").replace("=", "")


static func decode(code: String) -> Replay:
	var s := code.strip_edges()
	if s.begins_with(LINK_PREFIX):
		s = s.substr(LINK_PREFIX.length())
	for ch in s:
		if not (ch.is_valid_identifier() or ch.is_valid_int() or ch == "-"):
			return null
	s = s.replace("-", "+").replace("_", "/")
	while s.length() % 4 != 0:
		s += "="
	var b := Marshalls.base64_to_raw(s)
	if b.size() < 4 or b[0] != LINK_VERSION or b[1] < 1 or b[1] >= _KINDS.size():
		return null
	var r := Replay.new()
	var pos := [2]
	var kind: String = _KINDS[b[1]]
	var id := _read(b, pos)
	match kind:
		"level", "zen": r.source = {"kind": kind, "n": id & 0xFFFFFF}
		"daily": r.source = {"kind": kind, "seed": id}
		"challenge": r.source = {"kind": kind, "code": id}
	if kind == "level" and id >> 24 > 0:
		r.source["v"] = id >> 24
	r.mode = kind
	r.link_opts = _read(b, pos)
	var f := _read(b, pos)
	var t := _read(b, pos)
	r.link_from = f / 100.0 if f > 0 else -1.0
	r.link_to = (t - 1) / 100.0 if t > 0 else -1.0
	var n := _read(b, pos)
	if n < 0 or n > 20000:
		return null
	var cs := 0
	for i in n:
		var step := _read(b, pos)
		if step < 0 or pos[0] >= b.size():
			return null
		cs += step
		var kb: int = b[pos[0]]
		pos[0] += 1
		var a := _read(b, pos) - 1
		r.events.append([cs / 100.0, kb & 7, a, ((kb >> 3) & 3) - 1])
	r.day = 0
	if pos[0] < b.size() and b[pos[0]] == TRAILER:
		pos[0] += 1
		r.day = _read(b, pos)
		if pos[0] < b.size():
			var ai := _read(b, pos)
			var ln := _read(b, pos)
			if ln > 0 and ln <= 80 and pos[0] + ln <= b.size():
				r.player = b.slice(pos[0], pos[0] + ln).get_string_from_utf8()
				pos[0] += ln
				if ai > 0 and ai <= Profile.AVATARS.size():
					r.avatar = Profile.AVATARS[ai - 1]["id"]
	r.level = level_for(r.source)
	if r.level.is_empty():
		return null
	r.title = title_for(r.source, r.level)
	return r


static func _varint(b: PackedByteArray, v: int) -> void:
	v = maxi(v, 0)
	while v >= 0x80:
		b.append((v & 0x7F) | 0x80)
		v >>= 7
	b.append(v)


static func _read(b: PackedByteArray, pos: Array) -> int:
	var v := 0
	var shift := 0
	while pos[0] < b.size():
		var x: int = b[pos[0]]
		pos[0] += 1
		v |= (x & 0x7F) << shift
		if x < 0x80:
			return v
		shift += 7
		if shift > 56:
			break
	return -1
