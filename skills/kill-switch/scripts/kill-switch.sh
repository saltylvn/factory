#!/usr/bin/env bash
# Factory kill switch. One flag file pauses every Special Ops agent.
# Usage: kill-switch.sh on "<reason>" | off | status | check
#   check exits 0 when clear, 3 when the switch is on (agents stop on non-zero).
# Fails closed: the legacy flag (.stand-down) also counts as on; off removes both.
# Mirror (phase 7): the flags are gitignored and live only on this Mac, so `on` and `off` also post ONE comment on the decision
# log issue (GH-189) through the queue writer, for the read-only War Room's "last reported" state. The flag file is the control;
# the post is informational and best-effort. The writer refuses while a flag exists, so the order is fixed:
#   on:  post first (up to 5 seconds), THEN write the flag      off: remove the flag, THEN post
# A post that fails, hangs, is missing or is interrupted prints one warning line and changes neither the exit code nor the flag.
# check and status never touch the network. Meant for the Commander's own session (/kill-switch). scripts/agent-guard.sh does
# not stop an agent role from running on or off (it only blocks naming the writer), so an agent could also cause this post.
set -euo pipefail

root="${FACTORY_ROOT:-$HOME/Builder}"
flag="$root/.kill-switch"
legacy="$root/.stand-down"
mirror_issue="GH-189"   # the Factory decision log issue: the War Room reads the newest "[Commander] Kill switch ..." comment there
mirror_secs=5           # the whole post, a hard limit
# Test knobs, honoured only under FACTORY_TESTING=1 (as the token scripts do): a shorter limit,
# a stub writer (QUEUE_WRITER, below), and KILL_SWITCH_NO_TIMEOUT=1 to use the portable path even where timeout exists.
if [[ "${FACTORY_TESTING:-}" == 1 && "${KILL_SWITCH_MIRROR_SECS:-}" =~ ^[1-9][0-9]*$ ]]; then mirror_secs="$KILL_SWITCH_MIRROR_SECS"; fi

usage() { echo "usage: kill-switch.sh on \"<reason>\" | off | status | check" >&2; exit 2; }

# Prints the path of the active flag (new one first); returns 1 when clear.
active() {
  if [[ -e "$flag" ]]; then echo "$flag"
  elif [[ -e "$legacy" ]]; then echo "$legacy"
  else return 1; fi
}

warn() { echo "kill-switch: warning: $1" >&2; }

# Set by a signal while `on` waits for the post; the post is then stopped and the flag is still written.
interrupted=""
note_signal() { interrupted=1; }

# bounded <seconds> <stdin text> <command...>: runs the command with the text on stdin and its output discarded (the writer holds
# no secret, but nothing of it is printed), and stops it, with everything it started, after <seconds>.
# Returns the command's exit code; 124 when it was stopped. Uses timeout or gtimeout when there is one (many Macs have
# neither); otherwise a background job in its own process group that is polled here and killed, so a hung gh or curl cannot outlive it.
bounded() {
  local secs="$1" text="$2" tcmd="" pid i rc=0
  shift 2
  if [[ "${FACTORY_TESTING:-}" != 1 || -z "${KILL_SWITCH_NO_TIMEOUT:-}" ]]; then
    tcmd="$(command -v timeout 2>/dev/null || command -v gtimeout 2>/dev/null || true)"
    # uutils timeout (the default coreutils on Ubuntu 25.10 and later) stops only its child, not what the child started,
    # so a hung writer's own children would outlive it: use the portable path there.
    if [[ -n "$tcmd" ]] && grep -qi uutils < <("$tcmd" --version 2>/dev/null); then tcmd=""; fi
  fi
  if [[ -n "$tcmd" ]]; then
    "$tcmd" -s KILL "$secs" "$@" <<<"$text" >/dev/null 2>&1 || rc=$?
    if [[ "$rc" -eq 137 ]]; then rc=124; fi   # BSD timeout reports the KILL it sent as 137 (GNU says 124)
    return "$rc"
  fi
  set -m   # job control only so the job gets its own process group: the kill below then reaches whatever the writer started
  "$@" <<<"$text" >/dev/null 2>&1 &
  pid=$!
  set +m
  i=0
  while kill -0 "$pid" 2>/dev/null; do
    if [[ "$i" -ge $((secs * 10)) || -n "$interrupted" ]]; then
      kill -KILL -- "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      return 124
    fi
    sleep 0.1
    i=$((i + 1))
  done
  wait "$pid" || rc=$?
  return "$rc"
}

