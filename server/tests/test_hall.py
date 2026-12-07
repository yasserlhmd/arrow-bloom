"""Runs server/modules/hall.lua in Lua 5.1 (lupa) against a mock `nakama`
module: board-code decoding, solving, publishing and stat aggregation.
Usage: pip install lupa && python3 server/tests/test_hall.py [codes.json]
codes.json (optional) comes from the Godot smoke test: [{code, arrows, waves}]."""
import base64, hashlib, json, os, sys, time
from lupa import lua51

L = lua51.LuaRuntime(unpack_returned_tuples=True)
here = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(here, "..", "modules", "hall.lua")).read()

def to_py(v):
    if lua51.lua_type(v) == "table":
        keys = list(v.keys())
        if keys and all(isinstance(k, int) for k in keys) and sorted(keys) == list(range(1, len(keys) + 1)):
            return [to_py(v[k]) for k in sorted(keys)]
        if not keys:
            return {}
        return {str(k): to_py(v[k]) for k in keys}
    return v

def to_lua(v):
    if isinstance(v, dict):
        t = L.table()
        for k, x in v.items():
            t[k] = to_lua(x)
        return t
    if isinstance(v, list):
        t = L.table()
        for i, x in enumerate(v):
            t[i + 1] = to_lua(x)
        return t
    return v

store = {}   # (collection, key, user) -> {value, version}
rpcs = {}
clock = [1_765_000_000_000]

def storage_read(reqs):
    out = []
    for r in to_py(reqs) or []:
        for (c, k, u), obj in store.items():
            if c == r["collection"] and k == r["key"] and (r.get("user_id") in (None, u)):
                out.append({"collection": c, "key": k, "user_id": u, "value": json.loads(obj["value"]), "version": obj["version"]})
                break
    return to_lua(out)

def storage_write(objs):
    for o in to_py(objs):
        key = (o["collection"], o["key"], o["user_id"])
        cur = store.get(key)
        ver = o.get("version")
        if ver not in (None, "*") and (cur is None or cur["version"] != ver):
            raise Exception("version conflict")
        n = (int(cur["version"]) + 1) if cur else 1
        store[key] = {"value": json.dumps(o["value"]), "version": str(n)}
    return to_lua([])

def storage_list(user, coll, limit, cursor):
    items = [{"collection": c, "key": k, "user_id": u, "value": json.loads(o["value"])} for (c, k, u), o in sorted(store.items()) if c == coll and (user is None or u == user)]
    return to_lua(items[:limit]), None

def storage_delete(objs):
    for o in to_py(objs):
        store.pop((o["collection"], o["key"], o["user_id"]), None)

groups = {}
nk = {
    "base64url_decode": lambda s: base64.urlsafe_b64decode(s + "=" * (-len(s) % 4)),
    "sha256_hash": lambda s: hashlib.sha256(s.encode()).hexdigest(),
    "json_encode": lambda t: json.dumps(to_py(t)),
    "json_decode": lambda s: to_lua(json.loads(s)),
    "time": lambda: clock[0],
    "storage_read": storage_read, "storage_write": storage_write,
    "storage_list": storage_list, "storage_delete": storage_delete,
    "account_get_id": lambda uid: to_lua({"user": {"display_name": "P-" + uid}}),
    "user_groups_list": lambda uid, n: to_lua([{"group": {"name": g}, "state": 2} for g in groups.get(uid, [])]),
    "register_rpc": lambda fn, name: rpcs.__setitem__(name, fn),
}
nk_table = to_lua({})
for k, v in nk.items():
    nk_table[k] = v
L.globals().package.loaded["nakama"] = nk_table
# Lua 5.1 lacks string.byte with huge ranges? fine. Load the module.
M = L.execute(src)

fails = 0
def check(cond, msg):
    global fails
    if not cond:
        fails += 1
        print("FAIL", msg)

def call(name, user, payload):
    ctx = to_lua({"user_id": user, "env": {}})
    return json.loads(rpcs[name](ctx, json.dumps(payload)))

codes = []
if len(sys.argv) > 1:
    codes = json.load(open(sys.argv[1]))
for c in codes:
    b = M.decode(c["code"])
    b = b[0] if isinstance(b, tuple) else b
    check(b is not None, "decode " + c["code"][:20])
    if b is not None:
        check(len(b["arrows"]) == c["arrows"], "arrow count")
        w = M.solve(b)
        check(w == c["waves"], "waves %s vs %s" % (w, c["waves"]))
bad = M.decode("AQIDBAU")
check((bad[0] if isinstance(bad, tuple) else bad) is None, "garbage refused")

if codes:
    code = codes[0]["code"]
    r = call("hall_publish", "alice", {"code": code, "name": "Spiral", "by": "Alice"})
    bid = r["id"]
    check(call("hall_publish", "bob", {"code": code})["existed"], "duplicate publish")
    # Bob: plays twice, wins on try 2, likes. Carol: wins first try. Dan: plays, quits, reports.
    call("hall_stat", "bob", {"id": bid, "played": True})
    call("hall_stat", "bob", {"id": bid, "played": True})
    call("hall_stat", "bob", {"id": bid, "won": True, "liked": True})
    call("hall_stat", "carol", {"id": bid, "played": True})
    call("hall_stat", "carol", {"id": bid, "won": True, "shared": True})
    call("hall_stat", "dan", {"id": bid, "played": True})
    call("hall_stat", "dan", {"id": bid, "reported": True})
    lst = call("hall_list", "bob", {})
    check(len(lst["boards"]) == 1, "list")
    a = lst["boards"][0]["agg"]
    want = {"players": 3, "plays": 4, "finishers": 2, "first_try": 1, "likes": 1, "reports": 1, "replays": 1, "shares": 1}
    for k, v in want.items():
        check(a[k] == v, "agg %s = %s, want %s" % (k, a[k], v))
    check(a["wk"]["players"] == 3, "week players %s" % a["wk"])
    check(lst["boards"][0]["mine"]["l"] is True, "mine")
    # Unliking lowers likes; a new week starts a fresh weekly summary.
    call("hall_stat", "bob", {"id": bid, "liked": False})
    clock[0] += 8 * 86400 * 1000
    call("hall_stat", "carol", {"id": bid, "played": True})
    a = call("hall_list", "x", {})["boards"][0]["agg"]
    check(a["likes"] == 0 and a["plays"] == 5 and a["wk"]["players"] == 1, "unlike/new week %s" % a)
    # Review: only moderators.
    try:
        call("hall_review", "bob", {"id": bid, "ok": True})
        check(False, "non-moderator review allowed")
    except Exception:
        pass
    groups["mod"] = ["moderators"]
    call("hall_review", "mod", {"id": bid, "ok": True})
    a = call("hall_list", "x", {})["boards"][0]["agg"]
    check(a["reviewed"] is True and a["reports"] == 0, "review")
    # Unsolvable boards are refused.
    if len(codes) > 1 and codes[-1].get("stuck"):
        try:
            call("hall_publish", "eve", {"code": codes[-1]["code"]})
            check(False, "unsolvable published")
        except Exception:
            pass
print("hall.lua tests:", len(codes), "codes,", "failures=%d" % fails)
sys.exit(1 if fails else 0)
