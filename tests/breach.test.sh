#!/usr/bin/env bash
# Tests for skills/breach/scripts/{breach-prepare,breach-push,breach-pr,agent-token}.sh using throwaway
# git repos and stub curl/openssl/gh/agent-token (no network).
set -euo pipefail
unset BASH_ENV ENV; export -n PS4 2>/dev/null || true   # deterministic: the ship scripts refuse these (OPS-100)
export FACTORY_TESTING=1   # the token scripts honour FACTORY_* overrides only under this flag (OPS-241)
here="$(cd "$(dirname "$0")/.." && pwd)"
prep="$here/skills/breach/scripts/breach-prepare.sh"
push="$here/skills/breach/scripts/breach-push.sh"
prs="$here/skills/breach/scripts/breach-pr.sh"
mint="$here/skills/breach/scripts/agent-token.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
# Commits are made as the agent App (OPS-167; its own tests are in breach-identity.test.sh).
BOT_EMAIL='1+bot[bot]@users.noreply.github.com'
export FACTORY_ROOT="$tmp" GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL="$BOT_EMAIL" GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL="$BOT_EMAIL"
mkdir -p "$tmp/ops" "$tmp/skills/kill-switch/scripts" "$tmp/skills/dispatch/scripts" "$tmp/skills/breach/scripts" "$tmp/projects"
# kill-switch.sh on/off also post a mirror comment through the queue writer (phase 7); here that must not reach GitHub, so a no-op stands in
printf '#!/usr/bin/env bash\nexit 0\n' > "$tmp/no-mirror.sh"; export QUEUE_WRITER="$tmp/no-mirror.sh"
cp "$here/skills/kill-switch/scripts/kill-switch.sh" "$tmp/skills/kill-switch/scripts/"
# Agent identity config, committed at the factory root's HEAD as breach scripts read it (agent-identity.sh)
cp "$here/skills/breach/scripts/agent-identity.sh" "$tmp/skills/breach/scripts/"
printf 'AGENT_GIT_NAME=bot[bot]\nAGENT_GIT_EMAIL=%s\nAGENT_AUTHOR_SINCE=2020-01-01\n' "$BOT_EMAIL" > "$tmp/ops/dispatch.env"
git init -q -b main "$tmp"; git -C "$tmp" add ops/dispatch.env; git -C "$tmp" commit -qm env
ks="$tmp/skills/kill-switch/scripts/kill-switch.sh"
TOKEN="tok-AGENT-0123456789"; export TOKEN
# Stub agent-token.sh: prints $TOKEN unless STUB_NO_TOKEN is set (then fails like a missing key).
mkdir -p "$tmp/skills/breach/scripts" "$tmp/bin"
cat > "$tmp/skills/breach/scripts/agent-token.sh" <<'EOF'
#!/usr/bin/env bash
[ -z "${STUB_NO_TOKEN:-}" ] || { echo "agent-token: private key missing or unreadable" >&2; exit 8; }
echo "$1" > "$FACTORY_ROOT/minted-for"; printf '%s\n' "$TOKEN"
EOF
# git wrapper: on push, records whether the askpass hands over the token and the credential helpers are cleared,
# then (test only, after breach-push.sh has checked the URL) maps https://github.com/o/demo.git to the local bare repo.
real_git="$(command -v git)"
cat > "$tmp/bin/git" <<EOF
#!/usr/bin/env bash
for a in "\$@"; do if [ "\$a" = push ]; then
  { echo "push askpass=\$([ "\$("\$GIT_ASKPASS" Password)" = "\$TOKEN" ] && echo ok || echo bad) helper=\$(case " \$* " in *" credential.helper= "*) echo cleared ;; *) echo inherited ;; esac)"; } >> "$tmp/git.log" 2>/dev/null || true
  exec "$real_git" -c "url.$tmp/remote.git.insteadOf=https://github.com/o/demo.git" "\$@"; fi; done