# mirror <comment text> <key>: one comment on the decision log issue, as the Dispatcher App, through the queue writer (its only
# holder), run with this script's own bash as the dispatch scripts do. The key makes a repeat of the same second a no-op.
# Prints one warning line when it did not work and ALWAYS returns 0: this never decides anything.
mirror() {
  local writer rc=0 why
  writer="$root/skills/dispatch/scripts/queue-github-write.sh"
  [[ "${FACTORY_TESTING:-}" != 1 ]] || writer="${QUEUE_WRITER:-$writer}"   # tests only: a stub writer
  if [[ ! -f "$writer" ]]; then
    warn "the mirror on $mirror_issue was not updated: the queue writer is not installed here. The switch itself is set; the War Room may show an older state."
    return 0
  fi
  bounded "$mirror_secs" "$1" "$BASH" "$writer" comment "$mirror_issue" "$2" 2>/dev/null || rc=$?
  [[ "$rc" -ne 0 ]] || return 0
  case "$rc" in
    124) why="timed out after ${mirror_secs}s" ;;
    3) why="the writer refused: a kill switch flag exists" ;;
    8) why="no Dispatcher token, or GitHub did not answer" ;;
    126|127) why="the writer could not be started" ;;
    *) why="the writer exited $rc" ;;
  esac
  [[ -z "$interrupted" ]] || why="interrupted"
  warn "the mirror on $mirror_issue was not updated ($why). The switch itself is set; the War Room may show an older state."
  return 0
}

# The reason as the comment shows it: one line, no control characters, at most 200 characters. (The flag file keeps its own.)
mirror_reason() {
  local r
  r="$(printf '%s' "$1" | LC_ALL=C tr '\n\r\t' '   ' | LC_ALL=C tr -d '\000-\037\177' | LC_ALL=C tr -s ' ')"
  r="${r#"${r%%[![:space:]]*}"}"
  r="${r:0:200}"
  r="${r%"${r##*[![:space:]]}"}"
  [[ -n "$r" ]] || r="(no reason)"
  printf '%s' "$r"
}

cmd="${1:-}"
case "$cmd" in
  on)
    reason="${2:-}"
    [[ -n "$reason" ]] || { echo "a reason is required: kill-switch.sh on \"<reason>\"" >&2; exit 2; }
    reason="$(printf '%s' "$reason" | tr '\n\r' '  ')"
    tmp="$(mktemp "$root/.kill-switch.XXXXXX")"   # first: a folder we cannot write to fails here, before anything is posted
    # The post goes BEFORE the flag, because the writer refuses while the flag exists. A signal during the wait stops the post, not the flag.
    trap note_signal INT TERM HUP
    shown="$(mirror_reason "$reason")" || shown="(no reason)"
    mirror "[Commander] Kill switch on: $shown since=$(date -u +%Y-%m-%dT%H:%M:%SZ)" "kill-switch-on-$(date +%s)"
    trap - INT TERM HUP
    printf 'reason=%s\nsince=%s\nby=%s\n' "$reason" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${USER:-unknown}" > "$tmp"
    mv -f "$tmp" "$flag"   # atomic: agents never see a half-written flag
    echo "KILL SWITCH on: $reason"
    [[ -z "$interrupted" ]] || exit 130   # interrupted while waiting: the flag is set, the exit says it was cut short
    ;;
  off)
    if active >/dev/null; then rm -f "$flag" "$legacy"; echo "Kill switch off. Agents may resume."
    else echo "Kill switch is not on."; fi
    # After the flag is gone (the writer refuses while it exists). Also when it was already off, so running off again
    # re-sends a post that failed: the War Room shows the last report, and this is how that report is brought up to date.
    # A signal while it waits stops the post (and with it everything the writer started), never the flag: that is already gone.
    trap note_signal INT TERM HUP
    mirror "[Commander] Kill switch off since=$(date -u +%Y-%m-%dT%H:%M:%SZ)" "kill-switch-off-$(date +%s)"
    trap - INT TERM HUP
    [[ -z "$interrupted" ]] || exit 130   # same as on: the switch is in the state asked for, the exit says the post was cut short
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
