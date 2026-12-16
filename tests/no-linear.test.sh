#!/usr/bin/env bash
# Phase 6, step 7 (the removal): Linear is not part of the Factory any more. It can come back as one adapter plus
# its contract test (playbook/patterns/queue-interface.md), so nothing else may name it. Two sweeps over tracked files:
#   code:  skills/, agents/, scripts/, ops/, .github/ and .claude/ never name a Linear connector (by id or by a server
#          name such as mcp__linear__...), the token minter, the API host, or a LINEAR_ variable, in any letter case. No exceptions.
#   prose: the word "Linear" appears only where the history is told: whole files that are history (queue-interface.md,
#          lessons.md, decisions/), the README line that points at the way back, and the build plan's decision, phase,
#          risk, lessons, appendix and changelog sections, and AGENTS.md's generated code map rows that quote a decision
#          record's title (scripts/codemap.sh copies the title of each record in playbook/decisions/, which is history). Everywhere else, and in every other file outside tests/, it says GitHub.
#          tests/ keeps pinned fixtures of old records and is not swept.
# The sweeps run on a git repo given as an argument, so the tests below can prove they fire on a planted mention.
# Usage: bash tests/no-linear.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
no() { ! "$@"; }

# Each pattern has one letter in a bracket, so a sweep for the stale words does not match this file either.
CODE_RE='mcp__8f1e[b]f74|mcp__[a-z_]*[l]inear|[l]inear[-_.][a-z]|api[.][l]inear'
PROSE_RE='[L]inear'
# Files that are history from top to bottom: they may say Linear anywhere.
allowed() {
  case "$1" in
    playbook/patterns/queue-interface.md|playbook/lessons.md|playbook/decisions/*) return 0 ;;
  esac
  return 1
}
# Files that say Linear only in some places. README.md: the one line that points at the way back (it links queue-interface.md).
# build-plan.md: only under a heading that tells history (the awk below sees the nearest "#" heading above each line).
BUILD_PLAN_HISTORY='^### D1[23][.]|^## (7|9|10|12)[.] |^## Appendix A|^## Changelog'
# AGENTS.md: only the code map's decision rows ("- `YYYY-MM-DD-<slug>`: <title>"), which codemap.sh copies from decisions/.
mixed() { case "$1" in README.md|AGENTS.md|playbook/build-plan.md) return 0 ;; esac; return 1; }
# mixed_hits <repo> <file>: file:line of the word Linear where this file may not say it
mixed_hits() {
  case "$2" in
    README.md) grep -nIw "$PROSE_RE" "$1/$2" | grep -v 'queue-interface[.]md' | sed "s|^|$2:|" || true ;;
    AGENTS.md) grep -nIw "$PROSE_RE" "$1/$2" | grep -vE '^[0-9]+:- `[0-9]{4}-[0-9]{2}-[0-9]{2}-[a-z0-9-]+`: ' | sed "s|^|$2:|" || true ;;
    playbook/build-plan.md)
      awk -v hist="$BUILD_PLAN_HISTORY" '/^#+ / { sec = $0 } (sec !~ hist) && /(^|[^A-Za-z0-9_])Linear([^A-Za-z0-9_]|$)/ { print FNR ":" $0 }' "$1/$2" | sed "s|^|$2:|" || true ;;
  esac
}

# The one place that must keep the old names: the decision-record validator accepts the old evidence URL and system word, so the
# hash chain of the records written while Linear was the tracker still verifies. Only those lines, only in that file.
code_exempt() {
  case "$1" in
    skills/dispatch/scripts/decision.sh) grep -qE 'linear[.]app/saltylvn|Old tracker' <<<"$2" ;;
    # the test map names this very test (its file name has the word in it): those two rows, exactly
    ops/test-map.tsv) grep -qE '^[0-9]+:tests/no-linear[.]test[.]sh	(tests/no-linear[.]test[.]sh|[*])$' <<<"$2" ;;
    *) return 1 ;;
  esac
}
# code_hits <repo>: file:line of every forbidden name in a tracked file under skills/ agents/ scripts/ ops/ .github/ .claude/
code_hits() {
  local f
  while IFS= read -r -d '' f; do
    [ -f "$1/$f" ] || continue
    while IFS= read -r line; do
      code_exempt "$f" "$line" || printf '%s:%s\n' "$f" "$line"
    done < <(grep -nIiE "$CODE_RE" "$1/$f" || true)
  done < <(git -C "$1" ls-files -z -- skills agents scripts ops .github .claude)
}
# prose_hits <repo>: file:line of the word Linear in any tracked file outside tests/ and projects/, except the allowlist
prose_hits() {
  local f
  while IFS= read -r -d '' f; do
    allowed "$f" && continue
    [ -f "$1/$f" ] || continue
    if mixed "$f"; then mixed_hits "$1" "$f"; continue; fi
    grep -nIw "$PROSE_RE" "$1/$f" | sed "s|^|$f:|" || true
  done < <(git -C "$1" ls-files -z -- . ':!tests' ':!projects')
}

# The real repo is clean.
test_repo_names_no_linear_in_code() {
  local v; v="$(code_hits "$here")"
  if [ -z "$v" ]; then t true; else echo "$v" | sed 's/^/    /'; t false; fi
}
test_repo_says_github_not_linear_in_prose() {
  local v; v="$(prose_hits "$here")"
  if [ -z "$v" ]; then t true; else echo "$v" | sed 's/^/    /'; t false; fi
}

# The sweeps fire: a planted mention in each place is found, and an allowlisted file is not.
mkrepo() { # <name>: a clean fixture repo
  local r="$tmp/$1"; mkdir -p "$r/skills/x" "$r/agents" "$r/scripts" "$r/ops" "$r/playbook/decisions" "$r/playbook/patterns" "$r/tests"
  printf 'Read the queue with queue-github.sh.\n' > "$r/skills/x/SKILL.md"
  printf 'tools: Bash, Read\n' > "$r/agents/a.md"
  printf 'echo ok\n' > "$r/scripts/s.sh"
  printf 'MODE=guarded\n' > "$r/ops/o.env"
  printf 'README\n' > "$r/README.md"
  git -C "$r" init -q
}
plant() { # <repo> <relative path> <text>
  mkdir -p "$(dirname "$1/$2")"; printf '%s\n' "$3" > "$1/$2"; git -C "$1" add -A
}
test_fixture_clean_repo_passes() {
  mkrepo clean; git -C "$tmp/clean" add -A
  t [ -z "$(code_hits "$tmp/clean")" ]; t [ -z "$(prose_hits "$tmp/clean")" ]
}
test_code_sweep_fires() {
  # The planted names are assembled here from halves, so this file does not spell them out either.
  local n=0 path text
  local -a plants=(
    "agents/a.md|tools: Bash, mcp__8f1e""bf74-6986-4ce7-9cf3-55e8686081db__get_issue"
    "scripts/s.sh|bash linear-""token.sh sentinel"
    "skills/x/SKILL.md|curl https://api.linear.""app/graphql"
    "ops/o.env|linear_app_""user_id=1"
    "ops/projects.tsv|# linear_""project	github_repo"
    "ops/o.env|LINEAR_""API_KEY=x"
    "agents/a.md|tools: mcp__lin""ear__list_issues"
    "agents/a.md|tools: mcp__claude_ai_Lin""ear__get_issue"
    "scripts/s.sh|export LIN""EAR_SETTINGS_KEY=y"
    ".github/workflows/w.yml|key: \${{ secrets.LIN""EAR_API_KEY }}"
    ".claude/settings.json|{\"mcp__lin""ear__save_issue\": true}"
  )
  for text in "${plants[@]}"; do
    path="${text%%|*}"; n=$((n+1)); mkrepo "c$n"; plant "$tmp/c$n" "$path" "${text#*|}"
    t [ "$(code_hits "$tmp/c$n" | cut -d: -f1,2)" = "$path:1" ]
  done
}
test_code_sweep_exempts_only_the_decision_validator_lines() {
  mkrepo d1; plant "$tmp/d1" skills/dispatch/scripts/decision.sh 'or startswith("https://linear.app/saltylvn/"))'
  t [ -z "$(code_hits "$tmp/d1")" ]
  mkrepo d2; plant "$tmp/d2" skills/dispatch/scripts/decision.sh 'curl https://api.linear.app/graphql'   # same file, another line
  t [ "$(code_hits "$tmp/d2" | cut -d: -f1,2)" = "skills/dispatch/scripts/decision.sh:1" ]
  mkrepo d3; plant "$tmp/d3" skills/dispatch/scripts/other.sh 'or startswith("https://linear.app/saltylvn/"))'   # same line, another file
  t [ "$(code_hits "$tmp/d3" | cut -d: -f1,2)" = "skills/dispatch/scripts/other.sh:1" ]
}
test_code_sweep_exempts_only_the_two_map_rows_for_this_test() {
  mkrepo m1; plant "$tmp/m1" ops/test-map.tsv "$(printf 'tests/no-linear.test.sh\ttests/no-linear.test.sh\ntests/no-linear.test.sh\t*')"
  t [ -z "$(code_hits "$tmp/m1")" ]
  mkrepo m2; plant "$tmp/m2" ops/test-map.tsv "$(printf 'tests/identities.test.sh\tscripts/linear-token.sh')"   # a row for a script that is gone
  t [ "$(code_hits "$tmp/m2" | cut -d: -f1,2)" = "ops/test-map.tsv:1" ]
  mkrepo m3; plant "$tmp/m3" ops/test-map.tsv "$(printf 'tests/no-linear.test.sh\tscripts/linear-token.sh')"   # same test, another path
  t [ "$(code_hits "$tmp/m3" | cut -d: -f1,2)" = "ops/test-map.tsv:1" ]
}
test_code_sweep_ignores_files_that_are_not_tracked() {
  mkrepo untracked; printf 'linear-%s\n' token > "$tmp/untracked/scripts/new.sh"   # never `git add`ed
  t [ -z "$(code_hits "$tmp/untracked")" ]
}
test_prose_sweep_fires() {
  mkrepo p1; plant "$tmp/p1" playbook/patterns/accountability.md 'The ticket lives in Linear.'
  t [ "$(prose_hits "$tmp/p1")" = "playbook/patterns/accountability.md:1:The ticket lives in Linear." ]
  mkrepo p2; plant "$tmp/p2" skills/x/SKILL.md "Linear's old comment rules."
  t [ "$(prose_hits "$tmp/p2" | cut -d: -f1,2)" = "skills/x/SKILL.md:1" ]
  mkrepo p3; plant "$tmp/p3" ops/o.env '# The Linear issue every run is mirrored to.'
  t [ "$(prose_hits "$tmp/p3" | cut -d: -f1,2)" = "ops/o.env:1" ]
}
test_prose_sweep_allows_the_history_files() {
  local f n=0
  for f in playbook/patterns/queue-interface.md playbook/lessons.md playbook/decisions/2026-12-10-x.md; do
    n=$((n+1)); mkrepo "a$n"; plant "$tmp/a$n" "$f" 'Linear was the tracker until 2026-12-10.'
    t [ -z "$(prose_hits "$tmp/a$n")" ]
  done
}
test_prose_sweep_skips_tests_and_projects() {
  mkrepo tp; plant "$tmp/tp" tests/fixtures/old.json '{"url":"Linear"}'; plant "$tmp/tp" projects/x/notes.md 'Linear'
  t [ -z "$(prose_hits "$tmp/tp")" ]
}
test_other_words_are_not_the_tracker() {
  mkrepo lw; plant "$tmp/lw" skills/x/SKILL.md 'Read the files in linear order; a nonlinear flow.'
  t [ -z "$(prose_hits "$tmp/lw")" ]
}
test_allowlist_is_exactly_the_history_files() {
  local f
  for f in playbook/patterns/queue-interface.md playbook/lessons.md playbook/decisions/a.md; do t allowed "$f"; done
  for f in README.md playbook/build-plan.md playbook/system-design.md playbook/patterns/modes.md skills/dispatch/SKILL.md ops/projects.tsv CLAUDE.md toolbox/registry.md playbook/decisions.md; do t no allowed "$f"; done
}
# README.md and the build plan are mixed: history lines are fine, a line that says Linear is the tracker today is not.
test_readme_may_say_linear_only_where_it_points_at_the_way_back() {
  mkrepo r1; plant "$tmp/r1" README.md 'Work is tracked in Linear today.'
  t [ "$(prose_hits "$tmp/r1" | cut -d: -f1,2)" = "README.md:1" ]
  mkrepo r2; plant "$tmp/r2" README.md 'Linear was the old queue; the way back is in [queue-interface.md](playbook/patterns/queue-interface.md).'
  t [ -z "$(prose_hits "$tmp/r2")" ]
}
test_build_plan_may_say_linear_only_in_its_history_sections() {
  local h n=0 body
  body='Linear today: the queue lives there.'
  # a present-tense claim in the body, the architecture picture, a non-history decision and the status line is found
  for h in '## 1. The 30-second version' '## 4. Architecture (one picture)' '### D3. Maker-checker across models' '## 6. Where it stands' '## 11. How I will know it works'; do
    n=$((n+1)); mkrepo "b$n"; plant "$tmp/b$n" playbook/build-plan.md "$(printf '%s\n%s' "$h" "$body")"
    t [ "$(prose_hits "$tmp/b$n" | cut -d: -f1,2)" = "playbook/build-plan.md:2" ]
  done
  mkrepo bs; plant "$tmp/bs" playbook/build-plan.md "$(printf 'Status: %s' 'Linear is the tracker.')"
  t [ "$(prose_hits "$tmp/bs" | cut -d: -f1,2)" = "playbook/build-plan.md:1" ]
  # the same sentence under the headings that tell history is allowed
  for h in '### D12. GitHub is the single system of record; Linear is dropped' '### D13. Free tiers only' '## 7. The plan, phase by phase' '## 9. Risk register' '## 10. Decisions' '## 12. Coach notes' '## Appendix A. Phase 6' '## Changelog'; do
    n=$((n+1)); mkrepo "b$n"; plant "$tmp/b$n" playbook/build-plan.md "$(printf '%s\n%s' "$h" "$body")"
    t [ -z "$(prose_hits "$tmp/b$n" | grep -v ':1:')" ]
  done
  # a history heading ends at the next heading: D14 follows D13 and may not say it
  mkrepo be; plant "$tmp/be" playbook/build-plan.md "$(printf '### D13. Free tiers only\n%s\n### D14. Capacity\n%s' "$body" "$body")"
  t [ "$(prose_hits "$tmp/be" | cut -d: -f1,2)" = "playbook/build-plan.md:4" ]
}
# AGENTS.md: a code map decision row (copied from a record's title by codemap.sh) may say it; any other line may not.
test_agents_md_code_map_decision_rows() {
  mkrepo am; plant "$tmp/am" AGENTS.md "$(printf '%s\n%s' '- `2026-12-10-github-system-of-record`: GitHub is the system of record; Linear is removed' 'The queue lives in Linear.')"
  t [ "$(prose_hits "$tmp/am" | cut -d: -f1,2)" = "AGENTS.md:2" ]
}
# The way back is written down: the queue interface names the tag that holds the last Linear code.
test_queue_interface_names_the_way_back() {
  t grep -qF 'linear-adapter-last' "$here/playbook/patterns/queue-interface.md"
}

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "no-linear: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
