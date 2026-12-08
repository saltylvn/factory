#!/usr/bin/env bash
# Deprecated alias: forwards stdin, every argument and the exit code to the status-report copy.
echo "sitrep/scripts/needs-commander.sh is deprecated; use skills/status-report/scripts/needs-commander.sh" >&2
exec bash "$(cd "$(dirname "$0")/../.." && pwd)/status-report/scripts/needs-commander.sh" "$@"
