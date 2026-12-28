#!/usr/bin/env bash
# Runs all tests. Gets CraftOS-PC through Nix if it is not installed.
set -euo pipefail
cd "$(dirname "$0")"
if [ -z "${CRAFTOS:-}" ] && ! command -v craftos >/dev/null; then
  CRAFTOS="$(nix build nixpkgs#craftos-pc --no-link --print-out-paths)/bin/craftos"
  export CRAFTOS
fi
export PYTHONDONTWRITEBYTECODE=1
exec python3 run.py "$@"
