#!/usr/bin/env bash
# Export draw.io files to PNG next to each source, using Docker.
#
#   scripts/export-drawio.sh docs/diagrams/phase1-ext-authz.drawio
#
# Uses rlespinasse/drawio-export (works headless). Each file is exported in a
# temp dir, so only the PNG you asked for is written. Output: <name>.png
# (first page only).
#
# Why not drawio-desktop-headless with `-w /data`? Overriding the working dir
# breaks its entrypoint (/opt/drawio-desktop) and it exits silently, no file.
set -euo pipefail

IMAGE="${DRAWIO_EXPORT_IMAGE:-rlespinasse/drawio-export:v4.5.0}"
BORDER="${DRAWIO_BORDER:-10}"

[ "$#" -ge 1 ] || { echo "usage: $0 <file.drawio> [...]" >&2; exit 2; }

for src in "$@"; do
  [ -f "$src" ] || { echo "not found: $src" >&2; exit 1; }
  dir="$(cd "$(dirname "$src")" && pwd)"
  base="$(basename "$src" .drawio)"
  tmp="$(mktemp -d)"
  chmod 777 "$tmp"
  cp "$src" "$tmp/"
  docker run --rm -v "$tmp":/data "$IMAGE" --format png --border "$BORDER" >/dev/null
  # output name is <base>-<page name>.png; take the first page, whatever its name
  png="$(ls "$tmp"/export/"$base"-*.png 2>/dev/null | head -1 || true)"
  [ -n "$png" ] || { echo "export failed for $src (nothing in $tmp/export)" >&2; exit 1; }
  cp "$png" "$dir/$base.png"
  rm -rf "$tmp" 2>/dev/null || true   # files inside are root-owned; leftover in /tmp is harmless
  echo "exported $dir/$base.png"
done
