#!/usr/bin/env bash
# Thin wrapper kept for breach-push.sh and breach-pr.sh (OPS-176): the logic lives in scripts/app-token.sh.
# Usage: agent-token.sh <owner/repo>   (same as: app-token.sh breacher <owner/repo>)
# `exec` keeps the process id, so the caller check still sees breach-push.sh / breach-pr.sh as the parent.
set -euo pipefail
exec bash "$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd -P)/scripts/app-token.sh" breacher "${1:-}"
