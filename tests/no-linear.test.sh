#!/usr/bin/env bash
# Phase 6, step 7 (the removal): Linear is not part of the Factory any more. It can come back as one adapter plus
# its contract test (playbook/patterns/queue-interface.md), so nothing else may name it. Two sweeps over tracked files:
#   code:  skills/, agents/, scripts/ and ops/ never name the Linear connector id, the Linear token minter or the
#          Linear API host. No exceptions.
#   prose: the word "Linear" appears only in the files that tell the history (the allowlist below); every other file
#          outside tests/ says GitHub. tests/ keeps pinned fixtures of old records and is not swept.
# The sweeps run on a git repo given as an argument, so the tests below can prove they fire on a planted mention.
# Usage: bash tests/no-linear.test.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: ${FUNCNAME[1]:-}: $*"; fail=$((fail+1)); fi; }
no() { ! "$@"; }

# Each pattern has one letter in a bracket, so a sweep for the stale words does not match this file either.
CODE_RE='mcp__8f1e[b]f74|linear-[t]oken|api[.]linear[.]app|linear_app_[u]ser_id|linear_[p]roject'
PROSE_RE='[L]inear'
# The files that may still say Linear in prose: where the history and the way back are written.
allowed() {
  case "$1" in
    README.md|playbook/patterns/queue-interface.md|playbook/lessons.md|playbook/build-plan.md|playbook/decisions/*) return 0 ;;
  esac
  return 1
}

# code_hits <repo>: file:line of every forbidden name in a tracked file under skills/ agents/ scripts/ ops/
code_hits() {
  local f
  while IFS= read -r -d '' f; do
    [ -f "$1/$f" ] || continue
    grep -nIE "$CODE_RE" "$1/$f" | sed "s|^|$f:|" || true
  done < <(git -C "$1" ls-files -z -- skills agents scripts ops)
}
# prose_hits <repo>: file:line of the word Linear in any tracked file outside tests/ and projects/, except the allowlist
prose_hits() {
  local f
  while IFS= read -r -d '' f; do
    allowed "$f" && continue
    [ -f "$1/$f" ] || continue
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
  )
  for text in "${plants[@]}"; do
    path="${text%%|*}"; n=$((n+1)); mkrepo "c$n"; plant "$tmp/c$n" "$path" "${text#*|}"
    t [ "$(code_hits "$tmp/c$n" | cut -d: -f1,2)" = "$path:1" ]
  done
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
  for f in README.md playbook/patterns/queue-interface.md playbook/lessons.md playbook/build-plan.md playbook/decisions/2026-12-10-x.md; do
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
  for f in README.md playbook/patterns/queue-interface.md playbook/lessons.md playbook/build-plan.md playbook/decisions/a.md; do t allowed "$f"; done
  for f in playbook/system-design.md playbook/patterns/modes.md skills/dispatch/SKILL.md ops/projects.tsv CLAUDE.md toolbox/registry.md playbook/decisions.md; do t no allowed "$f"; done
}
# The way back is written down: the queue interface names the tag that holds the last Linear code.
test_queue_interface_names_the_way_back() {
  t grep -qF 'linear-adapter-last' "$here/playbook/patterns/queue-interface.md"
}

for f in $(declare -F | awk '/ test_/{print $3}'); do "$f"; done
echo "no-linear: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
