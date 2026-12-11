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
has_re() { grep -qE -- "$2" "$1"; }
lacks() { ! grep -qF -- "$2" "$1"; }
# Polls a real condition and returns as soon as it holds. The 30 s ceiling is only for a hung test: a loaded 2-core runner can
# need several seconds to start a process, so a short fixed budget (it was 6 s) made the tests flaky (GH-191).
wait_for() { local i; for i in $(seq 1 300); do "$@" && return 0; sleep 0.1; done; return 1; }
# True once the command under test (sleep <duration>) is running: the slot script sets its signal traps before it starts the command,
# so a signal sent after this cannot arrive too early. The slot folder existing is not enough, it appears one step before the traps.
sleep_up() { pgrep -f "^sleep $1" >/dev/null; }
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
  # wall time and slowest tests are printed. The runner times whole seconds ($SECONDS), so the 1 s test can read 1 s or 2 s, and
  # on a loaded machine a fast test can tie it and sort first: assert the shape, not the exact second (GH-191).
  t has "$tmp/o1" "step wall time"; t has_re "$tmp/o1" 'slowest: .*[1-9][0-9]*s c\.test\.sh'
  # the listing is slowest first: the seconds never go up (a sort in the wrong direction lists 0s, 0s, 0s, 1s)
  local secs; secs="$(grep -o 'slowest: .*' "$tmp/o1" | grep -oE '[0-9]+s [a-z]\.test\.sh' | sed 's/s .*//')"
  t [ -n "$secs" ]; t [ "$secs" = "$(printf '%s\n' "$secs" | sort -rn)" ]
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
# What the slot folder and the given runs look like right now: output for a failed test, so a flake on CI explains itself (GH-191).
dump_slots() {
  echo "  slot folder:"; ls -la "$sd" 2>&1 | sed 's/^/    /'
  local f; for f in "$sd"/*/pid; do [ -f "$f" ] && echo "    $f: $(cat "$f")"; done
  ps -o pid,ppid,stat,etime,command -p "$(IFS=,; echo "$*")" 2>&1 | sed 's/^/    /'
}
test_limit_blocks_second_run() {
  rm -rf "$sd"; local rel="$tmp/release"; rm -f "$rel"
  w 1 bash -c "while [ ! -f '$rel' ]; do sleep 0.1; done" & local hold=$!; pids="$pids $hold"
  t wait_for test -d "$sd/1"
  w 1 echo ran >"$tmp/o5" 2>&1 & local second=$!; pids="$pids $second"
  # The second run prints this once it has found no free slot. Wait for it instead of a fixed 1 s: a loaded runner can be slower.
  t wait_for has "$tmp/o5" "waiting for a check slot"
  sleep 0.5   # it must keep waiting while the holder holds; extra delay can only make this negative check weaker, never flaky
  t lacks "$tmp/o5" "ran"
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
  # If two slots never show up, say what the slot folder and the two runs looked like (CI shows only the last lines of a failed test).
  wait_for two_held || dump_slots "$h1" "$h2"
  t two_held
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
  t wait_for sleep_up "$dur"
  local s0=$SECONDS
  kill -TERM "$p"; wait "$p" 2>/dev/null
  t [ "$(nslots)" -eq 0 ]
  t wait_for bash -c "! pgrep -f '^sleep $dur' >/dev/null"
  t [ $((SECONDS - s0)) -lt 10 ]   # the command (a 29 s sleep) was stopped, not waited out (wait_for alone would pass at 30 s)
}

# TERM stops the command's whole process tree, not just its first process (check.sh runs xargs and test jobs under it).
test_term_stops_grandchildren() {
  rm -rf "$sd"
  local dur="28.$$"
  CHECK_SLOT_DIR="$sd" CHECK_SLOTS=1 bash "$slot" bash -c "sleep $dur & wait" & local p=$!; pids="$pids $p"
  gc_up() { pgrep -f "^sleep $dur" >/dev/null; }
  t wait_for gc_up
  local s0=$SECONDS
  kill -TERM "$p"; wait "$p" 2>/dev/null; t [ $? -eq 143 ]
  t [ "$(nslots)" -eq 0 ]
  t wait_for bash -c "! pgrep -f '^sleep $dur' >/dev/null"
  t [ $((SECONDS - s0)) -lt 10 ]   # the grandchild (a 28 s sleep) was stopped, not waited out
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
  t wait_for sleep_up "$dur"
  local s0=$SECONDS
  kill -INT "$p"; wait "$p" 2>/dev/null; t [ $? -eq 130 ]
  t [ $((SECONDS - s0)) -lt 10 ]   # the command (a 27 s sleep) was stopped, not waited out
  t [ "$(nslots)" -eq 0 ]
  t wait_for bash -c "! pgrep -f '^sleep $dur' >/dev/null"
  t [ $((SECONDS - s0)) -lt 10 ]   # still stopped, not waited out, after the process-gone poll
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
  # A DOUBLE line means a holder found the marker folder already there, i.e. two commands overlapped. Show the order they
  # logged in, so a failure on CI says what happened instead of just "[ 1 -eq 0 ]".
  local doubles; doubles="$(grep -c DOUBLE "$log")"
  [ "$doubles" -eq 0 ] || { echo "  race log, in the order written:"; sed 's/^/    /' "$log"; ls -la "$sd" | sed 's/^/    /'; }
  t [ "$doubles" -eq 0 ]
  t [ "$(nslots)" -eq 0 ]
}
# A slot that exists but has no pid yet is a claimer between its mkdir and its pid write: a fresh one must be waited for, never
# reclaimed (reclaiming it would put two commands in one slot). Only one older than a minute counts as abandoned (tested above).
test_fresh_ownerless_slot_is_waited_for() {
  rm -rf "$sd"; mkdir -p "$sd/1"
  w 1 echo fresh-ran >"$tmp/o8" 2>&1 & local p=$!; pids="$pids $p"
  t wait_for has "$tmp/o8" "waiting for a check slot"
  sleep 0.5
  t lacks "$tmp/o8" "fresh-ran"
  rm -rf "$sd/1"   # the "claimer" finishes: the slot is free
  wait "$p" 2>/dev/null
  t has "$tmp/o8" "fresh-ran"
  t [ "$(nslots)" -eq 0 ]
}

# GH-178: an explicit list of test files runs only those, in the order given; anything not a test file in the folder fails closed.
test_explicit_list_runs_only_those() {
  bash "$runner" "$fake" "$fake/c.test.sh" "$fake/a.test.sh" >"$tmp/o8" 2>&1; local rc=$?
  t [ "$rc" -eq 0 ]
  t has "$tmp/o8" "a-pass: 3 passed, 0 failed"; t has "$tmp/o8" "c-slow: 1 passed, 0 failed"
  t lacks "$tmp/o8" "b-fail"; t lacks "$tmp/o8" "d-noisy"
  # the results follow the order given
  t [ "$(line_of "$tmp/o8" c-slow)" -lt "$(line_of "$tmp/o8" a-pass)" ]
}
test_explicit_list_failure_exits_one() {
  bash "$runner" "$fake" "$fake/a.test.sh" "$fake/b.test.sh" >"$tmp/o9" 2>&1; t [ $? -eq 1 ]
  t has "$tmp/o9" "failed: $fake/b.test.sh (exit 1)"
}
test_explicit_list_rejects_bad_names() {
  bash "$runner" "$fake" "$fake/nope.test.sh" >/dev/null 2>&1; t [ $? -eq 2 ]                  # a test that does not exist
  printf '#!/usr/bin/env bash\necho hi\n' >"$tmp/stray.sh"
  bash "$runner" "$fake" "$tmp/stray.sh" >/dev/null 2>&1; t [ $? -eq 2 ]                        # not a *.test.sh
  cp "$fake/a.test.sh" "$tmp/elsewhere.test.sh"
  bash "$runner" "$fake" "$tmp/elsewhere.test.sh" >/dev/null 2>&1; t [ $? -eq 2 ]               # a test from another folder
  bash "$runner" "$fake" "" >/dev/null 2>&1; t [ $? -eq 2 ]                                      # an empty name
}
test_explicit_list_dedupes() {
  bash "$runner" "$fake" "$fake/a.test.sh" "$fake/a.test.sh" >"$tmp/o10" 2>&1; t [ "$(grep -c 'a-pass' "$tmp/o10")" -eq 1 ]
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
test_fresh_ownerless_slot_is_waited_for
test_explicit_list_runs_only_those; test_explicit_list_failure_exits_one; test_explicit_list_rejects_bad_names; test_explicit_list_dedupes
test_check_sh_uses_both
echo "check-parallel: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
