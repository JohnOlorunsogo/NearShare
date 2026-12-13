#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "==> Running Rust workspace tests"
(cd "$ROOT/rust" && cargo test --workspace)

echo "==> Checking ns_bridge crate"
(cd "$ROOT/app/rust" && cargo check)

echo "==> Analyzing and testing Flutter app"
(cd "$ROOT/app" && dart format --output=none --set-exit-if-changed lib test && flutter analyze && flutter test)

echo "==> All checks passed!"
