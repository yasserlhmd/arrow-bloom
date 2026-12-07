#!/usr/bin/env python3
"""Create (once) the Arrow Bloom game server on DigitalOcean and wait until
it answers over HTTPS. Safe to run again: it finds the existing droplet.

Env: DIGITALOCEAN_TOKEN (required), NAKAMA_CONSOLE_PASSWORD (optional),
     GITHUB_REPOSITORY, BRANCH, REGION (fra1), SIZE (s-1vcpu-1gb).
Prints SERVER_URL=https://... and writes it to $GITHUB_OUTPUT if set.
"""
import json
import os
import sys
import time
import urllib.error
import urllib.request

API = "https://api.digitalocean.com/v2"
TAG = "arrow-bloom-server"
TOKEN = os.environ.get("DIGITALOCEAN_TOKEN", "").strip()


def do(method, path, body=None):
    req = urllib.request.Request(API + path, method=method)
    req.add_header("Authorization", "Bearer " + TOKEN)
    req.add_header("Content-Type", "application/json")
    data = json.dumps(body).encode() if body is not None else None
    try:
        with urllib.request.urlopen(req, data, timeout=30) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        sys.exit(f"DigitalOcean {method} {path} failed: {e.code} {e.read().decode()[:400]}")


def public_ip(d):
    for n in d.get("networks", {}).get("v4", []):
        if n.get("type") == "public":
            return n["ip_address"]
    return ""


def main():
    if not TOKEN:
        print("::warning::DIGITALOCEAN_TOKEN secret is not set; skipping server setup.")
        return
    repo = os.environ.get("GITHUB_REPOSITORY", "yasserlhmd/arrow-bloom")
    branch = os.environ.get("BRANCH", "main")
    droplets = do("GET", f"/droplets?tag_name={TAG}").get("droplets", [])
    if droplets:
        d = droplets[0]
        print(f"Found droplet {d['id']} ({d['status']})")
    else:
        here = os.path.dirname(os.path.abspath(__file__))
        script = open(os.path.join(here, "..", "server", "droplet-setup.sh")).read()
        script = (script.replace("__REPO__", repo).replace("__BRANCH__", branch)
                  .replace("__CONSOLE_PASSWORD__", os.environ.get("NAKAMA_CONSOLE_PASSWORD", "").replace("'", "")))
        d = do("POST", "/droplets", {
            "name": "arrow-bloom-server",
            "region": os.environ.get("REGION", "fra1"),
            "size": os.environ.get("SIZE", "s-1vcpu-1gb"),
            "image": "ubuntu-24-04-x64",
            "tags": [TAG],
            "monitoring": True,
            "user_data": script,
        })["droplet"]
        print(f"Created droplet {d['id']}")
    ip = public_ip(d)
    for _ in range(60):
        if ip and d.get("status") == "active":
            break
        time.sleep(5)
        d = do("GET", f"/droplets/{d['id']}")["droplet"]
        ip = public_ip(d)
    if not ip:
        sys.exit("Droplet has no public IP yet")
    fws = [f for f in do("GET", "/firewalls").get("firewalls", []) if f["name"] == "arrow-bloom-fw"]
    if not fws:
        anywhere = {"addresses": ["0.0.0.0/0", "::/0"]}
        do("POST", "/firewalls", {
            "name": "arrow-bloom-fw",
            "tags": [TAG],
            "inbound_rules": [
                {"protocol": "tcp", "ports": p, "sources": anywhere} for p in ("80", "443", "7351")
            ] + [{"protocol": "icmp", "sources": anywhere}],
            "outbound_rules": [
                {"protocol": proto, "ports": "all", "destinations": anywhere} for proto in ("tcp", "udp")
            ] + [{"protocol": "icmp", "destinations": anywhere}],
        })
        print("Created firewall arrow-bloom-fw (80, 443, 7351 open)")
    host = ip.replace(".", "-") + ".sslip.io"
    try:
        domain = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "server", "domain.txt")).read().strip()
        if domain:
            host = domain
    except FileNotFoundError:
        pass
    url = "https://" + host
    print(f"Droplet IP {ip}; waiting for {url}/healthcheck (first boot takes ~5 min)")
    deadline = time.time() + 15 * 60
    last = ""
    while time.time() < deadline:
        try:
            with urllib.request.urlopen(url + "/healthcheck", timeout=10) as r:
                if r.status == 200:
                    print("Server is up")
                    break
        except Exception as e:  # noqa: BLE001
            last = str(e)
        time.sleep(15)
    else:
        print(f"::warning::{url} did not answer within 15 minutes ({last}). It may still be starting.")
    print(f"SERVER_URL={url}")
    out = os.environ.get("GITHUB_OUTPUT")
    if out:
        with open(out, "a") as f:
            f.write(f"server_url={url}\n")
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as f:
            f.write(f"### Game server\n\n{url}\n\nConsole: {url}:7351 (user admin)\n")


if __name__ == "__main__":
    main()
