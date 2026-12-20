#!/usr/bin/env bash
# Tiscord EZ Mode. Run on a fresh Linux host. See README.md for upgrade paths.
set -Eeuo pipefail
umask 077
SERVER_REV=17ae76f193b06deee6574ca6bf8e0a07012c0ee5
CLIENT_REV=8202a9b2b5a928916dcf30991432d49212642b3e
VOICE_REV=6d91e005e270ffe61011b9b73bfc88a8422a32f2
die() { printf 'Tiscord: %s\n' "$*" >&2; exit 1; }

ask() {
  local answer=
  if [[ "${TISCORD_YES:-0}" != 1 ]] && ( : </dev/tty ) 2>/dev/null; then
    printf '%s [%s]: ' "$1" "$2" >/dev/tty
    IFS= read -r answer </dev/tty || die 'Input interrupted.'
  fi
  printf '%s' "${answer:-$2}"
}

fetch() {
  local repo=$1 rev=$2 file=$3 out=$4
  curl -fsSL --proto '=https' --retry 3 --max-time 40 \
    "https://raw.githubusercontent.com/TiscordRust/$repo/$rev/$file" -o "$out"
  [[ -s "$out" ]] || die "Missing $repo/$file"
}

docker_setup() {
  if ! docker compose version >/dev/null 2>&1 || ! command -v openssl >/dev/null; then
    command -v apt-get >/dev/null || die 'Install Docker Engine, Compose v2 and OpenSSL first.'
    apt-get update -qq
    local packages=(openssl ca-certificates)
    if ! command -v docker >/dev/null; then packages+=(docker.io); fi
    if ! docker compose version >/dev/null 2>&1; then
      if apt-cache show docker-compose-v2 >/dev/null 2>&1; then packages+=(docker-compose-v2)
      elif apt-cache show docker-compose-plugin >/dev/null 2>&1; then packages+=(docker-compose-plugin)
      else packages+=(docker-compose); fi
    fi
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${packages[@]}"
  fi
  docker compose version || die 'Install Docker Compose v2 and retry.'
  if ! docker info >/dev/null 2>&1; then systemctl start docker; fi
  docker info >/dev/null || die 'Docker daemon not available.'
}

