#!/usr/bin/env bash
# Deprecated alias for kill-switch.sh (kept for one release). Same arguments and exit codes.
echo "stand-down.sh is deprecated; use skills/kill-switch/scripts/kill-switch.sh" >&2
exec bash "$(dirname "$0")/../../kill-switch/scripts/kill-switch.sh" "$@"
