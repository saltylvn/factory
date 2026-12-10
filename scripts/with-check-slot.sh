#!/usr/bin/env bash
# Holds one of CHECK_SLOTS machine-wide slots while a command runs (SLTY-270, Speed 7).
# Why: measured load 19-26 on 8 cores with up to 18 check runs at once. A slot count bounds total load
# no matter how many builders or sessions start a check.
# Usage: with-check-slot.sh <command> [args...]    (runs the command, exits with its status)
# Env:   CHECK_SLOTS     slots on this machine (default 3; 0 = no limit, just run the command)
#        CHECK_SLOT_DIR  where slots live (default $TMPDIR/factory-check-slots; tests use a temp dir)
#        CHECK_SLOT_POLL seconds between tries while waiting (default 2)
# A slot is a directory holding the owner's pid. It is released on exit, Ctrl-C and TERM (the whole process tree of the
# command is stopped first); a slot whose owner is dead (crash, kill -9), or whose owner never wrote a pid for over a
# minute, is reclaimed by the next waiter. Reclaiming takes a per-slot lock and re-checks under it, so two waiters can
# never both end up holding one slot.
set -uo pipefail
(( $# > 0 )) || { echo "usage: with-check-slot.sh <command> [args...]" >&2; exit 2; }
slots="${CHECK_SLOTS:-3}"
[[ "$slots" =~ ^[0-9]+$ ]] || { echo "with-check-slot: CHECK_SLOTS must be a whole number, got '$slots'" >&2; exit 2; }
(( slots > 0 )) || exec "$@"
dir="${CHECK_SLOT_DIR:-${TMPDIR:-/tmp}/factory-check-slots}"
poll="${CHECK_SLOT_POLL:-2}"
mkdir -p "$dir" || { echo "with-check-slot: cannot create $dir" >&2; exit 2; }

held=""
release() { if [[ -n "$held" ]]; then rm -rf "${dir:?}/$held"; held=""; fi; }
claim() { # $1 = slot number; only one caller can win the mkdir
  if mkdir "$dir/$1" 2>/dev/null; then echo $$ >"$dir/$1/pid"; held="$1"; return 0; fi
  return 1
}
# dead <slot> <pid>: true when the slot's owner is gone (pid not running), or never wrote a pid and the slot is over a minute old.
dead() {
  if [[ -n "$2" ]]; then ! kill -0 "$2" 2>/dev/null
  else [[ -n "$(find "$dir/$1" -maxdepth 0 -mmin +1 2>/dev/null)" ]]; fi
}
# reclaim <slot>: clear a dead owner's slot and claim it. One reclaimer at a time per slot (mkdir lock); the owner is read again
# under the lock, because between our first look and now another waiter may have cleared and re-claimed the slot (check-then-act).
reclaim() {
  local i="$1" lock="$dir/$1.reclaim" rc=1
  if ! mkdir "$lock" 2>/dev/null; then
    # A reclaimer killed with -9 inside this few-millisecond window would leave its lock behind: drop one older than 5 minutes.
    [[ -z "$(find "$lock" -maxdepth 0 -mmin +5 2>/dev/null)" ]] || rm -rf "$lock"
    return 1
  fi
  if [[ -d "$dir/$i" ]] && dead "$i" "$(cat "$dir/$i/pid" 2>/dev/null || true)"; then
    rm -rf "${dir:?}/$i"
    claim "$i" && rc=0
  fi
  rm -rf "$lock"
  return "$rc"
}
take() {
  local i pid
  for ((i = 1; i <= slots; i++)); do
    claim "$i" && return 0
    pid="$(cat "$dir/$i/pid" 2>/dev/null || true)"
    if dead "$i" "$pid"; then reclaim "$i" && return 0; fi
  done
  return 1
}

waited=0
until take; do
  if (( waited == 0 )); then echo "waiting for a check slot (all $slots in use; CHECK_SLOTS=$slots)" >&2; waited=1; fi
  sleep "$poll"
done
(( waited == 0 )) || echo "got check slot $held" >&2

# Signals. The traps are set BEFORE the command starts (a TERM that lands early would otherwise kill this script and leave the
# command running on its own). The command runs in the background, where a non-interactive shell makes it ignore SIGINT, so both
# INT and TERM are answered by sending TERM to the command and every process under it, then waiting for them to end.
sig=""; child=""
descendants() { local c; echo "$1"; for c in $(pgrep -P "$1" 2>/dev/null); do descendants "$c"; done; }
stop_child() {
  [[ -n "$child" ]] || return 0
  # shellcheck disable=SC2046  # the pid list is meant to word-split
  kill -TERM $(descendants "$child") 2>/dev/null || true
}
trap 'sig=143; stop_child' TERM
trap 'sig=130; stop_child' INT
trap release EXIT
"$@" &
child=$!
[[ -z "$sig" ]] || stop_child   # a signal that landed between the fork and the line above
rc=0
while :; do
  wait "$child"; rc=$?
  kill -0 "$child" 2>/dev/null || break   # wait returns early when a trapped signal arrives: wait again until it has really ended
done
[[ -z "$sig" ]] || rc="$sig"
exit "$rc"
