#!/usr/bin/env bash
# Runs all tests.
set -euo pipefail
cd "$(dirname "$0")"
exec ./with-craftos.sh python3 run.py "$@"
