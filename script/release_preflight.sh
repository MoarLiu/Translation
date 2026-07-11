#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

"$ROOT_DIR/script/run-tests.sh"
RUN_TESTS=0 "$ROOT_DIR/script/package_dmg.sh"
