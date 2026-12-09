#!/usr/bin/env bash
# Shared plumbing for Claude Code hooks. Source it: . "$(dirname "$0")/lib.sh"
#
# hook_read_input <observe|enforce>  read hook JSON from stdin into HOOK_INPUT.
#     Unreadable input: observe-only hooks fail open (exit 0); enforcing hooks fail closed (block).
# hook_field <jq-path>               print a field of the input ("" when absent).
# hook_block <reason-code>           block (exit 2, reason on stderr). With HOOK_MODE=dry-run it
#     logs a WOULD_BLOCK line and exits 0 instead. Reason codes are fixed words, never command text.
# hook_log_line <json>               append one JSON line to logs/activity/YYYY-MM-DD.jsonl.
#
# Hooks run as hook processes, not agent Bash, so the guard does not stop them writing logs/.

HOOK_ROOT="$(cd -P "${FACTORY_ROOT:-$(dirname "${BASH_SOURCE[0]}")/../..}" 2>/dev/null && pwd -P)" || HOOK_ROOT=""
HOOK_INPUT=""

# True only when HOOK_ROOT is a git worktree root that contains ops/ (the Factory repo).
hook_root_ok() {
  local top
  [[ -n "$HOOK_ROOT" && -d "$HOOK_ROOT/ops" ]] || return 1
  top="$(git -C "$HOOK_ROOT" rev-parse --show-toplevel 2>/dev/null)" || return 1
  [[ "$(cd -P "$top" 2>/dev/null && pwd -P)" == "$HOOK_ROOT" ]]
}

# Never writes through a symlink and never outside $HOOK_ROOT/logs/activity. Refusals log nothing.
hook_log_line() {
  hook_root_ok || return 0
  local dir="$HOOK_ROOT/logs/activity" file
  file="$dir/$(date -u +%F).jsonl"
  hook_refuse() { echo "hook: refusing to log (unsafe logs path)" >&2; return 0; }
  if [[ -L "$HOOK_ROOT/logs" || -L "$dir" || -L "$file" ]]; then hook_refuse; return 0; fi
  (umask 077; mkdir -p "$dir") 2>/dev/null || return 0
  if [[ -L "$HOOK_ROOT/logs" || -L "$dir" || "$(cd -P "$dir" 2>/dev/null && pwd -P)" != "$dir" ]]; then hook_refuse; return 0; fi
  (umask 077; printf '%s\n' "$1" >>"$file") 2>/dev/null || true
}

hook_block() {
  local reason="${1:-blocked}"
  if [[ "${HOOK_MODE:-}" == "dry-run" ]]; then
    hook_log_line "$(jq -cn --arg ts "$(date -u +%FT%TZ)" --arg r "$reason" '{ts:$ts,event:"WOULD_BLOCK",reason:$r}')"
    exit 0
  fi
  echo "hook: blocked ($reason)" >&2
  exit 2
}

hook_read_input() {
  local mode="${1:-observe}"
  HOOK_INPUT="$(cat 2>/dev/null || true)"
  if [[ -n "$HOOK_INPUT" ]] && printf '%s' "$HOOK_INPUT" | jq -e 'type == "object"' >/dev/null 2>&1; then
    return 0
  fi
  HOOK_INPUT=""
  if [[ "$mode" == "enforce" ]]; then hook_block "unreadable-input"; fi
  exit 0
}

hook_field() {
  printf '%s' "$HOOK_INPUT" | jq -r "$1 // empty" 2>/dev/null || true
}
