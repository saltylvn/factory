#!/usr/bin/env bash
# Tests for skills/breach/scripts/{breach-prepare,breach-push}.sh using throwaway git repos.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
prep="$here/skills/breach/scripts/breach-prepare.sh"
push="$here/skills/breach/scripts/breach-push.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export FACTORY_ROOT="$tmp" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.test GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.test
mkdir -p "$tmp/ops" "$tmp/skills/kill-switch/scripts" "$tmp/projects"
cp "$here/skills/kill-switch/scripts/kill-switch.sh" "$tmp/skills/kill-switch/scripts/"
ks="$tmp/skills/kill-switch/scripts/kill-switch.sh"
git init -q --bare -b main "$tmp/remote.git"
git clone -q "$tmp/remote.git" "$tmp/projects/demo" 2>/dev/null
( cd "$tmp/projects/demo" && echo hi > README.md && git add . && git commit -qm init && git push -q origin main )
printf '# header\nDemo\to/demo\tprojects/demo\tbash check.sh\tdraft\t-\nGhost\to/ghost\tprojects/ghost\t-\tready\t-\nWar Room\to/war-room\tprojects/demo\t-\tready\tnpx playwright test --project=smoke\n' > "$tmp/ops/projects.tsv"

pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
code_of() { set +e; "$@" >/dev/null 2>&1; local c=$?; set -e; echo "$c"; }

# prepare: happy path, case-insensitive project, prints machine-readable facts
out="$(bash "$prep" demo saltylvn/sal-1-thing)"
wt="$(sed -n 's/^WORKTREE=//p' <<<"$out")"
t [ -d "$wt" ]
t [ "$(git -C "$wt" branch --show-current)" = "saltylvn/sal-1-thing" ]
t grep -q '^CHECK=bash check.sh$' <<<"$out"
t grep -q '^PR_MODE=draft$' <<<"$out"
t grep -q '^DEFAULT_BRANCH=main$' <<<"$out"
t grep -q "^WORKTREE=$tmp/_worktrees/demo/saltylvn__sal-1-thing$" <<<"$out"
t grep -q '^UI_CHECK=-$' <<<"$out"                                  # no UI check for this project
# prepare: a project name with a space (as Linear names it) resolves, case-insensitively
out2="$(bash "$prep" "war room" saltylvn/sal-2-space)"
t grep -q '^GITHUB=o/war-room$' <<<"$out2"
t grep -q '^UI_CHECK=npx playwright test --project=smoke$' <<<"$out2"   # UI check command, spaces intact
t grep -q '^PR_MODE=ready$' <<<"$out2"                             # 6th column does not leak into PR_MODE
# prepare: refusals
t [ "$(code_of bash "$prep" demo saltylvn/sal-1-thing)" -eq 5 ]   # branch already exists
t [ "$(code_of bash "$prep" nope b1)" -eq 2 ]                      # unknown project
t [ "$(code_of bash "$prep" ghost b2)" -eq 4 ]                     # not a checkout
t [ "$(code_of bash "$prep" demo main)" -eq 2 ]                    # protected branch name
t [ "$(code_of bash "$prep" demo 'bad name;rm')" -eq 2 ]           # unsafe branch name
bash "$ks" on "test" >/dev/null
t [ "$(code_of bash "$prep" demo b3)" -eq 3 ]                      # kill switch on
bash "$ks" off >/dev/null
touch "$tmp/.stand-down"
t [ "$(code_of bash "$prep" demo b3)" -eq 3 ]                      # legacy flag still stops
rm -f "$tmp/.stand-down"
# prepare: the real registry's check commands come through as CHECK (OPS-67).
# Fixture = the real rows for these projects, pointed at the demo checkout.
cp "$tmp/ops/projects.tsv" "$tmp/ops/projects.tsv.orig"
grep -v '^#' "$here/ops/projects.tsv" | awk -F'\t' 'BEGIN{OFS="\t"} tolower($1)~/^(war room|atlas|handoff)$/ {$3="projects/demo"; print}' > "$tmp/ops/projects.tsv"
expect_check() { local o; o="$(bash "$prep" "$1" "saltylvn/check-$2")"; grep -qx "CHECK=$3" <<<"$o"; }
t expect_check "War Room" war-room "npm run check"
t expect_check atlas atlas "npm run check"
t expect_check handoff handoff "make check"
mv "$tmp/ops/projects.tsv.orig" "$tmp/ops/projects.tsv"

# push: refuses dirty tree, pushes the branch, never main
echo change > "$wt/x.txt"
t [ "$(code_of bash "$push" "$wt")" -eq 7 ]
( cd "$wt" && git add x.txt && git commit -qm "x" )
t [ "$(code_of bash "$push" "$wt")" -eq 0 ]
t [ -n "$(git -C "$tmp/remote.git" rev-parse -q --verify refs/heads/saltylvn/sal-1-thing)" ]
t [ "$(code_of bash "$push" "$tmp/projects/demo")" -eq 6 ]         # on main
git -C "$tmp/projects/demo" checkout -q --detach
t [ "$(code_of bash "$push" "$tmp/projects/demo")" -eq 6 ]         # detached
bash "$ks" on "test" >/dev/null
t [ "$(code_of bash "$push" "$wt")" -eq 3 ]
bash "$ks" off >/dev/null
touch "$tmp/.stand-down"
t [ "$(code_of bash "$push" "$wt")" -eq 3 ]                        # legacy flag still stops
rm -f "$tmp/.stand-down"
mv "$ks" "$ks.gone"
t [ "$(code_of bash "$push" "$wt")" -eq 3 ]                        # missing switch fails closed
mv "$ks.gone" "$ks"
echo "breach: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
