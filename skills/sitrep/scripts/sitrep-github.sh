#!/usr/bin/env bash
# Deprecated alias: forwards every argument and the exit code to status-report-github.sh.
echo "sitrep-github.sh is deprecated; use skills/status-report/scripts/status-report-github.sh" >&2
exec bash "$(cd "$(dirname "$0")/../.." && pwd)/status-report/scripts/status-report-github.sh" "$@"
