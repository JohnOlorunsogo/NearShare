#!/usr/bin/env bash
# Exports docs/brand/readme_banner.html as PNGs. Needs Google Chrome.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
PROFILE="$(mktemp -d)"
trap 'rm -rf "$PROFILE"' EXIT

export_png() { # name scale
  "$CHROME" --headless --user-data-dir="$PROFILE" --allow-file-access-from-files \
    --hide-scrollbars --window-size=1280,640 --force-device-scale-factor="$2" \
    --screenshot="$ROOT/docs/brand/$1.png" \
    "file://$ROOT/docs/brand/readme_banner.html" 2>/dev/null
  echo "docs/brand/$1.png"
}

export_png readme_banner 2
# GitHub's social preview: 1280x640, under 1 MB.
export_png social_preview 1
