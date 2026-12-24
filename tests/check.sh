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
    case "$mode" in
      ez) expected='caddy livekit tiscord web' ;;
      core) expected='caddy tiscord' ;;
      core-web) expected='caddy tiscord web' ;;
      core-voice) expected='caddy livekit tiscord' ;;
      web) expected='caddy web' ;;
      voice) expected='caddy livekit' ;;
    esac
    TISCORD_MODE="${mode%%-*}" \
      TISCORD_LOCAL_WEB=$([[ "$mode" == core-web ]] && echo 1 || echo 0) \
      TISCORD_LOCAL_VOICE=$([[ "$mode" == core-voice ]] && echo 1 || echo 0) \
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
if bash install.sh --unknown-flag 2>/dev/null; then exit 1; fi
bash install.sh --help | grep -Fq -- '--iran'
bash install.sh --plan | grep -Fq 'EZ:'

# Verify --iran --render works without touching system files
mkdir "$workspace/iran-render"
TISCORD_MODE=ez bash install.sh --iran --render "$workspace/iran-render" > "$workspace/iran-render.log"
bash -n "$workspace/iran-render/manage"
[[ $(stat -c %a "$workspace/iran-render/.env") == 600 ]]

# Unit-test mirror helper functions against temporary files
(
  # shellcheck disable=SC1091
  source ./install.sh
  [[ $(normalize_mirror_url "docker.arvancloud.ir/") == "https://docker.arvancloud.ir" ]]
  [[ $(normalize_mirror_url "https://focker.ir/") == "https://focker.ir" ]]
  [[ $(ms_from_seconds "0.0846") == 85 ]]

  # DEB822 ubuntu.sources update (with & without security repo)
  cat > "$workspace/ubuntu.sources" <<'EOF'
Types: deb
URIs: http://archive.ubuntu.com/ubuntu/
Suites: noble noble-updates

Types: deb
URIs: http://security.ubuntu.com/ubuntu/
Suites: noble-security
EOF
  apply_ubuntu_mirror_file mirror.arvancloud.ir 0 "$workspace/ubuntu.sources"
  grep -Fq 'URIs: http://mirror.arvancloud.ir/ubuntu/' "$workspace/ubuntu.sources"
  grep -Fq 'URIs: http://security.ubuntu.com/ubuntu/' "$workspace/ubuntu.sources"
  [[ $(stat -c %a "$workspace/ubuntu.sources") == 644 ]]
  apply_ubuntu_mirror_file mirror.iranserver.com 1 "$workspace/ubuntu.sources"
  [[ $(grep -c 'URIs: http://mirror.iranserver.com/ubuntu/' "$workspace/ubuntu.sources") == 2 ]]

  # Legacy sources.list update (keeps third-party repos and ports.ubuntu.com untouched)
  cat > "$workspace/sources.list" <<'EOF'
deb http://de.archive.ubuntu.com/ubuntu/ jammy main restricted
deb http://security.ubuntu.com/ubuntu jammy-security main
deb http://ports.ubuntu.com/ubuntu-ports jammy main
deb https://download.docker.com/linux/ubuntu jammy stable
EOF
  apply_ubuntu_mirror_file ubuntu.shatel.ir 1 "$workspace/sources.list"
  [[ $(grep -c 'http://ubuntu.shatel.ir/ubuntu/' "$workspace/sources.list") == 2 ]]
  grep -Fq 'http://ports.ubuntu.com/ubuntu-ports' "$workspace/sources.list"
  grep -Fq 'https://download.docker.com/linux/ubuntu' "$workspace/sources.list"
  [[ $(stat -c %a "$workspace/sources.list") == 644 ]]

  # Docker daemon.json merge preserves existing keys & deduplicates mirrors
  printf '{"log-driver":"local","registry-mirrors":["https://old.example"]}\n' > "$workspace/daemon.json"
  write_docker_daemon_json "https://docker.arvancloud.ir https://docker-mirror.liara.ir" "$workspace/daemon.json"
  [[ $(stat -c %a "$workspace/daemon.json") == 644 ]]
  python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
assert d["log-driver"] == "local"
assert d["registry-mirrors"] == ["https://docker.arvancloud.ir", "https://docker-mirror.liara.ir", "https://old.example"]
' "$workspace/daemon.json"
  echo "mirror helpers passed"
)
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
