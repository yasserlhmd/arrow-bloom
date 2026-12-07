#!/usr/bin/env python3
"""End-to-end tests for the cloud save RPCs against a running Nakama.

    docker compose --env-file .env.local -p abtest up -d
    python3 server/test_cloud.py [http://127.0.0.1:7350]
"""
import base64
import json
import sys
import urllib.error
import urllib.request
import uuid

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://127.0.0.1:7350"
SERVER_KEY = "arrowbloom"
fails = 0


def call(method, path, body=None, token=None):
    req = urllib.request.Request(BASE + path, method=method)
    if token:
        req.add_header("Authorization", "Bearer " + token)
    else:
        req.add_header("Authorization", "Basic " + base64.b64encode((SERVER_KEY + ":").encode()).decode())
    data = json.dumps(body).encode() if body is not None else None
    req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, data) as r:
            return json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        raise RuntimeError(f"{method} {path}: {e.code} {e.read().decode()}")


def device_login(device_id):
    return call("POST", "/v2/account/authenticate/device?create=true", {"id": device_id})["token"]


def rpc(token, rid, payload):
    # Nakama wants the JSON payload as a JSON string.
    out = call("POST", f"/v2/rpc/{rid}", json.dumps(payload), token)
    return json.loads(out.get("payload") or "{}")


def wallet(token):
    acc = call("GET", "/v2/account", token=token)
    return json.loads(acc.get("wallet") or "{}")


def check(name, cond, extra=""):
    global fails
    print(("ok   " if cond else "FAIL ") + name + (f"  ({extra})" if extra and not cond else ""))
    if not cond:
        fails += 1


def ev(d, r="play", k=""):
    e = {"id": str(uuid.uuid4()), "r": r, "d": d}
    if k:
        e["k"] = k
    return e


# --- new guest, no local history: starting amounts
dev_a = "test-" + str(uuid.uuid4())
ta = device_login(dev_a)
r = rpc(ta, "cloud_sync", {"progress": {"t": 1, "level": 1}, "events": []})
check("fresh guest gets starting wallet", r["wallet"]["coins"] == 50 and r["wallet"]["hints"] == 3, r)
check("reward amount reported", r.get("reward") == 100, r)

# --- old local save seeds once, capped
dev_b = "test-" + str(uuid.uuid4())
tb = device_login(dev_b)
r = rpc(tb, "cloud_sync", {"progress": {"t": 5, "level": 12, "stars": {"1": 3, "2": 2}},
                           "events": [], "seed": {"coins": 999999, "hints": 7, "magnets": 2}})
check("seed is capped", r["wallet"]["coins"] == 50000 and r["wallet"]["hints"] == 7 and r["wallet"]["magnets"] == 2, r["wallet"])
r = rpc(tb, "cloud_sync", {"progress": {}, "events": [], "seed": {"coins": 5}})
check("seed only once", r["wallet"]["coins"] == 50000, r["wallet"])
check("nakama wallet matches", wallet(tb).get("coins") == 50000, wallet(tb))

# --- events: apply, dedupe by id, dedupe by key, reject overspend
e1 = ev({"coins": 30})
e2 = ev({"coins": 25}, k="gift:2026-12-07")
e3 = ev({"coins": 25}, k="gift:2026-12-07")
e4 = ev({"hints": -1})
r = rpc(ta, "cloud_sync", {"progress": {}, "events": [e1, e2, e3, e4]})
check("events applied once", r["wallet"]["coins"] == 50 + 30 + 25 and r["wallet"]["hints"] == 2, r["wallet"])
check("all accepted", len(r["accepted"]) == 4 and not r["rejected"], r)
r = rpc(ta, "cloud_sync", {"progress": {}, "events": [e1, e2]})
check("resent events ignored", r["wallet"]["coins"] == 105, r["wallet"])
r = rpc(ta, "cloud_sync", {"progress": {}, "events": [ev({"coins": -1000})]})
check("overspend rejected", len(r["rejected"]) == 1 and r["wallet"]["coins"] == 105, r)
r = rpc(ta, "cloud_sync", {"progress": {}, "events": [ev({"coins": 999999})]})
check("edited coins rejected", len(r["rejected"]) == 1 and r["wallet"]["coins"] == 105, r)
r = rpc(ta, "cloud_sync", {"progress": {}, "events": [ev({"coins": 1000, "hints": 5}, r="purchase")]})
check("test purchase allowed", r["wallet"]["coins"] == 1105 and r["wallet"]["hints"] == 7, r["wallet"])
r = rpc(ta, "cloud_sync", {"progress": {}, "events": [ev({"coins": 1}, k="streak:3:2026-12-05")]})

