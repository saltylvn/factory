#!/usr/bin/env bash
# Tests for change-based test selection (GH-178, Speed 4): scripts/affected-tests.sh, `scripts/check.sh --changed <base>`,
# scripts/ci-check.sh and the CI workflow wiring. Real git repos in a temp folder with stub tests and a stub risk-check;
# no network, no model. Usage: bash tests/affected-tests.test.sh
set -uo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
sel="$here/scripts/affected-tests.sh"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/affected-tests.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}${FUNCNAME[2]:+ in ${FUNCNAME[2]}}: $*"; fail=$((fail+1)); fi; }
has() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }
lacks() { ! has "$1" "$2"; }
row() { printf '%s\t%s\n' "$1" "$2"; }
repo=""
g() { git -C "$repo" -c user.name=t -c user.email=t@t.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
edit() { local f; for f in "$@"; do mkdir -p "$(dirname "$repo/$f")"; echo "$RANDOM $RANDOM" >> "$repo/$f"; done; g add -A; g commit -qm "edit $*"; }

# ---- selector fixtures: a repo with the selector, a map, three stub tests; commit "base" is tagged
default_map() {
  row tests/a.test.sh tests/a.test.sh; row tests/a.test.sh lib/a/; row tests/a.test.sh shared.txt
  row tests/b.test.sh tests/b.test.sh; row tests/b.test.sh 'lib/b/*.sh'; row tests/b.test.sh shared.txt
  row tests/all.test.sh tests/all.test.sh; row tests/all.test.sh '*'
  row - docs/
}
fresh() { # fresh <name>: the repo goes to $repo
  repo="$tmp/$1"; rm -rf "$repo"; mkdir -p "$repo/scripts" "$repo/ops" "$repo/tests" "$repo/lib/a" "$repo/lib/b" "$repo/docs"
  cp "$sel" "$repo/scripts/affected-tests.sh" 2>/dev/null
  { printf '# fixture map\n\n'; default_map; } > "$repo/ops/test-map.tsv"
  local n; for n in a b all; do printf '#!/usr/bin/env bash\necho "%s: 1 passed, 0 failed"\n' "$n" > "$repo/tests/$n.test.sh"; done
  echo 1 > "$repo/lib/a/one.sh"; echo 1 > "$repo/lib/b/two.sh"; echo 1 > "$repo/shared.txt"; echo 1 > "$repo/docs/readme.md"; echo 1 > "$repo/other.txt"
  git -C "$repo" init -q -b main && g add -A && g commit -qm base && g tag base
}
plan() { out="$(cd "$repo" && bash scripts/affected-tests.sh "${1-base}" 2>"$tmp/err")"; rc=$?; first="$(head -n 1 <<<"$out")"; list="$(tail -n +2 <<<"$out" | tr '\n' ' ')"; }
runs() { # runs <test names...>: mode=some with exactly these tests (a b all)
  local want="" n; for n in "$@"; do want="$want tests/$n.test.sh"; done
  t [ "$rc" -eq 0 ]; t has "$first" "mode=some count=$# total=3"
  t [ "$(printf '%s\n' $want | sort | tr '\n' ' ')" = "$(printf '%s\n' $list | sort | tr '\n' ' ')" ]   # the same set; the order is checked below
}
full() { t [ "$rc" -eq 0 ]; t has "$first" "mode=full reason="; t has "$first" "$1"; t [ "$(wc -l <<<"$out" | tr -d ' ')" -eq 1 ]; }

# ---- selection by path
test_covered_folder()      { fresh s1; edit lib/a/one.sh; plan; runs a all; }
test_covered_glob()        { fresh s2; edit lib/b/two.sh; plan; runs b all; }
test_glob_star_crosses_slash() { fresh s3; edit lib/b/deep/er/x.sh; plan; runs b all; }
test_shared_path_two_tests() { fresh s4; edit shared.txt; plan; runs a b all; }
test_own_file()            { fresh s5; edit tests/a.test.sh; plan; runs a all; }
test_two_changes_union()   { fresh s6; edit lib/a/one.sh lib/b/two.sh; plan; runs a b all; }
test_output_is_in_file_order() { fresh s0; edit shared.txt; plan; t [ "${list% }" = "tests/a.test.sh tests/all.test.sh tests/b.test.sh" ]; }
test_inert_path_runs_only_catch_all() { fresh s7; edit docs/readme.md; plan; runs all; }
test_inert_plus_covered()  { fresh s8; edit docs/readme.md lib/a/one.sh; plan; runs a all; }
test_path_with_space()     { fresh s9; edit 'lib/a/my file.sh'; plan; runs a all; }
test_unmapped_is_full()    { fresh s10; edit other.txt; plan; full "other.txt"; }
test_unmapped_beside_mapped() { fresh s11; edit lib/a/one.sh other.txt; plan; full "other.txt"; }
test_catch_all_does_not_map() { fresh s12; edit lib/b/note.txt; plan; full "lib/b/note.txt"; }
test_catch_all_variants()  { fresh s13; row tests/a.test.sh '**' >> "$repo/ops/test-map.tsv"; g add -A; g commit -qm map; g tag -f base >/dev/null; edit other.txt; plan; full "other.txt"; }
test_no_catch_all_selects_none() { fresh s14
  { printf '# map\n'; row tests/a.test.sh tests/a.test.sh; row tests/b.test.sh tests/b.test.sh; row tests/all.test.sh tests/all.test.sh; row - docs/; } > "$repo/ops/test-map.tsv"
  g add -A; g commit -qm map; g tag -f base >/dev/null; edit docs/readme.md; plan; runs; }

# ---- what always runs everything
test_check_sh_full()       { fresh a1; edit scripts/check.sh; plan; full "scripts/check.sh"; }
test_runner_full()         { fresh a2; edit scripts/run-script-tests.sh; plan; full "scripts/run-script-tests.sh"; }
test_selector_full()       { fresh a3; edit scripts/affected-tests.sh; plan; full "scripts/affected-tests.sh"; }
test_ci_entry_full()       { fresh a4; edit scripts/ci-check.sh; plan; full "scripts/ci-check.sh"; }
test_map_full()            { fresh a5; echo "# touched" >> "$repo/ops/test-map.tsv"; g add -A; g commit -qm map; plan; full "ops/test-map.tsv changed"; }
test_github_dir_full()     { fresh a6; edit .github/workflows/ci.yml; plan; full ".github/workflows/ci.yml"; }
test_github_template_full(){ fresh a7; edit .github/pull_request_template.md; plan; full ".github/pull_request_template.md"; }
test_nested_github_full()  { fresh a8; edit sub/.github/x.yml; plan; full "sub/.github/x.yml"; }
test_mapped_check_sh_still_full() { fresh a9; row tests/a.test.sh scripts/check.sh >> "$repo/ops/test-map.tsv"; g add -A; g commit -qm map; g tag -f base >/dev/null
  edit scripts/check.sh; plan; full "scripts/check.sh"; }

# ---- fail closed on a diff it cannot read, and on a map it cannot trust
test_bad_base_full()       { fresh f1; edit lib/a/one.sh; plan nope; full "cannot read the diff"; }
test_no_base_is_usage()    { fresh f2; plan ""; t [ "$rc" -eq 2 ]; t lacks "$out" "mode=some"; }
test_option_like_base()    { fresh f3; plan "--output=$tmp/leak"; t [ "$rc" -eq 2 ]; t [ ! -e "$tmp/leak" ]; }
test_empty_diff_full()     { fresh f4; plan HEAD; full "no changes"; }
test_missing_map_full()    { fresh f5; rm "$repo/ops/test-map.tsv"; edit lib/a/one.sh; plan; full "ops/test-map.tsv"; }
test_untracked_test_not_in_map() { fresh f6; printf '#!/usr/bin/env bash\necho x\n' > "$repo/tests/new.test.sh"; edit docs/readme.md; plan; full "tests/new.test.sh"; }
test_old_test_without_row_is_full() { fresh f6b; printf '#!/usr/bin/env bash\necho x\n' > "$repo/tests/old.test.sh"; g add -A; g commit -qm old; g tag -f base >/dev/null
  edit lib/a/one.sh; plan; full "tests/old.test.sh"; }   # not in the diff, not in the map: it would never run, so everything runs
test_row_names_missing_test() { fresh f7; row tests/ghost.test.sh lib/ >> "$repo/ops/test-map.tsv"; g add -A; g commit -qm map; g tag -f base >/dev/null; edit lib/a/one.sh; plan; full "tests/ghost.test.sh"; }
test_malformed_row_one_field() { fresh f8; printf 'tests/a.test.sh\n' >> "$repo/ops/test-map.tsv"; g add -A; g commit -qm map; g tag -f base >/dev/null; edit lib/a/one.sh; plan; full "ops/test-map.tsv:"; }
test_malformed_row_three_fields() { fresh f9; printf 'tests/a.test.sh\tlib/\textra\n' >> "$repo/ops/test-map.tsv"; g add -A; g commit -qm map; g tag -f base >/dev/null; edit lib/a/one.sh; plan; full "ops/test-map.tsv:"; }
test_row_not_a_test_file() { fresh f10; row scripts/x.sh lib/ >> "$repo/ops/test-map.tsv"; g add -A; g commit -qm map; g tag -f base >/dev/null; edit lib/a/one.sh; plan; full "ops/test-map.tsv:"; }
test_inert_row_may_not_cover_tests() { fresh f11; row - 'tests/*' >> "$repo/ops/test-map.tsv"; g add -A; g commit -qm map; g tag -f base >/dev/null; edit lib/a/one.sh; plan; full "tests/"; }
test_test_without_own_row() { fresh f12
  { printf '# map\n'; row tests/a.test.sh lib/a/; row tests/b.test.sh tests/b.test.sh; row tests/all.test.sh tests/all.test.sh; } > "$repo/ops/test-map.tsv"
  g add -A; g commit -qm map; g tag -f base >/dev/null; edit lib/a/one.sh; plan; full "tests/a.test.sh"; }
test_comments_and_blank_lines_ignored() { fresh f13; { printf '\n# a comment\n\n'; cat "$repo/ops/test-map.tsv"; printf '\n\n# end\n'; } > "$tmp/m"; mv "$tmp/m" "$repo/ops/test-map.tsv"
  g add -A; g commit -qm map; g tag -f base >/dev/null; edit lib/a/one.sh; plan; runs a all; }
test_unsafe_path_full() { fresh f14; local p="lib/a/we"$'\n'"ird.sh"; printf x > "$repo/$p"; g add -A; g commit -qm weird; plan; full "unsafe path"; }

# ---- what counts as changed
test_uncommitted_edit()    { fresh c1; echo more >> "$repo/lib/a/one.sh"; plan; runs a all; }
test_staged_edit()         { fresh c2; echo more >> "$repo/lib/b/two.sh"; g add -A; plan; runs b all; }
test_untracked_file()      { fresh c3; echo new > "$repo/lib/a/fresh.sh"; plan; runs a all; }
test_ignored_file_not_counted() { fresh c4; echo '*.log' > "$repo/.gitignore"; g add -A; g commit -qm ign; g tag -f base >/dev/null; echo x > "$repo/lib/a/x.log"; edit lib/b/two.sh; plan; runs b all; }
test_deletion_counts()     { fresh c5; g rm -q lib/a/one.sh; g commit -qm rm; plan; runs a all; }
test_rename_counts_both_paths() { fresh c6; g mv lib/a/one.sh lib/b/one.sh; g commit -qm mv; plan; runs a b all; }
test_three_dot_ignores_base_only_changes() { fresh c7
  g checkout -q -b feature; edit lib/a/one.sh
  g checkout -q main; edit lib/b/two.sh      # main moved on: not part of the feature
  g checkout -q feature; plan main; runs a all; }
test_base_can_be_a_range_tip() { fresh c8; edit lib/a/one.sh; edit lib/b/two.sh; plan HEAD~1; runs b all; }

# ---- --check-map
check_map() { out="$(cd "$repo" && bash scripts/affected-tests.sh --check-map 2>&1)"; rc=$?; }
test_check_map_clean()     { fresh m1; check_map; t [ "$rc" -eq 0 ]; t [ -z "$out" ]; }
test_check_map_missing_test_message() { fresh m2
  printf '#!/usr/bin/env bash\necho x\n' > "$repo/tests/new.test.sh"; check_map
  t [ "$rc" -eq 1 ]; t has "$out" "tests/new.test.sh"; t has "$out" "ops/test-map.tsv"
  t has "$out" "<test file><TAB><path or glob it covers>"; t has "$out" "tests/new.test.sh<TAB>tests/new.test.sh"; }
test_check_map_names_every_missing_test() { fresh m3
  for n in x y z; do printf '#!/usr/bin/env bash\necho x\n' > "$repo/tests/$n.test.sh"; done; check_map
  t has "$out" "tests/x.test.sh"; t has "$out" "tests/y.test.sh"; t has "$out" "tests/z.test.sh"; }
test_check_map_ghost_row() { fresh m4; row tests/ghost.test.sh lib/ >> "$repo/ops/test-map.tsv"; check_map; t [ "$rc" -eq 1 ]; t has "$out" "tests/ghost.test.sh"; t has "$out" "does not exist"; }
test_check_map_missing_file() { fresh m5; rm "$repo/ops/test-map.tsv"; check_map; t [ "$rc" -eq 1 ]; t has "$out" "ops/test-map.tsv"; }
test_check_map_bad_glob()  { fresh m6; row tests/a.test.sh '../x' >> "$repo/ops/test-map.tsv"; row tests/a.test.sh '/abs' >> "$repo/ops/test-map.tsv"; check_map; t [ "$rc" -eq 1 ]; t has "$out" "../x"; t has "$out" "/abs"; }

# ---- check.sh --changed: the real check.sh and runner in a temp repo whose lint scripts are stubs
fresh_check() { # fresh_check <name> [selector file]: a repo check.sh can run in; the stub tests log their names to $LOG
  repo="$tmp/$1"; rm -rf "$repo"; mkdir -p "$repo/scripts" "$repo/ops" "$repo/tests" "$repo/lib/a" "$repo/lib/b" "$repo/skills/sentinel" \
    "$repo/projects/_templates/starter/src/agents" "$repo/projects/_sandbox/strands-pilot"
  cp "$here/scripts/check.sh" "$here/scripts/run-script-tests.sh" "$repo/scripts/" 2>/dev/null
  if [ -n "${2:-}" ]; then cp "$2" "$repo/scripts/affected-tests.sh"; else cp "$sel" "$repo/scripts/affected-tests.sh" 2>/dev/null; fi
  local s; for s in lint-skills lessons-format lint-frontmatter alias-refs factory-config codemap; do printf '#!/usr/bin/env bash\nexit 0\n' > "$repo/scripts/$s.sh"; done
  printf 'kill-switch.sh check\n' > "$repo/skills/sentinel/team.md"
  printf 'l1\nl2\nsame\n' > "$repo/projects/_templates/starter/src/agents/create-agent.ts"; cp "$repo/projects/_templates/starter/src/agents/create-agent.ts" "$repo/projects/_sandbox/strands-pilot/"
  { printf '# fixture map\n'; default_map; } > "$repo/ops/test-map.tsv"
  local n; for n in a b all; do printf '#!/usr/bin/env bash\necho "ran %s" >> "$LOG"\necho "%s: 1 passed, 0 failed"\n' "$n" "$n" > "$repo/tests/$n.test.sh"; done
  printf '#!/usr/bin/env bash\n: 1\n' > "$repo/lib/a/one.sh"; printf '#!/usr/bin/env bash\n: 1\n' > "$repo/lib/b/two.sh"; echo 1 > "$repo/shared.txt"; echo 1 > "$repo/other.txt"
  git -C "$repo" init -q -b main && g add -A && g commit -qm base && g tag base
  export LOG="$tmp/$1.log"; : > "$LOG"
}
chk() { out="$(cd "$repo" && CHECK_SLOT_HELD=1 CHECK_JOBS=2 bash scripts/check.sh "$@" 2>&1)"; rc=$?; ran="$(sort "$LOG" | tr '\n' ' ')"; }
test_check_full_is_unchanged() { fresh_check k1; chk; t [ "$rc" -eq 0 ]; t [ "$ran" = "ran a ran all ran b " ]; t has "$out" "All checks passed"; }
test_check_changed_runs_selected() { fresh_check k2; edit lib/a/one.sh; chk --changed base; t [ "$rc" -eq 0 ]; t [ "$ran" = "ran a ran all " ]; t has "$out" "All checks passed"; t has "$out" "2 of 3"; }
test_check_changed_runs_lints_too() { fresh_check k3; edit lib/a/one.sh; printf '#!/usr/bin/env bash\necho lint-ran >> "$LOG"\nexit 0\n' > "$repo/scripts/lessons-format.sh"; chk --changed base; t has "$(cat "$LOG")" "lint-ran"; }
test_check_changed_unmapped_runs_all() { fresh_check k4; edit other.txt; chk --changed base; t [ "$rc" -eq 0 ]; t [ "$ran" = "ran a ran all ran b " ]; t has "$out" "every test"; t has "$out" "other.txt"; }
test_check_changed_check_sh_runs_all() { fresh_check k5; edit scripts/check.sh; chk --changed base; t [ "$ran" = "ran a ran all ran b " ]; t has "$out" "scripts/check.sh"; }
test_check_changed_bad_base_runs_all() { fresh_check k6; edit lib/a/one.sh; chk --changed nope; t [ "$ran" = "ran a ran all ran b " ]; t has "$out" "every test"; }
test_check_changed_failing_test_fails() { fresh_check k7; printf '#!/usr/bin/env bash\necho "a: 0 passed, 1 failed"\nexit 1\n' > "$repo/tests/a.test.sh"; g add -A; g commit -qm red; g tag -f base >/dev/null
  edit lib/a/one.sh; chk --changed base; t [ "$rc" -eq 1 ]; t has "$out" "FAILED"; t has "$out" "failed: tests/a.test.sh"; }
test_check_changed_unselected_failing_test_not_run() { fresh_check k8; printf '#!/usr/bin/env bash\necho "b: 0 passed, 1 failed"\nexit 1\n' > "$repo/tests/b.test.sh"; g add -A; g commit -qm red; g tag -f base >/dev/null
  edit lib/a/one.sh; chk --changed base; t [ "$rc" -eq 0 ]; }
test_check_changed_selector_missing_runs_all() { fresh_check k9; rm "$repo/scripts/affected-tests.sh"; g add -A; g commit -qm rm; g tag -f base >/dev/null; edit lib/a/one.sh; chk --changed base; t [ "$ran" = "ran a ran all ran b " ]; t has "$out" "every test"; }
test_check_changed_selector_crash_runs_all() { printf '#!/usr/bin/env bash\necho "mode=some count=1 total=3"\necho tests/a.test.sh\nexit 1\n' > "$tmp/crash.sh"
  fresh_check k10 "$tmp/crash.sh"; edit lib/a/one.sh; chk --changed base; t [ "$ran" = "ran a ran all ran b " ]; }
test_check_changed_selector_garbage_runs_all() { printf '#!/usr/bin/env bash\necho "hello"\n' > "$tmp/garbage.sh"
  fresh_check k11 "$tmp/garbage.sh"; edit lib/a/one.sh; chk --changed base; t [ "$ran" = "ran a ran all ran b " ]; }
test_check_changed_selector_truncated_runs_all() { printf '#!/usr/bin/env bash\necho "mode=some count=2 total=3"\necho tests/a.test.sh\n' > "$tmp/trunc.sh"
  fresh_check k12 "$tmp/trunc.sh"; edit lib/a/one.sh; chk --changed base; t [ "$ran" = "ran a ran all ran b " ]; }
test_check_changed_selector_unknown_test_runs_all() { printf '#!/usr/bin/env bash\necho "mode=some count=1 total=3"\necho tests/ghost.test.sh\n' > "$tmp/ghost.sh"
  fresh_check k13 "$tmp/ghost.sh"; edit lib/a/one.sh; chk --changed base; t [ "$ran" = "ran a ran all ran b " ]; }
test_check_changed_selector_path_escape_runs_all() { printf '#!/usr/bin/env bash\necho "mode=some count=1 total=3"\necho ../x.test.sh\n' > "$tmp/esc.sh"
  fresh_check k14 "$tmp/esc.sh"; printf '#!/usr/bin/env bash\necho "ran escape" >> "$LOG"\n' > "$tmp/x.test.sh"; edit lib/a/one.sh; chk --changed base; t [ "$ran" = "ran a ran all ran b " ]; }
test_check_changed_none_selected() { fresh_check k15
  { printf '# map\n'; row tests/a.test.sh tests/a.test.sh; row tests/b.test.sh tests/b.test.sh; row tests/all.test.sh tests/all.test.sh; row - docs/; } > "$repo/ops/test-map.tsv"
  g add -A; g commit -qm map; g tag -f base >/dev/null; edit docs/readme.md; chk --changed base; t [ "$rc" -eq 0 ]; t [ -z "$ran" ]; t has "$out" "0 of 3"; t has "$out" "All checks passed"; }
test_check_changed_needs_a_base() { fresh_check k16; chk --changed; t [ "$rc" -eq 2 ]; t has "$out" "usage"; }
test_check_changed_base_not_an_option() { fresh_check k17; chk --changed --help; t [ "$rc" -eq 2 ]; }
test_check_unknown_argument() { fresh_check k18; chk --nope; t [ "$rc" -eq 2 ]; t has "$out" "unknown argument: --nope"; t [ -z "$ran" ]; }
test_check_changed_via_slot_wrapper() { # the slot wrapper re-runs check.sh with the same arguments
  fresh_check k19; cp "$here/scripts/with-check-slot.sh" "$repo/scripts/"; g add -A; g commit -qm slot; g tag -f base >/dev/null; edit lib/a/one.sh
  out="$(cd "$repo" && env -u CI -u CHECK_SLOT_HELD CHECK_SLOT_DIR="$tmp/slots" CHECK_SLOTS=1 CHECK_JOBS=2 bash scripts/check.sh --changed base 2>&1)"; rc=$?
  t [ "$rc" -eq 0 ]; t [ "$(sort "$LOG" | tr '\n' ' ')" = "ran a ran all " ]; }

# ---- ci-check.sh: the CI entry point. A stub check.sh records its arguments, a stub risk-check answers from $STUB_RISK.
ci_repo() { # ci_repo <name> <base risk-check body>: base commit, origin/main at it
  repo="$tmp/$1"; rm -rf "$repo"; mkdir -p "$repo/scripts" "$repo/skills/dispatch/scripts" "$repo/ops"
  cp "$here/scripts/ci-check.sh" "$repo/scripts/" 2>/dev/null
  printf '#!/usr/bin/env bash\necho "check.sh $*" >> "$LOG"\n' > "$repo/scripts/check.sh"
  printf '%s\n' '#!/usr/bin/env bash' "$2" > "$repo/skills/dispatch/scripts/risk-check.sh"
  echo '*' > "$repo/ops/risky-paths.txt"
  git -C "$repo" init -q -b main && g add -A && g commit -qm base && g update-ref refs/remotes/origin/main HEAD
  g checkout -q -b pr; echo change > "$repo/change.txt"; g add -A; g commit -qm pr
  export LOG="$tmp/$1.log"; : > "$LOG"
}
LOW='echo "args: $*" >> "$LOG"; echo "root: $FACTORY_ROOT" >> "$LOG"; echo RISK=low; echo "REASON=no risky paths, 1 lines"; exit 0'
RISKY='echo RISK=risky; echo "REASON=scripts/check.sh matches scripts/check.sh"; exit 1'
ERR='echo RISK=risky; echo "REASON=error: gh pr view failed"; exit 2'
ci() { out="$(cd "$repo" && env "$@" bash scripts/ci-check.sh 2>&1)"; rc=$?; calls="$(grep '^check.sh' "$LOG" | tr '\n' ';')"; }
PR='EVENT=pull_request BASE_REF=main REPO=o/r PR_NUMBER=7'
test_ci_low_risk_pr_runs_changed() { ci_repo ci1 "$LOW"; ci $PR; t [ "$rc" -eq 0 ]; t [ "$calls" = "check.sh --changed origin/main;" ]; t has "$(cat "$LOG")" "args: o/r 7"; }
test_ci_risky_pr_runs_full() { ci_repo ci2 "$RISKY"; ci $PR; t [ "$calls" = "check.sh ;" ]; t has "$out" "scripts/check.sh matches"; }
test_ci_risk_error_runs_full() { ci_repo ci3 "$ERR"; ci $PR; t [ "$calls" = "check.sh ;" ]; t has "$out" "error"; }
test_ci_risk_check_crash_runs_full() { ci_repo ci4 'exit 99'; ci $PR; t [ "$calls" = "check.sh ;" ]; }
test_ci_risk_check_odd_output_runs_full() { ci_repo ci5 'echo RISK=low; exit 3'; ci $PR; t [ "$calls" = "check.sh ;" ]; }
test_ci_push_runs_full() { ci_repo ci6 "$LOW"; ci EVENT=push BASE_REF= REPO=o/r PR_NUMBER=; t [ "$calls" = "check.sh ;" ]; t has "$out" "not a pull request"; }
test_ci_no_event_runs_full() { ci_repo ci7 "$LOW"; ci REPO=o/r; t [ "$calls" = "check.sh ;" ]; }
test_ci_base_not_fetched_runs_full() { ci_repo ci8 "$LOW"; g update-ref -d refs/remotes/origin/main; ci $PR; t [ "$calls" = "check.sh ;" ]; t has "$out" "origin/main"; }
test_ci_bad_inputs_run_full() { ci_repo ci9 "$LOW"
  ci EVENT=pull_request BASE_REF=main REPO=o/r PR_NUMBER=7a; t [ "$calls" = "check.sh ;" ]
  : > "$LOG"; ci EVENT=pull_request 'BASE_REF=main;x' REPO=o/r PR_NUMBER=7; t [ "$calls" = "check.sh ;" ]
  : > "$LOG"; ci EVENT=pull_request BASE_REF=main 'REPO=o/r;x' PR_NUMBER=7; t [ "$calls" = "check.sh ;" ]
  : > "$LOG"; ci EVENT=pull_request BASE_REF=-x REPO=o/r PR_NUMBER=7; t [ "$calls" = "check.sh ;" ]; }
test_ci_judge_comes_from_the_base() { # a PR that rewrites risk-check to say "low" must not judge itself
  ci_repo ci10 "$RISKY"; printf '%s\n' '#!/usr/bin/env bash' "$LOW" > "$repo/skills/dispatch/scripts/risk-check.sh"; g add -A; g commit -qm weaken
  ci $PR; t [ "$calls" = "check.sh ;" ]; }
test_ci_judge_list_comes_from_the_base() { ci_repo ci11 "$LOW"; ci $PR; t has "$(cat "$LOG")" "ci-check."; t lacks "$(cat "$LOG")" "root: $repo"; }
test_ci_judge_missing_in_base_runs_full() { ci_repo ci12 "$LOW"; g checkout -q main; g rm -q skills/dispatch/scripts/risk-check.sh; g commit -qm rm; g update-ref refs/remotes/origin/main HEAD; g checkout -q pr
  ci $PR; t [ "$calls" = "check.sh ;" ]; }
leftovers() { find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'ci-check.*' 2>/dev/null | wc -l | tr -d ' '; }
# The checks never inherit the job's token or event: tests that stub gh or test ci-check.sh itself would read them.
test_ci_checks_get_no_workflow_env() {
  local e; for e in "$LOW" "$RISKY"; do ci_repo ci15 "$e"
    printf '#!/usr/bin/env bash\necho "check.sh $*" >> "$LOG"\necho "env:${GH_TOKEN:-}:${EVENT:-}:${BASE_REF:-}:${REPO:-}:${PR_NUMBER:-}" >> "$LOG"\n' > "$repo/scripts/check.sh"
    g add -A; g commit -qm stub; ci GH_TOKEN=job-token $PR; t grep -qx 'env:::::' "$LOG"; done
}
test_ci_cleans_up_its_temp_dir() { ci_repo ci13 "$LOW"; local before after; before="$(leftovers)"; ci $PR; ci_repo ci14 "$RISKY"; ci $PR; after="$(leftovers)"; t [ "$before" = "$after" ]; }

# ---- the workflow file
ci_yml="$here/.github/workflows/ci.yml"
test_workflow_keeps_the_required_job_name() { t grep -qE '^  check:$' "$ci_yml"; t grep -q 'pull_request:' "$ci_yml"; t grep -qE 'branches: \[main\]' "$ci_yml"; }
test_workflow_runs_the_entry_point() { t grep -q 'bash scripts/ci-check.sh' "$ci_yml"; }
test_workflow_fetches_history() { t grep -qE '^[[:space:]]+fetch-depth: 0([[:space:]]|$)' "$ci_yml"; }
test_workflow_read_only() {
  t grep -qE '^  contents: read([[:space:]]|$)' "$ci_yml"; t grep -qE '^  pull-requests: read([[:space:]]|$)' "$ci_yml"
  t lacks "$(cat "$ci_yml")" ": write"
}
test_workflow_actions_pinned() { local l bad=0; while IFS= read -r l; do [[ "$l" =~ uses:\ [^@]+@[0-9a-f]{40}([[:space:]]|$) ]] || bad=1; done < <(grep -E '^[[:space:]]+(- )?uses:' "$ci_yml"); t [ "$bad" -eq 0 ]; }
test_workflow_no_expressions_in_scripts() { # expressions only in env: (script injection); same rule as the attest workflow
  t bash -c '! grep -n "run:" "$1" | grep -q "\${{"' _ "$ci_yml"; }
test_workflow_passes_context_by_env() {
  t grep -qF 'EVENT: ${{ github.event_name }}' "$ci_yml"; t grep -qF 'BASE_REF: ${{ github.base_ref }}' "$ci_yml"
  t grep -qF 'PR_NUMBER: ${{ github.event.pull_request.number }}' "$ci_yml"; t grep -qF 'GH_TOKEN: ${{ github.token }}' "$ci_yml"
  t grep -qF 'REPO: ${{ github.repository }}' "$ci_yml"
}

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "affected-tests: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
