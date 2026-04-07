# cctv-monitor

Self-hosted [Frigate](https://github.com/blakeblackshear/frigate) NVR in Docker: RTSP cameras, motion recording on external storage, and CPU-based object detection. MQTT and extra services (e.g. Double Take) are left for later.

## Prerequisites

- Docker and Docker Compose (plugin or standalone `docker-compose`)
- Cameras reachable on the LAN with RTSP (Hikvision-style paths such as `/Streaming/Channels/101` are common for EZVIZ/Hikvision-compatible firmware)
- Enough disk space for recordings and a path you can bind-mount (e.g. an external drive)

## Layout

| Path | Purpose |
|------|---------|
| `docker-compose.yml` | Frigate service, ports, `shm_size`, volumes |
| `.env` | Secrets and host paths (create from `.env.example`; **not** committed) |
| `frigate/config/config.yml` | Frigate configuration (mounted as `/config` in the container) |

**Important:** The config file must be **`frigate/config/config.yml`**, not `frigate/config.yml` at the repo root. Only the `frigate/config/` directory is mounted to `/config`.

## Quick start

1. Clone this repository and enter the directory.

2. Copy the environment template and edit it:

   ```bash
   cp .env.example .env
   ```

   Set `FRIGATE_MEDIA_PATH`, `FRIGATE_UI_PORT`, per-camera RTSP hosts, users, and passwords.

3. Ensure the host recording directory exists (or let Docker create the final segment under an already-mounted mount):

   ```bash
   mkdir -p "${FRIGATE_MEDIA_PATH:-/media/user/Morpheus_ext01/frigate}"
   ```

4. Start Frigate:

   ```bash
   docker compose up -d
   ```

5. Open the UI at `http://<host>:<FRIGATE_UI_PORT>` (default host port `5000` if unset). On first run, check container logs for the generated admin password if you use Frigate’s built-in authentication.

## Environment variables (`.env`)

| Variable | Meaning |
|----------|---------|
| `TZ` | Timezone for logs and UI |
| `FRIGATE_MEDIA_PATH` | Host path mounted at `/media/frigate` (recordings, clips, etc.) |
| `FRIGATE_UI_PORT` | Host port mapped to Frigate’s HTTP UI (container port **5000** inside) |
| `FRIGATE_CAMERA_NN_HOST` | Camera IP or hostname (no `http://`, no port) |
| `FRIGATE_CAMERA_NN_RTSP_USER` / `FRIGATE_CAMERA_NN_RTSP_PASSWORD` | RTSP credentials for that camera |

RTSP URLs in `config.yml` use Frigate’s `{FRIGATE_…}` substitution; see [Frigate environment variables](https://docs.frigate.video/configuration/).

## Ports and resources

- **UI:** `FRIGATE_UI_PORT` → container `5000` (and optionally `8971` for authenticated/TLS UI if you add it in Compose).
- **8554 / 8555:** go2rtc RTSP/WebRTC (exposed as in `docker-compose.yml`).
- **Shared memory:** `shm_size` is set to **512 MB** for multiple camera streams; increase if Frigate warns about SHM.

## Changing configuration

- Edit **`frigate/config/config.yml`** (retention, objects, detect resolution/fps, RTSP paths, camera names).
- Edit **`.env`** for secrets and host-only settings.
- Apply changes:

  ```bash
  docker compose restart frigate
  ```

  Recreate the container if you change Compose (image, volumes, `shm_size`, ports):

  ```bash
  docker compose up -d --force-recreate
  ```

## Security and Git

- **Never commit `.env`** (it is listed in `.gitignore`).
- Keep cameras on a trusted LAN; do not expose the Frigate UI to the internet without a reverse proxy, TLS, and strong authentication.
- Rotate camera passwords if they were ever shared or committed by mistake.

## References

- [Frigate documentation](https://docs.frigate.video/)
- [Frigate Docker image](https://ghcr.io/blakeblackshear/frigate)
