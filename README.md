# cctv-monitor

Self-hosted [Frigate](https://github.com/blakeblackshear/frigate) NVR in Docker: four LAN RTSP cameras restreamed through go2rtc, CPU object detection, continuous recording on external storage, and HTTPS live view with optional two-way talk. MQTT and extra services (e.g. Double Take) are left for later.

## Prerequisites

- Docker and Docker Compose (plugin or standalone `docker-compose`)
- Cameras reachable on the LAN with RTSP (Hikvision-style paths such as `/Streaming/Channels/101` and `/102` are common for EZVIZ/Hikvision-compatible firmware)
- Enough disk space for **7 days of continuous recording** plus motion clips (a dedicated external drive is assumed)

## Layout

| Path | Purpose |
|------|---------|
| `docker-compose.yml` | Frigate service, ports, `shm_size`, volumes |
| `.env` | Secrets and host paths (create from `.env.example`; **not** committed) |
| `frigate/config.yml.example` | Public Frigate config template (copy to `frigate/config/config.yml`) |
| `frigate/config/config.yml` | Live Frigate configuration (gitignored; mounted as `/config`) |
| `frigate/certs/ca.cnf` / `server.cnf` | Templates for a local CA and server cert |
| `frigate/certs/live/` | `fullchain.pem` + `privkey.pem` mounted into Frigate (gitignored) |

**Important:** The config file must be **`frigate/config/config.yml`**, not `frigate/config.yml` at the repo root. Only the `frigate/config/` directory is mounted to `/config`.

## Quick start

1. Clone this repository and enter the directory.

2. Copy the environment template and edit it:

   ```bash
   cp .env.example .env
   ```

   Set `FRIGATE_MEDIA_PATH`, `FRIGATE_UI_PORT`, `TZ`, and per-camera RTSP hosts, users, and passwords.

3. Copy the Frigate config template and set WebRTC candidates to this machine's IPs:

   ```bash
   cp frigate/config.yml.example frigate/config/config.yml
   ```

4. Ensure the host recording directory exists (or let Docker create the final segment under an already-mounted mount):

   ```bash
   mkdir -p "${FRIGATE_MEDIA_PATH:-/media/frigate}"
   ```

5. Place TLS files at `frigate/certs/live/fullchain.pem` and `frigate/certs/live/privkey.pem` (generate from `frigate/certs/ca.cnf` / `server.cnf`, or copy an existing pair). Compose bind-mounts that directory to `/etc/letsencrypt/live/frigate`. Edit `server.cnf` with this host's names and IPs before generating.

6. Start Frigate:

   ```bash
   docker compose up -d
   ```

7. Open the unauthenticated HTTP UI at `http://<host>:<FRIGATE_UI_PORT>` (default host port `5000` if unset), or the authenticated HTTPS UI at `https://<host>:8971`. On first run, the admin password is printed in the logs:

   ```bash
   docker compose logs frigate | grep -i password
   ```

   To reset a lost admin password, set `auth.reset_admin_password: true` in `config.yml`, restart, read the new password from the logs, then remove that flag.

## Environment variables (`.env`)

| Variable | Meaning |
|----------|---------|
| `TZ` | Timezone for logs and UI |
| `FRIGATE_MEDIA_PATH` | Host path mounted at `/media/frigate` (recordings, clips, etc.) |
| `FRIGATE_UI_PORT` | Host port mapped to Frigate’s HTTP UI (container port **5000** inside) |
| `FRIGATE_TLS_PORT` | Host port mapped to the authenticated HTTPS UI (container **8971**) |
| `FRIGATE_CAMERA_NN_HOST` | Camera IP or hostname (no `http://`, no port) |
| `FRIGATE_CAMERA_NN_RTSP_USER` / `FRIGATE_CAMERA_NN_RTSP_PASSWORD` | RTSP credentials for that camera |

RTSP URLs in `config.yml` use Frigate’s `{FRIGATE_…}` substitution; see [Frigate environment variables](https://docs.frigate.video/configuration/).

WebRTC ICE candidates are **not** read from `.env`. Set them under `go2rtc.webrtc.candidates` in `frigate/config/config.yml` to the Frigate host’s LAN IP and Tailscale IP (port `8555`).

## How streams are wired

go2rtc opens one RTSP session per camera stream. Frigate then records and detects from `rtsp://127.0.0.1:8554/...` so opening Live in the web UI does not steal the recorder’s camera connection.

| Role | Camera channel | Notes |
|------|----------------|-------|
| Record | `/Streaming/Channels/101` (main, ~3MP HEVC) | Audio is copied (`preset-record-generic-audio-copy`) |
| Detect | `/Streaming/Channels/102` (sub, 768×432 @ 5 fps) | CPU detector tracks person, dog, cat |
| Live **Main** | restream of 101 | Listen-only, full resolution |
| Live **Talk** | 102 on cam_01–03, 101 on cam_04 | Two-way talk; the speaker backchannel is only advertised on those channels |

Recording keeps **7 days continuous** and **7 days motion**. Snapshots are off.

## Ports and resources

- **HTTP UI:** `FRIGATE_UI_PORT` → container `5000` (no login; keep this off the public internet).
- **HTTPS UI:** `FRIGATE_TLS_PORT` (default **8971**) → authenticated TLS. Required for the browser microphone.
- **8554 / 8555:** go2rtc RTSP / WebRTC.
- **Shared memory:** `shm_size` is **512 MB**; increase if Frigate warns about SHM.

## HTTPS and two-way talk

1. Generate a local CA and server cert (see `frigate/certs/ca.cnf` / `server.cnf`), then import **`frigate/certs/ca.crt`** into the client **System** keychain as a trusted SSL root (login-keychain trust is not enough for Chrome on macOS):

   ```bash
   sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain /path/to/ca.crt
   ```

2. Quit the browser fully and open `https://<hostname-or-ip>:8971` using a name that is on the certificate SAN (LAN IP, Tailscale IP, or MagicDNS name you put in `frigate/certs/server.cnf` before generating).
3. Log in as `admin`, open **Live**, select the **Talk** stream, and allow the microphone.

A self-signed CA will show “connection is not private” until that CA is trusted. Tailscale Serve (Let’s Encrypt on `*.ts.net`) is an alternative if you enable Serve on the tailnet.

## Changing configuration

- Edit **`frigate/config/config.yml`** (retention, objects, detect resolution/fps, go2rtc streams, WebRTC candidates).
- Edit **`.env`** for secrets and host-only settings.
- Apply config-only changes:

  ```bash
  docker compose restart frigate
  ```

  Recreate the container if you change Compose (image, volumes, `shm_size`, ports):

  ```bash
  docker compose up -d --force-recreate
  ```

## Security and Git

- **Never commit `.env`**, `frigate/config/config.yml`, notification keys (`*.pem`), or TLS private keys (`*.key`, `frigate/certs/live/`).
- Generated certs (`*.crt`) stay local. Commit only `ca.cnf` / `server.cnf` templates.
- Keep cameras on a trusted LAN; do not expose port **5000** to the internet. Use **8971** (or a reverse proxy) with a strong admin password.
- Rotate camera passwords if they were ever shared or committed by mistake.

## References

- [Frigate documentation](https://docs.frigate.video/)
- [Frigate restream / go2rtc](https://docs.frigate.video/configuration/restream/)
- [Frigate TLS](https://docs.frigate.video/configuration/tls/)
- [Frigate Docker image](https://ghcr.io/blakeblackshear/frigate)
