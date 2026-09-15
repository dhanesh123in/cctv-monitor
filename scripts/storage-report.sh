#!/usr/bin/env bash
# Report Frigate recording usage vs 7-day continuous retention.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENV_FILE="${ROOT}/.env"
RETENTION_DAYS="${RETENTION_DAYS:-7}"

if [[ -f "${ENV_FILE}" ]]; then
  MEDIA="$(grep -E '^FRIGATE_MEDIA_PATH=' "${ENV_FILE}" | tail -1 | cut -d= -f2-)"
fi
MEDIA="${FRIGATE_MEDIA_PATH:-${MEDIA:-/media/frigate}}"
REC="${MEDIA}/recordings"

if [[ ! -d "${MEDIA}" ]]; then
  echo "Media path does not exist: ${MEDIA}" >&2
  exit 1
fi

bytes_to_gib() {
  awk -v b="$1" 'BEGIN { printf "%.2f", b / (1024*1024*1024) }'
}

echo "Frigate media: ${MEDIA}"
echo

echo "== Filesystem =="
df -hT "${MEDIA}"
echo
FSTYPE="$(findmnt -n -o FSTYPE -T "${MEDIA}" 2>/dev/null || true)"
SOURCE="$(findmnt -n -o SOURCE -T "${MEDIA}" 2>/dev/null || true)"
TARGET="$(findmnt -n -o TARGET -T "${MEDIA}" 2>/dev/null || true)"
AVAIL_BYTES="$(df -B1 --output=avail "${MEDIA}" | tail -1 | tr -d ' ')"
SIZE_BYTES="$(df -B1 --output=size "${MEDIA}" | tail -1 | tr -d ' ')"
echo "Mount: ${SOURCE} -> ${TARGET} (${FSTYPE})"
if [[ "${TARGET}" == "/" ]]; then
  echo "WARNING: recordings are on the boot disk, not a dedicated external volume."
fi
echo

echo "== Frigate media usage =="
for path in "${MEDIA}" "${MEDIA}/recordings" "${MEDIA}/clips" "${MEDIA}/exports"; do
  if [[ -e "${path}" ]]; then
    du -sh "${path}" 2>/dev/null || true
  fi
done
echo

if [[ ! -d "${REC}" ]]; then
  echo "No recordings directory yet: ${REC}"
  exit 0
fi

echo "== Recordings by UTC date =="
if compgen -G "${REC}/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]" >/dev/null; then
  du -sh "${REC}"/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] | sort
else
  echo "(none)"
fi
echo

# Newest complete UTC hour: current hour minus one.
prev_hour_utc="$(date -u -d '1 hour ago' +%Y-%m-%d/%H 2>/dev/null || date -u -v-1H +%Y-%m-%d/%H)"
prev_dir="${REC}/${prev_hour_utc}"
hour_bytes=0
if [[ -d "${prev_dir}" ]]; then
  hour_bytes="$(du -sb "${prev_dir}" | awk '{print $1}')"
  echo "== Last complete UTC hour (${prev_hour_utc}) =="
  du -sh "${prev_dir}"/* 2>/dev/null | sort -h || true
  echo "Total: $(bytes_to_gib "${hour_bytes}") GiB"
else
  # Fall back to the newest hour directory that exists.
  newest="$(find "${REC}" -mindepth 2 -maxdepth 2 -type d | sort | tail -1 || true)"
  if [[ -n "${newest}" ]]; then
    hour_bytes="$(du -sb "${newest}" | awk '{print $1}')"
    echo "== Newest hour directory (${newest#"${REC}"/}) =="
    echo "Total: $(bytes_to_gib "${hour_bytes}") GiB (may be a partial hour)"
  else
    echo "No hourly recording directories found."
  fi
fi
echo

if [[ "${hour_bytes}" -gt 0 ]]; then
  day_bytes=$((hour_bytes * 24))
  week_bytes=$((hour_bytes * 24 * RETENTION_DAYS))
  echo "== ${RETENTION_DAYS}-day projection (from that hour) =="
  printf "Per day:  %s GiB\n" "$(bytes_to_gib "${day_bytes}")"
  printf "%s days:  %s GiB\n" "${RETENTION_DAYS}" "$(bytes_to_gib "${week_bytes}")"
  printf "Free now: %s GiB of %s GiB\n" "$(bytes_to_gib "${AVAIL_BYTES}")" "$(bytes_to_gib "${SIZE_BYTES}")"
  echo
  if [[ "${AVAIL_BYTES}" -ge "${week_bytes}" ]]; then
    leftover=$((AVAIL_BYTES - week_bytes))
    printf "Enough free space for %s days, with ~%s GiB leftover if usage stays similar.\n" \
      "${RETENTION_DAYS}" "$(bytes_to_gib "${leftover}")"
  else
    shortfall=$((week_bytes - AVAIL_BYTES))
    printf "NOT enough free space for %s days: shortfall ~%s GiB at the current bitrate.\n" \
      "${RETENTION_DAYS}" "$(bytes_to_gib "${shortfall}")"
  fi
fi

