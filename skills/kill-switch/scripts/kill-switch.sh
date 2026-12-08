#!/usr/bin/env bash
# Factory kill switch. One flag file pauses every Special Ops agent.
# Usage: kill-switch.sh on "<reason>" | off | status | check
#   check exits 0 when clear, 3 when the switch is on (agents stop on non-zero).
# Fails closed: the legacy flag (.stand-down) also counts as on; off removes both.
set -euo pipefail

root="${FACTORY_ROOT:-$HOME/Builder}"
flag="$root/.kill-switch"
legacy="$root/.stand-down"

usage() { echo "usage: kill-switch.sh on \"<reason>\" | off | status | check" >&2; exit 2; }

# Prints the path of the active flag (new one first); returns 1 when clear.
active() {
  if [[ -e "$flag" ]]; then echo "$flag"
  elif [[ -e "$legacy" ]]; then echo "$legacy"
  else return 1; fi
}

cmd="${1:-}"
case "$cmd" in
  on)
    reason="${2:-}"
    [[ -n "$reason" ]] || { echo "a reason is required: kill-switch.sh on \"<reason>\"" >&2; exit 2; }
    reason="$(printf '%s' "$reason" | tr '\n\r' '  ')"
    tmp="$(mktemp "$root/.kill-switch.XXXXXX")"
    printf 'reason=%s\nsince=%s\nby=%s\n' "$reason" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${USER:-unknown}" > "$tmp"
    mv -f "$tmp" "$flag"   # atomic: agents never see a half-written flag
    echo "KILL SWITCH on: $reason"
    ;;
  off)
    if active >/dev/null; then rm -f "$flag" "$legacy"; echo "Kill switch off. Agents may resume."
    else echo "Kill switch is not on."; fi
    ;;
  status)
    if f="$(active)"; then echo "KILL SWITCH ACTIVE"; sed 's/^/  /' "$f"
    else echo "Clear: kill switch off."; fi
    ;;
  check)
    if f="$(active)"; then
      echo "KILL SWITCH: $(sed -n 's/^reason=//p' "$f") (since $(sed -n 's/^since=//p' "$f")). Stopping before any action." >&2
      exit 3
    fi
    ;;
  *) usage ;;
esac
