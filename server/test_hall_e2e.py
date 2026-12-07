#!/usr/bin/env python3
"""End-to-end test for the Puzzle Hall RPCs (server/modules/hall.lua) against
a running Nakama.

    cd server && docker compose --env-file .env.ci -p dev up -d --wait
    python3 server/test_hall_e2e.py codes.json [http://127.0.0.1:7350]

codes.json: server/tests/hall_codes.json, or fresh from the Godot smoke test (HALL_CODES_OUT=...)."""
import base64, json, sys, urllib.error, urllib.request, uuid

codes = json.load(open(sys.argv[1]))
BASE = sys.argv[2] if len(sys.argv) > 2 else "http://127.0.0.1:7350"
fails = 0


def call(method, path, body=None, token=None):
    req = urllib.request.Request(BASE + path, method=method)
    auth = "Bearer " + token if token else "Basic " + base64.b64encode(b"arrowbloom:").decode()
    req.add_header("Authorization", auth)
    req.add_header("Content-Type", "application/json")
    data = json.dumps(body).encode() if body is not None else None
    try:
        with urllib.request.urlopen(req, data) as r:
            return json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        raise RuntimeError(f"{e.code} {e.read().decode()}")


def login():
    return call("POST", "/v2/account/authenticate/device?create=true", {"id": str(uuid.uuid4())})["token"]


def rpc(token, rid, payload):
    out = call("POST", f"/v2/rpc/{rid}", json.dumps(payload), token)
    return json.loads(out.get("payload") or "{}")


def check(name, cond, extra=""):
    global fails
    print(("ok   " if cond else "FAIL ") + name, extra if not cond else "")
    fails += 0 if cond else 1


alice, bob, carol, dan = login(), login(), login(), login()
good = [c for c in codes if not c.get("stuck")]
stuck = [c for c in codes if c.get("stuck")]
r = rpc(alice, "hall_publish", {"code": good[0]["code"], "name": "Spiral", "by": "Alice"})
bid = r.get("id")
check("publish", bool(bid), r)
r2 = rpc(bob, "hall_publish", {"code": good[0]["code"], "name": "Copy"})
# Re-runs against the same server find the board already there: compare deltas.
before = {}
for b in rpc(alice, "hall_list", {}).get("boards", []):
    if b["id"] == bid:
        before = b["agg"]
check("duplicate returns existing id", r2.get("id") == bid and r2.get("existed"), r2)
for c in stuck:
    try:
        rpc(alice, "hall_publish", {"code": c["code"], "name": "Loop"})
        check("unsolvable refused", False)
    except RuntimeError as e:
        check("unsolvable refused", "not solvable" in str(e), e)
try:
    rpc(alice, "hall_publish", {"code": "AQIDBAUGBwgJ", "name": "x"})
    check("garbage refused", False)
except RuntimeError:
    check("garbage refused", True)

rpc(bob, "hall_stat", {"id": bid, "played": True})
rpc(bob, "hall_stat", {"id": bid, "played": True})
rpc(bob, "hall_stat", {"id": bid, "won": True, "liked": True})
rpc(carol, "hall_stat", {"id": bid, "played": True})
rpc(carol, "hall_stat", {"id": bid, "won": True, "shared": True})
rpc(dan, "hall_stat", {"id": bid, "played": True})
rpc(dan, "hall_stat", {"id": bid, "reported": True})
lst = rpc(bob, "hall_list", {})
mine = [b for b in lst.get("boards", []) if b["id"] == bid]
check("listed", len(mine) == 1, lst)
if mine:
    b = mine[0]
    a = b["agg"]
    want = {"players": 3, "plays": 4, "finishers": 2, "first_try": 1, "likes": 1, "reports": 1, "replays": 1, "shares": 1}
    check("aggregate", all(a.get(k) - before.get(k, 0) == v for k, v in want.items()), a)
    check("weekly aggregate", a.get("wk", {}).get("players") - before.get("wk", {}).get("players", 0) == 3, a.get("wk"))
    check("own record", b.get("mine", {}).get("l") is True, b.get("mine"))
    check("board fields", b.get("name") in ("Spiral",) and b.get("by") == "Alice" and b.get("arrows") == good[0]["arrows"], b)
try:
    rpc(bob, "hall_review", {"id": bid, "ok": True})
    check("review needs moderator", False)
except RuntimeError:
    check("review needs moderator", True)
try:
    rpc(bob, "hall_stat", {"id": "nope", "played": True})
    check("stat on unknown board refused", False)
except RuntimeError:
    check("stat on unknown board refused", True)
print("hall e2e failures=%d" % fails)
sys.exit(1 if fails else 0)
