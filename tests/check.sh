#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
workspace=$(mktemp -d)
trap 'rm -rf "$workspace"' EXIT
compose() {
  if [[ -n "${COMPOSE:-}" ]]; then "$COMPOSE" "$@"; else docker compose "$@"; fi
}
export TISCORD_YES=1 TISCORD_DOMAIN=chat.example.org WEB_DOMAIN=app.example.org
export TISCORD_PRIMARY_URL=https://chat.example.org LIVEKIT_DOMAIN=voice.example.org
for mode in ez core core-web core-voice web voice; do
  (
    mkdir "$workspace/$mode"
    export TISCORD_MODE="${mode%%-*}"
    case "$mode" in
      ez) expected='caddy livekit tiscord web' ;;
      core) expected='caddy tiscord' ;;
      core-web) export TISCORD_LOCAL_WEB=1; expected='caddy tiscord web' ;;
      core-voice) export TISCORD_LOCAL_VOICE=1; expected='caddy livekit tiscord' ;;
      web) expected='caddy web' ;;
      voice) expected='caddy livekit' ;;
    esac
    bash install.sh --render "$workspace/$mode" > "$workspace/$mode.log"
    cd "$workspace/$mode"
    bash -n manage
    [[ $(stat -c %a .env) == 600 ]]
    [[ $(compose --env-file .env config --services | sort | xargs) == "$expected" ]]
    if grep -Eq 'PASS=|SECRET=|API_KEY=' "$workspace/$mode.log"; then exit 1; fi
    if [[ "$mode" == web || "$mode" == voice ]]; then
      if grep -Eq 'TISCORD_(JWT_SECRET|ADMIN_PASS)' .env; then exit 1; fi
    else
      [[ -n $(sed -n 's/^TISCORD_ADMIN_PASS=//p' .env) ]]
    fi
    if [[ "$mode" == ez || "$mode" == core-voice ]]; then
      grep -Fq 'http://127.0.0.1:8080/api/livekit/webhook' livekit.generated.yaml
      grep -Fq 'udp_port: 3478' livekit.generated.yaml
      compose config --format json | python3 -c '
import sys,json
services=json.load(sys.stdin)["services"]
api=services["tiscord"]["environment"]
assert api["TISCORD_MEDIA_MODE"]=="local"
assert api["LIVEKIT_API_SECRET"] in open("livekit.generated.yaml").read()
assert api["LIVEKIT_URL"]=="wss://voice.example.org"
assert any(v["source"].endswith("/Caddyfile.voice") for v in services["caddy"]["volumes"])
'
    fi
    echo "$mode passed: $expected"
  )
done
if bash install.sh --render "$workspace/ez" 2>/dev/null; then exit 1; fi
if [[ "${RUN_DOCKER:-}" == 1 ]]; then
  cd "$workspace/ez"
  export COMPOSE_PROJECT_NAME="tiscord-ci-$RANDOM"
  compose run --rm --no-deps caddy caddy validate --config /etc/caddy/Caddyfile
  compose up --no-build -d livekit web tiscord
  curl -fsS --retry 20 --retry-all-errors --retry-delay 2 http://127.0.0.1:8080/readyz
  curl -fsS --retry 15 --retry-all-errors --retry-delay 2 http://127.0.0.1:8080/ | grep -F 'name="tiscord-api"' >/dev/null
  curl -fsS --retry 25 --retry-all-errors --retry-delay 2 http://127.0.0.1:7880/ >/dev/null || { compose logs --tail 15 livekit; exit 1; }
  login() {
    python3 -c '
import json,urllib.request
env=dict(line.rstrip().split("=",1) for line in open(".env") if "=" in line)
body=json.dumps(dict(username=env["TISCORD_ADMIN_USER"],password=env["TISCORD_ADMIN_PASS"])).encode()
req=urllib.request.Request("http://127.0.0.1:8080/api/admin/session",body,{"Content-Type":"application/json"})
assert json.load(urllib.request.urlopen(req,timeout=10))["token"]
'
  }
  login
  before=$(compose ps -q tiscord)
  compose run --rm --no-deps web
  [[ $(compose ps -q tiscord) == "$before" ]]
  ./manage backup
  curl -fsS --retry 15 --retry-all-errors --retry-delay 2 http://127.0.0.1:8080/readyz
  login
  tar -tzf backup-*/data.tar.gz | grep -F tiscord.db >/dev/null
  compose down
fi
