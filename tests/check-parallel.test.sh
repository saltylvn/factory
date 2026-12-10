#!/usr/bin/env bash
# Tests for the parallel script-test runner and the machine-wide check slots (SLTY-270, Speed 7).
# Runs scripts/run-script-tests.sh against a fake tests folder (pass, fail, slow, noisy) and scripts/with-check-slot.sh
# against a temp slot folder. Usage: bash tests/check-parallel.test.sh
set -uo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
runner="$here/scripts/run-script-tests.sh"
slot="$here/scripts/with-check-slot.sh"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/check-parallel.XXXXXX")"
pids=""
cleanup() { for p in $pids; do kill "$p" 2>/dev/null; done; rm -rf "$tmp"; }
trap cleanup EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
has() { grep -qF -- "$2" "$1"; }
lacks() { ! grep -qF -- "$2" "$1"; }
wait_for() { local i; for i in $(seq 1 60); do "$@" && return 0; sleep 0.1; done; return 1; }
line_of() { grep -nF -- "$2" "$1" | head -1 | cut -d: -f1; }

# ---- fake tests folder
fake="$tmp/fake"; mkdir -p "$fake"
printf '#!/usr/bin/env bash\necho "a-pass: 3 passed, 0 failed"\n' >"$fake/a.test.sh"
printf '#!/usr/bin/env bash\nfor i in $(seq 1 40); do echo "line $i"; done\necho "b-fail: 1 passed, 1 failed"; exit 1\n' >"$fake/b.test.sh"
printf '#!/usr/bin/env bash\nsleep 1\necho "c-slow: 1 passed, 0 failed"\n' >"$fake/c.test.sh"
printf '#!/usr/bin/env bash\nfor i in $(seq 1 200); do echo "noise $i"; done\necho "d-noisy: 5 passed, 0 failed"\n' >"$fake/d.test.sh"

test_order_exit_and_tail() {
  CHECK_JOBS=4 bash "$runner" "$fake" >"$tmp/o1" 2>&1; local rc=$?
  t [ "$rc" -eq 1 ]
  t has "$tmp/o1" "a-pass: 3 passed, 0 failed"
  t has "$tmp/o1" "c-slow: 1 passed, 0 failed"
  # results appear in file order whatever finished first
  local a b c d
  a="$(line_of "$tmp/o1" a-pass)"; b="$(line_of "$tmp/o1" b-fail)"; c="$(line_of "$tmp/o1" c-slow)"; d="$(line_of "$tmp/o1" d-noisy)"
  t [ "$a" -lt "$b" ]; t [ "$b" -lt "$c" ]; t [ "$c" -lt "$d" ]
  # a passing noisy test shows only its last line; a failing one shows its last 25 lines and a failed marker
  t lacks "$tmp/o1" "noise 1"
  t has "$tmp/o1" "failed: $fake/b.test.sh (exit 1)"
  t has "$tmp/o1" "line 40"; t has "$tmp/o1" "line 17"; t lacks "$tmp/o1" "line 16"
  # wall time and slowest tests are printed
  t has "$tmp/o1" "step wall time"; t has "$tmp/o1" "slowest: 1s c.test.sh"
}
test_all_pass_exit_zero() {
  mkdir -p "$tmp/ok"; cp "$fake/a.test.sh" "$fake/d.test.sh" "$tmp/ok/"
  bash "$runner" "$tmp/ok" >"$tmp/o2" 2>&1; t [ $? -eq 0 ]
  t has "$tmp/o2" "d-noisy: 5 passed, 0 failed"
}
test_bad_usage() {
  CHECK_JOBS=0 bash "$runner" "$fake" >/dev/null 2>&1; t [ $? -eq 2 ]
  CHECK_JOBS=abc bash "$runner" "$fake" >/dev/null 2>&1; t [ $? -eq 2 ]
  bash "$runner" "$tmp/nope" >/dev/null 2>&1; t [ $? -eq 2 ]
}
test_job_cap() {
  local cnt="$tmp/cnt" j max
  mkdir -p "$tmp/cap"
  for i in 1 2 3 4 5 6; do
    printf '#!/usr/bin/env bash\nmkdir "$CNT/run.$$"\nc=$(ls "$CNT" | grep -c "^run\\.")\necho "$c" >>"$CNT/seen"\nsleep 0.5\nrmdir "$CNT/run.$$"\necho "cap%s: 1 passed, 0 failed"\n' "$i" >"$tmp/cap/t$i.test.sh"
  done
  for j in 1 2; do
    rm -rf "$cnt"; mkdir -p "$cnt"
    CNT="$cnt" CHECK_JOBS=$j bash "$runner" "$tmp/cap" >/dev/null 2>&1
    max="$(sort -rn "$cnt/seen" | head -1)"
    t [ "$max" -eq "$j" ]
  done
}

