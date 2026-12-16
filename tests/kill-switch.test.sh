#!/usr/bin/env bash
# Tests for skills/kill-switch/scripts/kill-switch.sh and its stand-down.sh alias.
# Usage: bash tests/kill-switch.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
ks="$here/skills/kill-switch/scripts/kill-switch.sh"
alias_sh="$here/skills/stand-down/scripts/stand-down.sh"
tmp="$(mktemp -d)"; stub="$tmp/stub"; mkdir -p "$stub"
reap() { local f; for f in "$stub/grandchild.pid" "$stub/hang.pid"; do [ ! -f "$f" ] || kill -KILL "$(cat "$f")" 2>/dev/null || true; done; }
trap 'reap; rm -rf "$tmp"' EXIT
export FACTORY_ROOT="$tmp"
pass=0; fail=0; lbl=""
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${lbl:-}${lbl:+ }${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
code_of() { set +e; "$@" >/dev/null 2>&1; local c=$?; set -e; echo "$c"; }

# The mirror's writer is a stub here (the real one needs the Dispatcher App's token). Under FACTORY_TESTING=1 the script runs
# $QUEUE_WRITER in its place, with a 1 second limit instead of 5 (KILL_SWITCH_MIRROR_SECS). Every call logs its arguments and
# whether a kill switch flag existed at that moment, and keeps its stdin. Like the real writer it refuses (exit 3) while a flag
# exists. STUB_MODE: ok (default) | fail (exit 1, a fake token on stderr) | noisy (a fake token on both streams) | hang.
cat > "$tmp/stub-writer.sh" <<'EOF'
#!/usr/bin/env bash
seen=absent; { [ -e "$FACTORY_ROOT/.kill-switch" ] || [ -e "$FACTORY_ROOT/.stand-down" ]; } && seen=present
cat > "$STUB_DIR/last-body"
printf '%s flag=%s\n' "$*" "$seen" >> "$STUB_DIR/calls.log"
[ "$seen" = absent ] || { echo "stub: kill switch on" >&2; exit 3; }
case "${STUB_MODE:-ok}" in
  fail)  echo "stub: boom ghs_SECRETTOKEN" >&2; exit 1 ;;
  noisy) echo "ghs_SECRETTOKEN posted"; echo "ghs_SECRETTOKEN" >&2; exit 0 ;;
  hang)  sleep 37 & echo $! > "$STUB_DIR/grandchild.pid"; echo $$ > "$STUB_DIR/hang.pid"; wait ;;
esac
echo posted
EOF
export FACTORY_TESTING=1 QUEUE_WRITER="$tmp/stub-writer.sh" STUB_DIR="$stub" KILL_SWITCH_MIRROR_SECS=1

