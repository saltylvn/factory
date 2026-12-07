#!/usr/bin/env bash
# PreToolUse hook for headless Special Ops agents: blocks Bash commands a role must
# never run, while leaving Bash itself available. (A Bash(...) pattern in a subagent's
# disallowedTools removes the whole Bash tool, so the rules live here instead.)
# Usage (agent frontmatter): command: "bash $HOME/Builder/scripts/agent-guard.sh <role>"
# Input: hook JSON on stdin. Exit 0 = allow, 2 = block (reason on stderr).
# Matching is deliberately broad (fails closed): a false block costs a retry, a miss could push or merge.
set -euo pipefail
role="${1:-}"
block() { echo "agent-guard: $role may not run this: $1" >&2; exit 2; }

input="$(cat)"
tool="$(jq -er '.tool_name' <<<"$input" 2>/dev/null)" || block "unreadable hook input"
[ "$tool" = "Bash" ] || exit 0
cmd="$(jq -er '.tool_input.command' <<<"$input" 2>/dev/null)" || block "unreadable command"

S='[[:space:]]'; B='(^|[^[:alnum:]_./-])'   # B: start of a word (not part of a path or name)
git_sub() { echo "${B}git(${S}[^;&|]*)?${S}($1)(${S}|$)"; }
gh_sub()  { echo "${B}gh(${S}[^;&|]*)?${S}($1)(${S}|$)"; }
word()    { echo "${B}($1)(${S}|$)"; }

case "$role" in
  breacher) rules=("$(git_sub 'push')" "$(gh_sub 'pr'"$S"'+(merge|close)')" "$(gh_sub 'repo'"$S"'+delete')"
                   "$(git_sub 'reset')${S}*--hard" "$(git_sub 'clean')") ;;
  sentinel) rules=("$(git_sub 'push|commit|checkout|switch|reset|clean|rebase|merge')"
                   "$(gh_sub 'pr'"$S"'+(merge|close|edit|ready|create)')" "$(gh_sub 'api|repo')" "breach-push") ;;
  recon)    rules=("$(git_sub 'push|commit|checkout|reset|clean')" "$(gh_sub 'pr|api|repo')"
                   "$(word 'npx|curl|wget')" "${B}(npm|pnpm|yarn|pip|pip3|brew)${S}+(install|i|add)(${S}|$)" "breach-push") ;;
  *) block "unknown role" ;;
esac

for r in "${rules[@]}"; do
  if grep -Eq -- "$r" <<<"$cmd"; then block "$(head -c 80 <<<"$cmd")"; fi
done
exit 0