exec "$real_git" "\$@"
EOF
# gh stub: records args and whether GH_TOKEN is the agent token.
cat > "$tmp/bin/gh" <<'EOF'
#!/usr/bin/env bash
echo "gh $* token=$([ "${GH_TOKEN:-}" = "$TOKEN" ] && echo agent || echo other)" >> "$FACTORY_ROOT/gh.log"
echo "https://github.com/o/demo/pull/1"
EOF
chmod +x "$tmp/bin/"* "$tmp/skills/breach/scripts/agent-token.sh"; export PATH="$tmp/bin:$PATH"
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
# prepare: a queue ticket's branch (saltylvn/gh-<n>-<slug>, SKILL.md Step 3) is a valid name; the usage names the
# project label, not a tracker (the queue is GitHub, phase 6)
out_gh="$(bash "$prep" demo saltylvn/gh-12-add-the-thing)"
t [ "$(git -C "$(sed -n 's/^WORKTREE=//p' <<<"$out_gh")" branch --show-current)" = "saltylvn/gh-12-add-the-thing" ]
usage_msg="$(bash "$prep" 2>&1 || true)"
t grep -qF 'usage: breach-prepare.sh <project> <branch> [--reenter]' <<<"$usage_msg"
t bash -c '! grep -rniE "linear" "$@"' _ "$here"/skills/breach/scripts "$here"/skills/recon/scripts "$here"/skills/sentinel/scripts
# prepare: a project name with a space resolves, case-insensitively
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
# prepare: two runs in parallel on the same repo (OPS-61) both succeed with separate worktrees; the
# per-repo lock is released after each.
lock="$tmp/projects/demo/.git/factory-prepare.lock"
# On a failed parallel prepare, print its output to stderr (check.sh keeps only the summary line of stdout).
show_par() { while (( $# )); do [ "$2" -eq 0 ] || { echo "  $1 exited $2:"; sed 's/^/    /' "$tmp/$1.out"; } >&2; shift 2; done; }
bash "$prep" demo saltylvn/par-a > "$tmp/par-a.out" 2>&1 & pa=$!
bash "$prep" demo saltylvn/par-b > "$tmp/par-b.out" 2>&1 & pb=$!
ra=0; rb=0; wait "$pa" || ra=$?; wait "$pb" || rb=$?
t [ "$ra" -eq 0 ]; t [ "$rb" -eq 0 ]
show_par par-a "$ra" par-b "$rb"
wta="$(sed -n 's/^WORKTREE=//p' "$tmp/par-a.out")"; wtb="$(sed -n 's/^WORKTREE=//p' "$tmp/par-b.out")"
t [ -n "$wta" ]; t [ -n "$wtb" ]; t [ "$wta" != "$wtb" ]
t [ "$(git -C "$wta" branch --show-current)" = "saltylvn/par-a" ]
t [ "$(git -C "$wtb" branch --show-current)" = "saltylvn/par-b" ]
t [ ! -e "$lock" ]
# prepare: a lock held by a live process -> exit 6 after the timeout, nothing created, lock left alone
mkdir "$lock"; echo $$ > "$lock/pid"
t [ "$(BREACH_LOCK_TIMEOUT=1 code_of bash "$prep" demo saltylvn/par-c)" -eq 6 ]
t grep -q 'repo busy' <<<"$(BREACH_LOCK_TIMEOUT=1 bash "$prep" demo saltylvn/par-c 2>&1 || true)"
t [ -z "$(git -C "$tmp/projects/demo" rev-parse -q --verify refs/heads/saltylvn/par-c || true)" ]
t [ "$(cat "$lock/pid")" = "$$" ]
# ...a lock left by a dead process is stale: broken, and the prepare goes ahead
sh -c 'exit 0' & dead=$!; wait "$dead" || true
echo "$dead" > "$lock/pid"
t [ "$(BREACH_LOCK_TIMEOUT=1 code_of bash "$prep" demo saltylvn/par-d)" -eq 0 ]
t [ ! -e "$lock" ]
# ...a stale lock with two prepares waiting in parallel: only one breaks it (under the $lock.break guard),
# both succeed with separate worktrees, and no lock, guard or stale copy is left behind
mkdir "$lock"; echo "$dead" > "$lock/pid"
bash "$prep" demo saltylvn/par-f > "$tmp/par-f.out" 2>&1 & pf=$!
bash "$prep" demo saltylvn/par-g > "$tmp/par-g.out" 2>&1 & pg=$!
rf=0; rg=0; wait "$pf" || rf=$?; wait "$pg" || rg=$?
t [ "$rf" -eq 0 ]; t [ "$rg" -eq 0 ]
show_par par-f "$rf" par-g "$rg"
wtf="$(sed -n 's/^WORKTREE=//p' "$tmp/par-f.out")"; wtg="$(sed -n 's/^WORKTREE=//p' "$tmp/par-g.out")"
t [ -n "$wtf" ]; t [ -n "$wtg" ]; t [ "$wtf" != "$wtg" ]
t [ "$(git -C "$wtf" branch --show-current)" = "saltylvn/par-f" ]
t [ "$(git -C "$wtg" branch --show-current)" = "saltylvn/par-g" ]
t [ ! -e "$lock" ]; t [ ! -e "$lock.break" ]
t [ -z "$(ls -d "$lock".stale.* 2>/dev/null || true)" ]
# ...while another waiter holds the break guard, a stale lock is not broken a second time (exit 6, lock kept)
mkdir "$lock" "$lock.break"; echo "$dead" > "$lock/pid"
t [ "$(BREACH_LOCK_TIMEOUT=1 code_of bash "$prep" demo saltylvn/par-h)" -eq 6 ]
t [ "$(cat "$lock/pid")" = "$dead" ]
rm -rf "$lock" "$lock.break"
t [ "$(code_of env BREACH_LOCK_TIMEOUT=x bash "$prep" demo saltylvn/par-e)" -eq 2 ]   # bad timeout

# push: refuses dirty tree, pushes the branch, never main (origin is the HTTPS github.com URL, as in the registry)
git -C "$tmp/projects/demo" remote set-url origin https://github.com/o/demo.git
echo change > "$wt/x.txt"
t [ "$(code_of bash "$push" "$wt")" -eq 7 ]
( cd "$wt" && git add x.txt && git commit -qm "x" )
t [ "$(code_of bash "$push" "$wt" o/demo)" -eq 0 ]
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

# push: agent token absent -> exit 8, nothing pushed; present -> askpass hands over the token, helpers cleared
( cd "$wt" && echo y > y.txt && git add y.txt && git commit -qm "y" )
before="$(git -C "$tmp/remote.git" rev-parse refs/heads/saltylvn/sal-1-thing)"
: > "$tmp/git.log"
t [ "$(STUB_NO_TOKEN=1 code_of bash "$push" "$wt" o/demo)" -eq 8 ]
t grep -q 'agent token missing: refusing to push' <<<"$(STUB_NO_TOKEN=1 bash "$push" "$wt" o/demo 2>&1 || true)"
t [ ! -s "$tmp/git.log" ]                                           # no push attempted
t [ "$(git -C "$tmp/remote.git" rev-parse refs/heads/saltylvn/sal-1-thing)" = "$before" ]
out="$(bash "$push" "$wt" o/demo 2>&1)"
t grep -q '^push askpass=ok helper=cleared$' "$tmp/git.log"
t [ "$(cat "$tmp/minted-for")" = "o/demo" ]
t [ "$(git -C "$tmp/remote.git" rev-parse refs/heads/saltylvn/sal-1-thing)" = "$(git -C "$wt" rev-parse HEAD)" ]
t bash -c '! grep -q "$TOKEN" <<<"$1"' _ "$out"
t bash -c '! grep -rqs "$TOKEN" "$1/.git/config" "$(git -C "$2" rev-parse --git-common-dir)/config" "$(git -C "$2" rev-parse --git-dir)"' _ "$tmp/projects/demo" "$wt"
rm -f "$tmp/minted-for"
( cd "$wt" && echo z > z.txt && git add z.txt && git commit -qm "z" )
t [ "$(code_of bash "$push" "$wt")" -eq 0 ]                         # owner/repo derived from origin
t [ "$(cat "$tmp/minted-for")" = "o/demo" ]

# push: the effective push URL must be https://github.com/<the token's repo>; anything else -> exit 9, nothing uploaded
( cd "$wt" && echo w > w.txt && git add w.txt && git commit -qm "w" )
before="$(git -C "$tmp/remote.git" rev-parse refs/heads/saltylvn/sal-1-thing)"
refused() { # <expected code> <owner/repo or ""> : no token minted, no push attempted, remote ref unchanged
  : > "$tmp/git.log"; rm -f "$tmp/minted-for"
  t [ "$(code_of bash "$push" "$wt" ${2:+"$2"})" -eq "$1" ]
  t [ ! -s "$tmp/git.log" ]; t [ ! -e "$tmp/minted-for" ]
  t [ "$(git -C "$tmp/remote.git" rev-parse refs/heads/saltylvn/sal-1-thing)" = "$before" ]
}
git -C "$wt" remote set-url origin git@github.com:o/demo.git;          refused 9 o/demo   # SSH (Commander's key)
t grep -q 'refusing to push' <<<"$(bash "$push" "$wt" o/demo 2>&1 || true)"
refused 2 ""                                                            # SSH and no owner/repo given
git -C "$wt" remote set-url origin ssh://git@github.com/o/demo.git;    refused 9 o/demo
git -C "$wt" remote set-url origin https://github.com/o/other.git;     refused 9 o/demo   # another repo
refused 2 o/../demo                                                     # not a plain owner/repo
git -C "$wt" remote set-url origin https://example.test/o/demo.git;    refused 9 o/demo   # another host
git -C "$wt" remote set-url origin https://github.com/o/demo.git
git -C "$wt" remote set-url --push origin git@github.com:o/demo.git;   refused 9 o/demo   # pushurl
git -C "$wt" config --unset remote.origin.pushurl
git -C "$wt" config url.git@github.com:.pushInsteadOf https://github.com/; refused 9 o/demo   # pushInsteadOf rewrite
git -C "$wt" config --unset url.git@github.com:.pushInsteadOf
git -C "$wt" config url.ssh://git@github.com/.insteadOf https://github.com/; refused 9 o/demo # insteadOf rewrite
git -C "$wt" config --unset url.ssh://git@github.com/.insteadOf

# pr: token absent -> exit 8 and gh never runs; present -> gh pr create with GH_TOKEN = agent token
: > "$tmp/gh.log"
t [ "$(STUB_NO_TOKEN=1 code_of bash "$prs" o/demo --title x)" -eq 8 ]
t [ ! -s "$tmp/gh.log" ]
out="$(bash "$prs" o/demo --title "T (OPS-1)" --draft 2>&1)"
t grep -q '^gh pr create --repo o/demo --title T (OPS-1) --draft token=agent$' "$tmp/gh.log"
t bash -c '! grep -q "$TOKEN" <<<"$1"' _ "$out"
t [ "$(code_of bash "$prs" 'bad repo' --title x)" -eq 2 ]
bash "$ks" on "test" >/dev/null
t [ "$(code_of bash "$prs" o/demo --title x)" -eq 3 ]
bash "$ks" off >/dev/null
touch "$tmp/.stand-down"; t [ "$(code_of bash "$prs" o/demo --title x)" -eq 3 ]   # legacy flag still stops
rm -f "$tmp/.stand-down"

# Issue #123: the token is never an argument of a process the ship scripts start. `env VAR=token cmd` holds it in
# env's arguments, readable in the process list, until env becomes cmd. Recorders for env, gh and git sit first
# on PATH: each logs its arguments, and gh and `git push` also log the environment the scripts promise them
# (no other GitHub token, no SSH transport, no prompts) even when the caller sets the opposite.
mkdir -p "$tmp/rec"; real_env="$(command -v env)"
for tool in env gh git; do
  next="$tmp/bin/$tool"; [ "$tool" != env ] || next="$real_env"
  cat > "$tmp/rec/$tool" <<EOF
#!/usr/bin/env bash
{ printf '%s' "$tool"; [ \$# -eq 0 ] || printf ' %s' "\$@"; echo; } >> "$tmp/argv.log"
facts() { echo "GITHUB_TOKEN=\${GITHUB_TOKEN-unset} GH_ENTERPRISE_TOKEN=\${GH_ENTERPRISE_TOKEN-unset} GH_PROMPT_DISABLED=\${GH_PROMPT_DISABLED-unset} GIT_SSH_COMMAND=\${GIT_SSH_COMMAND-unset} GIT_SSH=\${GIT_SSH-unset} GIT_TERMINAL_PROMPT=\${GIT_TERMINAL_PROMPT-unset} GCM_INTERACTIVE=\${GCM_INTERACTIVE-unset}"; }
case "$tool \$* " in gh\ *|git\ *" push "*) facts > "$tmp/env.$tool" ;; esac
exec "$next" "\$@"
EOF
done; chmod +x "$tmp/rec/"*
hostile() { GITHUB_TOKEN=other GH_ENTERPRISE_TOKEN=other GIT_SSH_COMMAND=/usr/bin/false GIT_SSH=/usr/bin/false PATH="$tmp/rec:$PATH" "$@"; }
: > "$tmp/argv.log"; : > "$tmp/gh.log"
t [ "$(hostile code_of bash "$prs" o/demo --title argv)" -eq 0 ]
t grep -qx 'gh pr create --repo o/demo --title argv' "$tmp/argv.log"                     # the recorder is live
t grep -qx 'gh pr create --repo o/demo --title argv token=agent' "$tmp/gh.log"           # gh still gets the token, by environment
t bash -c '! grep -q "$TOKEN" "$1"' _ "$tmp/argv.log"                                    # ...and no process got it as an argument
t grep -q '^GITHUB_TOKEN=unset GH_ENTERPRISE_TOKEN=unset GH_PROMPT_DISABLED=1 ' "$tmp/env.gh"
( cd "$wt" && echo a > argv.txt && git add argv.txt && git commit -qm "argv" )
: > "$tmp/argv.log"; : > "$tmp/git.log"
t [ "$(hostile code_of bash "$push" "$wt" o/demo)" -eq 0 ]
t grep -qx 'push askpass=ok helper=cleared' "$tmp/git.log"                               # the askpass still hands the token over
t grep -qE '^git -C .* push -q -u origin saltylvn/sal-1-thing$' "$tmp/argv.log"          # the recorder is live
t bash -c '! grep -q "$TOKEN" "$1"' _ "$tmp/argv.log"
t grep -q ' GIT_SSH_COMMAND=unset GIT_SSH=unset GIT_TERMINAL_PROMPT=0 GCM_INTERACTIVE=never$' "$tmp/env.git"
t [ "$(git -C "$tmp/remote.git" rev-parse refs/heads/saltylvn/sal-1-thing)" = "$(git -C "$wt" rev-parse HEAD)" ]

# agent-token: stub openssl + curl, fake config dir; fails closed with exit 8
cfg="$tmp/cfg"; mkdir -p "$cfg" "$tmp/bin2"
printf 'FACTORY_APP_ID=6107122\nFACTORY_APP_INSTALLATION_ID=190240277\n' > "$cfg/app.env"
echo "fake key" > "$cfg/agent-app.pem"; chmod 600 "$cfg/app.env" "$cfg/agent-app.pem"   # key files must be 600 (OPS-176)
export FACTORY_GH_OWNER=o                                                                 # the test repos are o/demo and o/r
cat > "$tmp/bin2/openssl" <<'EOF'
#!/usr/bin/env bash
case "$1" in base64) base64 | tr -d '\n' ;; dgst) cat >/dev/null; [ -z "${STUB_SIGN_FAIL:-}" ] || exit 1; printf 'sig' ;; *) exit 1 ;; esac
EOF
cat > "$tmp/bin2/curl" <<'EOF'
#!/usr/bin/env bash
{ printf '%s\n' "$@"; cat; } > "$FACTORY_ROOT/curl.log"
[ -z "${STUB_API_FAIL:-}" ] || exit 22
[ -n "${STUB_NO_TOKEN_FIELD:-}" ] && echo '{"message":"x"}' || printf '{"token":"%s"}' "$TOKEN"
EOF
chmod +x "$tmp/bin2/"*
cp "$here/tests/fixtures/gh-trust.sh" "$tmp/bin2/gh"; chmod +x "$tmp/bin2/gh"   # OPS-236: trust lookups answer from the fixtures; other gh goes to bin/gh
# OPS-100: agent-token.sh only runs for breach-push.sh / breach-pr.sh in its own folder. The mint tests
# call a copy through a minimal breach-pr.sh beside it (an allowed caller), not directly.
mfx="$tmp/mintfx/skills/breach/scripts"; mkdir -p "$mfx" "$tmp/mintfx/scripts"; cp "$mint" "$mfx/"
cp "$here/scripts/app-token.sh" "$tmp/mintfx/scripts/"   # agent-token.sh is a thin wrapper around it (OPS-176)
cp "$here/scripts/trust-check.sh" "$tmp/mintfx/scripts/"; export GH_REMOTE_ROOT="$tmp/mintfx" GH_FALLBACK="$tmp/bin/gh"   # OPS-236
printf '#!/usr/bin/env bash\nt="$(bash "$(dirname "$0")/agent-token.sh" "$@")" || exit $?\nprintf "%%s\\n" "$t"\n' > "$mfx/breach-pr.sh"
mt() { FACTORY_CONFIG_DIR="$cfg" PATH="$tmp/bin2:$PATH" bash "$mfx/breach-pr.sh" "$@"; }
mcode() { set +e; mt "$@" >/dev/null 2>&1; local c=$?; set -e; echo "$c"; }
out="$(mt o/factory 2>"$tmp/mint.err")"
t [ "$out" = "$TOKEN" ]
t [ ! -s "$tmp/mint.err" ]
t grep -q '^https://api.github.com/app/installations/190240277/access_tokens$' "$tmp/curl.log"
t grep -qF '{"repositories":["factory"],"permissions":{"contents":"write","pull_requests":"write"}}' "$tmp/curl.log"
t grep -q '^Authorization: Bearer [A-Za-z0-9_-]*\.[A-Za-z0-9_-]*\.c2ln$' "$tmp/curl.log"   # JWT on stdin, not argv

# agent-token caller check (OPS-100): any other caller -> exit 10, nothing minted (curl never runs)
denied() { # <command...> : exit 10, no API call, no token on stdout
  rm -f "$tmp/curl.log"; local o c
  set +e; o="$(FACTORY_CONFIG_DIR="$cfg" PATH="$tmp/bin2:$PATH" "$@" 2>/dev/null)"; c=$?; set -e
  t [ "$c" -eq 10 ]; t [ ! -e "$tmp/curl.log" ]; t bash -c '! grep -q "$TOKEN" <<<"$1"' _ "$o"
}
denied bash "$mint" o/r                                                  # run directly
denied bash "$mfx/agent-token.sh" o/r                                    # the copy, run directly
denied bash -c "bash '$mfx/agent-token.sh' o/r"                          # via a shell one-liner
cp "$mfx/breach-pr.sh" "$mfx/sneaky.sh"; denied bash "$mfx/sneaky.sh" o/r      # sibling with another name
mkdir -p "$tmp/evil"; sed "s#\$(dirname \"\$0\")#$mfx#" "$mfx/breach-pr.sh" > "$tmp/evil/breach-pr.sh"
denied bash "$tmp/evil/breach-pr.sh" o/r                                 # lookalike name in another folder
cp "$mfx/breach-pr.sh" "$mfx/breach-push.sh"
t [ "$(cd "$mfx" && FACTORY_CONFIG_DIR="$cfg" PATH="$tmp/bin2:$PATH" bash breach-push.sh o/r)" = "$TOKEN" ]   # relative path resolves
chmod +x "$mfx/breach-push.sh"
t [ "$(FACTORY_CONFIG_DIR="$cfg" PATH="$tmp/bin2:$PATH" "$mfx/breach-push.sh" o/r)" = "$TOKEN" ]              # executed via shebang
# Sentinel round 1 bypasses (no recursion: nothing here re-reads BASH_ENV or calls itself)
denied bash -c "exec -a 'bash $mfx/breach-pr.sh' bash -c 'bash $mfx/agent-token.sh o/r; exit \$?'"   # argv0 spoof
denied bash -c "exec -a bash bash -c 'exec 255<$mfx/breach-pr.sh; bash $mfx/agent-token.sh o/r; exit \$?'"  # fd 255 spoof
denied bash -c "f() { :; }; export -f f; bash '$mfx/breach-pr.sh' o/r"                       # exported function

# The real breach-push.sh and breach-pr.sh still mint through the real agent-token.sh (OPS-100).
real="$tmp/real"; mkdir -p "$real/skills/breach/scripts" "$real/skills/kill-switch/scripts"
mkdir -p "$real/scripts"; cp "$here/scripts/app-token.sh" "$real/scripts/"
cp "$here/scripts/trust-check.sh" "$real/scripts/"   # OPS-236
cp "$push" "$prs" "$mint" "$real/skills/breach/scripts/"; cp "$here/skills/kill-switch/scripts/kill-switch.sh" "$real/skills/kill-switch/scripts/"
cp "$here/skills/breach/scripts/agent-identity.sh" "$real/skills/breach/scripts/"   # OPS-167 identity config, at HEAD
mkdir -p "$real/ops"
cp "$tmp/ops/dispatch.env" "$real/ops/"; git init -q -b main "$real"; git -C "$real" add ops/dispatch.env; git -C "$real" commit -qm env
rp() { FACTORY_ROOT="$real" FACTORY_CONFIG_DIR="$cfg" PATH="$tmp/bin2:$PATH" "$@"; }
: > "$real/gh.log"
out="$(rp bash "$real/skills/breach/scripts/breach-pr.sh" o/demo --title "Real (OPS-100)" 2>&1)"
t grep -q '^gh pr create --repo o/demo --title Real (OPS-100) token=agent$' "$real/gh.log"
t bash -c '! grep -q "$TOKEN" <<<"$1"' _ "$out"
: > "$real/gh.log"
( cd "$real/skills/breach/scripts" && rp bash breach-pr.sh o/demo --title rel >/dev/null 2>&1 )
t grep -q '^gh pr create --repo o/demo --title rel token=agent$' "$real/gh.log"         # relative invocation
# BASH_ENV runs caller code inside the real ship script: the token script refuses it (exit 10, no API call)
# even when that code unsets BASH_ENV first; the evil file unsets it before anything else, so no recursion.
printf 'unset BASH_ENV ENV\nbash "%s" o/demo > "%s/leak" 2>/dev/null; echo $? > "%s/leak.rc"\n' \
  "$real/skills/breach/scripts/agent-token.sh" "$tmp" "$tmp" > "$tmp/evil.sh"
rm -f "$tmp/curl.log" "$tmp/leak" "$tmp/leak.rc"; : > "$real/gh.log"
BASH_ENV="$tmp/evil.sh" rp bash "$real/skills/breach/scripts/breach-pr.sh" o/demo --title evil >/dev/null 2>&1 || true
t [ "$(cat "$tmp/leak.rc")" = 10 ]; t [ ! -s "$tmp/leak" ]; t [ ! -e "$tmp/curl.log" ]
# The ship scripts refuse to start with BASH_ENV or ENV set (harmless empty file; gh and git never run)
: > "$tmp/empty.sh"; : > "$tmp/git.log"; : > "$real/gh.log"
t [ "$(BASH_ENV="$tmp/empty.sh" rp code_of bash "$real/skills/breach/scripts/breach-pr.sh" o/demo --title x)" -eq 2 ]
t [ "$(ENV="$tmp/empty.sh" rp code_of bash "$real/skills/breach/scripts/breach-pr.sh" o/demo --title x)" -eq 2 ]
t [ "$(BASH_ENV="$tmp/empty.sh" rp code_of bash "$real/skills/breach/scripts/breach-push.sh" "$wt" o/demo)" -eq 2 ]
t [ "$(ENV="$tmp/empty.sh" rp code_of bash "$real/skills/breach/scripts/breach-push.sh" "$wt" o/demo)" -eq 2 ]
# ...and SHELLOPTS, BASHOPTS or PS4 from the environment (Sentinel round 2)
for sv in SHELLOPTS=xtrace BASHOPTS=extglob "PS4=+ "; do
  t [ "$(rp code_of env "$sv" bash "$real/skills/breach/scripts/breach-pr.sh" o/demo --title x)" -eq 2 ]
  t [ "$(rp code_of env "$sv" bash "$real/skills/breach/scripts/breach-push.sh" "$wt" o/demo)" -eq 2 ]
done
t [ ! -s "$real/gh.log" ]; t [ ! -s "$tmp/git.log" ]
# SHELLOPTS=xtrace + PS4='$(...)' runs caller code on the real ship script's first line, before it can refuse.
# The token script refuses it from the parent's start-up environment (exit 10, no API call). No recursion:
# bash turns xtrace off while it expands PS4, the payload's child runs without SHELLOPTS/PS4, and a
# once-file and a timeout cap it anyway.
pl="\$([ -e '$tmp/once' ] || { : > '$tmp/once'; env -u SHELLOPTS -u PS4 bash '$real/skills/breach/scripts/agent-token.sh' o/demo > '$tmp/leak' 2>/dev/null; echo \$? > '$tmp/leak.rc'; })+ "
rm -f "$tmp/once" "$tmp/curl.log" "$tmp/leak" "$tmp/leak.rc"; : > "$real/gh.log"
to=(); command -v timeout >/dev/null 2>&1 && to=(timeout 60)
rp "${to[@]}" env SHELLOPTS=xtrace PS4="$pl" bash "$real/skills/breach/scripts/breach-pr.sh" o/demo --title ps4 >/dev/null 2>&1 || true
t [ "$(cat "$tmp/leak.rc" 2>/dev/null)" = 10 ]; t [ ! -s "$tmp/leak" ]; t [ ! -e "$tmp/curl.log" ]; t [ ! -s "$real/gh.log" ]
# Loader injection runs a library inside the parent bash itself: refused from its start-up environment
denied env LD_PRELOAD=/nonexistent/x.so bash "$mfx/breach-pr.sh" o/r
denied env DYLD_LIBRARY_PATH=/nonexistent bash "$mfx/breach-pr.sh" o/r   # (a missing DYLD_INSERT_LIBRARIES aborts bash)
t [ ! -s "$real/gh.log" ]; t [ ! -s "$tmp/git.log" ]
( cd "$wt" && echo v > v.txt && git add v.txt && git commit -qm "v" )
: > "$tmp/git.log"
t [ "$(rp code_of bash "$real/skills/breach/scripts/breach-push.sh" "$wt" o/demo)" -eq 0 ]
t grep -q '^push askpass=ok helper=cleared$' "$tmp/git.log"
t [ "$(git -C "$tmp/remote.git" rev-parse refs/heads/saltylvn/sal-1-thing)" = "$(git -C "$wt" rev-parse HEAD)" ]
t [ "$(STUB_API_FAIL=1 mcode o/r)" -eq 8 ]
t [ "$(STUB_NO_TOKEN_FIELD=1 mcode o/r)" -eq 8 ]
t [ "$(STUB_SIGN_FAIL=1 mcode o/r)" -eq 8 ]
t [ "$(mcode 'no-slash')" -eq 2 ]
chmod 000 "$cfg/agent-app.pem"; [ -r "$cfg/agent-app.pem" ] || t [ "$(mcode o/r)" -eq 8 ]   # unreadable (skipped as root)
rm -f "$cfg/agent-app.pem"; t [ "$(mcode o/r)" -eq 8 ]                                    # missing
echo "fake key" > "$cfg/agent-app.pem"; printf 'FACTORY_APP_ID=\n' > "$cfg/app.env"; t [ "$(mcode o/r)" -eq 8 ]
echo "breach: $pass passed, $fail failed"; [ "$fail" -eq 0 ]