test_check_clear_when_no_flag() { t [ "$(code_of bash "$ks" check)" -eq 0 ]; }
test_on_creates_flag_with_reason() {
  bash "$ks" on "deploy freeze" >/dev/null
  t [ -f "$tmp/.kill-switch" ]
  t [ ! -e "$tmp/.stand-down" ]
  t grep -q '^reason=deploy freeze$' "$tmp/.kill-switch"
  t grep -qE '^since=[0-9]{4}-[0-9]{2}-[0-9]{2}T' "$tmp/.kill-switch"
}
test_check_blocks_with_exit_3_and_reason() {
  set +e; out="$(bash "$ks" check 2>&1)"; code=$?; set -e
  t [ "$code" -eq 3 ]
  t grep -q 'deploy freeze' <<<"$out"
}
test_on_requires_reason() { t [ "$(code_of bash "$ks" on)" -eq 2 ]; }
test_status_reports_active() { t grep -q 'ACTIVE' <<<"$(bash "$ks" status)"; }
test_off_removes_flag() {
  bash "$ks" off >/dev/null; t [ ! -e "$tmp/.kill-switch" ]
  t [ "$(code_of bash "$ks" check)" -eq 0 ]
}
test_off_when_clear_is_noop() { t [ "$(code_of bash "$ks" off)" -eq 0 ]; }
test_unknown_command_fails() { t [ "$(code_of bash "$ks" nope)" -eq 2 ]; }
test_reason_newlines_flattened() {
  bash "$ks" on $'line1\nline2' >/dev/null
  t [ "$(grep -c '^reason=' "$tmp/.kill-switch")" -eq 1 ]
  t [ "$(wc -l < "$tmp/.kill-switch" | tr -d ' ')" -eq 3 ]
  bash "$ks" off >/dev/null
}
# Fail closed: the legacy flag alone still stops everything; off clears both.
test_legacy_flag_blocks_check() {
  printf 'reason=old freeze\nsince=2026-12-01T00:00:00Z\nby=t\n' > "$tmp/.stand-down"
  set +e; out="$(bash "$ks" check 2>&1)"; code=$?; set -e
  t [ "$code" -eq 3 ]
  t grep -q 'old freeze' <<<"$out"
  t grep -q 'ACTIVE' <<<"$(bash "$ks" status)"
}
test_legacy_flag_blocks_even_without_reason() {
  : > "$tmp/.stand-down"; t [ "$(code_of bash "$ks" check)" -eq 3 ]; rm -f "$tmp/.stand-down"
}
test_off_removes_both_flags() {
  printf 'reason=a\n' > "$tmp/.stand-down"; bash "$ks" on "b" >/dev/null 2>&1   # the stub refuses while a flag exists: a warning
  bash "$ks" off >/dev/null
  t [ ! -e "$tmp/.stand-down" ]; t [ ! -e "$tmp/.kill-switch" ]
  t [ "$(code_of bash "$ks" check)" -eq 0 ]
}
# Alias: stand-down.sh forwards args and exit codes, with one deprecation line on stderr.
test_alias_forwards_args_and_codes() {
  t [ "$(code_of bash "$alias_sh" check)" -eq 0 ]
  bash "$alias_sh" on "via alias" >/dev/null 2>&1
  t grep -q '^reason=via alias$' "$tmp/.kill-switch"
  t [ "$(code_of bash "$alias_sh" check)" -eq 3 ]
  t [ "$(code_of bash "$alias_sh" on)" -eq 2 ]
  t [ "$(code_of bash "$alias_sh" nope)" -eq 2 ]
  bash "$alias_sh" off >/dev/null 2>&1
  t [ ! -e "$tmp/.kill-switch" ]
}
test_alias_warns_once_on_stderr() {
  err="$(bash "$alias_sh" status 2>&1 >/dev/null)"
  t [ "$(grep -c 'deprecated' <<<"$err")" -eq 1 ]
  t [ "$(wc -l <<<"$err" | tr -d ' ')" -eq 1 ]
  t grep -q 'Clear' <<<"$(bash "$alias_sh" status 2>/dev/null)"
}

# ---- The mirror (phase 7, S4): `on` and `off` also post one comment on GH-189 through the queue writer. The local flag is the
# control: the post comes first for `on` and last for `off` (the writer refuses while a flag exists), and a post that fails,
# hangs, is missing or is interrupted costs one warning line and nothing else. Each test runs twice: with the system `timeout`
# and with the portable background-and-kill (KILL_SWITCH_NO_TIMEOUT=1, tests only).
fresh() { reap; rm -rf "$stub"; mkdir -p "$stub"; rm -f "$tmp/.kill-switch" "$tmp/.stand-down" "$tmp"/.kill-switch.??????; unset STUB_MODE; QUEUE_WRITER="$tmp/stub-writer.sh"; }
# ksrun <args>: runs the script with this test's bash; sets rc and secs (whole seconds, a lower bound); stdout in $tmp/out, stderr in $tmp/err
ksrun() { local t0; t0="$(date +%s)"; set +e; "$BASH" "$ks" "$@" >"$tmp/out" 2>"$tmp/err"; rc=$?; set -e; secs=$(( $(date +%s) - t0 )); }
ncalls() { if [ -e "$stub/calls.log" ]; then wc -l < "$stub/calls.log" | tr -d ' '; else echo 0; fi; }
body_reason() { sed -E 's/^\[Commander\] Kill switch on: (.*) since=[0-9TZ:-]+$/\1/' "$stub/last-body" 2>/dev/null || true; }
# dead <pid>: gone, or a zombie (killed, waiting for a PID 1 that does not reap orphans, as in CI containers).
dead() { [ -n "${1:-}" ] || return 1; local _ st; for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$1" 2>/dev/null || return 0
  st="$(ps -o stat= -p "$1" 2>/dev/null || true)"; [[ "$st" == Z* ]] && return 0; sleep 0.1; done; return 1; }
