#!/bin/bash
# First-boot setup for the Arrow Bloom game server droplet (DigitalOcean
# user data). tools/provision_server.py fills in the __PLACEHOLDERS__.
# Installs Docker, starts Postgres + Nakama + Caddy, and keeps the server
# code in step with the repo every 2 minutes. No SSH needed.
set -eux
export DEBIAN_FRONTEND=noninteractive
REPO=__REPO__
BRANCH=__BRANCH__

# 2 GB swap: Nakama + Postgres fit a 1 GB droplet with room to spare.
if [ ! -f /swapfile ]; then
  fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

apt-get update -q
apt-get install -yq ca-certificates curl git openssl
curl -fsSL https://get.docker.com | sh

git clone --branch "$BRANCH" "https://github.com/$REPO" /opt/arrow-bloom
echo "$BRANCH" > /opt/arrow-bloom-branch
cd /opt/arrow-bloom/server

IP=$(curl -s http://169.254.169.254/metadata/v1/interfaces/public/0/ipv4/address)
HOST="$(echo "$IP" | tr . -).sslip.io"
if [ -s domain.txt ]; then HOST=$(tr -d ' \n' < domain.txt); fi
gen() { openssl rand -hex 24; }
CONSOLE_PASSWORD='__CONSOLE_PASSWORD__'
if [ -z "$CONSOLE_PASSWORD" ]; then CONSOLE_PASSWORD=$(gen); fi
umask 077
cat > .env <<ENV
PG_PASSWORD=$(gen)
SESSION_KEY=$(gen)
REFRESH_KEY=$(gen)
HTTP_KEY=$(gen)
CONSOLE_KEY=$(gen)
CONSOLE_PASSWORD=$CONSOLE_PASSWORD
NAKAMA_HOST=$HOST
ALLOW_TEST_PURCHASES=true
ENV
umask 022

docker compose --profile https up -d

# Auto-update from the repo.
cat > /usr/local/bin/arrow-bloom-update <<'UPD'
#!/bin/bash
set -eu
cd /opt/arrow-bloom
git fetch -q origin
TARGET=origin/main
if ! git cat-file -e origin/main:server/docker-compose.yml 2>/dev/null; then
  TARGET="origin/$(cat /opt/arrow-bloom-branch)"
fi
OLD=$(git rev-parse HEAD)
git reset -q --hard "$TARGET"
NEW=$(git rev-parse HEAD)
cd server
if [ -s domain.txt ]; then
  WANT=$(tr -d ' \n' < domain.txt)
  if ! grep -q "^NAKAMA_HOST=$WANT$" .env; then
    sed -i "s/^NAKAMA_HOST=.*/NAKAMA_HOST=$WANT/" .env
    docker compose --profile https up -d --force-recreate caddy
  fi
fi
if [ "$OLD" != "$NEW" ] && ! git diff --quiet "$OLD" "$NEW" -- .; then
  docker compose --profile https pull -q
  docker compose --profile https up -d --remove-orphans
  docker compose restart nakama
  echo "updated to $NEW"
fi
UPD
chmod +x /usr/local/bin/arrow-bloom-update
cat > /etc/systemd/system/arrow-bloom-update.service <<'UNIT'
[Unit]
Description=Pull Arrow Bloom server code and reload
[Service]
Type=oneshot
ExecStart=/usr/local/bin/arrow-bloom-update
UNIT
cat > /etc/systemd/system/arrow-bloom-update.timer <<'UNIT'
[Unit]
Description=Check for Arrow Bloom server updates every 2 minutes
[Timer]
OnBootSec=2min
OnUnitActiveSec=2min
[Install]
WantedBy=timers.target
UNIT

# Nightly database backup, 7 days kept, in /var/backups/arrow-bloom.
mkdir -p /var/backups/arrow-bloom
cat > /etc/cron.daily/arrow-bloom-backup <<'BAK'
#!/bin/bash
cd /opt/arrow-bloom/server
docker compose exec -T postgres pg_dump -U postgres nakama | gzip > /var/backups/arrow-bloom/nakama-$(date +%F).sql.gz
find /var/backups/arrow-bloom -name '*.sql.gz' -mtime +7 -delete
BAK
chmod +x /etc/cron.daily/arrow-bloom-backup

systemctl daemon-reload
systemctl enable --now arrow-bloom-update.timer
echo "arrow-bloom setup done: https://$HOST"
