#!/usr/bin/env bash
# Renders docs/screenshots from the app with sample data. Needs macOS.
# Run scripts/export_readme_banner.sh afterwards: the banner shows them too.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export SCREENSHOT_DIR="${SCREENSHOT_DIR:-$ROOT/docs/screenshots}"
cd "$ROOT/app"
flutter test tool/screenshots.dart
