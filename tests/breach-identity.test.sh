#!/usr/bin/env bash
# Tests for OPS-167: Breacher commits as the agent App. breach-prepare.sh sets the bot identity in the worktree's
# own config only; breach-push.sh refuses new commits authored or committed by anyone else.
# Throwaway git repos, a stub agent-token.sh and a git wrapper that maps the GitHub URL to a local bare repo.
set -euo pipefail
unset BASH_ENV ENV; export -n PS4 2>/dev/null || true   # the ship scripts refuse these (OPS-100)
unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL GIT_AUTHOR_DATE GIT_COMMITTER_DATE
here="$(cd "$(dirname "$0")/.." && pwd)"
prep="$here/skills/breach/scripts/breach-prepare.sh"
push="$here/skills/breach/scripts/breach-push.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
t() { if "$@"; then pass=$((pass+1)); else echo "  FAIL: $*"; fail=$((fail+1)); fi; }
code_of() { set +e; "$@" >/dev/null 2>&1; local c=$?; set -e; echo "$c"; }

BOT_NAME='saltylvn-build-factory[bot]'
BOT_EMAIL='366234702+saltylvn-build-factory[bot]@users.noreply.github.com'
CMD_EMAIL='commander@example.test'

# ---- the shipped config: one pair of constants naming OPS-167, and the cutoff mirrored in the docs
cfgv() { { grep -E "^$1=" "$here/ops/dispatch.env" || true; } | tail -1 | cut -d= -f2-; }
t [ "$(cfgv AGENT_GIT_NAME)" = "$BOT_NAME" ]
t [ "$(cfgv AGENT_GIT_EMAIL)" = "$BOT_EMAIL" ]
since_real="$(cfgv AGENT_AUTHOR_SINCE)"
t grep -qE '^20[0-9]{2}-[0-9]{2}-[0-9]{2}$' <<<"$since_real"
t bash -c 'grep -B6 "^AGENT_GIT_NAME=" "$1" | grep -q "OPS-167"' _ "$here/ops/dispatch.env"
t grep -qF "AGENT_AUTHOR_SINCE=$since_real" "$here/skills/breach/SKILL.md"
t grep -qF "AGENT_AUTHOR_SINCE=$since_real" "$here/playbook/patterns/accountability.md"
t grep -q 'co-author line from the session' "$here/skills/breach/SKILL.md"   # the Co-Authored-By rule is unchanged
t grep -qx 'skills/breach/scripts/\*' "$here/ops/risky-paths.txt"            # the new helper is a guarded rail

# ---- fixture: a factory root (a git checkout, as ops/dispatch.env is read at HEAD) and a demo project
root="$tmp/root"; export FACTORY_ROOT="$root"
export GIT_CONFIG_GLOBAL="$tmp/global.gitconfig" GIT_CONFIG_NOSYSTEM=1
printf '[user]\n\tname = Commander\n\temail = %s\n[commit]\n\tgpgsign = true\n[gpg]\n\tprogram = false\n' "$CMD_EMAIL" > "$GIT_CONFIG_GLOBAL"
global_before="$(cat "$GIT_CONFIG_GLOBAL")"
mkdir -p "$root/ops" "$root/skills/kill-switch/scripts" "$root/skills/dispatch/scripts" "$root/skills/breach/scripts" "$root/projects" "$tmp/bin"
cp "$here/skills/kill-switch/scripts/kill-switch.sh" "$root/skills/kill-switch/scripts/"
cp "$here/skills/dispatch/scripts/settings-head.sh" "$root/skills/dispatch/scripts/"
cp "$here/skills/breach/scripts/agent-identity.sh" "$root/skills/breach/scripts/"
printf '#!/usr/bin/env bash\necho tok-AGENT-0123456789\n' > "$root/skills/breach/scripts/agent-token.sh"
printf '# header\nDemo\to/demo\tprojects/demo\t-\tready\t-\n' > "$root/ops/projects.tsv"
envfile() { printf '# OPS-167 test config\nAGENT_GIT_NAME=%s\nAGENT_GIT_EMAIL=%s\nAGENT_AUTHOR_SINCE=%s\n' "$1" "$2" "$3" > "$root/ops/dispatch.env"; }
rgit() { git -C "$root" -c commit.gpgsign=false "$@"; }
envfile "$BOT_NAME" "$BOT_EMAIL" 2020-01-02
rgit init -q -b main; rgit add ops/dispatch.env; rgit commit -qm env
real_git="$(command -v git)"
cat > "$tmp/bin/git" <<EOF
#!/usr/bin/env bash
for a in "\$@"; do if [ "\$a" = push ] || [ "\$a" = fetch ]; then
  exec "$real_git" -c "url.$tmp/remote.git.insteadOf=https://github.com/o/demo.git" "\$@"; fi; done
