#!/usr/bin/env bash
# Tiscord EZ Mode installer. Run on a fresh Linux host. See README.md for upgrade paths.
set -Eeuo pipefail
umask 077

SERVER_REV=17ae76f193b06deee6574ca6bf8e0a07012c0ee5
CLIENT_REV=8202a9b2b5a928916dcf30991432d49212642b3e
VOICE_REV=6d91e005e270ffe61011b9b73bfc88a8422a32f2

DEFAULT_UBUNTU_MIRRORS=(
  mirror.iranserver.com
  ir.ubuntu.sindad.cloud
  mirror.arvancloud.ir
  archive.ubuntu.petiak.ir
  ubuntu.hostiran.ir
  mirrors.pardisco.co
  ubuntu.pars.host
  mirror.0-1.cloud
  ubuntu.shatel.ir
  mirror.faraso.org
  repo.linuxmirrors.ir
  ir.archive.ubuntu.com
)

DEFAULT_DOCKER_MIRRORS=(
  https://docker.arvancloud.ir
  https://docker-mirror.liara.ir
  https://mirror-docker.runflare.com
  https://docker.iranserver.com
  https://docker.mobinhost.com
  https://focker.ir
  https://docker.kernel.ir
  https://docker.haiocloud.com
  https://mirrors.pardisco.co
)

# ---------- UI & Terminal Helpers ----------

UI_TTY=0
C_RESET=''
C_BOLD=''
C_DIM=''
C_CYAN=''
C_GREEN=''
C_YELLOW=''
C_RED=''
STEP_NUM=0
STEP_TOTAL=0

init_ui() {
  if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-dumb}" != dumb ]]; then
    UI_TTY=1
    C_RESET=$'\033[0m'
    C_BOLD=$'\033[1m'
    C_DIM=$'\033[2m'
    C_CYAN=$'\033[36m'
    C_GREEN=$'\033[32m'
    C_YELLOW=$'\033[33m'
    C_RED=$'\033[31m'
  fi
}

die() {
  if (( UI_TTY )); then printf '\033[?25h' >&2; fi
  printf '%sTiscord error:%s %s\n' "${C_RED}${C_BOLD}" "${C_RESET}" "$*" >&2
  exit 1
}

info() { printf '  %sℹ%s %s\n' "${C_CYAN}" "${C_RESET}" "$*"; }
ok()   { printf '  %s✓%s %s\n' "${C_GREEN}" "${C_RESET}" "$*"; }
warn() { printf '  %s!%s %s\n' "${C_YELLOW}" "${C_RESET}" "$*" >&2; }

banner() {
  printf '\n'
  if (( UI_TTY )); then
    printf '%s╭────────────────────────────────────────────────────────╮%s\n' "$C_CYAN" "$C_RESET"
    printf '%s│%s  %sTiscord Installer%s                                      %s│%s\n' "$C_CYAN" "$C_RESET" "$C_BOLD" "$C_RESET" "$C_CYAN" "$C_RESET"
    printf '%s│%s  %sSelf-hosted chat, web & LiveKit voice%s                 %s│%s\n' "$C_CYAN" "$C_RESET" "$C_DIM" "$C_RESET" "$C_CYAN" "$C_RESET"
    printf '%s╰────────────────────────────────────────────────────────╯%s\n' "$C_CYAN" "$C_RESET"
  else
    printf '=== Tiscord Installer ===\n'
    printf 'Self-hosted chat, web & LiveKit voice\n'
  fi
  printf '\n'
}

step() {
  STEP_NUM=$((STEP_NUM + 1))
  printf '\n%s[%d/%d]%s %s%s%s\n' "$C_CYAN" "$STEP_NUM" "$STEP_TOTAL" "$C_RESET" "$C_BOLD" "$1" "$C_RESET"
}

ask() {
  local label=$1 default=$2 answer='' display_default
  display_default="${default:-none}"
  if [[ "${TISCORD_YES:-0}" != 1 ]] && ( : </dev/tty ) 2>/dev/null; then
    printf '  %s?%s %s %s[%s]%s: ' "$C_CYAN" "$C_RESET" "$label" "$C_DIM" "$display_default" "$C_RESET" >/dev/tty
    IFS= read -r answer </dev/tty || die 'Input interrupted.'
  fi
  printf '%s' "${answer:-$default}"
}

ask_bool() {
  local label=$1 default=${2:-n} raw
  raw=$(ask "$label" "$default")
  case "${raw,,}" in
    y|yes|1|true) return 0 ;;
    n|no|0|false|'') return 1 ;;
    *) warn "Unrecognized answer '$raw'; using '$default'."; [[ "${default,,}" =~ ^(y|yes|1|true)$ ]] ;;
  esac
}

fmt_elapsed() {
  local s=$1
  printf '%02d:%02d' $((s / 60)) $((s % 60))
}

