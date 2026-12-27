#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"

echo "==> Linting and testing the Rust workspace"
(cd "$ROOT/rust" && cargo clippy --locked --workspace --all-targets -- -D warnings && cargo test --locked --workspace)

echo "==> Checking ns_bridge crate"
(cd "$ROOT/app/rust" && cargo check --locked)

echo "==> Analyzing and testing Flutter app"
(cd "$ROOT/app" && dart format --output=none --set-exit-if-changed lib test && flutter analyze && NO_PROXY=127.0.0.1,localhost no_proxy=127.0.0.1,localhost flutter test)

echo "==> All checks passed!"