exec "$real_git" "\$@"
EOF
chmod +x "$tmp/bin/git" "$root/skills/breach/scripts/agent-token.sh"; export PATH="$tmp/bin:$PATH"
demo="$root/projects/demo"
git init -q --bare -b main "$tmp/remote.git"
git clone -q "$tmp/remote.git" "$demo" 2>/dev/null
git -C "$demo" config user.email "$CMD_EMAIL"                                 # the Commander's repo-local identity
( cd "$demo" && echo hi > README.md && git add . && git -c commit.gpgsign=false commit -qm init && git push -q origin main )
git -C "$demo" remote set-url origin https://github.com/o/demo.git             # as in the registry; the wrapper maps it

# ---- prepare: bot identity in the worktree's own config; signing off there; nothing else changes
out="$(bash "$prep" demo saltylvn/ops-1-a)"
wt="$(sed -n 's/^WORKTREE=//p' <<<"$out")"
t [ -d "$wt" ]
t [ "$(git -C "$wt" config --worktree --get user.name)" = "$BOT_NAME" ]
t [ "$(git -C "$wt" config --worktree --get user.email)" = "$BOT_EMAIL" ]
t [ "$(git -C "$wt" config --worktree --get commit.gpgsign)" = "false" ]
t [ "$(git -C "$wt" config user.email)" = "$BOT_EMAIL" ]                      # effective in the worktree
t [ "$(git -C "$wt" config --bool commit.gpgsign)" = "false" ]               # beats the Commander's global signing
t [ "$(git -C "$demo" config user.email)" = "$CMD_EMAIL" ]                    # main checkout unchanged
t [ "$(git -C "$demo" config --bool commit.gpgsign)" = "true" ]
t bash -c '! grep -qF "[bot]" "$1/.git/config"' _ "$demo"                     # nothing written to the shared config
t [ "$(cat "$GIT_CONFIG_GLOBAL")" = "$global_before" ]                        # never --global
git -C "$demo" worktree add -q -b human/side "$tmp/side" origin/main           # a non-Breacher worktree
t [ "$(git -C "$tmp/side" config user.email)" = "$CMD_EMAIL" ]
t [ "$(git -C "$tmp/side" config --bool commit.gpgsign)" = "true" ]
( cd "$wt" && echo a > a.txt && git add a.txt && git commit -qm a )             # commits unsigned, as the bot
t [ "$(git -C "$wt" log -1 --format='%an|%ae|%cn|%ce')" = "$BOT_NAME|$BOT_EMAIL|$BOT_NAME|$BOT_EMAIL" ]
t [ "$(git -C "$wt" log -1 --format='%G?')" = "N" ]

# ---- prepare: re-entering an existing worktree sets the identity again; plain prepare still refuses
git -C "$wt" config --worktree --unset user.email; git -C "$wt" config --worktree --unset user.name
t [ "$(code_of bash "$prep" demo saltylvn/ops-1-a)" -eq 5 ]                   # no --reenter: branch exists
out="$(bash "$prep" demo saltylvn/ops-1-a --reenter)"
t grep -qx "WORKTREE=$wt" <<<"$out"
t [ "$(git -C "$wt" config --worktree --get user.email)" = "$BOT_EMAIL" ]
t [ "$(git -C "$wt" config --worktree --get user.name)" = "$BOT_NAME" ]
t [ "$(code_of bash "$prep" demo saltylvn/ops-9-none --reenter)" -eq 5 ]      # nothing to re-enter
t [ ! -e "$root/_worktrees/demo/saltylvn__ops-9-none" ]
t [ "$(code_of bash "$prep" demo human/side --reenter)" -eq 5 ]               # not a Breacher worktree path
t [ "$(git -C "$tmp/side" config user.email)" = "$CMD_EMAIL" ]
t [ "$(code_of bash "$prep" demo saltylvn/ops-1-a --bogus)" -eq 2 ]

# ---- prepare: config missing, bad or uncommitted -> exit 6 before any worktree is made
envfile "$BOT_NAME" "$BOT_EMAIL" 2020-01-02; printf 'AGENT_GIT_EMAIL=%s\n' "$CMD_EMAIL" >> "$root/ops/dispatch.env"
t [ "$(code_of bash "$prep" demo saltylvn/ops-2-b)" -eq 6 ]                   # dirty on disk (HEAD is the truth)
t [ ! -e "$root/_worktrees/demo/saltylvn__ops-2-b" ]
for bad in "x|$BOT_EMAIL|2020-01-02" "$BOT_NAME|$CMD_EMAIL|2020-01-02" "$BOT_NAME|$BOT_EMAIL|soon" "$BOT_NAME|$BOT_EMAIL|"; do
  IFS='|' read -r n e s <<<"$bad"; envfile "$n" "$e" "$s"; rgit commit -qam bad
  t [ "$(code_of bash "$prep" demo saltylvn/ops-2-b)" -eq 6 ]
done
t [ ! -e "$root/_worktrees/demo/saltylvn__ops-2-b" ]
envfile "$BOT_NAME" "$BOT_EMAIL" 2020-01-02; rgit commit -qam good