# ---- slots
sd="$tmp/slots"
w() { CHECK_SLOT_DIR="$sd" CHECK_SLOT_POLL=0.1 CHECK_SLOTS="$1" bash "$slot" "${@:2}"; }
nslots() { find "$sd" -mindepth 1 -maxdepth 1 -type d -name '[0-9]*' ! -name '*.*' 2>/dev/null | wc -l | tr -d ' '; }
test_passthrough_and_release() {
  rm -rf "$sd"
  w 2 bash -c 'exit 7'; t [ $? -eq 7 ]
  t [ "$(nslots)" -eq 0 ]
  w 2 echo hi >"$tmp/o3" 2>&1; t has "$tmp/o3" "hi"; t [ "$(nslots)" -eq 0 ]
  rm -rf "$sd"; w 0 echo free >"$tmp/o4" 2>&1; t has "$tmp/o4" "free"; t [ ! -d "$sd" ]
  w abc echo x >/dev/null 2>&1; t [ $? -eq 2 ]
  bash "$slot" >/dev/null 2>&1; t [ $? -eq 2 ]
}
test_limit_blocks_second_run() {
  rm -rf "$sd"; local rel="$tmp/release"; rm -f "$rel"
  w 1 bash -c "while [ ! -f '$rel' ]; do sleep 0.1; done" & local hold=$!; pids="$pids $hold"
  t wait_for test -d "$sd/1"
  w 1 echo ran >"$tmp/o5" 2>&1 & local second=$!; pids="$pids $second"
  sleep 1
  t lacks "$tmp/o5" "ran"
  t has "$tmp/o5" "waiting for a check slot"
  touch "$rel"
  wait "$hold" "$second" 2>/dev/null
  t has "$tmp/o5" "ran"
  t [ "$(nslots)" -eq 0 ]
}
test_two_slots_run_together() {
  rm -rf "$sd"; local rel="$tmp/release2"; rm -f "$rel"
  w 2 bash -c "while [ ! -f '$rel' ]; do sleep 0.1; done" & local h1=$!
  w 2 bash -c "while [ ! -f '$rel' ]; do sleep 0.1; done" & local h2=$!
  pids="$pids $h1 $h2"
  two_held() { [ "$(nslots)" -eq 2 ]; }
  t wait_for two_held
  touch "$rel"; wait "$h1" "$h2" 2>/dev/null
  t [ "$(nslots)" -eq 0 ]
}
test_dead_holder_slot_is_reclaimed() {
  rm -rf "$sd"; mkdir -p "$sd/1"
  bash -c 'exit 0' & local dead=$!; wait "$dead" 2>/dev/null
  echo "$dead" >"$sd/1/pid"
  w 1 echo reclaimed >"$tmp/o6" 2>&1 & local p=$!; pids="$pids $p"
  t wait_for has "$tmp/o6" reclaimed
  wait "$p" 2>/dev/null
  t [ "$(nslots)" -eq 0 ]
}
test_ownerless_old_slot_is_reclaimed() {
  rm -rf "$sd"; mkdir -p "$sd/1"; touch -t 200001010000 "$sd/1"
  w 1 echo old >"$tmp/o7" 2>&1 & local p=$!; pids="$pids $p"
  t wait_for has "$tmp/o7" old
  wait "$p" 2>/dev/null
}
test_term_releases_slot_and_stops_command() {
  rm -rf "$sd"
  local dur="29.$$"   # a duration no other process uses; pgrep patterns are anchored (^sleep) so they never match the bash -c running them
  CHECK_SLOT_DIR="$sd" CHECK_SLOTS=1 bash "$slot" sleep "$dur" & local p=$!; pids="$pids $p"
  t wait_for test -d "$sd/1"
  kill -TERM "$p"; wait "$p" 2>/dev/null
  t [ "$(nslots)" -eq 0 ]
  t wait_for bash -c "! pgrep -f '^sleep $dur' >/dev/null"
}

