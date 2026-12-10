#!/usr/bin/env bash
# Holds one of CHECK_SLOTS machine-wide slots while a command runs (SLTY-270, Speed 7).
# Why: measured load 19-26 on 8 cores with up to 18 check runs at once. A slot count bounds total load
# no matter how many builders or sessions start a check.
# Usage: with-check-slot.sh <command> [args...]    (runs the command, exits with its status)
# Env:   CHECK_SLOTS     slots on this machine (default 3; 0 = no limit, just run the command)
#        CHECK_SLOT_DIR  where slots live (default $TMPDIR/factory-check-slots; tests use a temp dir)
#        CHECK_SLOT_POLL seconds between tries while waiting (default 2)
# A slot is a directory holding the owner's pid. It is released on exit, Ctrl-C and TERM; a slot whose owner
# is dead (crash, kill -9), or whose owner never wrote a pid for over a minute, is reclaimed by the next waiter.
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
take() {
  local i pid
  for ((i = 1; i <= slots; i++)); do
    claim "$i" && return 0
    pid="$(cat "$dir/$i/pid" 2>/dev/null || true)"
    if { [[ -n "$pid" ]] && ! kill -0 "$pid" 2>/dev/null; } \
       || { [[ -z "$pid" ]] && [[ -n "$(find "$dir/$i" -maxdepth 0 -mmin +1 2>/dev/null)" ]]; }; then
      # Dead owner. mv is atomic, so of several waiters only one clears the slot; then everyone races on mkdir.
      if mv "$dir/$i" "$dir/$i.stale.$$" 2>/dev/null; then rm -rf "${dir:?}/$i.stale.$$"; fi
      claim "$i" && return 0
    fi
  done
  return 1
}

waited=0
until take; do
  if (( waited == 0 )); then echo "waiting for a check slot (all $slots in use; CHECK_SLOTS=$slots)" >&2; waited=1; fi
  sleep "$poll"
done
(( waited == 0 )) || echo "got check slot $held" >&2

trap release EXIT
"$@" &
child=$!
trap 'kill -TERM "$child" 2>/dev/null; wait "$child" 2>/dev/null; exit 143' TERM
trap 'kill -INT "$child" 2>/dev/null; wait "$child" 2>/dev/null; exit 130' INT
wait "$child"
exit $?
