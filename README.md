# Tiscord Deploy

One installer for fresh Linux hosts. The default **EZ Mode** runs chat, SQLite storage, uploads, web, LiveKit, TURN and HTTPS on one machine. The music bot is optional and installed separately.

[راهنمای فارسی نصب](README.fa.md) · [Server](https://github.com/TiscordRust/server) · [Web and desktop](https://github.com/TiscordRust/client) · [Media nodes](https://github.com/TiscordRust/media-node)

[Compare layouts](https://tiscordrust.github.io/#/en/host) · [Separate web](https://tiscordrust.github.io/#/en/split) · [Regional setup](https://tiscordrust.github.io/#/en/voice) · [Backup and recovery](https://tiscordrust.github.io/#/en/care)

![An example channel pinned to one regional node](https://raw.githubusercontent.com/TiscordRust/docs/main/screenshots/channel-routing.png)

## Regional calls

Upgrade clients before Core so they can publish screen tracks to LiveKit. Microphone, camera, screen video and system audio all follow the selected channel region. Core issues grants and handles webhooks. Users choose Watch to receive a screen and its sound. New installations include UDP TURN on each media host. Older installations retain their existing Compose and firewall settings until migrated.

## Start on a fresh machine

Use Bash, curl, sudo, a public IPv4 and Docker with the Compose v2 plugin. On apt systems the installer attempts to install missing packages. Use a fresh Ubuntu VPS with 80/443 free. Allow TCP 80/443, plus TCP 7881 and UDP 3478, 40000–40999 and 50000–50100 on machines running LiveKit. Keep 8080 and 7880 private. Configure provider and host firewalls yourself.

~~~sh
curl -fsSL https://raw.githubusercontent.com/TiscordRust/deploy/main/install.sh | sudo bash
~~~

### Iran mode (fastest Ubuntu & Docker mirrors)

On servers inside Iran, pass `--iran` (or set `TISCORD_IRAN=1`, or answer **y** at the interactive prompt) to benchmark domestic mirrors in parallel and automatically configure the fastest working ones:

~~~sh
curl -fsSL https://raw.githubusercontent.com/TiscordRust/deploy/main/install.sh | sudo TISCORD_IRAN=1 bash
~~~

To only benchmark and apply mirrors without running a full installation:

~~~sh
curl -fsSL https://raw.githubusercontent.com/TiscordRust/deploy/main/install.sh | sudo bash -s -- --mirrors-only
~~~

- **Ubuntu apt mirrors:** Benchmarks each candidate by downloading the actual `dists/<codename>/Release` file over HTTP (not just ICMP ping), checks whether `<codename>-security` is available, backs up the existing source file to `.tiscord.bak`, and retries the next fastest mirror if `apt-get update` fails. Supports both Ubuntu 24.04+ `ubuntu.sources` and legacy `sources.list`, and skips ARM (`ports.ubuntu.com`) hosts automatically.
- **Docker Hub mirrors:** Probes each candidate's `/v2/` endpoint (accepting HTTP 200/401 and rejecting HTML/error pages), safely merges the top 3 fastest mirrors into `/etc/docker/daemon.json` without removing existing settings, and rolls back if Docker fails to restart.
- Override candidate lists anytime with `TISCORD_UBUNTU_MIRRORS` and `TISCORD_DOCKER_MIRRORS` (space-separated), or disable colors and spinners with `NO_COLOR=1`.
- Docker `registry-mirrors` accelerates Docker Hub images (`caddy`, `livekit`, `alpine`). Application images on `ghcr.io` are pulled directly and can be overridden with `TISCORD_IMAGE` / `TISCORD_WEB_IMAGE`.

Press Enter for EZ, leave the hostname blank for automatic sslip.io names or point two DNS-only records at the host, for example chat.example.org and lk.chat.example.org. For a different media hostname set LIVEKIT_DOMAIN. Use a private terminal for the generated owner password. To review before installing download the script and run `bash install.sh --plan`. To inspect generated Compose files without starting services use `TISCORD_YES=1 TISCORD_DOMAIN=chat.example.org bash install.sh --render "$(mktemp -d)"` and keep that directory private.

| Mode | On this host | Inputs |
| --- | --- | --- |
| 1 · ez | All services | TISCORD_DOMAIN, TISCORD_ADMIN_USER (optional) |
| 2 · core | API, database, admin and TLS | Set TISCORD_LOCAL_WEB and TISCORD_LOCAL_VOICE independently to 0 or 1. Set TISCORD_WEB_ORIGIN for remote web. |
| 3 · web | Static browser bundle and TLS | WEB_DOMAIN and TISCORD_PRIMARY_URL |
| 4 · media-node (voice) | LiveKit, TURN and TLS | LIVEKIT_DOMAIN and TISCORD_PRIMARY_URL |

For automation set TISCORD_MODE to the mode name and TISCORD_YES=1. Use distinct hostnames. The installer fetches revision-pinned templates, never a full application checkout. Application images follow main. New installations refuse to overwrite existing Tiscord directories.

## Separate machines

Run the following on three different hosts, each with a reviewed copy of install.sh. Replace every example hostname first.

~~~sh
sudo TISCORD_YES=1 TISCORD_MODE=core TISCORD_DOMAIN=api.example.org TISCORD_WEB_ORIGIN=https://app.example.org bash install.sh
sudo TISCORD_YES=1 TISCORD_MODE=web WEB_DOMAIN=app.example.org TISCORD_PRIMARY_URL=https://api.example.org bash install.sh
sudo TISCORD_YES=1 TISCORD_MODE=voice LIVEKIT_DOMAIN=voice.example.org TISCORD_PRIMARY_URL=https://api.example.org bash install.sh
~~~

Web installation checks CORS before starting. Use the API URL in desktop and open /admin/ on the API. On the voice host read the pairing fields privately with `sudo /opt/tiscord-livekit/manage credentials`. Register the default under Voice & LiveKit and restart the API, or add unique regional endpoints under Nodes & Voice. Never put voice keys on web hosts. See [voice operations](https://github.com/TiscordRust/media-node).

## Maintenance and migration

On the API or standalone web host use `sudo /opt/tiscord-deploy/manage` followed by status, check, logs, stop, start or update web. On the API host credentials shows initial login details, backup briefly stops the API and writes a private archive plus deployment settings, and update server or update livekit may interrupt calls. Edit the image tags in .env to pin a known version before updating. Keep an encrypted, off-host copy of backups. Restore-test on an isolated project with an empty volume before relying on them.

For migration from EZ, preserve the API domain, project name, data volume, JWT and TOTP keys. Attach the new voice node, test one channel from two networks, then route additional channels. Leave local media running until calls end. To stage a web host run `sudo /opt/tiscord-deploy/manage web-origin https://app.example.org` during a maintenance window, then install web on that host. This recreates only the API. The old browser URL remains available for rollback. To revert, restore the previous channel routes and run `manage web-origin off`. No new user accounts or database transfer are required.

For installations using the older /opt/tiscord layout, keep using its CLI and follow the [existing deployment migration guide](https://github.com/TiscordRust/server/blob/main/deploy/CORE.md). Do not start a second writer on the same volume.

## Verify

Run `bash tests/check.sh` with Compose installed. The GitHub workflow also launches EZ containers, checks the API, web and voice listeners, signs in as owner, republishes the web bundle without restarting the API and checks the backup. Public certificates, firewall rules and two-way audio must be checked on the actual hosts.