# TERM stops the command's whole process tree, not just its first process (check.sh runs xargs and test jobs under it).
test_term_stops_grandchildren() {
  rm -rf "$sd"
  local dur="28.$$"
  CHECK_SLOT_DIR="$sd" CHECK_SLOTS=1 bash "$slot" bash -c "sleep $dur & wait" & local p=$!; pids="$pids $p"
  gc_up() { pgrep -f "^sleep $dur" >/dev/null; }
  t wait_for gc_up
  kill -TERM "$p"; wait "$p" 2>/dev/null; t [ $? -eq 143 ]
  t [ "$(nslots)" -eq 0 ]
  t wait_for bash -c "! pgrep -f '^sleep $dur' >/dev/null"
}
# Ctrl-C (SIGINT) stops it too. A signal ignored when a shell starts stays ignored for it and everything it launches, and
# scripts/check.sh runs the tests as background jobs (which ignore SIGINT), so job control alone is not enough (#111).
# perl resets SIGINT to the default before it execs the script under test; the script is bash, so the pid stays the same.
test_int_stops_command_and_releases_slot() {
  rm -rf "$sd"
  local dur="27.$$" p
  set -m
  CHECK_SLOT_DIR="$sd" CHECK_SLOTS=1 perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV' bash "$slot" sleep "$dur" & p=$!; pids="$pids $p"
  set +m
  t wait_for test -d "$sd/1"
  local s0=$SECONDS
  kill -INT "$p"; wait "$p" 2>/dev/null; t [ $? -eq 130 ]
  t [ $((SECONDS - s0)) -lt 10 ]   # the command (a 27 s sleep) was stopped, not waited out
  t [ "$(nslots)" -eq 0 ]
  t wait_for bash -c "! pgrep -f '^sleep $dur' >/dev/null"
}
# Several waiters race to reclaim one dead slot: never two holders at once (check-then-act, Sentinel round 1).
test_reclaim_race_never_double_holds() {
  rm -rf "$sd"; mkdir -p "$sd/1"
  bash -c 'exit 0' & local dead=$!; wait "$dead" 2>/dev/null
  echo "$dead" >"$sd/1/pid"
  local log="$tmp/race.log" mark="$tmp/race.mark" n=8 i ps=""
  rm -rf "$log" "$mark"; : >"$log"
  for i in $(seq 1 "$n"); do
    CHECK_SLOT_DIR="$sd" CHECK_SLOT_POLL=0.02 CHECK_SLOTS=1 bash "$slot" \
      bash -c "mkdir '$mark' 2>/dev/null || echo DOUBLE >>'$log'; sleep 0.15; rmdir '$mark'; echo done >>'$log'" >/dev/null 2>&1 &
    ps="$ps $!"; pids="$pids $!"
  done
  # shellcheck disable=SC2086  # the pid list is meant to word-split
  wait $ps 2>/dev/null
  t [ "$(grep -c '^done$' "$log")" -eq "$n" ]
  t [ "$(grep -c DOUBLE "$log")" -eq 0 ]
  t [ "$(nslots)" -eq 0 ]
}

# ---- check.sh wiring (static: the full run is the check itself)
test_check_sh_uses_both() {
  local c="$here/scripts/check.sh"
  t grep -q 'with-check-slot.sh' "$c"
  t grep -q 'run-script-tests.sh tests' "$c"
  t grep -q 'z "${CI:-}"' "$c"          # not applied in CI
  t grep -q 'CHECK_SLOT_HELD' "$c"       # re-run inside the slot does not wrap again
  # The re-run names the script relative to the repo root check.sh has cd-ed to; "$0" is relative to the old directory (exit 127 from a subfolder).
  t grep -q 'with-check-slot.sh bash scripts/check.sh' "$c"
  t lacks "$c" 'with-check-slot.sh bash "$0"'
}

test_order_exit_and_tail; test_all_pass_exit_zero; test_bad_usage; test_job_cap
test_passthrough_and_release; test_limit_blocks_second_run; test_two_slots_run_together
test_dead_holder_slot_is_reclaimed; test_ownerless_old_slot_is_reclaimed; test_term_releases_slot_and_stops_command
test_term_stops_grandchildren; test_int_stops_command_and_releases_slot; test_reclaim_race_never_double_holds
test_check_sh_uses_both
echo "check-parallel: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
