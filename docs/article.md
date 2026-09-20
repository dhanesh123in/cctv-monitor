---
title: Building a Self-Hosted CCTV System with Frigate
subtitle: A Docker-based NVR for four RTSP cameras, local object detection, and continuous recording on external storage
tags:
  - Self-Hosting
  - Home Security
  - Docker
  - Frigate
  - Smart Home
  - Open Source
  - Homelab
repo: https://github.com/dhanesh123in/cctv-monitor
---

# Building a Self-Hosted CCTV System with Frigate

*How to replace cloud camera subscriptions with a Docker-based NVR that records on your own hardware, detects objects locally, and keeps footage off someone else's servers.*

The running config for everything below is **[cctv-monitor on GitHub](https://github.com/dhanesh123in/cctv-monitor)**. This article is the why; the README in that repo is the operator runbook.

---

## The problem with "smart" cameras

Most consumer security cameras promise convenience: plug in, download an app, pay a monthly fee for cloud storage. It works — until it doesn't.

Cloud recordings disappear when you cancel the subscription. Privacy policies change. Footage transits through third-party servers you don't control. And if you're running four or more cameras, those fees add up fast.

The alternative is a network video recorder you own, on hardware you control, with recordings stored on a drive you can unplug and take with you. No recurring bill. No vendor lock-in.

**cctv-monitor** is a small Docker Compose project that runs [Frigate](https://github.com/blakeblackshear/frigate) as a self-hosted NVR for four LAN RTSP cameras, with CPU-based object detection, go2rtc restreaming, and seven-day continuous recording to an external drive.

---

## Why Frigate?

Frigate sits in a sweet spot between DIY scripts and enterprise VMS software. It:

- Ingests RTSP streams from IP cameras on your LAN
- Restreams them once through go2rtc so live view, detection, and recording share the same camera connections
- Runs object detection (person, dog, cat, and so on) locally
- Records continuously, with extra retention around motion, then exposes a web UI for live view, timeline scrubbing, and event review
- Integrates with Home Assistant, MQTT, and tools like Double Take for face recognition

For a home lab or small property, it is the most mature self-hosted option available. The CPU-only path means you do not need a Coral TPU or NVIDIA GPU to get started — though you can add hardware acceleration later.

This project targets Frigate **0.17** (`ghcr.io/blakeblackshear/frigate:stable`) and keeps the stack small: one Compose service, one config file, environment variables for secrets, and a local TLS certificate for the authenticated UI.

---

## Architecture at a glance

go2rtc sits in front of the cameras. The browser watches go2rtc; Frigate records and detects from go2rtc. The cameras see one RTSP client per stream, not one per UI tab.

```
┌─────────────┐   RTSP 101/102    ┌──────────────────┐      MSE / WebRTC
│  IP cameras │──────────────────▶│  go2rtc          │──────────────────▶ browser
│  (LAN)      │                   │  (inside Frigate)│                    Live (listen-only)
└─────────────┘                   └────────┬─────────┘
                                           │ rtsp://127.0.0.1:8554
                                           ▼
                                  ┌──────────────────┐
                                  │  Frigate ffmpeg  │
                                  │  • Record (101)  │
                                  │  • Detect (102)  │
                                  └────────┬─────────┘
                                           ▼
                                  ┌──────────────────┐
                                  │  External drive  │
                                  │  /media/frigate  │
                                  └──────────────────┘
```

| Path | Purpose |
|------|---------|
| `docker-compose.yml` | Frigate service, ports, `shm_size`, volumes |
| `.env` | Secrets and host paths (create from `.env.example`; not committed) |
| `frigate/config.yml.example` | Public Frigate config template (copy to `frigate/config/config.yml`) |
| `frigate/config/config.yml` | Live cameras, go2rtc, detection, retention, TLS (gitignored) |
| `frigate/certs/` | Local CA templates plus live certs mounted at `/etc/letsencrypt/live/frigate` |
| `scripts/storage-report.sh` | Disk usage vs 7-day continuous retention |

Frigate's config directory is bind-mounted at `/config`. Recordings land on an external drive via `FRIGATE_MEDIA_PATH` (for example `/media/frigate` on the host → `/media/frigate` in the container), keeping video off the boot disk.

---

## Camera compatibility: EZVIZ and Hikvision-style RTSP

The four cameras in this deployment use EZVIZ/Hikvision-compatible firmware. RTSP on port 554 looks like this:

```
rtsp://admin:password@192.168.1.101:554/Streaming/Channels/101
```

Channel `101` is the main high-resolution stream (here HEVC ~2304×1296 @ 15 fps). Channel `102` is the sub-stream (768×432). **Record** uses `101`; **detect** uses `102` at **5 fps**.

Consumer firmware often allows only one or two simultaneous RTSP clients. If Live in the web UI opens a second session on the same channel, the recorder can drop. Restreaming through go2rtc avoids that: the UI never talks to the camera directly.

Live view has three named streams per camera: **Main** (HD), **Sub**, and **Talk**. All three are listen-only (camera microphone to the browser). Talk is an extra restream of `102` on cam_01–03 and of `101` on cam_04; it is not two-way. Browser mic → camera speaker is not enabled on this stack.

If your firmware uses a different RTSP path, change only that camera's go2rtc URLs in `frigate/config/config.yml`.

---

## Design decisions

### CPU detection, not GPU

Frigate supports Coral USB accelerators, NVIDIA GPUs, and OpenVINO on Intel iGPUs. This deployment uses the built-in CPU detector:

```yaml
detectors:
  cpu:
    type: cpu
```

Detection runs on the sub-stream at 768×432 / 5 fps, tracking **person**, **dog**, and **cat**. That is enough for a doorway or yard without decoding four 3MP HEVC mains on the CPU. When detection latency becomes noticeable, a Coral USB accelerator is the usual upgrade.

### Restream once with go2rtc

Direct ffmpeg-to-camera URLs mean every Live viewer is another RTSP client. go2rtc holds the camera sessions; Frigate records and detects from `rtsp://127.0.0.1:8554/<stream>` with `preset-rtsp-restream`. go2rtc transcodes AAC (and Opus for WebRTC). Record ffmpeg resamples that AAC while encoding so timestamps cannot drift to a single packet per clip, which is what made Review HLS stall on a loading spinner. Record and detect URLs append `#backchannel=0` so they do not occupy a camera speaker session.

WebRTC ICE candidates live under `go2rtc.webrtc.candidates` in the config. Put the Frigate host's LAN IP on port 8555. Add a Tailscale IP too if you watch cameras over MagicDNS. WebRTC is a Live fallback, not talk-back.

### Continuous recording, 7-day retention

Motion-only recording looks tidy on disk and confusing on the Review timeline. This setup keeps both:

```yaml
record:
  enabled: true
  continuous:
    days: 7
  motion:
    days: 7
```

Seven days of wall-to-wall footage plus motion-tagged events is enough to review a missed delivery without depending on the detector to have fired. Plan on tens of gigabytes per day across four HEVC mains; that is why recordings sit on the external drive.

Snapshots stay off (`snapshots: enabled: false`) so the timeline remains the primary review surface.

### Secrets in `.env`, not in Git

Camera passwords and host paths live in `.env`, which is listed in `.gitignore`. Frigate substitutes environment variables in the config:

```yaml
rtsp://{FRIGATE_CAMERA_01_RTSP_USER}:{FRIGATE_CAMERA_01_RTSP_PASSWORD}@{FRIGATE_CAMERA_01_HOST}:554/Streaming/Channels/101
```

Each camera has `FRIGATE_CAMERA_NN_HOST`, `_RTSP_USER`, and `_RTSP_PASSWORD`. The repository stays shareable; credentials stay on the host.

### TLS on port 8971

Port **5000** is Frigate's unauthenticated HTTP UI (mapped via `FRIGATE_UI_PORT`). Port **8971** is the authenticated HTTPS UI (`auth.cookie_secure: true`). Use 8971 (or Tailscale Serve) for login; keep 5000 off the public internet.

Compose mounts `frigate/certs/live` to `/etc/letsencrypt/live/frigate` (`fullchain.pem` + `privkey.pem`). Generate those from the committed `ca.cnf` / `server.cnf` templates (edit host names and IPs first). Clients must trust the `ca.crt` you generate. On macOS, import it into the **System** keychain — Chrome ignores login-keychain trust. Until that CA is imported, HTTPS shows as "not private" even though TLS is working. The [README](https://github.com/dhanesh123in/cctv-monitor) has the exact `security add-trusted-cert` command.

Tailscale Serve is optional remote access: Let's Encrypt on `*.ts.net` proxying to Frigate HTTPS 8971, for tailnet clients only. Do not proxy port 8555; WebRTC ICE stays direct to the host.

### MQTT deferred; local extras on

MQTT is off:

```yaml
mqtt:
  enabled: false
```

Home Assistant automations can wait. Semantic search and a custom person sub-label classifier are enabled in this config; face recognition and LPR are not.

---

## Getting it running

### Prerequisites

- Docker and Docker Compose
- Four cameras reachable on the LAN with RTSP enabled
- An external drive or large partition for continuous recordings

### Steps

1. Clone [cctv-monitor](https://github.com/dhanesh123in/cctv-monitor) and enter the directory:

   ```bash
   git clone https://github.com/dhanesh123in/cctv-monitor.git
   cd cctv-monitor
   ```

2. Copy the environment template and edit it:

   ```bash
   cp .env.example .env
   ```

   Set `FRIGATE_MEDIA_PATH`, `FRIGATE_UI_PORT`, `FRIGATE_TLS_PORT`, timezone (`TZ`), and per-camera RTSP hosts, users, and passwords.

3. Copy the Frigate config template and set WebRTC candidates to this machine's IPs:

   ```bash
   cp frigate/config.yml.example frigate/config/config.yml
   ```

4. Create the host recording directory:

   ```bash
   mkdir -p "${FRIGATE_MEDIA_PATH:-/media/frigate}"
   ```

5. Put TLS files at `frigate/certs/live/fullchain.pem` and `frigate/certs/live/privkey.pem` (generate from `frigate/certs/ca.cnf` / `server.cnf` after editing host names and IPs, or copy an existing pair). Compose bind-mounts that folder into the container.

6. Start Frigate:

   ```bash
   docker compose up -d
   ```

7. Open HTTP at `http://<host>:<FRIGATE_UI_PORT>` (default **5000**) or HTTPS at `https://<host>:8971`.

On first launch, check container logs for Frigate's generated admin password:

```bash
docker compose logs frigate | grep -i password
```

If that password is lost, set `auth.reset_admin_password: true`, restart, read the new password from the logs, then remove the flag.

### Config file location

The config file must be **`frigate/config/config.yml`**, not `frigate/config.yml` at the repo root. Only the `frigate/config/` directory is bind-mounted to `/config`. Placing the file anywhere else means Frigate starts with a blank config and none of your cameras appear.

### Applying changes

- Edit `frigate/config/config.yml` for retention, objects, go2rtc, or detect settings, then `docker compose restart frigate`.
- Edit `.env` for secrets and host-only settings.
- Recreate the container after Compose changes (image, volumes, `shm_size`, ports):

  ```bash
  docker compose up -d --force-recreate
  ```

---

## Using the Frigate UI

**Live view** — Grid of `cam_01`–`cam_04`. **Main** is the HD listen-only feed. **Sub** and **Talk** are extra listen-only restreams of the sub or main channel. Camera audio plays in the browser; there is no speaker talk-back from this UI.

**Review** — Timeline of recorded segments. With continuous recording enabled, the bar should be solid for the last seven days; colored overlays mark motion and detections.

**Explore** — Search footage by object type, camera, and time. CPU detection at 5 fps means a few seconds of latency between a real-world event and its appearance in the list.

Hourly preview files are generated as Frigate runs. Restarts can leave gaps in older preview thumbnails; new events keep generating going forward.

---

## Resource tuning

Running four RTSP streams in Docker requires adequate shared memory. The Compose file sets:

```yaml
shm_size: "512mb"
```

If Frigate logs SHM warnings or streams stutter, increase this value. A 1 GB tmpfs cache at `/tmp/cache` holds transient decode buffers.

Exposed ports:

| Port | Purpose |
|------|---------|
| `FRIGATE_UI_PORT` (default 5000) | Unauthenticated HTTP UI |
| `FRIGATE_TLS_PORT` (default 8971) | Authenticated HTTPS UI |
| 8554 | go2rtc RTSP restream |
| 8555/tcp, 8555/udp | go2rtc WebRTC |

---

## Security

Self-hosting does not automatically mean secure. Treat these as requirements, not suggestions:

- **Never commit `.env`**, live `config.yml`, notification keys, or TLS private keys. Rotate camera passwords if they were ever shared or committed by mistake.
- **Keep cameras on a trusted LAN.** Isolate them on a dedicated VLAN if your router supports it.
- **Do not expose port 5000 to the internet.** Use 8971 (or a reverse proxy) with a strong admin password. Import the local `ca.crt` you generated on clients, or terminate TLS with Tailscale Serve / Caddy.
- **Change default RTSP credentials.** Factory `admin` passwords are well-known.

Runtime artifacts — SQLite databases, JWT secrets, model cache, TLS private keys, export files, and the live Frigate config — are gitignored.

---

## What's next

| Step | What it adds |
|------|--------------|
| Enable MQTT | Push detection events to Home Assistant for automations and mobile notifications |
| Add a Coral TPU | Cut detection latency and CPU load when four cameras at 5 fps become the bottleneck |
| Integrate Double Take | Face recognition and named-person alerts on top of Frigate's object detections |
| Two-way talk | Browser mic → camera speaker. Not working on this EZVIZ firmware via Frigate; use the vendor app for talk-back |

Each step is incremental. The restream, record, and review loop already works without them.

---

## Closing thoughts

Cloud camera services optimize for ease of signup, not for ownership. Self-hosting with Frigate inverts that tradeoff: more setup upfront, full control afterward.

If you have RTSP-capable cameras on your network, a spare machine or NAS, and an external drive, you can stand up a four-camera NVR that restreams live view without dropping recordings and keeps a week of continuous footage on disk you own.

Clone **[cctv-monitor](https://github.com/dhanesh123in/cctv-monitor)** and start from the README. The repo is Compose, `frigate/config.yml.example`, `.env.example`, and TLS templates. Everything else is Frigate doing what it does best.
