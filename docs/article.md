---
title: Building a Self-Hosted CCTV System with Frigate
subtitle: A Docker-based NVR for four RTSP cameras, local object detection, and motion recording on external storage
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

---

## The problem with "smart" cameras

Most consumer security cameras promise convenience: plug in, download an app, pay a monthly fee for cloud storage. It works — until it doesn't.

Cloud recordings disappear when you cancel the subscription. Privacy policies change. Footage transits through third-party servers you don't control. And if you're running four or more cameras, those fees add up fast.

The alternative is a network video recorder you own, on hardware you control, with recordings stored on a drive you can unplug and take with you. No recurring bill. No vendor lock-in.

This article walks through **cctv-monitor** — a small Docker Compose project that runs [Frigate](https://github.com/blakeblackshear/frigate) as a self-hosted NVR for four LAN RTSP cameras, with CPU-based object detection and motion-triggered recording to an external drive.

---

## Why Frigate?

Frigate sits in a sweet spot between DIY scripts and enterprise VMS software. It:

- Ingests RTSP streams from IP cameras on your LAN
- Runs object detection (person, car, dog, etc.) locally
- Records clips based on motion or detected objects — not 24/7 wall-to-wall video
- Exposes a web UI for live view, timeline scrubbing, and event review
- Integrates with Home Assistant, MQTT, and tools like Double Take for face recognition

For a home lab or small property, it is the most mature self-hosted option available. The CPU-only path means you do not need a Coral TPU or NVIDIA GPU to get started — though you can add hardware acceleration later.

This project targets Frigate **0.17** (`ghcr.io/blakeblackshear/frigate:stable`) and keeps the stack deliberately small: one Compose service, one config file, and environment variables for secrets.

---

## Architecture at a glance

Three pieces make up the deployment:

```
┌─────────────────┐     RTSP      ┌──────────────────┐
│  IP Cameras     │──────────────▶│  Frigate         │
│  (LAN)          │               │  (Docker)        │
└─────────────────┘               │                  │
                                  │  • Motion detect │
                                  │  • Object detect │
                                  │  • Recording     │
                                  └────────┬─────────┘
                                           │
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
| `frigate/config/config.yml` | Camera definitions, detection settings, retention rules |

Frigate's config directory is bind-mounted into the container at `/config`. Recordings land on an external drive — in this setup, `/media/user/Morpheus_ext01/frigate` on the host, mounted at `/media/frigate` inside the container — keeping the SQLite database and video files off the boot disk.

---

## Camera compatibility: EZVIZ and Hikvision-style RTSP

The four cameras in this project use EZVIZ/Hikvision-compatible firmware, which exposes a standard RTSP path on port 554:

```
rtsp://admin:password@192.168.1.101:554/Streaming/Channels/101
```

Channel `101` is the main high-resolution stream; `102` is typically the sub-stream. Each camera (`cam_01` through `cam_04`) ingests a single stream with both `detect` and `record` roles assigned to it.

Detection runs at **1280×720** and **5 fps** — enough for reliable person and vehicle detection without overwhelming a CPU-only host. If your firmware uses a different RTSP path, change only that camera's entry in `frigate/config/config.yml`; the rest of the config stays the same.

---

## Design decisions

### CPU detection, not GPU

Frigate supports Coral USB accelerators, NVIDIA GPUs, and OpenVINO on Intel iGPUs. This deployment uses the built-in CPU detector:

```yaml
detectors:
  cpu:
    type: cpu
```

It is slower and uses more power than dedicated hardware, but requires nothing beyond the host machine. With four cameras at 720p/5fps tracking people, cars, trucks, buses, bicycles, motorcycles, dogs, and cats, it is workable on a modest home server. When detection latency becomes noticeable, a Coral USB accelerator is the usual upgrade.

### Motion-based recording, 7-day retention

Continuous recording fills disks fast. Frigate's motion-triggered recording captures context around events without storing hours of empty footage:

```yaml
record:
  enabled: true
  motion:
    days: 7
```

Seven days is long enough to review a missed delivery or investigate something that happened mid-week, while keeping storage growth predictable on the external drive.

Snapshots are disabled for now (`snapshots: enabled: false`) to reduce disk churn; the recording timeline is the primary review surface.

### Secrets in `.env`, not in Git

Camera passwords and host paths live in `.env`, which is listed in `.gitignore`. Frigate substitutes environment variables directly in the config:

```yaml
rtsp://{FRIGATE_CAMERA_01_RTSP_USER}:{FRIGATE_CAMERA_01_RTSP_PASSWORD}@{FRIGATE_CAMERA_01_HOST}:554/Streaming/Channels/101
```

Each camera gets its own trio of variables (`FRIGATE_CAMERA_01_HOST`, `FRIGATE_CAMERA_01_RTSP_USER`, `FRIGATE_CAMERA_01_RTSP_PASSWORD`, and so on through `04`). The repository stays shareable; credentials stay on the host.

### External storage from day one

The Compose file mounts the recording path explicitly:

```yaml
volumes:
  - ${FRIGATE_MEDIA_PATH:-/media/user/Morpheus_ext01/frigate}:/media/frigate
```

Video is heavy. Binding recordings to a dedicated external mount avoids filling the root filesystem and makes it straightforward to swap or expand storage without touching the container config.

### MQTT and integrations deferred

Frigate can publish detection events to MQTT for Home Assistant automations and pair with [Double Take](https://github.com/jakowenko/double-take) for face recognition. MQTT is off in this configuration:

```yaml
mqtt:
  enabled: false
```

The core loop — ingest, detect, record, review — works without it. Home Assistant notifications, automated lighting, and named-person alerts can be layered on once the foundation is stable.

---

## Getting it running

### Prerequisites

- Docker and Docker Compose
- Four cameras reachable on the LAN with RTSP enabled
- An external drive or large partition for recordings

### Steps

1. Clone the repository and enter the directory.

2. Copy the environment template and edit it:

   ```bash
   cp .env.example .env
   ```

   Set `FRIGATE_MEDIA_PATH`, `FRIGATE_UI_PORT`, timezone (`TZ`), and per-camera RTSP hosts, users, and passwords.

3. Create the host recording directory:

   ```bash
   mkdir -p "${FRIGATE_MEDIA_PATH:-/media/user/Morpheus_ext01/frigate}"
   ```

4. Start Frigate:

   ```bash
   docker compose up -d
   ```

5. Open the UI at `http://<host>:<FRIGATE_UI_PORT>` (default port **5000**).

On first launch, check container logs for Frigate's generated admin password:

   ```bash
   docker compose logs frigate | grep -i password
   ```

### Config file location

The config file must be **`frigate/config/config.yml`**, not `frigate/config.yml` at the repo root. Only the `frigate/config/` directory is bind-mounted to `/config` inside the container. Placing the file anywhere else means Frigate starts with a blank or default config and none of your cameras appear.

### Applying changes

- Edit `frigate/config/config.yml` for retention, objects, detect resolution/fps, or RTSP paths, then `docker compose restart frigate`.
- Edit `.env` for secrets and host-only settings.
- Recreate the container after Compose changes (image, volumes, `shm_size`, ports):

  ```bash
  docker compose up -d --force-recreate
  ```

---

## Using the Frigate UI

Once the container is healthy and cameras are connected, the web UI at port 5000 provides four main areas:

**Live view** — A grid of all four cameras (`cam_01`–`cam_04`) with real-time streams restreamed through go2rtc. Useful for confirming RTSP credentials and checking field of view after mounting.

**Events** — A filterable list of motion and object-detection events. Each entry shows the detected label (person, car, etc.), timestamp, and camera name. Clicking an event opens a clip with bounding boxes overlaid on the detected object.

**Review** — A timeline interface for scrubbing through recorded segments. Motion recordings appear as colored blocks; gaps indicate periods with no motion. This is the primary tool for answering "what happened Tuesday afternoon?"

**Explore** — Search and filter recorded footage by object type, camera, and time range. With CPU detection at 5 fps, expect a few seconds of latency between a real-world event and its appearance in the event list.

---

## Resource tuning

Running four RTSP streams in Docker requires adequate shared memory. The Compose file sets:

```yaml
shm_size: "512mb"
```

If Frigate logs SHM warnings or streams stutter, increase this value. A 1 GB tmpfs cache at `/tmp/cache` is also configured for transient decode buffers:

```yaml
- type: tmpfs
  target: /tmp/cache
  tmpfs:
    size: 1000000000
```

Exposed ports:

| Port | Purpose |
|------|---------|
| `FRIGATE_UI_PORT` (default 5000) | Web UI |
| 8554 | go2rtc RTSP restream |
| 8555/tcp, 8555/udp | go2rtc WebRTC live view |

---

## Security

Self-hosting does not automatically mean secure. Treat these as requirements, not suggestions:

- **Never commit `.env`.** It is gitignored, but double-check before pushing. Rotate camera passwords if they were ever shared or committed by mistake.
- **Keep cameras on a trusted LAN.** Isolate them on a dedicated VLAN if your router supports it.
- **Do not expose the Frigate UI to the internet** without a reverse proxy, TLS, and strong authentication.
- **Change default RTSP credentials.** Factory `admin` passwords are well-known; treat them like any other secret.

Frigate ships with built-in authentication on the web UI. Enable it and use a strong password rather than leaving the interface open on the LAN.

Runtime artifacts — SQLite databases, JWT secrets, model cache, export files — are also gitignored under `frigate/config/` so they never end up in version control alongside your config.

---

## What's next

This setup is a foundation. Logical next steps from here:

| Step | What it adds |
|------|--------------|
| Enable MQTT | Push detection events to Home Assistant for automations and mobile notifications |
| Add a Coral TPU | Cut detection latency and CPU load when four cameras at 5 fps become the bottleneck |
| Integrate Double Take | Face recognition and named-person alerts on top of Frigate's object detections |
| Reverse proxy (Caddy or Traefik) | TLS-terminated remote access without exposing raw ports |

Each step is incremental. The recording and review loop works today without any of them.

---

## Closing thoughts

Cloud camera services optimize for ease of signup, not for ownership. Self-hosting with Frigate inverts that tradeoff: more setup upfront, full control afterward.

If you have RTSP-capable cameras on your network, a spare machine or NAS, and an external drive, you can stand up a capable four-camera NVR in an afternoon. No subscription. No footage leaving your house. Just Docker, a YAML file, and cameras pointing at the world.

The **cctv-monitor** repository stays small on purpose: `docker-compose.yml`, `frigate/config/config.yml`, and `.env.example`. Everything else is Frigate doing what it does best.