automatic_domain() {
  local ip octet
  ip=$(curl -4fsS --max-time 8 https://api.ipify.org) || die 'Specify TISCORD_DOMAIN explicitly.'
  [[ "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || die 'No public IPv4 detected.'
  for octet in ${ip//./ }; do ((10#$octet <= 255)) || die 'Invalid IPv4'; done
  printf '%s.sslip.io' "${ip//./-}"
}

# Read only the fields we need. Never execute the secret file as shell code.
setting() { sed -n "s/^$1=//p" .env | tail -n 1; }
dc() { docker compose --env-file .env "$@"; }

probe() {
  local url=$1
  curl -fsS --connect-timeout 4 --max-time 8 --retry 12 --retry-all-errors --retry-delay 3 "$url" >/dev/null ||
    die "$url failed. Check DNS, provider firewall and ./manage logs caddy."
  printf 'OK  %s\n' "$url"
}

cors_check() {
  local api=$1 origin=$2
  curl -fsS --max-time 10 -X OPTIONS -H "Origin: $origin" \
    -H 'Access-Control-Request-Method: POST' -H 'Access-Control-Request-Headers: authorization,content-type' \
    -D - -o /dev/null "$api/api/auth/login" | tr -d '\r' | grep -Fxi "access-control-allow-origin: $origin" >/dev/null ||
    die "Allow $origin on the API using TISCORD_WEB_ORIGIN. Check any explicit CORS allowlist."
}

check_stack() {
  local api web voice
  dc ps -a
  if [[ $(setting TISCORD_LAYOUT) == web ]]; then
    api=$(setting TISCORD_API_URL)
    web="https://$(setting WEB_DOMAIN)"
    probe "$api/readyz"
    cors_check "$api" "$web"
    probe "$web/"
    curl -fsS --max-time 10 "$web/" | grep -F "name=\"tiscord-api\" content=\"$api\"" >/dev/null || die 'Unexpected API in published web bundle.'
    echo "Web login: $web"
    return
  fi
  api=$(setting TISCORD_PUBLIC_URL)
  probe "$api/readyz"
  probe "$api/api/node/info"
  probe "$api/admin/"
  if [[ $(setting TISCORD_LOCAL_WEB) == 1 ]]; then
    probe "$api/"
    curl -fsS --max-time 10 "$api/" | grep -F 'name="tiscord-api"' >/dev/null || die 'Web bundle unavailable.'
    echo "Web login: $api"
  fi
  if [[ $(setting TISCORD_LOCAL_VOICE) == 1 ]]; then
    voice=$(setting LIVEKIT_DOMAIN)
    probe "https://$voice/"
    probe http://127.0.0.1:7880/
    echo "Voice: wss://$voice"
  else
    echo "Connect a voice host in $api/admin/#config for the default or #nodes for a region."
  fi
  echo "Desktop: $api | Admin: $api/admin/"
  echo 'Owner login: sudo /opt/tiscord-deploy/manage credentials (private terminal only).'
  echo 'Invite a second account on another network. Join one voice channel and verify audio, camera and Watch with shared audio.'
  echo 'Back up before changes: sudo /opt/tiscord-deploy/manage backup'
}

backup_stack() (
  [[ $(setting TISCORD_LAYOUT) != web ]] || die 'Web host has no user data.'
  local folder cid volume
  folder=$(mktemp -d "$PWD/backup-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXX")
  cid=$(dc ps -q tiscord)
  [[ -n "$cid" ]] || die 'API must be running to take a managed backup.'
  volume=$(docker inspect --format '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Name}}{{end}}{{end}}' "$cid")
  [[ -n "$volume" ]] || die 'Could not identify the API data volume.'
  cp .env ./*.yml ./Caddyfile* ./manage "$folder/"
  if [[ -f livekit.generated.yaml ]]; then cp livekit.generated.yaml "$folder/"; fi
  docker image inspect alpine:3.22 >/dev/null 2>&1 || docker pull alpine:3.22
  trap 'dc start tiscord >/dev/null' EXIT
  dc stop tiscord
  docker run --rm --network none -v "$volume:/data:ro" alpine:3.22 tar czf - -C /data . > "$folder/data.tar.gz"
  tar -tzf "$folder/data.tar.gz" >/dev/null
  echo "Private backup: $folder (includes secrets). Encrypt before moving off host."
)

manage_stack() {
  [[ -s .env ]] || die 'Missing .env. Restore the original installation settings.'
  case "${1:-status}" in
    status) dc ps -a ;;
    check) check_stack ;;
    logs) shift; dc logs --tail=80 "$@" ;;
    start) dc up -d --no-build ;;
    stop) dc stop ;;
    credentials)
      [[ -t 1 ]] || die 'Use a private terminal.'
      grep -E '^TISCORD_ADMIN_(USER|PASS)=' .env ;;
    backup) backup_stack ;;
    web-origin)
      [[ $(setting TISCORD_LAYOUT) != web ]] || die 'Run this on the API host.'
      local origin="${2:-}" temp
      if [[ "$origin" == off ]]; then origin=""
      elif [[ ! "$origin" =~ ^https://([a-zA-Z0-9-]+\.)+[a-zA-Z]{2,63}$ || "$origin" == "$(setting TISCORD_PUBLIC_URL)" ]]; then
        die 'Supply a separate HTTPS origin or off.'
      fi
      temp=$(mktemp .env.XXXXXX)
      sed "s|^TISCORD_WEB_ORIGIN=.*|TISCORD_WEB_ORIGIN=$origin|" .env > "$temp"
      docker compose --env-file "$temp" config --quiet
      cp .env .env.previous
      mv "$temp" .env
      dc up -d --no-build --no-deps tiscord
      echo 'API recreated. Local web, data and voice settings are unchanged.' ;;
    update)
      local component=${2:-}
      case "$component" in
        server) component=tiscord ;;
        web|livekit) ;;
        *) die 'Use manage update web|server|livekit' ;;
      esac
      dc config --services | grep -Fx "$component" >/dev/null || die "This host does not run $component."
      dc pull "$component"
      if [[ "$component" == web ]]; then dc run --rm --no-deps web
      else dc up -d --no-deps --no-build "$component"; fi
      check_stack ;;
    *) die 'Use manage status|check|logs|credentials|backup|start|stop|web-origin|update' ;;
  esac
}

write_manager() {
  {
    echo '#!/usr/bin/env bash'
    echo 'set -Eeuo pipefail'
    echo 'umask 077'
    # shellcheck disable=SC2016
    echo 'cd "$(dirname "$0")"'
    declare -f die setting dc probe cors_check check_stack backup_stack manage_stack
    echo 'manage_stack "$@"'
  } > "$1/manage"
  chmod 700 "$1/manage"
}

prepare_core() {
  local dir=$1 layout=$2 web=1 voice=1 origin="" host owner password files=core.yml
  if [[ "$layout" == core ]]; then
    web="${TISCORD_LOCAL_WEB:-$(ask 'Local web? 1=yes 0=no' 0)}"
    voice="${TISCORD_LOCAL_VOICE:-$(ask 'Local LiveKit? 1=yes 0=no' 0)}"
    [[ "$web" =~ ^[01]$ && "$voice" =~ ^[01]$ ]] || die 'Choose 0 or 1 for each local component.'
  fi
  host="${TISCORD_DOMAIN:-$(ask 'API hostname or blank for automatic HTTPS' '')}"
  if [[ -z "$host" ]]; then host=$(automatic_domain); fi
  valid_host "$host" || die 'Use a hostname without a scheme, port or path.'
  if [[ "$web" == 0 ]]; then
    origin="${TISCORD_WEB_ORIGIN:-$(ask 'Web origin (https://app.example.org), blank for desktop only' '')}"
    origin="${origin%/}"
    if [[ -n "$origin" ]]; then
      valid_api "$origin" || die 'Expected an HTTPS web origin.'
      [[ "${origin,,}" != "https://${host,,}" ]] || die 'Choose local web for same-origin hosting.'
    fi
  fi
  owner="${TISCORD_ADMIN_USER:-$(ask 'Owner username' admin)}"
  [[ "$owner" =~ ^[a-zA-Z0-9_.-]{2,32}$ ]] || die 'Use 2–32 letters, digits, dot, dash or underscore.'
  password=$(openssl rand -hex 16)
  fetch server "$SERVER_REV" deploy/docker-compose.core.yml "$dir/core.yml"
  fetch server "$SERVER_REV" deploy/Caddyfile.core "$dir/Caddyfile.core"
  if [[ "$web" == 1 ]]; then
    fetch server "$SERVER_REV" deploy/docker-compose.with-web.yml "$dir/web.yml"
    files+=:web.yml
  fi
  if [[ "$voice" == 1 ]]; then
    local lk="${LIVEKIT_DOMAIN:-lk.$host}"
    if [[ "$layout" == core && -z "${LIVEKIT_DOMAIN:-}" ]]; then lk=$(ask 'Local LiveKit hostname' "$lk"); fi
    render_voice "$dir" local "$lk" "https://$host"
    files+=:voice.yml:local-media.yml
  fi
  local jwt totp
  jwt=$(openssl rand -hex 32)
  totp=$(openssl rand -hex 32)
  cat >> "$dir/.env" <<EOF
COMPOSE_FILE=$files
COMPOSE_PROJECT_NAME=tiscord-core
COMPOSE_PROFILES=tls
TISCORD_LAYOUT=$layout
TISCORD_ROLE=core
TISCORD_DOMAIN=$host
TISCORD_PUBLIC_URL=https://$host
TISCORD_WEB_ORIGIN=$origin
TISCORD_LOCAL_WEB=$web
TISCORD_LOCAL_VOICE=$voice
TISCORD_ADMIN_USER=$owner
TISCORD_ADMIN_PASS=$password
TISCORD_JWT_SECRET=$jwt
TISCORD_TOTP_KEY=$totp
TISCORD_IMAGE=ghcr.io/tiscordrust/server:main
TISCORD_WEB_IMAGE=ghcr.io/tiscordrust/client-web:main
EOF
  echo "API: https://$host | TCP 80/443"
  if [[ "$voice" == 1 ]]; then
    echo "Voice: $lk | TCP 7881 and UDP 3478, 40000-40999 and ${LIVEKIT_UDP_START:-50000}-$((${LIVEKIT_UDP_START:-50000}+100))"
  fi
}

prepare_web() {
  local dir=$1 host api
  host="${WEB_DOMAIN:-$(ask 'Web hostname' '')}"
  api="${TISCORD_PRIMARY_URL:-$(ask 'API origin (https://api.example.org)' '')}"
  api="${api%/}"
  valid_host "$host" || die 'Invalid web hostname.'
  valid_api "$api" || die 'Invalid API origin.'
  [[ "${api,,}" != "https://${host,,}" ]] || die 'Use a separate web hostname.'
  fetch client "$CLIENT_REV" deploy/compose.yml "$dir/compose.yml"
  fetch client "$CLIENT_REV" deploy/Caddyfile "$dir/Caddyfile"
  cat > "$dir/.env" <<EOF
TISCORD_LAYOUT=web
WEB_DOMAIN=$host
TISCORD_API_URL=$api
TISCORD_WEB_IMAGE=ghcr.io/tiscordrust/client-web:main
EOF
  echo "Web: https://$host | TCP 80/443"
}

main() {
  local choice layout stage render=0 dest=/opt/tiscord-deploy helper
  case "${1:-}" in
    --plan) echo '1 EZ: API, database, web, local LiveKit, HTTPS
2 Core: API, database, HTTPS and optional local web and voice
3 Web: browser bundle and HTTPS
4 Media node: dedicated LiveKit, TURN and HTTPS'; return ;;
    --render)
      [[ $# == 2 && -d "$2" && -z "$(ls -A "$2")" ]] || die 'Use an empty staging directory.'
      render=1; stage="$2" ;;
    "") [[ $EUID == 0 && "$(uname -s)" == Linux ]] || die 'Run with sudo on Linux.' ;;
    *) die 'Usage: install.sh [--plan | --render EMPTY_DIR]' ;;
  esac
  echo '1) EZ Mode (all in one)   2) Core   3) Web only   4) Media node'
  choice="${TISCORD_MODE:-$(ask 'What should run here?' 1)}"
  case "$choice" in
    1|ez) layout=ez ;;
    2|core) layout=core ;;
    3|web) layout=web ;;
    4|voice|media-node) layout=voice ;;
    *) die 'Choose ez, core, web or voice.' ;;
  esac
  if (( !render )); then
    [[ ! -e "$dest" && ! -e /opt/tiscord-livekit && ! -e /opt/tiscord/deploy/.env ]] ||
      die 'Existing installation detected. Use its management command. No files replaced.'
    docker_setup
    stage=$(mktemp -d /opt/.tiscord-install.XXXXXXXX)
  fi
  helper=$(mktemp)
  fetch media-node "$VOICE_REV" install.sh "$helper"
  # shellcheck disable=SC1090
  source "$helper"
  rm -f "$helper"
  case "$layout" in
    voice)
      if (( render )); then edge_install --render "$stage"
      else rmdir "$stage"; edge_install; fi
      return ;;
    ez|core) prepare_core "$stage" "$layout" ;;
    web) prepare_web "$stage" ;;
  esac
  chmod 600 "$stage/.env"
  write_manager "$stage"
  if (( render )); then return; fi
  (
    cd "$stage"
    dc config --quiet
    if [[ "$layout" == web ]]; then
      cors_check "$(setting TISCORD_API_URL)" "https://$(setting WEB_DOMAIN)"
    fi
    dc pull
  )
  mv -T "$stage" "$dest"
  "$dest/manage" start
  "$dest/manage" check
}

main "$@"
