# Arrow Bloom game server

Self-hosted [Nakama](https://heroiclabs.com/docs/nakama/) 3.42 + Postgres 16 behind
Caddy (automatic HTTPS). One small DigitalOcean droplet runs everything: cloud save
now, and multiplayer, friends and the Puzzle Hall as those land.

## How it gets to DigitalOcean

1. Save a DigitalOcean API token as the repository secret `DIGITALOCEAN_TOKEN`
   (scopes: droplet, firewall, tag). Optional: `NAKAMA_CONSOLE_PASSWORD` for the
   admin console.
2. The **Game server** workflow (`.github/workflows/server.yml`) runs the tests, then
   `tools/provision_server.py` creates the droplet once (tag `arrow-bloom-server`,
   fra1, s-1vcpu-1gb, ~$6/month) with `droplet-setup.sh` as first-boot script, plus a
   firewall that opens only 80, 443 and 7351. Running it again just checks health.
3. The droplet pulls this repo every 2 minutes and reloads Nakama when anything in
   `server/` changes. No SSH, no manual deploys. Database backups run nightly into
   `/var/backups/arrow-bloom` (7 kept).

Address: `https://<ip-with-dashes>.sslip.io` until a domain is chosen. To use your
own, point an A record at the droplet IP, put the name in `server/domain.txt`, and
merge; Caddy fetches the certificate. Then update `SERVER_URL` in
`game/scripts/net/backend.gd`.

Admin console: `https://<host>:7351`, user `admin`.

## Code

- `modules/*.lua`: server logic, loaded automatically. `cloud.lua` is cloud save,
  `core.lua` has shared setup (the `moderators` group, `ping`). Other features add
  their own file.
- Game side: `game/scripts/net/backend.gd` (autoload `Backend`) logs in a device
  guest account and syncs; `game/scripts/save.gd` journals wallet changes and merges
  progress.

### Cloud save rules

- **Guest first**: a device id login, created silently. Android's id survives a
  reinstall.
- **Progress merge** never goes backwards: highest level, best stars per level,
  union of pictures, tips, themes and dailies, streak from the side with the latest
  daily. The same rules live in `cloud.lua` `merge` and `save.gd` `merge_progress`.
- **Wallet** (coins, hints, magnets, xrays, freezes) is the Nakama wallet. The game
  sends each change as an event; the server drops repeats (same id, or a one-time
  key like `gift:<date>` already paid), refuses overspending and gains above the
  daily caps, and returns the true balance. An edited save file is corrected on the
  next sync.
- **Link later**: Google (web, needs `GOOGLE_WEB_CLIENT_ID`) or a one-time 8-letter
  code from another device. If the login already has an account, the guest is
  merged into it; shared one-time rewards count once. First link pays 100 coins.

## Run locally

```
cd server
docker compose --env-file .env.ci -p dev up -d --wait
python3 test_cloud.py
cd .. && godot --headless --path game res://tests/cloud_test.tscn -- --server=http://127.0.0.1:7350
```
Play against it with `godot --path game -- --server=http://127.0.0.1:7350`.