# --- progress merge never goes backwards
p1 = {"t": 10, "level": 8, "stars": {"1": 3, "5": 1}, "pictures": {"cat": True}, "daily_done": ["2026-12-05", "2026-12-06"],
      "streak": 2, "tips": {"zoom": True}, "owned_themes": ["mint"], "trained": True, "settings": {"music": 0.5}}
rpc(ta, "cloud_sync", {"progress": p1, "events": []})
p2 = {"t": 20, "level": 3, "stars": {"1": 1, "5": 3, "2": 2}, "pictures": {"flower": True}, "daily_done": ["2026-12-07"],
      "streak": 1, "tips": {}, "owned_themes": ["dusk"], "trained": False, "settings": {"music": 0.9}}
m = rpc(ta, "cloud_sync", {"progress": p2, "events": []})["progress"]
check("level max", m["level"] == 8, m)
check("stars max per level", m["stars"] == {"1": 3, "5": 3, "2": 2}, m["stars"])
check("pictures union", set(m["pictures"]) == {"cat", "flower"}, m["pictures"])
check("dailies union", m["daily_done"] == ["2026-12-05", "2026-12-06", "2026-12-07"], m["daily_done"])
check("streak from latest daily", m["streak"] == 1, m["streak"])
check("themes union", sorted(m["owned_themes"]) == ["dusk", "mint"], m["owned_themes"])
check("trained kept", m["trained"] is True)
check("newer settings win", m["settings"]["music"] == 0.9, m["settings"])

# --- link code: device B joins A's account; B's coins come along, shared one-time rewards count once
code = rpc(ta, "cloud_code", {})["code"]
check("code made", len(code) == 8, code)
dev_c = "test-" + str(uuid.uuid4())
tc = device_login(dev_c)
rpc(tc, "cloud_sync", {"progress": {"t": 3, "level": 20, "pictures": {"tree": True}}, "events": [
    ev({"coins": 25}, k="gift:2026-12-07"),   # A already got this gift
    ev({"coins": 40}),
]})
c_wallet = rpc(tc, "cloud_sync", {"progress": {}, "events": []})["wallet"]
check("guest C wallet", c_wallet["coins"] == 50 + 25 + 40, c_wallet)
a_before = rpc(ta, "cloud_sync", {"progress": {}, "events": []})["wallet"]["coins"]
r = rpc(tc, "cloud_link", {"provider": "code", "code": code, "device_id": dev_c})
check("code switches account", r.get("switched") and r.get("token"), r)
t2 = r["token"]
r2 = rpc(t2, "cloud_sync", {"progress": {}, "events": []})
check("coins added, shared gift once", r2["wallet"]["coins"] == a_before + 115 - 25, (a_before, r2["wallet"]))
check("progress merged", r2["progress"]["level"] == 20 and "tree" in r2["progress"]["pictures"], r2["progress"])
t_again = device_login(dev_c)
r3 = rpc(t_again, "cloud_sync", {"progress": {}, "events": []})
check("device C now logs in to A's account", r3["wallet"]["coins"] == r2["wallet"]["coins"], r3["wallet"])
check("old guest emptied", wallet(tc).get("coins", 0) == 0, wallet(tc))
r = rpc(t_again, "cloud_link", {"provider": "code", "code": code, "device_id": dev_c})
check("code works only once", r.get("error") == "code", r)

# --- bad google token is refused cleanly
r = rpc(ta, "cloud_link", {"provider": "google", "token": "not-a-token", "device_id": dev_a})
check("bad google token refused", r.get("error") == "token", r)

# --- moderators group exists
g = call("GET", "/v2/group?name=moderators&limit=1", token=ta)
check("moderators group", any(x["name"] == "moderators" for x in g.get("groups", [])), g)

# --- reset starts over, link reward can't be farmed
r = rpc(tb, "cloud_reset", {"progress": {"t": 99, "level": 1}})
check("reset wallet", r["wallet"]["coins"] == 50 and r["wallet"]["hints"] == 3, r["wallet"])
r = rpc(tb, "cloud_sync", {"progress": {"t": 100, "level": 2}, "events": []})
check("reset progress", r["progress"]["level"] == 2 and not r["progress"].get("stars"), r["progress"])

print("failures=%d" % fails)
sys.exit(1 if fails else 0)
