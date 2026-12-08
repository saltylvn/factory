#!/usr/bin/env bash
# Deprecated alias: forwards every argument and the exit code to status-report/scripts/repeats.sh.
echo "sitrep/scripts/repeats.sh is deprecated; use skills/status-report/scripts/repeats.sh" >&2
exec bash "$(cd "$(dirname "$0")/../.." && pwd)/status-report/scripts/repeats.sh" "$@"