one_warning() { [ "$(wc -l < "$tmp/err" | tr -d ' ')" -eq 1 ] && grep -q '^kill-switch: warning: ' "$tmp/err"; }
ISO='[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z'

test_on_posts_first_then_writes_the_flag() {
  fresh; local t0 t1 e; t0="$(date +%s)"; ksrun on "deploy freeze"; t1="$(date +%s)"
  t [ "$rc" -eq 0 ]; t [ "$(ncalls)" -eq 1 ]
  t grep -Eq '^comment GH-189 kill-switch-on-[0-9]+ flag=absent$' "$stub/calls.log"   # the flag did not exist yet when the writer ran
  e="$(sed -n 's/^comment GH-189 kill-switch-on-\([0-9]*\) .*/\1/p' "$stub/calls.log" 2>/dev/null || true)"
  t [ "${e:-0}" -ge "$t0" ]; t [ "${e:-0}" -le "$t1" ]
  t grep -Eq "^\[Commander\] Kill switch on: deploy freeze since=$ISO\$" "$stub/last-body"
  t [ "$(tr -cd '\n' < "$stub/last-body" 2>/dev/null | wc -c | tr -d ' ')" -eq 1 ]   # one line
  t [ -f "$tmp/.kill-switch" ]; t grep -q '^reason=deploy freeze$' "$tmp/.kill-switch"
  t [ "$(cat "$tmp/out")" = "KILL SWITCH on: deploy freeze" ]; t [ ! -s "$tmp/err" ]
}
test_off_removes_the_flag_then_posts() {
  fresh; local t0 t1 e; ksrun on "x"; rm -f "$stub/calls.log"
  t0="$(date +%s)"; ksrun off; t1="$(date +%s)"
  t [ "$rc" -eq 0 ]; t [ "$(ncalls)" -eq 1 ]
  t grep -Eq '^comment GH-189 kill-switch-off-[0-9]+ flag=absent$' "$stub/calls.log"   # removed before the writer ran
  e="$(sed -n 's/^comment GH-189 kill-switch-off-\([0-9]*\) .*/\1/p' "$stub/calls.log" 2>/dev/null || true)"
  t [ "${e:-0}" -ge "$t0" ]; t [ "${e:-0}" -le "$t1" ]
  t grep -Eq "^\[Commander\] Kill switch off since=$ISO\$" "$stub/last-body"
  t [ ! -e "$tmp/.kill-switch" ]; t [ "$(cat "$tmp/out")" = "Kill switch off. Agents may resume." ]; t [ ! -s "$tmp/err" ]
}
test_off_clears_the_legacy_flag_before_posting() {
  fresh; printf 'reason=old\n' > "$tmp/.stand-down"; bash "$ks" on "b" >/dev/null 2>&1; rm -f "$stub/calls.log"
  ksrun off; t [ "$rc" -eq 0 ]; t [ ! -e "$tmp/.stand-down" ]; t [ ! -e "$tmp/.kill-switch" ]
  t grep -Eq '^comment GH-189 kill-switch-off-[0-9]+ flag=absent$' "$stub/calls.log"
}
test_off_when_already_clear_still_posts_so_a_missed_post_can_be_repeated() {
  fresh; ksrun off; t [ "$rc" -eq 0 ]; t [ "$(cat "$tmp/out")" = "Kill switch is not on." ]; t [ "$(ncalls)" -eq 1 ]
  t grep -Eq '^comment GH-189 kill-switch-off-[0-9]+ flag=absent$' "$stub/calls.log"
}
test_on_when_already_on_warns_and_still_updates_the_flag() {
  fresh; ksrun on "first"; rm -f "$stub/calls.log"; ksrun on "second"   # the real writer refuses while a flag exists
  t [ "$rc" -eq 0 ]; t grep -Eq 'flag=present$' "$stub/calls.log"; t one_warning
  t grep -q '^reason=second$' "$tmp/.kill-switch"; t [ "$(cat "$tmp/out")" = "KILL SWITCH on: second" ]
}
# check, status and every other path never reach the writer (check must never touch the network)
test_other_subcommands_make_no_writer_call() {
  fresh; ksrun on "x"; rm -f "$stub/calls.log"
  ksrun check; t [ "$rc" -eq 3 ]; ksrun status; t [ "$rc" -eq 0 ]; ksrun nope; t [ "$rc" -eq 2 ]; ksrun; t [ "$rc" -eq 2 ]
  t [ "$(ncalls)" -eq 0 ]
  fresh; ksrun check; t [ "$rc" -eq 0 ]; ksrun on; t [ "$rc" -eq 2 ]; ksrun status; t [ "$rc" -eq 0 ]
  t [ "$(ncalls)" -eq 0 ]; t [ ! -e "$tmp/.kill-switch" ]   # a refused `on` posts nothing and sets nothing
}
# a failing, missing, hanging or noisy writer: one warning, exit 0, the flag set (on) or removed (off) anyway, nothing of the writer printed
test_on_survives_a_failing_writer() {
  fresh; export STUB_MODE=fail; ksrun on "freeze"
  t [ "$rc" -eq 0 ]; t [ -f "$tmp/.kill-switch" ]; t grep -q '^reason=freeze$' "$tmp/.kill-switch"; t one_warning
  t [ "$(cat "$tmp/out")" = "KILL SWITCH on: freeze" ]; t [ "$(ncalls)" -eq 1 ]
  t [ -z "$(grep -h SECRETTOKEN "$tmp/out" "$tmp/err" || true)" ]
}
test_off_survives_a_failing_writer() {
  fresh; ksrun on "freeze"; export STUB_MODE=fail; ksrun off
  t [ "$rc" -eq 0 ]; t [ ! -e "$tmp/.kill-switch" ]; t one_warning; t [ "$(cat "$tmp/out")" = "Kill switch off. Agents may resume." ]
  t [ -z "$(grep -h SECRETTOKEN "$tmp/out" "$tmp/err" || true)" ]
}
test_a_missing_writer_costs_one_warning() {
  fresh; QUEUE_WRITER="$tmp/no-such-writer.sh"; export QUEUE_WRITER
  ksrun on "freeze"; t [ "$rc" -eq 0 ]; t [ -f "$tmp/.kill-switch" ]; t one_warning; t [ "$(ncalls)" -eq 0 ]
  ksrun off; t [ "$rc" -eq 0 ]; t [ ! -e "$tmp/.kill-switch" ]; t one_warning
  QUEUE_WRITER="$tmp/stub-writer.sh"; export QUEUE_WRITER
}
test_a_writer_that_cannot_run_costs_one_warning() {
  fresh; printf 'exit 127\n' > "$tmp/bad-writer.sh"; QUEUE_WRITER="$tmp/bad-writer.sh"; export QUEUE_WRITER
  ksrun on "freeze"; t [ "$rc" -eq 0 ]; t [ -f "$tmp/.kill-switch" ]; t one_warning
  QUEUE_WRITER="$tmp/stub-writer.sh"; export QUEUE_WRITER
}
test_a_noisy_writer_prints_nothing_of_its_own() {
  fresh; export STUB_MODE=noisy; ksrun on "freeze"
  t [ "$rc" -eq 0 ]; t [ "$(cat "$tmp/out")" = "KILL SWITCH on: freeze" ]; t [ ! -s "$tmp/err" ]
  ksrun off; t [ "$(cat "$tmp/out")" = "Kill switch off. Agents may resume." ]; t [ ! -s "$tmp/err" ]
}
test_on_survives_a_hanging_writer() {
  fresh; export STUB_MODE=hang; ksrun on "freeze"
  t [ "$rc" -eq 0 ]; t [ "$secs" -le 4 ]   # 1 second limit here
  t [ -f "$tmp/.kill-switch" ]; t grep -q '^reason=freeze$' "$tmp/.kill-switch"; t one_warning; t grep -q 'timed out' "$tmp/err"
  t [ "$(cat "$tmp/out")" = "KILL SWITCH on: freeze" ]
  t dead "$(cat "$stub/grandchild.pid" 2>/dev/null || true)"   # whatever the writer started is stopped too
}
test_off_survives_a_hanging_writer() {
  fresh; ksrun on "freeze"; export STUB_MODE=hang; ksrun off
  t [ "$rc" -eq 0 ]; t [ "$secs" -le 4 ]; t [ ! -e "$tmp/.kill-switch" ]; t one_warning; t grep -q 'timed out' "$tmp/err"
  t dead "$(cat "$stub/grandchild.pid" 2>/dev/null || true)"
}
test_the_default_limit_is_five_seconds() {
  fresh; export STUB_MODE=hang; local saved="$KILL_SWITCH_MIRROR_SECS"; unset KILL_SWITCH_MIRROR_SECS
  ksrun on "slow"; KILL_SWITCH_MIRROR_SECS="$saved"; export KILL_SWITCH_MIRROR_SECS
  t [ "$rc" -eq 0 ]; t [ "$secs" -ge 5 ]; t [ "$secs" -le 8 ]; t [ -f "$tmp/.kill-switch" ]; t one_warning
  t dead "$(cat "$stub/grandchild.pid" 2>/dev/null || true)"
}
# An interrupt during the post skips the post, never the flag.
test_an_interrupt_during_the_post_still_sets_the_flag() {
  fresh; export STUB_MODE=hang; local pid got=0
  "$BASH" "$ks" on "interrupted" >"$tmp/out" 2>"$tmp/err" & pid=$!
  for _ in $(seq 1 50); do [ ! -f "$stub/grandchild.pid" ] || { got=1; break; }; sleep 0.1; done
  t [ "$got" -eq 1 ]
  kill -TERM "$pid" 2>/dev/null || true
  set +e; wait "$pid"; rc=$?; set -e
  t [ "$rc" -eq 130 ]; t [ -f "$tmp/.kill-switch" ]; t grep -q '^reason=interrupted$' "$tmp/.kill-switch"
  t grep -q '^KILL SWITCH on: interrupted$' "$tmp/out"; t one_warning; t grep -q '(interrupted)' "$tmp/err"
  t dead "$(cat "$stub/grandchild.pid" 2>/dev/null || true)"
}
# The same for off: the flag is already gone, the post is stopped (and everything the writer started with it), one warning, exit 130.
test_an_interrupt_during_off_still_leaves_it_off_and_stops_the_post() {
  fresh; ksrun on "freeze"; export STUB_MODE=hang; local pid got=0
  rm -f "$stub/grandchild.pid" "$stub/hang.pid"
  "$BASH" "$ks" off >"$tmp/out" 2>"$tmp/err" & pid=$!
  for _ in $(seq 1 50); do [ ! -f "$stub/grandchild.pid" ] || { got=1; break; }; sleep 0.1; done
  t [ "$got" -eq 1 ]
  kill -TERM "$pid" 2>/dev/null || true
  set +e; wait "$pid"; rc=$?; set -e
  t [ "$rc" -eq 130 ]; t [ ! -e "$tmp/.kill-switch" ]; t grep -q '^Kill switch off. Agents may resume.$' "$tmp/out"
  t one_warning; t grep -q '(interrupted)' "$tmp/err"
  t dead "$(cat "$stub/grandchild.pid" 2>/dev/null || true)"
}
# What the comment may contain: the fixed text and the reason as one line, without control characters, at most 200 characters.
test_reason_is_sanitised_in_the_comment_only() {
  local esc bel long r
  esc=$'\x1b'; bel=$'\x07'
  fresh; ksrun on "tab"$'\t'"here${esc}[31mred${bel}bell"; t [ "$(body_reason)" = "tab here[31mredbell" ]
  fresh; ksrun on $'line1\nline2\r\nline3'; t [ "$(body_reason)" = "line1 line2 line3" ]
  t [ "$(tr -cd '\n' < "$stub/last-body" 2>/dev/null | wc -c | tr -d ' ')" -eq 1 ]
  t [ "$(grep -c '^reason=' "$tmp/.kill-switch")" -eq 1 ]   # the flag file is written as before
  fresh; long="$(head -c 300 /dev/zero | tr '\0' a)"; ksrun on "$long"; r="$(body_reason)"
  t [ "${#r}" -eq 200 ]; t [ "$r" = "${long:0:200}" ]
  t grep -q "^reason=$long\$" "$tmp/.kill-switch"      # the flag keeps the whole reason
  fresh; ksrun on "   padded   "; t [ "$(body_reason)" = "padded" ]
  fresh; ksrun on $'\x01\x02'; t [ "$(body_reason)" = "(no reason)" ]
  fresh; ksrun on 'a $(echo pwned) `echo pwned2` "q" \n'; t [ "$(body_reason)" = 'a $(echo pwned) `echo pwned2` "q" \n' ]
  fresh; ksrun on "déploiement gelé ✓"; t [ "$(body_reason)" = "déploiement gelé ✓" ]
  t [ -s "$stub/last-body" ]
  t [ -z "$(LC_ALL=C tr -d '\040-\176\200-\377' < "$stub/last-body" | tr -d '\n')" ]   # nothing below a space or DEL, apart from the line end
}
# QUEUE_WRITER and the limit are test knobs: without FACTORY_TESTING=1 the real writer's place is used (missing here)
test_the_test_knobs_do_nothing_without_the_testing_flag() {
  fresh; set +e; env -u FACTORY_TESTING "$BASH" "$ks" on "x" >"$tmp/out" 2>"$tmp/err"; rc=$?; set -e
  t [ "$rc" -eq 0 ]; t [ ! -e "$stub/calls.log" ]; t [ -f "$tmp/.kill-switch" ]; t one_warning
}