# ---- push: bot commits push; a new commit authored or committed by anyone else is refused
remote_ref() { git -C "$tmp/remote.git" rev-parse -q --verify "refs/heads/$1" || echo none; }
t [ "$(code_of bash "$push" "$wt" o/demo)" -eq 0 ]
t [ "$(remote_ref saltylvn/ops-1-a)" = "$(git -C "$wt" rev-parse HEAD)" ]
refused() { # <expected code> : nothing reaches the remote
  local before; before="$(remote_ref saltylvn/ops-1-a)"
  t [ "$(code_of bash "$push" "$wt" o/demo)" -eq "$1" ]; t [ "$(remote_ref saltylvn/ops-1-a)" = "$before" ]
}
commit_as() { # <author email> <committer email> <date or ""> <file>
  ( cd "$wt" && echo "$4" > "$4" && git add "$4" && GIT_AUTHOR_EMAIL="$1" GIT_COMMITTER_EMAIL="$2" \
    env ${3:+GIT_AUTHOR_DATE=$3 GIT_COMMITTER_DATE=$3} git commit -qm "$4" )
}
commit_as "$CMD_EMAIL" "$CMD_EMAIL" "" human1                                   # new commit as the Commander
refused 11
t grep -q 'not made by the agent app' <<<"$(bash "$push" "$wt" o/demo 2>&1 || true)"
t grep -qF "$CMD_EMAIL" <<<"$(bash "$push" "$wt" o/demo 2>&1 || true)"
git -C "$wt" reset -q --soft HEAD~1; git -C "$wt" commit -qm human1-as-bot          # (test only: redo it as the bot)
commit_as "$BOT_EMAIL" "$CMD_EMAIL" "" committer1                               # bot author, Commander committer
refused 11
git -C "$wt" reset -q --soft HEAD~1; git -C "$wt" commit -qm committer1-as-bot
t [ "$(code_of bash "$push" "$wt" o/demo)" -eq 0 ]

# ---- push: in-flight branch (OPS-167): an old Commander commit before AGENT_AUTHOR_SINCE plus a new bot commit pushes
out="$(bash "$prep" demo saltylvn/ops-3-c)"; wt="$(sed -n 's/^WORKTREE=//p' <<<"$out")"
commit_as "$CMD_EMAIL" "$CMD_EMAIL" "2020-01-01T12:00:00Z" old1
commit_as "$BOT_EMAIL" "$BOT_EMAIL" "" new1
t [ "$(code_of bash "$push" "$wt" o/demo)" -eq 0 ]
t [ "$(remote_ref saltylvn/ops-3-c)" = "$(git -C "$wt" rev-parse HEAD)" ]
commit_as "$CMD_EMAIL" "$CMD_EMAIL" "2020-01-02T00:00:01Z" cutoffday           # on the cutoff day: checked
before="$(remote_ref saltylvn/ops-3-c)"
t [ "$(code_of bash "$push" "$wt" o/demo)" -eq 11 ]; t [ "$(remote_ref saltylvn/ops-3-c)" = "$before" ]
git -C "$wt" reset -q --hard HEAD~1

# ---- push: a GitHub update-branch merge (committer GitHub) is allowed; a non-merge "GitHub" commit is not
side="$tmp/clone"; git clone -q "$tmp/remote.git" "$side" 2>/dev/null
( cd "$side" && echo m > m.txt && git add m.txt && git -c commit.gpgsign=false commit -qm upstream && git push -q origin main )
git -C "$wt" fetch -q "$tmp/remote.git" main:refs/remotes/origin/main
( cd "$wt" && GIT_AUTHOR_EMAIL="$CMD_EMAIL" GIT_COMMITTER_NAME=GitHub GIT_COMMITTER_EMAIL=noreply@github.com \
  git merge -q --no-ff --no-edit origin/main )
t [ "$(code_of bash "$push" "$wt" o/demo)" -eq 0 ]
commit_as "$BOT_EMAIL" noreply@github.com "" fakegh
before="$(remote_ref saltylvn/ops-3-c)"
t [ "$(code_of bash "$push" "$wt" o/demo)" -eq 11 ]; t [ "$(remote_ref saltylvn/ops-3-c)" = "$before" ]
git -C "$wt" reset -q --hard HEAD~1

# ---- push: fails closed when it cannot read the commits or the config
commit_as "$BOT_EMAIL" "$BOT_EMAIL" "" fc1
before="$(remote_ref saltylvn/ops-3-c)"
git -C "$demo" update-ref -d refs/remotes/origin/main                             # no base to compare against
t [ "$(code_of bash "$push" "$wt" o/demo)" -eq 11 ]
git -C "$demo" fetch -q "$tmp/remote.git" main:refs/remotes/origin/main
echo 'AGENT_AUTHOR_SINCE=2099-01-01' >> "$root/ops/dispatch.env"                 # uncommitted edit
t [ "$(code_of bash "$push" "$wt" o/demo)" -eq 11 ]
rgit checkout -q -- ops/dispatch.env
mv "$root/skills/breach/scripts/agent-identity.sh" "$tmp/aid.sh"
t [ "$(code_of bash "$push" "$wt" o/demo)" -eq 11 ]
mv "$tmp/aid.sh" "$root/skills/breach/scripts/agent-identity.sh"
t [ "$(remote_ref saltylvn/ops-3-c)" = "$before" ]
t [ "$(code_of bash "$push" "$wt" o/demo)" -eq 0 ]

echo "breach-identity: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
