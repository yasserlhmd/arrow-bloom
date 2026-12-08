"""Runs server/modules/iap.lua in Lua 5.1 (lupa) against a mock `nakama`
module: receipt checks (test tokens, replay) and Delete my data.
Usage: pip install lupa && python3 server/tests/test_iap.py"""
import json, os
from lupa import lua51

L = lua51.LuaRuntime(unpack_returned_tuples=True)
here = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(here, "..", "modules", "iap.lua")).read()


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


store, rpcs, deleted_accounts = {}, {}, []


def storage_read(reqs):
    out = []
    for r in to_py(reqs) or []:
        o = store.get((r["collection"], r["key"], r.get("user_id")))
        if o:
            out.append({"collection": r["collection"], "key": r["key"], "user_id": r.get("user_id"), "value": o})
    return to_lua(out)


def storage_write(objs):
    for o in to_py(objs):
        store[(o["collection"], o["key"], o["user_id"])] = o["value"]
    return to_lua([])


def storage_list(user, coll, limit, cursor):
    objs = [{"key": k[1]} for k in store if k[0] == coll and k[2] == user]
    return to_lua(objs), None


def storage_delete(objs):
    for o in to_py(objs):
        store.pop((o["collection"], o["key"], o["user_id"]), None)


nk = {
    "json_encode": lambda t: json.dumps(to_py(t)),
    "json_decode": lambda s: to_lua(json.loads(s)),
    "time": lambda: 1_765_000_000_000,
    "storage_read": storage_read, "storage_write": storage_write,
    "storage_list": storage_list, "storage_delete": storage_delete,
    "account_delete_id": lambda uid, recorded: deleted_accounts.append(uid),
    "register_rpc": lambda fn, name: rpcs.__setitem__(name, fn),
}
t = L.table()
for k, v in nk.items():
    t[k] = v
L.globals().package.loaded["nakama"] = t
L.execute(src)

fails = 0


def check(cond, msg):
    global fails
    if not cond:
        fails += 1
        print("FAIL", msg)


def call(name, user, payload, env=None):
    ctx = {"user_id": user, "env": env if env is not None else {"IAP_ALLOW_TEST": "1"}}
    try:
        return json.loads(rpcs[name](to_lua(ctx), json.dumps(payload)))
    except Exception as e:
        return {"error": str(e)}


r = call("verify_receipt", "u1", {"product": "coins_s", "token": "test:coins_s:1", "provider": "stub"})
check(r.get("ok") is True, f"test token accepted: {r}")
r = call("verify_receipt", "u1", {"product": "coins_s", "token": "test:coins_s:1", "provider": "stub"})
check(r.get("ok") is False and "used" in r.get("error", ""), f"same token twice refused: {r}")
r = call("verify_receipt", "u1", {"product": "coins_l", "token": "test:coins_s:2", "provider": "stub"})
check(r.get("ok") is False, f"token for another product refused: {r}")
r = call("verify_receipt", "u1", {"product": "coins_s", "token": "test:coins_s:3", "provider": "stub"}, env={})
check(r.get("ok") is False, f"test tokens off without IAP_ALLOW_TEST: {r}")
r = call("verify_receipt", "u1", {"product": "coins_s", "token": "abc", "provider": "google"})
check(r.get("ok") is False, f"real providers not set up yet: {r}")
r = call("verify_receipt", "u1", {"product": "bad product!", "token": "x", "provider": "stub"})
check(r.get("ok") is False, "bad product id refused")

store[("cloud", "save", "u1")] = {"x": 1}
store[("cloud", "save", "u2")] = {"x": 2}
r = call("account_delete", "u1", {})
check(r.get("ok") is True and r.get("deleted", 0) >= 2, f"delete my data: {r}")
check(not any(k[2] == "u1" for k in store), "u1 storage gone")
check(("cloud", "save", "u2") in store, "other players untouched")
check(deleted_accounts == ["u1"], "account deleted")

print(f"IAP failures={fails}")
raise SystemExit(1 if fails else 0)