# Run a command with an animated spinner on interactive TTYs.
# On failure, prints the tail of the captured output and returns the command's exit code.
run_with_spinner() {
  local label=$1
  shift
  local log pid rc=0 start elapsed frame_idx=0
  local frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
  log=$(mktemp)

  if (( !UI_TTY )); then
    printf '  ... %s\n' "$label"
    if "$@" </dev/null >"$log" 2>&1; then
      ok "$label"
    else
      rc=$?
      printf '  ✗ %s (exit %d)\n' "$label" "$rc" >&2
      if [[ -s "$log" ]]; then tail -n 20 "$log" >&2; fi
    fi
    rm -f "$log"
    return "$rc"
  fi

  start=$(date +%s)
  "$@" </dev/null >"$log" 2>&1 &
  pid=$!
  printf '\033[?25l'

  while kill -0 "$pid" 2>/dev/null; do
    elapsed=$(( $(date +%s) - start ))
    printf '\r\033[K  %s%s%s %s %s(%s)%s' \
      "$C_CYAN" "${frames[$frame_idx]}" "$C_RESET" "$label" "$C_DIM" "$(fmt_elapsed "$elapsed")" "$C_RESET"
    frame_idx=$(( (frame_idx + 1) % ${#frames[@]} ))
    sleep 0.1
  done

  if wait "$pid"; then rc=0; else rc=$?; fi
  elapsed=$(( $(date +%s) - start ))
  printf '\033[?25h'

  if (( rc == 0 )); then
    printf '\r\033[K  %s✓%s %s %s(%s)%s\n' "$C_GREEN" "$C_RESET" "$label" "$C_DIM" "$(fmt_elapsed "$elapsed")" "$C_RESET"
  else
    printf '\r\033[K  %s✗%s %s %s(%s, exit %d)%s\n' "$C_RED" "$C_RESET" "$label" "$C_DIM" "$(fmt_elapsed "$elapsed")" "$rc" "$C_RESET" >&2
    if [[ -s "$log" ]]; then
      printf '%s--- Last output ---%s\n' "$C_DIM" "$C_RESET" >&2
      tail -n 20 "$log" >&2
      printf '%s-------------------%s\n' "$C_DIM" "$C_RESET" >&2
    fi
  fi
  rm -f "$log"
  return "$rc"
}

wait_with_spinner() {
  local label=$1 total=$2 dir=$3
  shift 3
  local pids=("$@")
  local frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
  local start elapsed done_count frame_idx=0 p

  if (( UI_TTY )); then
    start=$(date +%s)
    printf '\033[?25l'
    while true; do
      local alive=0
      for p in "${pids[@]}"; do
        if kill -0 "$p" 2>/dev/null; then alive=1; break; fi
      done
      if (( !alive )); then break; fi
      done_count=$(find "$dir" -maxdepth 1 -type f | wc -l | tr -d ' ')
      elapsed=$(( $(date +%s) - start ))
      printf '\r\033[K  %s%s%s %s %s[%s/%d · %s]%s' \
        "$C_CYAN" "${frames[$frame_idx]}" "$C_RESET" "$label" "$C_DIM" "$done_count" "$total" "$(fmt_elapsed "$elapsed")" "$C_RESET"
      frame_idx=$(( (frame_idx + 1) % ${#frames[@]} ))
      sleep 0.1
    done
    printf '\r\033[K\033[?25h'
  else
    printf '  ... %s (%d candidates)\n' "$label" "$total"
  fi

  for p in "${pids[@]}"; do
    wait "$p" 2>/dev/null || true
  done
}

# ---------- Core Helpers ----------

fetch() {
  local repo=$1 rev=$2 file=$3 out=$4
  curl -fsSL --proto '=https' --retry 3 --max-time 40 \
    "https://raw.githubusercontent.com/TiscordRust/$repo/$rev/$file" -o "$out"
  [[ -s "$out" ]] || die "Missing $repo/$file"
}

fetch_with_ui() {
  local repo=$1 rev=$2 file=$3 out=$4
  run_with_spinner "Downloading $repo/$file" fetch "$repo" "$rev" "$file" "$out" ||
    die "Failed to download $repo/$file. Check network connectivity."
}

ms_from_seconds() {
  awk -v s="${1:-0}" 'BEGIN { printf "%d", (s * 1000 + 0.5) }'
}

# ---------- Iran Mirror Optimization ----------

detect_ubuntu_codename() {
  [[ -r /etc/os-release ]] || return 1
  local id codename
  id=$(sed -n 's/^ID=//p' /etc/os-release | head -n 1 | tr -d '"')
  if [[ "${id,,}" != ubuntu ]]; then return 1; fi
  codename=$(sed -n 's/^VERSION_CODENAME=//p' /etc/os-release | head -n 1 | tr -d '"')
  if [[ -z "$codename" ]]; then
    codename=$(sed -n 's/^UBUNTU_CODENAME=//p' /etc/os-release | head -n 1 | tr -d '"')
  fi
  [[ -n "$codename" ]] || return 1
  printf '%s' "$codename"
}

is_arm_arch() {
  local arch
  arch=$(dpkg --print-architecture 2>/dev/null || uname -m)
  case "$arch" in
    arm64|aarch64|armhf|armv7l) return 0 ;;
    *) return 1 ;;
  esac
}

probe_ubuntu_mirror() {
  local mirror=$1 codename=$2 out=$3
  local result code time_s size_b ms sec_code has_sec=0
  if ! result=$(LC_ALL=C curl -sS -L --connect-timeout 3 --max-time 6 -o /dev/null \
    -w '%{http_code} %{time_total} %{size_download}' \
    "http://${mirror}/ubuntu/dists/${codename}/Release" 2>/dev/null); then
    printf 'FAIL timeout %s\n' "$mirror" > "$out"
    return 0
  fi
  read -r code time_s size_b <<< "$result"
  if [[ "$code" != 200 || "${size_b:-0}" -le 0 ]]; then
    printf 'FAIL HTTP-%s %s\n' "${code:-000}" "$mirror" > "$out"
    return 0
  fi
  ms=$(ms_from_seconds "$time_s")
  sec_code=$(LC_ALL=C curl -sS -I -L --connect-timeout 2 --max-time 4 -o /dev/null \
    -w '%{http_code}' \
    "http://${mirror}/ubuntu/dists/${codename}-security/Release" 2>/dev/null || printf '000')
  if [[ "$sec_code" == 200 ]]; then has_sec=1; fi
  printf 'OK %d %s %d\n' "$ms" "$mirror" "$has_sec" > "$out"
}

apply_ubuntu_mirror_file() {
  local mirror=$1 has_sec=$2 target=${3:-} bak tmp
  if [[ -z "$target" ]]; then
    if [[ -f /etc/apt/sources.list.d/ubuntu.sources ]]; then
      target=/etc/apt/sources.list.d/ubuntu.sources
    elif [[ -f /etc/apt/sources.list ]]; then
      target=/etc/apt/sources.list
    else
      return 1
    fi
  fi
  [[ -f "$target" ]] || return 1
  bak="${target}.tiscord.bak"
  if [[ ! -f "$bak" ]]; then cp -a "$target" "$bak"; fi
  tmp=$(mktemp)
  if [[ "$target" == *.sources ]]; then
    if (( has_sec )); then
      sed -E \
        -e "/ports\.ubuntu\.com/b" \
        -e "s#^(URIs:[[:space:]]+)https?://[^[:space:]]+/ubuntu/?[[:space:]]*\$#\1http://${mirror}/ubuntu/#" \
        "$bak" > "$tmp"
    else
      sed -E \
        -e "/ports\.ubuntu\.com/b" \
        -e "/security\.ubuntu\.com/b" \
        -e "s#^(URIs:[[:space:]]+)https?://[^[:space:]]+/ubuntu/?[[:space:]]*\$#\1http://${mirror}/ubuntu/#" \
        "$bak" > "$tmp"
    fi
  else
    if (( has_sec )); then
      sed -E \
        -e "/ports\.ubuntu\.com/b" \
        -e "s#https?://([a-zA-Z0-9.-]*\.)?(archive|security)\.ubuntu\.com/ubuntu/?#http://${mirror}/ubuntu/#g" \
        "$bak" > "$tmp"
    else
      sed -E \
        -e "/ports\.ubuntu\.com/b" \
        -e "s#https?://([a-zA-Z0-9.-]*\.)?archive\.ubuntu\.com/ubuntu/?#http://${mirror}/ubuntu/#g" \
        "$bak" > "$tmp"
    fi
  fi
  chmod 644 "$tmp"
  mv -f "$tmp" "$target"
  return 0
}

restore_ubuntu_mirror_file() {
  local target
  for target in /etc/apt/sources.list.d/ubuntu.sources /etc/apt/sources.list; do
    if [[ -f "${target}.tiscord.bak" ]]; then
      cp -a "${target}.tiscord.bak" "$target"
      chmod 644 "$target"
    fi
  done
}

configure_ubuntu_mirrors() {
  local codename tmpdir i=0 pids=() mirrors=() failed=0
  if ! codename=$(detect_ubuntu_codename); then
    info 'Non-Ubuntu OS detected; skipping Ubuntu apt mirror selection.'
    return 0
  fi
  if is_arm_arch; then
    info 'ARM architecture detected (ports.ubuntu.com); skipping Ubuntu archive mirror swap.'
    return 0
  fi
  if [[ ! -f /etc/apt/sources.list.d/ubuntu.sources && ! -f /etc/apt/sources.list ]]; then
    warn 'No Ubuntu apt source file found; skipping Ubuntu mirror selection.'
    return 0
  fi

  if [[ -n "${TISCORD_UBUNTU_MIRRORS:-}" ]]; then
    read -r -a mirrors <<< "$TISCORD_UBUNTU_MIRRORS"
  else
    mirrors=("${DEFAULT_UBUNTU_MIRRORS[@]}")
  fi

  info "Benchmarking ${#mirrors[@]} Ubuntu mirrors for ${C_BOLD}${codename}${C_RESET} (HTTP Release download)..."
  tmpdir=$(mktemp -d)
  for m in "${mirrors[@]}"; do
    i=$((i + 1))
    probe_ubuntu_mirror "$m" "$codename" "$tmpdir/$i" &
    pids+=("$!")
  done
  wait_with_spinner "Testing Ubuntu mirrors" "${#mirrors[@]}" "$tmpdir" "${pids[@]}"

  local working=() line status ms mirror has_sec
  while IFS= read -r line; do
    read -r status ms mirror has_sec <<< "$line"
    if [[ "$status" == OK ]]; then
      working+=("${ms}:${mirror}:${has_sec}")
    else
      failed=$((failed + 1))
    fi
  done < <(cat "$tmpdir"/* 2>/dev/null || true)
  rm -rf "$tmpdir"

  if (( ${#working[@]} == 0 )); then
    warn 'No responsive Ubuntu mirror found. Keeping existing apt configuration.'
    return 0
  fi

  mapfile -t working < <(printf '%s\n' "${working[@]}" | sort -t: -k1,1n)

  local shown=0 entry sec_note selected_marker
  for entry in "${working[@]}"; do
    IFS=: read -r ms mirror has_sec <<< "$entry"
    sec_note=''
    if [[ "$has_sec" == 0 ]]; then sec_note=' (no security repo)'; fi
    selected_marker=''
    if (( shown == 0 )); then selected_marker=" ${C_GREEN}(fastest)${C_RESET}"; fi
    printf '    %s✓%s %-28s %s%4d ms%s%s%s\n' "$C_GREEN" "$C_RESET" "$mirror" "$C_DIM" "$ms" "$C_RESET" "$sec_note" "$selected_marker"
    shown=$((shown + 1))
    if (( shown >= 5 )); then break; fi
  done
  if (( ${#working[@]} > 5 )); then
    printf '    %s... and %d more working mirrors%s\n' "$C_DIM" $((${#working[@]} - 5)) "$C_RESET"
  fi
  if (( failed > 0 )); then
    printf '    %s(%d unreachable/invalid mirrors skipped)%s\n' "$C_DIM" "$failed" "$C_RESET"
  fi

  local attempts=0 applied=0
  for entry in "${working[@]}"; do
    attempts=$((attempts + 1))
    if (( attempts > 3 )); then break; fi
    IFS=: read -r ms mirror has_sec <<< "$entry"
    if ! apply_ubuntu_mirror_file "$mirror" "$has_sec"; then
      warn 'Could not update apt source file.'
      return 0
    fi
    rm -rf /var/lib/apt/lists/*
    if run_with_spinner "Updating apt cache via ${mirror}" \
      apt-get -o Acquire::Retries=1 -o Acquire::http::Timeout=10 update; then
      applied=1
      ok "Ubuntu mirror active: ${C_BOLD}${mirror}${C_RESET} (${ms} ms)"
      break
    fi
    warn "apt-get update failed on ${mirror}; trying next fastest mirror..."
  done

  if (( !applied )); then
    warn 'All tested Ubuntu mirrors failed apt update; restoring original apt sources.'
    restore_ubuntu_mirror_file
    rm -rf /var/lib/apt/lists/*
    run_with_spinner 'Refreshing original apt sources' apt-get update || true
  fi
}

normalize_mirror_url() {
  local raw=${1%/}
  if [[ "$raw" != http://* && "$raw" != https://* ]]; then
    raw="https://$raw"
  fi
  printf '%s' "$raw"
}

probe_docker_mirror() {
  local url out hdr result code time_s ctype ms has_api=0
  url=$(normalize_mirror_url "$1")
  out=$2
  hdr=$(mktemp)
  if ! result=$(LC_ALL=C curl -sS --connect-timeout 3 --max-time 5 -D "$hdr" -o /dev/null \
    -w '%{http_code} %{time_total} %{content_type}' \
    "${url}/v2/" 2>/dev/null); then
    rm -f "$hdr"
    printf 'FAIL timeout %s\n' "$url" > "$out"
    return 0
  fi
  read -r code time_s ctype <<< "$result"
  if grep -iq '^docker-distribution-api-version:' "$hdr" 2>/dev/null; then
    has_api=1
  fi
  rm -f "$hdr"
  if [[ "$code" != 200 && "$code" != 401 ]]; then
    printf 'FAIL HTTP-%s %s\n' "${code:-000}" "$url" > "$out"
    return 0
  fi
  if [[ "${ctype,,}" == *text/html* ]]; then
    printf 'FAIL HTML-page %s\n' "$url" > "$out"
    return 0
  fi
  ms=$(ms_from_seconds "$time_s")
  printf 'OK %d %s %d\n' "$ms" "$url" "$has_api" > "$out"
}

write_docker_daemon_json() {
  local mirrors_str=$1 path=${2:-/etc/docker/daemon.json}
  local dir bak existed=0
  dir=$(dirname "$path")
  bak="${path}.tiscord.bak"
  mkdir -p "$dir"
  if [[ "$dir" == /etc/docker ]]; then chmod 755 "$dir"; fi
  if [[ -f "$path" ]]; then
    existed=1
    if [[ ! -f "$bak" ]]; then cp -a "$path" "$bak"; fi
  fi

  if command -v python3 >/dev/null 2>&1; then
    if ! python3 - "$path" "$mirrors_str" <<'PY'
import json, os, sys
path, raw = sys.argv[1], sys.argv[2]
mirrors = [m for m in raw.split() if m]
data = {}
if os.path.exists(path) and os.path.getsize(path) > 0:
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
    if not isinstance(data, dict):
        raise ValueError("daemon.json must contain a JSON object")
existing = data.get("registry-mirrors", [])
if not isinstance(existing, list):
    existing = []
merged = []
for item in mirrors + existing:
    if isinstance(item, str) and item not in merged:
        merged.append(item)
data["registry-mirrors"] = merged
tmp = path + ".tiscord.tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
os.chmod(tmp, 0o644)
os.replace(tmp, path)
PY
    then
      warn 'Existing /etc/docker/daemon.json could not be updated safely; leaving it untouched.'
      return 1
    fi
  else
    if (( existed )) && [[ -s "$path" ]]; then
      warn 'python3 is not installed; refusing to overwrite existing /etc/docker/daemon.json.'
      return 1
    fi
    local tmp json_items='' m
    for m in $mirrors_str; do
      if [[ -n "$json_items" ]]; then json_items+=$',\n'; fi
      json_items+="    \"${m}\""
    done
    tmp=$(mktemp)
    printf '{\n  "registry-mirrors": [\n%s\n  ]\n}\n' "$json_items" > "$tmp"
    chmod 644 "$tmp"
    mv -f "$tmp" "$path"
  fi
  return 0
}

restore_docker_daemon_json() {
  local existed=$1 path=/etc/docker/daemon.json bak=/etc/docker/daemon.json.tiscord.bak
  if (( existed )) && [[ -f "$bak" ]]; then
    cp -a "$bak" "$path"
    chmod 644 "$path"
  else
    rm -f "$path"
  fi
}

configure_docker_mirrors() {
  local tmpdir i=0 pids=() mirrors=() failed=0 existed=0
  if [[ -f /etc/docker/daemon.json ]]; then existed=1; fi

  if [[ -n "${TISCORD_DOCKER_MIRRORS:-}" ]]; then
    read -r -a mirrors <<< "$TISCORD_DOCKER_MIRRORS"
  else
    mirrors=("${DEFAULT_DOCKER_MIRRORS[@]}")
  fi

  info "Benchmarking ${#mirrors[@]} Docker Hub registry mirrors..."
  tmpdir=$(mktemp -d)
  for m in "${mirrors[@]}"; do
    i=$((i + 1))
    probe_docker_mirror "$m" "$tmpdir/$i" &
    pids+=("$!")
  done
  wait_with_spinner "Testing Docker mirrors" "${#mirrors[@]}" "$tmpdir" "${pids[@]}"

  local working=() line status ms url has_api
  while IFS= read -r line; do
    read -r status ms url has_api <<< "$line"
    if [[ "$status" == OK ]]; then
      # Prefer mirrors advertising Docker-Distribution-Api-Version when latency is close
      local rank=1
      if [[ "$has_api" == 1 ]]; then rank=0; fi
      working+=("${rank}:${ms}:${url}")
    else
      failed=$((failed + 1))
    fi
  done < <(cat "$tmpdir"/* 2>/dev/null || true)
  rm -rf "$tmpdir"

  if (( ${#working[@]} == 0 )); then
    warn 'No responsive Docker mirror found. Keeping existing Docker configuration.'
    return 0
  fi

  mapfile -t working < <(printf '%s\n' "${working[@]}" | sort -t: -k1,1n -k2,2n)

  local top_mirrors=() shown=0 entry rank marker
  for entry in "${working[@]}"; do
    IFS=: read -r rank ms url <<< "$entry"
    marker=''
    if (( shown < 3 )); then
      top_mirrors+=("$url")
      marker=" ${C_GREEN}(selected #${#top_mirrors[@]})${C_RESET}"
    fi
    printf '    %s✓%s %-34s %s%4d ms%s%s\n' "$C_GREEN" "$C_RESET" "$url" "$C_DIM" "$ms" "$C_RESET" "$marker"
    shown=$((shown + 1))
    if (( shown >= 6 )); then break; fi
  done
  if (( ${#working[@]} > 6 )); then
    printf '    %s... and %d more working mirrors%s\n' "$C_DIM" $((${#working[@]} - 6)) "$C_RESET"
  fi
  if (( failed > 0 )); then
    printf '    %s(%d unreachable/invalid mirrors skipped)%s\n' "$C_DIM" "$failed" "$C_RESET"
  fi

  if ! write_docker_daemon_json "${top_mirrors[*]}"; then
    return 0
  fi

  if command -v docker >/dev/null 2>&1; then
    if command -v systemctl >/dev/null 2>&1; then
      run_with_spinner 'Applying Docker mirror settings & restarting Docker' \
        bash -c 'systemctl daemon-reload && systemctl restart docker' || {
          warn 'Docker failed to restart with new daemon.json; rolling back.'
          restore_docker_daemon_json "$existed"
          systemctl restart docker >/dev/null 2>&1 || true
          return 0
        }
    fi
  fi

  ok "Docker Hub mirrors configured (top ${#top_mirrors[@]} with automatic failover)"
  info 'Note: registry-mirrors accelerates Docker Hub images (caddy, livekit, alpine).'
  info 'App images on ghcr.io are pulled directly (override with TISCORD_IMAGE / TISCORD_WEB_IMAGE if needed).'
}

# ---------- Docker & System Setup ----------

install_docker_packages() {
  local packages=(openssl ca-certificates)
  if ! command -v docker >/dev/null 2>&1; then packages+=(docker.io); fi
  if ! docker compose version >/dev/null 2>&1; then
    if apt-cache show docker-compose-v2 >/dev/null 2>&1; then packages+=(docker-compose-v2)
    elif apt-cache show docker-compose-plugin >/dev/null 2>&1; then packages+=(docker-compose-plugin)
    else packages+=(docker-compose); fi
  fi
  DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${packages[@]}"
}

docker_setup() {
  local iran=${1:-0}
  if (( iran )); then
    configure_ubuntu_mirrors
  fi
  if ! docker compose version >/dev/null 2>&1 || ! command -v openssl >/dev/null 2>&1; then
    command -v apt-get >/dev/null 2>&1 || die 'Install Docker Engine, Compose v2 and OpenSSL first.'
    if (( !iran )); then
      run_with_spinner 'Updating apt package index' apt-get update -qq ||
        die 'apt-get update failed. Retry with --iran if this server is in Iran.'
    fi
    run_with_spinner 'Installing Docker, Compose v2 & OpenSSL' install_docker_packages ||
      die 'Package installation failed.'
  else
    ok 'Docker Compose v2 & OpenSSL already installed'
  fi
  docker compose version >/dev/null 2>&1 || die 'Install Docker Compose v2 and retry.'
  if (( iran )); then
    configure_docker_mirrors
  fi
  if ! docker info >/dev/null 2>&1; then
    run_with_spinner 'Starting Docker daemon' systemctl start docker || die 'Could not start Docker daemon.'
  fi
  docker info >/dev/null 2>&1 || die 'Docker daemon not available.'
  ok 'Docker daemon is running'
}

automatic_domain() {
  local ip octet
  ip=$(curl -4fsS --max-time 8 https://api.ipify.org) || die 'Specify TISCORD_DOMAIN explicitly.'
  [[ "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || die 'No public IPv4 detected.'
  for octet in ${ip//./ }; do ((10#$octet <= 255)) || die 'Invalid IPv4'; done
  printf '%s.sslip.io' "${ip//./-}"
}

# ---------- Runtime & Manager Functions (exported to ./manage) ----------

# Read only the fields we need. Never execute the secret file as shell code.
setting() { sed -n "s/^$1=//p" .env | tail -n 1; }
dc() { docker compose --env-file .env "$@"; }

probe() {
  local url=$1
  curl -fsS --connect-timeout 4 --max-time 8 --retry 12 --retry-all-errors --retry-delay 3 "$url" >/dev/null ||
    die "$url failed. Check DNS, provider firewall and ./manage logs caddy."
  ok "$url"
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
  printf '\n'
  if [[ $(setting TISCORD_LAYOUT) == web ]]; then
    api=$(setting TISCORD_API_URL)
    web="https://$(setting WEB_DOMAIN)"
    probe "$api/readyz"
    cors_check "$api" "$web"
    probe "$web/"
    curl -fsS --max-time 10 "$web/" | grep -F "name=\"tiscord-api\" content=\"$api\"" >/dev/null || die 'Unexpected API in published web bundle.'
    printf '\n'
    ok "Web login: ${C_BOLD}${web}${C_RESET}"
    return
  fi
  api=$(setting TISCORD_PUBLIC_URL)
  probe "$api/readyz"
  probe "$api/api/node/info"
  probe "$api/admin/"
  if [[ $(setting TISCORD_LOCAL_WEB) == 1 ]]; then
    probe "$api/"
    curl -fsS --max-time 10 "$api/" | grep -F 'name="tiscord-api"' >/dev/null || die 'Web bundle unavailable.'
  fi
  if [[ $(setting TISCORD_LOCAL_VOICE) == 1 ]]; then
    voice=$(setting LIVEKIT_DOMAIN)
    probe "https://$voice/"
    probe http://127.0.0.1:7880/
  fi
  printf '\n'
  if (( UI_TTY )); then
    printf '%s╭────────────────────────────────────────────────────────╮%s\n' "$C_GREEN" "$C_RESET"
    printf '%s│%s  %s✓ Tiscord is up and healthy!%s                          %s│%s\n' "$C_GREEN" "$C_RESET" "$C_BOLD" "$C_RESET" "$C_GREEN" "$C_RESET"
    printf '%s╰────────────────────────────────────────────────────────╯%s\n' "$C_GREEN" "$C_RESET"
  else
    printf '=== Tiscord is up and healthy! ===\n'
  fi
  printf '\n'
  if [[ $(setting TISCORD_LOCAL_WEB) == 1 ]]; then
    printf '  %-14s %s%s%s\n' 'Web login:' "$C_CYAN" "$api" "$C_RESET"
  fi
  printf '  %-14s %s%s%s\n' 'Desktop URL:' "$C_CYAN" "$api" "$C_RESET"
  printf '  %-14s %s%s/admin/%s\n' 'Admin panel:' "$C_CYAN" "$api" "$C_RESET"
  if [[ $(setting TISCORD_LOCAL_VOICE) == 1 ]]; then
    printf '  %-14s %swss://%s%s\n' 'Voice (WSS):' "$C_CYAN" "$voice" "$C_RESET"
  else
    info "Connect a voice host in $api/admin/#config (default) or #nodes (regional)."
  fi
  printf '\n  %sNext steps:%s\n' "$C_BOLD" "$C_RESET"
  printf '    • View owner credentials (private terminal): %ssudo /opt/tiscord-deploy/manage credentials%s\n' "$C_DIM" "$C_RESET"
  printf '    • Check status / logs:                        %ssudo /opt/tiscord-deploy/manage status | logs%s\n' "$C_DIM" "$C_RESET"
  printf '    • Back up before changes:                     %ssudo /opt/tiscord-deploy/manage backup%s\n' "$C_DIM" "$C_RESET"
  printf '    • Invite a second account on another network and test voice, camera & Watch audio.\n\n'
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
  ok "Private backup: $folder (includes secrets). Encrypt before moving off host."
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
      ok 'API recreated. Local web, data and voice settings are unchanged.' ;;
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
    echo 'UI_TTY=0; C_RESET=""; C_BOLD=""; C_DIM=""; C_CYAN=""; C_GREEN=""; C_YELLOW=""; C_RED=""'
    declare -f init_ui die info ok warn setting dc probe cors_check check_stack backup_stack manage_stack
    echo 'init_ui'
    echo 'manage_stack "$@"'
  } > "$1/manage"
  chmod 700 "$1/manage"
}

# ---------- Layout Preparation ----------

prepare_core() {
  local dir=$1 layout=$2 web=1 voice=1 origin="" host owner password files=core.yml lk=""
  if [[ "$layout" == core ]]; then
    web="${TISCORD_LOCAL_WEB:-$(ask 'Include local web bundle? 1=yes 0=no' 0)}"
    voice="${TISCORD_LOCAL_VOICE:-$(ask 'Include local LiveKit voice? 1=yes 0=no' 0)}"
    [[ "$web" =~ ^[01]$ && "$voice" =~ ^[01]$ ]] || die 'Choose 0 or 1 for each local component.'
  fi
  host="${TISCORD_DOMAIN:-$(ask 'API hostname (leave blank for automatic sslip.io HTTPS)' '')}"
  if [[ -z "$host" ]]; then
    host=$(automatic_domain)
    info "Using automatic domain: ${C_BOLD}${host}${C_RESET}"
  fi
  valid_host "$host" || die 'Use a hostname without a scheme, port or path.'
  if [[ "$web" == 0 ]]; then
    origin="${TISCORD_WEB_ORIGIN:-$(ask 'Remote web origin (https://app.example.org, blank for desktop only)' '')}"
    origin="${origin%/}"
    if [[ -n "$origin" ]]; then
      valid_api "$origin" || die 'Expected an HTTPS web origin.'
      [[ "${origin,,}" != "https://${host,,}" ]] || die 'Choose local web for same-origin hosting.'
    fi
  fi
  owner="${TISCORD_ADMIN_USER:-$(ask 'Initial owner username' admin)}"
  [[ "$owner" =~ ^[a-zA-Z0-9_.-]{2,32}$ ]] || die 'Use 2–32 letters, digits, dot, dash or underscore.'
  password=$(openssl rand -hex 16)
  fetch_with_ui server "$SERVER_REV" deploy/docker-compose.core.yml "$dir/core.yml"
  fetch_with_ui server "$SERVER_REV" deploy/Caddyfile.core "$dir/Caddyfile.core"
  if [[ "$web" == 1 ]]; then
    fetch_with_ui server "$SERVER_REV" deploy/docker-compose.with-web.yml "$dir/web.yml"
    files+=:web.yml
  fi
  if [[ "$voice" == 1 ]]; then
    lk="${LIVEKIT_DOMAIN:-lk.$host}"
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
  printf '\n  %sSummary:%s\n' "$C_BOLD" "$C_RESET"
  printf '    • API:      https://%s  (TCP 80, 443)\n' "$host"
  if [[ "$web" == 1 ]]; then printf '    • Web:      https://%s  (bundled)\n' "$host"; fi
  if [[ "$voice" == 1 ]]; then
    printf '    • Voice:    %s  (TCP 7881; UDP 3478, 40000-40999, %s-%s)\n' \
      "$lk" "${LIVEKIT_UDP_START:-50000}" "$((${LIVEKIT_UDP_START:-50000}+100))"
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
  fetch_with_ui client "$CLIENT_REV" deploy/compose.yml "$dir/compose.yml"
  fetch_with_ui client "$CLIENT_REV" deploy/Caddyfile "$dir/Caddyfile"
  cat > "$dir/.env" <<EOF
TISCORD_LAYOUT=web
WEB_DOMAIN=$host
TISCORD_API_URL=$api
TISCORD_WEB_IMAGE=ghcr.io/tiscordrust/client-web:main
EOF
  printf '\n  %sSummary:%s\n' "$C_BOLD" "$C_RESET"
  printf '    • Web:      https://%s  (TCP 80, 443)\n' "$host"
  printf '    • API:      %s\n' "$api"
}

show_help() {
  cat <<'EOF'
Usage: install.sh [OPTIONS]

Options:
  --iran                Auto-select fastest Iranian Ubuntu & Docker Hub mirrors
  --mirrors-only        Only optimize Ubuntu & Docker Hub mirrors and exit
  --plan                Show available deployment modes
  --render EMPTY_DIR    Generate Compose & config files without changing the system
  -h, --help            Show this help message

Environment variables:
  TISCORD_IRAN=1              Same as --iran (set 0 to skip prompt)
  TISCORD_MODE=ez|core|web|voice
  TISCORD_YES=1               Accept defaults non-interactively
  TISCORD_DOMAIN=HOST         API hostname (blank = automatic sslip.io)
  TISCORD_WEB_ORIGIN=URL      Separate web origin for core mode
  TISCORD_LOCAL_WEB=0|1       Local web bundle for core mode
  TISCORD_LOCAL_VOICE=0|1     Local LiveKit voice for core mode
  TISCORD_UBUNTU_MIRRORS=...  Custom space-separated Ubuntu mirror hostnames
  TISCORD_DOCKER_MIRRORS=...  Custom space-separated Docker Hub mirror URLs
  NO_COLOR=1                  Disable colored output and spinners
EOF
}

show_mode_menu() {
  printf '%sSelect deployment mode:%s\n' "$C_BOLD" "$C_RESET"
  printf '  %s1)%s %-11s %sAll-in-one: API, database, web, LiveKit voice & HTTPS%s %s(default)%s\n' "$C_CYAN" "$C_RESET" 'EZ Mode' "$C_DIM" "$C_RESET" "$C_GREEN" "$C_RESET"
  printf '  %s2)%s %-11s %sAPI, database & HTTPS (optional local web / voice)%s\n' "$C_CYAN" "$C_RESET" 'Core' "$C_DIM" "$C_RESET"
  printf '  %s3)%s %-11s %sStatic browser bundle & HTTPS pointing to an API%s\n' "$C_CYAN" "$C_RESET" 'Web only' "$C_DIM" "$C_RESET"
  printf '  %s4)%s %-11s %sDedicated LiveKit, TURN & HTTPS voice server%s\n' "$C_CYAN" "$C_RESET" 'Media node' "$C_DIM" "$C_RESET"
  printf '\n'
}

# ---------- Entry Point ----------

main() {
  local choice layout stage render=0 mirrors_only=0 iran="${TISCORD_IRAN:-}" dest=/opt/tiscord-deploy helper
  init_ui
  trap 'if (( UI_TTY )); then printf "\033[?25h"; fi' EXIT

  while (( $# > 0 )); do
    case "$1" in
      --iran) iran=1; shift ;;
      --mirrors-only) mirrors_only=1; iran=1; shift ;;
      --plan)
        echo '1 EZ: API, database, web, local LiveKit, HTTPS
2 Core: API, database, HTTPS and optional local web and voice
3 Web: browser bundle and HTTPS
4 Media node: dedicated LiveKit, TURN and HTTPS'
        return ;;
      --render)
        [[ $# -ge 2 && -d "$2" && -z "$(ls -A "$2")" ]] || die 'Use an empty staging directory.'
        render=1; stage="$2"; shift 2 ;;
      -h|--help) show_help; return ;;
      *) die "Unknown option: $1 (try --help)" ;;
    esac
  done

  if (( mirrors_only )); then
    [[ $EUID == 0 && "$(uname -s)" == Linux ]] || die 'Run with sudo on Linux.'
    banner
    STEP_TOTAL=2
    step 'Ubuntu apt mirror optimization'
    configure_ubuntu_mirrors
    step 'Docker Hub registry mirror optimization'
    configure_docker_mirrors
    printf '\n'
    ok 'Mirror optimization complete.'
    return
  fi

  if (( !render )); then
    [[ $EUID == 0 && "$(uname -s)" == Linux ]] || die 'Run with sudo on Linux.'
  fi

  banner

  show_mode_menu
  choice="${TISCORD_MODE:-$(ask 'What should run here?' 1)}"
  case "$choice" in
    1|ez) layout=ez ;;
    2|core) layout=core ;;
    3|web) layout=web ;;
    4|voice|media-node) layout=voice ;;
    *) die 'Choose ez, core, web or voice.' ;;
  esac

  if (( !render )) && [[ -z "$iran" ]]; then
    if [[ "${TISCORD_YES:-0}" != 1 ]] && ( : </dev/tty ) 2>/dev/null; then
      printf '\n'
      if ask_bool 'Server in Iran? Auto-select fastest Ubuntu & Docker mirrors?' n; then
        iran=1
      else
        iran=0
      fi
    else
      iran=0
    fi
  fi
  if [[ "$iran" != 1 ]]; then iran=0; fi

  if (( render )); then
    STEP_TOTAL=1
    step 'Rendering configuration & templates'
  else
    [[ ! -e "$dest" && ! -e /opt/tiscord-livekit && ! -e /opt/tiscord/deploy/.env ]] ||
      die 'Existing installation detected. Use its management command. No files replaced.'
    if (( iran )); then
      STEP_TOTAL=5
      step 'System dependencies, Docker & Iran mirrors'
    else
      STEP_TOTAL=4
      step 'System dependencies & Docker'
    fi
    docker_setup "$iran"
    stage=$(mktemp -d /opt/.tiscord-install.XXXXXXXX)
    step 'Configuration & templates'
  fi

  helper=$(mktemp)
  fetch_with_ui media-node "$VOICE_REV" install.sh "$helper"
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
  if (( render )); then
    ok "Rendered ${layout} configuration into ${stage}"
    return
  fi

  step 'Validating & pulling container images'
  (
    cd "$stage"
    dc config --quiet
    if [[ "$layout" == web ]]; then
      cors_check "$(setting TISCORD_API_URL)" "https://$(setting WEB_DOMAIN)"
      ok 'CORS preflight check passed'
    fi
    run_with_spinner 'Pulling Docker images (this may take a minute)' dc pull ||
      die 'Image pull failed. If in Iran, retry with --iran or check network/mirrors.'
  )

  mv -T "$stage" "$dest"

  step 'Starting services & running health checks'
  run_with_spinner 'Starting containers' "$dest/manage" start || die 'Failed to start containers.'
  "$dest/manage" check
}

if [[ "${BASH_SOURCE[0]:-}" == "$0" || -z "${BASH_SOURCE[0]:-}" ]]; then main "$@"; fi
