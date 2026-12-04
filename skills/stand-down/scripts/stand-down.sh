#!/usr/bin/env bash
# Factory kill switch. One flag file pauses every Special Ops agent.
# Usage: stand-down.sh on "<reason>" | off | status | check
#   check exits 0 when clear, 3 when standing down (agents stop on non-zero).
set -euo pipefail

root="${FACTORY_ROOT:-$HOME/Builder}"
flag="$root/.stand-down"

usage() { echo "usage: stand-down.sh on \"<reason>\" | off | status | check" >&2; exit 2; }

cmd="${1:-}"
case "$cmd" in
  on)
    reason="${2:-}"
    [[ -n "$reason" ]] || { echo "a reason is required: stand-down.sh on \"<reason>\"" >&2; exit 2; }
    reason="$(printf '%s' "$reason" | tr '\n\r' '  ')"
    tmp="$(mktemp "$root/.stand-down.XXXXXX")"
    printf 'reason=%s\nsince=%s\nby=%s\n' "$reason" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${USER:-unknown}" > "$tmp"
    mv -f "$tmp" "$flag"   # atomic: agents never see a half-written flag
    echo "STAND DOWN active: $reason"
    ;;
  off)
    if [[ -e "$flag" ]]; then rm -f "$flag"; echo "Stand down lifted. Agents may resume."
    else echo "No stand down active."; fi
    ;;
  status)
    if [[ -e "$flag" ]]; then echo "STAND DOWN ACTIVE"; sed 's/^/  /' "$flag"
    else echo "Clear: no stand down."; fi
    ;;
  check)
    if [[ -e "$flag" ]]; then
      echo "STAND DOWN: $(sed -n 's/^reason=//p' "$flag") (since $(sed -n 's/^since=//p' "$flag")). Stopping before any action." >&2
      exit 3
    fi
    ;;
  *) usage ;;
esac
