class_name MqttClient
extends Node
## Minimal MQTT 3.1.1 client over WebSocket (QoS 0 only), enough for a
## small real-time game relay. Works on the web build (browser WebSocket)
## and on Android/desktop (Godot's own WebSocket + TLS).
##
## Tries each broker URL in turn until one accepts the connection.

signal connected(url: String)
signal failed(reason: String)
signal disconnected
signal message(topic: String, payload: String)

const KEEPALIVE := 30
const CONNECT_TIMEOUT := 6.0

var brokers: PackedStringArray = []
var client_id := ""
var will_topic := ""
var will_payload := ""
var will_retain := false

var _ws := WebSocketPeer.new()
var _broker_i := -1
var _state := "idle"   # idle, ws, mqtt, up
var _t := 0.0
var _since_send := 0.0
var _buf := PackedByteArray()
var _pid := 1
var _subs: PackedStringArray = []


func is_up() -> bool:
	return _state == "up"


func start(urls: PackedStringArray, id: String) -> void:
	brokers = urls
	client_id = id
	_broker_i = -1
	_next_broker()


func stop() -> void:
	if _state == "up":
		_send_packet(PackedByteArray([0xE0, 0x00]))
	if _state != "idle":
		_ws.close()
	_state = "idle"
	_subs.clear()


func subscribe(topic: String) -> void:
	if topic in _subs:
		return
	_subs.append(topic)
	if _state == "up":
		_send_subscribe(topic)


func unsubscribe(topic: String) -> void:
	var i := _subs.find(topic)
	if i < 0:
		return
	_subs.remove_at(i)
	if _state == "up":
		_pid = (_pid % 65535) + 1
		var body := PackedByteArray([_pid >> 8, _pid & 0xFF])
		body.append_array(_str(topic))
		_send_packet(_packet(0xA2, body))


func publish(topic: String, payload: String, retain := false) -> void:
	if _state != "up":
		return
	var body := _str(topic)
	body.append_array(payload.to_utf8_buffer())
	_send_packet(_packet(0x30 | (0x01 if retain else 0x00), body))


# ---------------------------------------------------------------- internals

func _next_broker() -> void:
	_broker_i += 1
	if _broker_i >= brokers.size():
		_state = "idle"
		failed.emit("no broker reachable")
		return
	_ws = WebSocketPeer.new()
	_ws.supported_protocols = PackedStringArray(["mqtt"])
	_ws.inbound_buffer_size = 256 * 1024
	_ws.outbound_buffer_size = 256 * 1024
	_buf.clear()
	_t = 0.0
	var err := _ws.connect_to_url(brokers[_broker_i])
	if err != OK:
		_next_broker()
		return
	_state = "ws"


func _process(delta: float) -> void:
	if _state == "idle":
		return
	_ws.poll()
	_t += delta
	_since_send += delta
	var st := _ws.get_ready_state()
	if st == WebSocketPeer.STATE_CLOSED:
		var was_up := _state == "up"
		if was_up:
			_state = "idle"
			disconnected.emit()
		else:
			_next_broker()
		return
	if _state == "ws":
		if st == WebSocketPeer.STATE_OPEN:
			_state = "mqtt"
			_t = 0.0
			_send_connect()
		elif _t > CONNECT_TIMEOUT:
			_ws.close()
			_next_broker()
		return
	if _state == "mqtt" and _t > CONNECT_TIMEOUT:
		_ws.close()
		_next_broker()
		return
	while _ws.get_available_packet_count() > 0:
		_buf.append_array(_ws.get_packet())
	_parse()
	if _state == "up" and _since_send > KEEPALIVE * 0.5:
		_send_packet(PackedByteArray([0xC0, 0x00]))


func _send_connect() -> void:
	var flags := 0x02 # clean session
	var payload := _str(client_id)
	if will_topic != "":
		flags |= 0x04
		if will_retain:
			flags |= 0x20
		payload.append_array(_str(will_topic))
		payload.append_array(_str(will_payload))
	var body := _str("MQTT")
	body.append_array(PackedByteArray([0x04, flags, KEEPALIVE >> 8, KEEPALIVE & 0xFF]))
	body.append_array(payload)
	_send_packet(_packet(0x10, body))


func _send_subscribe(topic: String) -> void:
	_pid = (_pid % 65535) + 1
	var body := PackedByteArray([_pid >> 8, _pid & 0xFF])
	body.append_array(_str(topic))
	body.append(0) # QoS 0
	_send_packet(_packet(0x82, body))


func _parse() -> void:
	while _buf.size() >= 2:
		# Remaining length: 1-4 byte varint.
		var mult := 1
		var length := 0
		var i := 1
		var complete := false
		while i < _buf.size() and i <= 4:
			var b := _buf[i]
			length += (b & 0x7F) * mult
			mult *= 128
			i += 1
			if b & 0x80 == 0:
				complete = true
				break
		if not complete or _buf.size() < i + length:
			return
		var kind := _buf[0] >> 4
		var flags := _buf[0] & 0x0F
		var body := _buf.slice(i, i + length)
		_buf = _buf.slice(i + length)
		match kind:
			2: # CONNACK
				if body.size() >= 2 and body[1] == 0:
					_state = "up"
					for s in _subs:
						_send_subscribe(s)
					connected.emit(brokers[_broker_i])
				else:
					_ws.close()
					_next_broker()
					return
			3: # PUBLISH
				var tl := (body[0] << 8) | body[1]
				var topic := body.slice(2, 2 + tl).get_string_from_utf8()
				var off := 2 + tl
				if (flags >> 1) & 0x03 > 0:
					off += 2 # packet id (QoS > 0, not expected)
				message.emit(topic, body.slice(off).get_string_from_utf8())
			_:
				pass # SUBACK, PINGRESP: nothing to do


func _send_packet(p: PackedByteArray) -> void:
	_since_send = 0.0
	_ws.send(p, WebSocketPeer.WRITE_MODE_BINARY)


static func _str(s: String) -> PackedByteArray:
	var b := s.to_utf8_buffer()
	var out := PackedByteArray([b.size() >> 8, b.size() & 0xFF])
	out.append_array(b)
	return out


static func _packet(header: int, body: PackedByteArray) -> PackedByteArray:
	var out := PackedByteArray([header])
	var n := body.size()
	while true:
		var d := n % 128
		n /= 128
		if n > 0:
			d |= 0x80
		out.append(d)
		if n == 0:
			break
	out.append_array(body)
	return out
