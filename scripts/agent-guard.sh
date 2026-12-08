#!/usr/bin/env bash
# PreToolUse hook for headless Special Ops agents: blocks Bash commands a role must
# never run, while leaving Bash itself available. (A Bash(...) pattern in a subagent's
# disallowedTools removes the whole Bash tool, so the rules live here instead.)
# Usage (agent frontmatter): command: "bash $HOME/Builder/scripts/agent-guard.sh <role>"
# Input: hook JSON on stdin. Exit 0 = allow, 2 = block (reason on stderr).
# Matching is deliberately broad (fails closed): a false block costs a retry, a miss could push or merge.
#
# Write, Edit, NotebookEdit: breacher may only write paths that resolve (after `..` and
# symlinks) inside $HOME/Builder/_worktrees/. Unreadable or relative path = block.
# logs/: no role may write it through Bash (redirect, tee, truncate, rm, mv, cp); reading is fine.
# Any cp/mv/rm/tee/truncate that names a logs/ path is blocked, even as a source (fail closed).
# skills/dispatch/scripts/budget.sh is not affected: it only runs from /dispatch, which runs
# inline (no agent hook), so it keeps appending to logs/dispatch.log.
# Agent GitHub App key (OPS-51): no role may name ~/.config/factory/*.pem (or glob that folder,
# or name agent-app.pem) or agent-token (the script that reads the key and prints a live token) in a
# command, so no role can run or capture agent-token.sh directly. breach-push.sh / breach-pr.sh call it
# in a child process the hook never sees, so they still work. (Reading the script is still possible
# with the Read tool; the hook only checks Bash.) This is a text match (wildcards or quotes can dodge it),
# so agent-token.sh also refuses any caller but breach-push.sh / breach-pr.sh beside it (OPS-100).
# Only breacher may name breach-push.sh or breach-pr.sh (OPS-100). Breacher may not run raw `gh pr create` (breach-pr.sh only),
# `gh auth` (the Commander's login), or print a token: printenv, env, export/declare -p, any
# $GH_TOKEN / $GITHUB_TOKEN / $FACTORY_AGENT_TOKEN reference, or `security find-*-password`.
set -euo pipefail
role="${1:-}"
block() { echo "agent-guard: $role may not run this: $1" >&2; exit 2; }

input="$(cat)"
tool="$(jq -er '.tool_name' <<<"$input" 2>/dev/null)" || block "unreadable hook input"
case "$role" in breacher|sentinel|sentinel-team|recon|overwatch|planner) ;; *) block "unknown role" ;; esac