test_check_clear_when_no_flag; test_on_creates_flag_with_reason; test_check_blocks_with_exit_3_and_reason
test_on_requires_reason; test_status_reports_active; test_off_removes_flag; test_off_when_clear_is_noop
test_unknown_command_fails; test_reason_newlines_flattened; test_legacy_flag_blocks_check
test_legacy_flag_blocks_even_without_reason; test_off_removes_both_flags
test_alias_forwards_args_and_codes; test_alias_warns_once_on_stderr
# Path-independent: run once. The rest goes through the bounded call, so it runs on both paths.
lbl=""; unset KILL_SWITCH_NO_TIMEOUT
test_other_subcommands_make_no_writer_call; test_a_missing_writer_costs_one_warning; test_on_when_already_on_warns_and_still_updates_the_flag
test_reason_is_sanitised_in_the_comment_only; test_the_test_knobs_do_nothing_without_the_testing_flag
for p in timeout fallback; do
  lbl="[$p]"; if [ "$p" = fallback ]; then export KILL_SWITCH_NO_TIMEOUT=1; else unset KILL_SWITCH_NO_TIMEOUT; fi
  test_on_posts_first_then_writes_the_flag; test_off_removes_the_flag_then_posts; test_off_clears_the_legacy_flag_before_posting
  test_off_when_already_clear_still_posts_so_a_missed_post_can_be_repeated
  test_on_survives_a_failing_writer; test_off_survives_a_failing_writer
  test_a_writer_that_cannot_run_costs_one_warning; test_a_noisy_writer_prints_nothing_of_its_own
  test_on_survives_a_hanging_writer; test_off_survives_a_hanging_writer; test_an_interrupt_during_the_post_still_sets_the_flag; test_an_interrupt_during_off_still_leaves_it_off_and_stops_the_post
done
# uutils timeout (Ubuntu 25.10 and later) kills only its child: the script must not rely on it. This stand-in behaves that way.
fake_ut="$tmp/uutils-bin"; mkdir -p "$fake_ut"
printf '%s\n' '#!/usr/bin/env bash' '[ "$1" = --version ] && { echo "timeout (uutils coreutils) 0.2.2"; exit 0; }' \
  '[ "$1" = -s ] && shift 2; secs="$1"; shift; "$@" & c=$!; for _ in $(seq $((secs * 10))); do kill -0 "$c" 2>/dev/null || { wait "$c"; exit $?; }; sleep 0.1; done' \
  'kill -KILL "$c"; wait "$c" 2>/dev/null; exit 124' > "$fake_ut/timeout"; chmod +x "$fake_ut/timeout"
lbl="[uutils]"; unset KILL_SWITCH_NO_TIMEOUT; PATH="$fake_ut:$PATH"
test_on_survives_a_hanging_writer; test_off_survives_a_hanging_writer
PATH="${PATH#"$fake_ut:"}"
lbl="[fallback]"; test_the_default_limit_is_five_seconds   # the system timeout is the same call with the same number: one run of the portable path is the evidence
echo "kill-switch: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
