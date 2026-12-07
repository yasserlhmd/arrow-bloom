extends Node
## Online backend: the Arrow Bloom Nakama server (server/ in the repo).
##
## On start it logs in silently with a guest account tied to this device and
## backs up the save (cloud save, "guest first, link later"). Linking to
## Google or a code from another device is optional and done from Settings.
## Other features use the same login: `await Backend.call_rpc(id, {...})` for
## server calls, `await Backend.ready_socket()` for realtime.
##
## The game works the same with no connection: changes wait on the device
## and go up on the next sync.

signal synced(ok: bool)
signal account_changed

## Server address. Empty = offline build. Override for testing with
## `-- --server=http://127.0.0.1:7350`.
const SERVER_URL := ""
const SERVER_KEY := "arrowbloom"
## Google sign-in for the web build (OAuth web client id). Empty = hidden.
const GOOGLE_WEB_CLIENT_ID := ""

const SYNC_DELAY := 4.0       # seconds after a change before backing up
const SYNC_EVERY := 90.0      # background sync while the game is open

var client: NakamaClient
var session: NakamaSession
var socket: NakamaSocket
var online := false
var user_id := ""
var link_reward := 100
var last_error := ""
## True once the first login and backup after start have finished.
var booted := false

var _url := SERVER_URL
var _syncing := false
var _dirty_at := -1.0
var _clock := 0.0
var _logging_in := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--server="):
			_url = a.trim_prefix("--server=")
		if a in ["--smoke", "--render-splash", "--demo", "--shots"]:
			_url = ""
	if _url == "":
		return
	var u := _parse_url(_url)
	client = Nakama.create_client(SERVER_KEY, u["host"], u["port"], u["scheme"], 10, NakamaLogger.LOG_LEVEL.ERROR)
	Save.changed.connect(_on_save_changed)
	await login()
	await sync()
	booted = true


func enabled() -> bool:
	return client != null


static func _parse_url(url: String) -> Dictionary:
	var scheme := "https"
	var rest := url
	if url.contains("://"):
		scheme = url.get_slice("://", 0)
		rest = url.get_slice("://", 1)
	rest = rest.trim_suffix("/")
	var host := rest
	var port := 443 if scheme == "https" else 80
	if rest.contains(":"):
		host = rest.get_slice(":", 0)
		port = int(rest.get_slice(":", 1))
	return {"scheme": scheme, "host": host, "port": port}


func login() -> bool:
	if client == null:
		return false
	if _logging_in:
		while _logging_in:
			await get_tree().process_frame
		return online
	_logging_in = true
	var s: NakamaSession = await client.authenticate_device_async(str(Save.cloud()["device"]), null, true)
	_logging_in = false
	if s.is_exception():
		online = false
		last_error = s.get_exception().message
		return false
	session = s
	user_id = s.user_id
	online = true
	return true


func _session_ok() -> bool:
	if client == null:
		return false
	if session == null or session.is_expired() or session.would_expire_in(60):
		return await login()
	return true


## Call a server RPC. Returns the decoded answer, or {"error": "..."}.
func call_rpc(id: String, payload := {}) -> Dictionary:
	if not await _session_ok():
		return {"error": "offline"}
	var res = await client.rpc_async(session, id, JSON.stringify(payload))
	if res.is_exception():
		var msg: String = res.get_exception().message
		if res.get_exception().status_code == 401:
			# Session no longer valid (e.g. device moved to another account).
			if await login():
				res = await client.rpc_async(session, id, JSON.stringify(payload))
				if not res.is_exception():
					return _decode(res.payload)
		online = false
		last_error = msg
		return {"error": msg}
	online = true
	return _decode(res.payload)


static func _decode(text) -> Dictionary:
	var v = JSON.parse_string(str(text)) if text != null and str(text) != "" else {}
	return v if v is Dictionary else {}


## Realtime socket for multiplayer, connected on first use.
func ready_socket() -> NakamaSocket:
	if not await _session_ok():
		return null
	if socket != null and socket.is_connected_to_host():
		return socket
	socket = Nakama.create_socket_from(client)
	var res = await socket.connect_async(session)
	if res.is_exception():
		socket = null
	return socket


# ---------------------------------------------------------------- cloud save

func _on_save_changed() -> void:
	if _dirty_at < 0.0:
		_dirty_at = _clock


func _process(delta: float) -> void:
	if client == null:
		return
	_clock += delta
	if _dirty_at >= 0.0 and _clock - _dirty_at >= SYNC_DELAY:
		_dirty_at = -1.0
		sync()
	elif _clock >= SYNC_EVERY:
		_clock = 0.0
		_dirty_at = -1.0
		sync()


func _notification(what: int) -> void:
	if client == null:
		return
	if what == NOTIFICATION_APPLICATION_FOCUS_IN or what == NOTIFICATION_APPLICATION_RESUMED:
		sync()
	elif what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		sync()