# resolve <path> -> prints the physical path, or fails if it cannot be resolved safely.
# Existing part: the kernel resolves `..` and symlinks (cd -P). A not-yet-existing tail may
# not contain `.` or `..`. A symlink as the last component is followed (up to 40 hops).
resolve() {
  local p="$1" dir tail="" base hops=0 link
  [[ "$p" == /* ]] || return 1
  while [ -L "$p" ]; do
    hops=$((hops+1)); [ "$hops" -le 40 ] || return 1
    link="$(readlink "$p")" || return 1
    [[ "$link" == /* ]] || link="$(dirname "$p")/$link"
    p="$link"
  done
  dir="$p"
  while [ ! -d "$dir" ]; do
    base="$(basename "$dir")"
    case "$base" in .|..) return 1 ;; esac
    tail="/$base$tail"; dir="$(dirname "$dir")"
  done
  dir="$(cd -P -- "$dir" 2>/dev/null && pwd -P)" || return 1
  printf '%s%s\n' "${dir%/}" "$tail"
}

case "$tool" in
  Write|Edit|NotebookEdit)
    [ "$role" = "breacher" ] || exit 0
    key=file_path; [ "$tool" = "NotebookEdit" ] && key=notebook_path
    path="$(jq -er --arg k "$key" '.tool_input[$k] | select(type == "string" and length > 0)' <<<"$input" 2>/dev/null)" \
      || block "$tool with unreadable path"
    root="$(resolve "$HOME/Builder/_worktrees")" && [ -d "$root" ] || block "$tool: no worktrees folder"
    real="$(resolve "$path")" || block "$tool outside its worktree: $(head -c 120 <<<"$path")"
    [[ "$real" == "$root"/?* ]] || block "$tool outside its worktree: $(head -c 120 <<<"$path")"
    exit 0 ;;
  Bash) ;;
  *) exit 0 ;;
esac
cmd="$(jq -er '.tool_input.command' <<<"$input" 2>/dev/null)" || block "unreadable command"

S='[[:space:]]'; B='(^|[^[:alnum:]_./-])'   # B: start of a word (not part of a path or name)
git_sub() { echo "${B}git(${S}[^;&|]*)?${S}($1)(${S}|$)"; }
gh_sub()  { echo "${B}gh(${S}[^;&|]*)?${S}($1)(${S}|$)"; }
word()    { echo "${B}($1)(${S}|$)"; }
# A logs/ path component, and a redirect target that is one (>, >>, >|, 2>, quoted or not).
LOGS_END="(/|[[:space:]\"';&|]|\$)"; LOGS="(^|[[:space:]\"'=/])logs${LOGS_END}"
# Breacher's ship scripts (breach-push.sh, breach-pr.sh; not breach-prepare.sh): every other role is blocked (OPS-100).
BREACH_SHIP='breach-(push|pr)([^e]|$)'
# Spoofs of the token script's caller check (OPS-100): a fake argv0 (exec -a, also split as exec -l -a) and
# start-up variables that run or trace caller code inside a real ship script (BASH_ENV, ENV, SHELLOPTS,
# BASHOPTS, PS4, BASH_XTRACEFD) or load a library into bash (LD_*, DYLD_*). Read-only roles never need them.
spoof_rules=("${B}exec(${S}+-[[:alnum:]]+)*${S}+-[[:alnum:]]*a"
             "BASH_ENV|SHELLOPTS|BASHOPTS|BASH_XTRACEFD|LD_PRELOAD|LD_AUDIT|LD_LIBRARY_PATH|DYLD_"
             "(^|[^[:alnum:]_])ENV=" "(^|[^[:alnum:]_])PS4([^[:alnum:]_]|$)")
key_rules=("\\.config/factory([^;&|]*\\.pem|/[^[:space:];&|]*[*?[]|/?[\"']?(${S}|$))" "agent-app\\.pem" "agent-token")
logs_rules=("[0-9]?>[>|]?${S}*[\"']?([^[:space:];&|<>\"']*/)?logs${LOGS_END}"
            "${B}(tee|truncate|rm|mv|cp)${S}[^;&|]*${LOGS}")

case "$role" in
  breacher) rules=("$(git_sub 'push')" "$(gh_sub 'pr'"$S"'+(merge|close)')" "$(gh_sub 'repo'"$S"'+delete')"
                   "$(git_sub 'reset')${S}*--hard" "$(git_sub 'clean')" "$(gh_sub 'pr'"$S"'+create')" "$(gh_sub 'auth')"
                   "$(word 'printenv|env')" "${B}(export|declare|typeset)${S}+-p" "\\\$\\{?(GH_TOKEN|GITHUB_TOKEN|GH_ENTERPRISE_TOKEN|FACTORY_AGENT_TOKEN)"
                   "${B}security${S}[^;&|]*find-(generic|internet)-password") ;;
  sentinel) rules=("$(git_sub 'push|commit|checkout|switch|reset|clean|rebase|merge')"
                   "$(gh_sub 'pr'"$S"'+(merge|close|edit|ready|create)')" "$(gh_sub 'api|repo')" "$BREACH_SHIP") ;;
  # Sentinel Teams report to Sentinel only: no PR review or comment, no issue writes.
  sentinel-team) rules=("$(git_sub 'push|commit|checkout|switch|reset|clean|rebase|merge')"
                   "$(gh_sub 'pr'"$S"'+(merge|close|edit|ready|create|review|comment)')" "$(gh_sub 'api|repo|issue')" "$BREACH_SHIP") ;;
  recon)    rules=("$(git_sub 'push|commit|checkout|reset|clean')" "$(gh_sub 'pr|api|repo')"
                   "$(word 'npx|curl|wget')" "${B}(npm|pnpm|yarn|pip|pip3|brew)${S}+(install|i|add)(${S}|$)" "$BREACH_SHIP") ;;
  # Read-only on code and git: Overwatch reports, Planner plans. gh pr list/view and git log stay allowed.
  overwatch|planner)
            rules=("$(git_sub 'push|commit|checkout|switch|reset|clean|rebase|merge|tag')"
                   "$(gh_sub 'pr'"$S"'+(merge|close|edit|ready|create|review|comment)')" "$(gh_sub 'api|repo|issue|release')"
                   "$(word 'npx|curl|wget')" "${B}(npm|pnpm|yarn|pip|pip3|brew)${S}+(install|i|add)(${S}|$)" "$BREACH_SHIP") ;;
  *) block "unknown role" ;;
esac

[ "$role" = "breacher" ] || rules+=("${spoof_rules[@]}")
for r in "${rules[@]}" "${key_rules[@]}" "${logs_rules[@]}"; do
  if grep -Eq -- "$r" <<<"$cmd"; then block "$(head -c 80 <<<"$cmd")"; fi
done
exit 0
