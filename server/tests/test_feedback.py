"""Runs server/modules/feedback.lua in Lua 5.1 (lupa) against a mock `nakama`
module. Usage: pip install lupa && python3 server/tests/test_feedback.py"""
import json, os, sys
from lupa import lua51

L = lua51.LuaRuntime(unpack_returned_tuples=True)
here = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(here, "..", "modules", "feedback.lua")).read()


def to_py(v):
    if lua51.lua_type(v) == "table":
        keys = list(v.keys())
        if keys and all(isinstance(k, int) for k in keys) and sorted(keys) == list(range(1, len(keys) + 1)):
            return [to_py(v[k]) for k in sorted(keys)]
        return {str(k): to_py(v[k]) for k in keys} if keys else {}
    return v


def to_lua(v):
    if isinstance(v, (dict, list)):
        t = L.table()
        for k, x in (v.items() if isinstance(v, dict) else enumerate(v, 1)):
            t[k] = to_lua(x)
        return t
    return v


store, rpcs = {}, {}


def storage_read(reqs):
    out = []
    for r in to_py(reqs) or []:
        o = store.get((r["collection"], r["key"], r.get("user_id")))
        if o:
            out.append({"collection": r["collection"], "key": r["key"], "user_id": r.get("user_id"), "value": o["value"], "version": o["version"]})
    return to_lua(out)


def storage_write(objs):
    for o in to_py(objs):
        k = (o["collection"], o["key"], o["user_id"])
        cur = store.get(k)
        if o.get("version") not in (None, "*") and (cur is None or cur["version"] != o["version"]):
            raise Exception("version conflict")
        store[k] = {"value": o["value"], "version": str(int(cur["version"]) + 1 if cur else 1)}
    return to_lua([])


nk = {
    "json_encode": lambda t: json.dumps(to_py(t)),
    "json_decode": lambda s: to_lua(json.loads(s)),
    "time": lambda: 1_765_000_000_000,
    "storage_read": storage_read, "storage_write": storage_write,
    "register_rpc": lambda fn, name: rpcs.__setitem__(name, fn),
}
t = L.table()
for k, v in nk.items():
    t[k] = v
L.globals().package.loaded["nakama"] = t
M = L.execute(src)

fails = 0


def check(cond, msg):
    global fails
    if not cond:
        fails += 1
        print("FAIL", msg)


def call(user, payload):
    try:
        return json.loads(rpcs["feedback"](to_lua({"user_id": user}), json.dumps(payload)))
    except Exception as e:
        return {"error": str(e)}


item = {"id": "1765000000-42", "note": "Level 12 is too hard " + "x" * 2000, "rating": 9, "level": "12",
        "mode": "level", "progress": 14, "version": "0.8.4", "channel": "beta", "build": "abc1234",
        "device": "Android 14, Chrome 131", "t": 1765000000}
check(call("alice", item).get("ok"), "accepted")
saved = store[("feedback", "1765000000-42", "alice")]["value"]
check(len(saved["note"]) == 1000, "note capped")
check(saved["rating"] == 0, "bad rating dropped")
check(saved["channel"] == "beta" and saved["level"] == "12", "fields kept")
check(call("alice", item).get("again"), "same id twice is stored once")
check("error" in call("alice", {"id": "2", "note": "", "rating": 0}), "empty refused")
check(call("alice", {"id": "3", "rating": 4}).get("ok"), "rating alone is fine")
check("error" in call(None, {"id": "4", "note": "hi"}), "needs login")
n = 0
for i in range(40):
    if call("bob", {"id": "b%d" % i, "note": "spam"}).get("ok"):
        n += 1
check(n == 30, "daily limit 30, got %d" % n)
print("FEEDBACK failures=%d" % fails)
sys.exit(1 if fails else 0)
