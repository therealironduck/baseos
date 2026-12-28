#!/usr/bin/env bash
# Runs a command that needs CraftOS-PC. Gets it through Nix if it is not installed.
set -euo pipefail
if [ -z "${CRAFTOS:-}" ] && ! command -v craftos >/dev/null; then
  CRAFTOS="$(nix build nixpkgs#craftos-pc --no-link --print-out-paths)/bin/craftos"
  export CRAFTOS
fi
export PYTHONDONTWRITEBYTECODE=1
exec "$@"
