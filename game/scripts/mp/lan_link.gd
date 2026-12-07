class_name LanLink
extends Node
## Same-Wi-Fi play with no internet (Android and desktop apps; browsers
## can't open local sockets).
##
## The host listens on TCP and answers discovery broadcasts on UDP. Guests
## find hosts by broadcasting on the local network, connect over TCP, and
## send one JSON message per line. The host relays every message to all
## guests and to itself, so every device sees the same stream in the same
## order (like the online relay).

signal message(msg: Dictionary)
signal hosts_changed
signal link_lost

const DISCOVERY_PORT := 47321
const GAME_PORT := 47322
const MAGIC := "ARROWBLOOM_LAN_1"

static func available() -> bool:
	return not OS.has_feature("web")

var role := ""                 # "", "host", "guest", "scan"
var hosts := {}                # ip -> {n, id, room, seen}
var info := {}                 # host: {n, id, room} sent in discovery replies
var _tcp := TCPServer.new()
var _udp := PacketPeerUDP.new()
var _peers: Array = []         # host: [{s: StreamPeerTCP, buf: String}]
var _conn: StreamPeerTCP       # guest
var _buf := ""
var _scan_t := 0.0
var _now := 0.0


func host(host_info: Dictionary) -> bool:
	stop()
	info = host_info
	if _tcp.listen(GAME_PORT) != OK:
		return false
	_udp = PacketPeerUDP.new()
	if _udp.bind(DISCOVERY_PORT) != OK:
		_tcp.stop()
		return false
	role = "host"
	return true


func scan() -> void:
	stop()
	_udp = PacketPeerUDP.new()
	_udp.set_broadcast_enabled(true)
	_udp.bind(0)
	role = "scan"
	_scan_t = 0.0


func join(ip: String) -> bool:
	var keep := hosts.duplicate()
	stop()
	hosts = keep
	_conn = StreamPeerTCP.new()
	if _conn.connect_to_host(ip, GAME_PORT) != OK:
		return false
	role = "guest"
	return true


func stop() -> void:
	for p in _peers:
		p["s"].disconnect_from_host()
	_peers.clear()
	if _tcp.is_listening():
		_tcp.stop()
	_udp.close()
	if _conn:
		_conn.disconnect_from_host()
		_conn = null
	_buf = ""
	role = ""
	hosts.clear()


func send(msg: Dictionary) -> void:
	msg["v"] = 1
	var line := JSON.stringify(msg)
	match role:
		"host":
			_relay(line)
		"guest":
			if _conn and _conn.get_status() == StreamPeerTCP.STATUS_CONNECTED:
				_conn.put_data((line + "\n").to_utf8_buffer())


func _relay(line: String) -> void:
	var data := (line + "\n").to_utf8_buffer()
	for p in _peers:
		if p["s"].get_status() == StreamPeerTCP.STATUS_CONNECTED:
			p["s"].put_data(data)
	_emit(line)


func _emit(line: String) -> void:
	var m = JSON.parse_string(line)
	if m is Dictionary and int(m.get("v", 0)) == 1:
		message.emit(m)


static func _lines(buf: String) -> Array:
	# Returns [complete lines..., rest]
	var parts := buf.split("\n")
	return Array(parts)


func _process(delta: float) -> void:
	_now += delta
	match role:
		"host":
			while _tcp.is_connection_available():
				var s := _tcp.take_connection()
				s.set_no_delay(true)
				_peers.append({"s": s, "buf": ""})
			while _udp.get_available_packet_count() > 0:
				var pkt := _udp.get_packet().get_string_from_utf8()
				if pkt == MAGIC:
					var reply := JSON.stringify({"magic": MAGIC, "n": info.get("n", ""), "id": info.get("id", ""), "room": info.get("room", "")})
					_udp.set_dest_address(_udp.get_packet_ip(), _udp.get_packet_port())
					_udp.put_packet(reply.to_utf8_buffer())
			for p in _peers.duplicate():
				var s: StreamPeerTCP = p["s"]
				s.poll()
				if s.get_status() != StreamPeerTCP.STATUS_CONNECTED:
					_peers.erase(p)
					continue
				var n := s.get_available_bytes()
				if n > 0:
					p["buf"] += s.get_utf8_string(n)
					var parts := _lines(p["buf"])
					p["buf"] = parts.pop_back()
					for line in parts:
						if line != "":
							_relay(line)
		"scan":
			_scan_t -= delta
			if _scan_t <= 0.0:
				_scan_t = 1.0
				for addr in ["255.255.255.255", "127.0.0.1"]:
					_udp.set_dest_address(addr, DISCOVERY_PORT)
					_udp.put_packet(MAGIC.to_utf8_buffer())
			var changed := false
			while _udp.get_available_packet_count() > 0:
				var pkt := _udp.get_packet().get_string_from_utf8()
				var ip := _udp.get_packet_ip()
				var d = JSON.parse_string(pkt)
				if d is Dictionary and d.get("magic", "") == MAGIC:
					if not hosts.has(ip):
						changed = true
					hosts[ip] = {"n": str(d.get("n", "")), "id": str(d.get("id", "")), "room": str(d.get("room", "")), "seen": _now}
			for ip in hosts.keys():
				if _now - float(hosts[ip]["seen"]) > 4.0:
					hosts.erase(ip)
					changed = true
			if changed:
				hosts_changed.emit()
		"guest":
			_conn.poll()
			var st := _conn.get_status()
			if st == StreamPeerTCP.STATUS_ERROR or st == StreamPeerTCP.STATUS_NONE:
				role = ""
				link_lost.emit()
				return
			if st == StreamPeerTCP.STATUS_CONNECTED:
				var n := _conn.get_available_bytes()
				if n > 0:
					_buf += _conn.get_utf8_string(n)
					var parts := _lines(_buf)
					_buf = parts.pop_back()
					for line in parts:
						if line != "":
							_emit(line)