## Back up now. Safe to call any time; overlapping calls are folded.
func sync() -> bool:
	if client == null:
		return false
	while _syncing:
		await get_tree().process_frame
	_syncing = true
	var req := Save.cloud_request()
	var r := await call_rpc("cloud_sync", req)
	var ok := not r.has("error")
	if ok:
		Save.cloud_apply(r, req)
		link_reward = int(r.get("reward", link_reward))
		_dirty_at = -1.0
	else:
		Save.cloud_inflight.clear()
	_syncing = false
	synced.emit(ok)
	return ok


## "Reset all progress": start over on the server too.
func reset_cloud() -> void:
	if client == null:
		return
	var r := await call_rpc("cloud_reset", {"progress": Save.progress_snapshot()})
	if not r.has("error"):
		Save.cloud_apply(r, {})


func linked() -> Array:
	return Save.cloud().get("linked", [])


func last_sync_text() -> String:
	if client == null:
		return "Saved on this device only"
	var t := int(Save.cloud().get("last_sync", 0))
	if not online or t == 0:
		return "Offline. Your progress is safe here and backs up when you're online."
	var ago := int(Time.get_unix_time_from_system()) - t
	if ago < 60:
		return "Backed up just now"
	if ago < 3600:
		return "Backed up %d min ago" % (ago / 60)
	return "Backed up %d h ago" % (ago / 3600)


## A code another device can enter to join this account (15 minutes).
func make_code() -> String:
	await sync()
	var r := await call_rpc("cloud_code", {})
	return str(r.get("code", ""))


## Join the account that made `code`. This device's progress comes along.
func redeem_code(code: String) -> Dictionary:
	await sync()
	return await _finish_link(await call_rpc("cloud_link", {"provider": "code", "code": code, "device_id": Save.cloud()["device"]}))


## Link Google (web: ID token from Google Identity Services).
func link_google(id_token: String) -> Dictionary:
	await sync()
	return await _finish_link(await call_rpc("cloud_link", {"provider": "google", "token": id_token, "device_id": Save.cloud()["device"]}))


func _finish_link(r: Dictionary) -> Dictionary:
	if r.has("error"):
		return r
	if r.get("switched", false) and str(r.get("token", "")) != "":
		session = NakamaClient.restore_session(str(r["token"]))
		user_id = session.user_id
		if socket != null:
			socket.close()
			socket = null
		# The new account already holds this device's progress and coins.
		var c := Save.cloud()
		c["pending"] = []
		c["seeded"] = true
	await sync()
	account_changed.emit()
	return r


# ---------------------------------------------------------------- Google (web)

const GOOGLE_JS := """
(function(){
  window.abGoogle = {token: '', err: '', open: false};
  function start(clientId){
    var g = window.abGoogle; g.token=''; g.err=''; g.open=true;
    var wrap = document.getElementById('ab-google');
    if (wrap) wrap.remove();
    wrap = document.createElement('div');
    wrap.id = 'ab-google';
    wrap.style.cssText = 'position:fixed;inset:0;background:rgba(0,0,0,.45);display:flex;align-items:center;justify-content:center;z-index:9999';
    var card = document.createElement('div');
    card.style.cssText = 'background:#fff;border-radius:16px;padding:24px;display:flex;flex-direction:column;gap:14px;align-items:center;font-family:sans-serif';
    var btn = document.createElement('div');
    var close = document.createElement('button');
    close.textContent = 'Cancel';
    close.style.cssText = 'border:0;background:none;color:#555;font-size:16px;padding:8px';
    close.onclick = function(){ g.err='cancel'; g.open=false; wrap.remove(); };
    card.appendChild(btn); card.appendChild(close); wrap.appendChild(card);
    document.body.appendChild(wrap);
    function render(){
      google.accounts.id.initialize({client_id: clientId, callback: function(r){
        g.token = r.credential || ''; if (!g.token) g.err = 'no token';
        g.open=false; wrap.remove();
      }});
      google.accounts.id.renderButton(btn, {theme:'outline', size:'large', text:'continue_with', shape:'pill'});
    }
    if (window.google && google.accounts && google.accounts.id) { render(); return; }
    var s = document.createElement('script');
    s.src = 'https://accounts.google.com/gsi/client'; s.async = true;
    s.onload = render;
    s.onerror = function(){ g.err='load'; g.open=false; wrap.remove(); };
    document.head.appendChild(s);
  }
  window.abGoogleStart = start;
})();
"""


func google_available() -> bool:
	return client != null and OS.has_feature("web") and GOOGLE_WEB_CLIENT_ID != ""


## Shows Google's own sign-in button over the game, then links. Web only.
func sign_in_google() -> Dictionary:
	if not google_available():
		return {"error": "unavailable"}
	JavaScriptBridge.eval(GOOGLE_JS, true)
	JavaScriptBridge.eval("abGoogleStart(%s)" % JSON.stringify(GOOGLE_WEB_CLIENT_ID), true)
	var waited := 0.0
	while waited < 300.0:
		await get_tree().create_timer(0.3).timeout
		waited += 0.3
		var token := str(JavaScriptBridge.eval("window.abGoogle.token", true))
		var err := str(JavaScriptBridge.eval("window.abGoogle.err", true))
		if token != "" and token != "null":
			return await link_google(token)
		if err != "" and err != "null":
			return {"error": err}
	return {"error": "timeout"}
