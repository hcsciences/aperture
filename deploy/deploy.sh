#!/usr/bin/env bash
# Builds a release and deploys it to a host over SSH as a systemd user service.
#
#   deploy/deploy.sh                  # build, ship to "goes", restart
#   SKIP_BUILD=1 deploy/deploy.sh     # ship the last build
#   DEPLOY_HOST=otherhost deploy/deploy.sh
#
# On first deploy it writes ~/aperture/aperture.env on the host with a fresh
# SECRET_KEY_BASE. Edit that file to change the host name, port or paths.
set -euo pipefail

HOST="${DEPLOY_HOST:-goes}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/deploy/out"

if [[ -z "${SKIP_BUILD:-}" ]]; then
  rm -rf "$OUT"
  docker build --platform linux/amd64 -f "$ROOT/deploy/Dockerfile.build" --output "$OUT" "$ROOT"
fi

TARBALL="$(ls "$OUT"/aperture-*.tar.gz | head -1)"
STAMP="$(date -u +%Y%m%d%H%M%S)"
echo "Deploying $(basename "$TARBALL") to $HOST as release $STAMP"

ssh "$HOST" "mkdir -p ~/aperture/releases ~/aperture/data/media ~/.config/systemd/user"
scp -q "$TARBALL" "$HOST:~/aperture/aperture.tar.gz"
scp -q "$ROOT/deploy/aperture.service" "$HOST:~/.config/systemd/user/aperture.service"

ssh "$HOST" STAMP="$STAMP" bash -s <<'REMOTE'
set -euo pipefail
cd ~/aperture
mkdir -p "releases/$STAMP"
tar -xzf aperture.tar.gz -C "releases/$STAMP"
rm aperture.tar.gz

if [[ ! -f aperture.env ]]; then
  TS_NAME="$(tailscale status --json 2>/dev/null | python3 -c 'import json,sys; print(json.load(sys.stdin)["Self"]["DNSName"].rstrip("."))' 2>/dev/null || hostname -f)"
  TS_IP="$(tailscale ip -4 2>/dev/null | head -1 || echo 127.0.0.1)"
  umask 077
  cat > aperture.env <<ENV
PHX_SERVER=true
PHX_HOST=$TS_NAME
# Until Tailscale Serve fronts the app with HTTPS, listen on the tailnet IP over HTTP.
# With "sudo tailscale serve --bg --https=10443 http://127.0.0.1:4100", switch to:
#   BIND_IP=127.0.0.1  PUBLIC_SCHEME=https  PUBLIC_PORT=10443
BIND_IP=$TS_IP
PORT=4100
PUBLIC_SCHEME=http
PUBLIC_PORT=4100
DATABASE_PATH=$HOME/aperture/data/aperture.db
MEDIA_ROOT=$HOME/aperture/data/media
SECRET_KEY_BASE=$(head -c 96 /dev/urandom | base64 | tr -d '\n/+=' | head -c 64)
ENV
  echo "Wrote ~/aperture/aperture.env"
fi

ln -sfn "releases/$STAMP" current
# Keep the five newest releases.
ls -1dt releases/* | tail -n +6 | xargs -r rm -rf

systemctl --user daemon-reload
systemctl --user enable aperture.service >/dev/null
systemctl --user restart aperture.service

set -a; . ./aperture.env; set +a
for i in $(seq 1 30); do
  if curl -fsS -o /dev/null "http://$BIND_IP:$PORT/llms.txt"; then
    echo "Aperture is up: $PUBLIC_SCHEME://$PHX_HOST:$PUBLIC_PORT"
    exit 0
  fi
  sleep 1
done
echo "Aperture didn't answer in 30s. Recent logs:"
journalctl --user -u aperture -n 50 --no-pager
exit 1
REMOTE
