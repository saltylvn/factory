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
#
# OPS-165 (the author of a PR can never approve it; all agents share one GitHub account):
# - Every role but sentinel (unknown or missing role fails closed): no `gh pr review`, no reviews endpoint or
#   *PullRequestReview mutation, no api.github.com, gh auth, --edit-last/--delete-last, and no text that starts a
#   body with [Sentinel] (inline, heredoc, --body-file/-F/--input/=@ file). A post (gh pr/issue
#   comment, gh api with fields) must be one plain command: body inline, from a heredoc, or from a readable file.
# - SLTY-179: Sentinel posts a verdict only through skills/sentinel/scripts/review.sh (the Sentinel App's token, on the
#   commit it reviewed), so raw `gh pr review` is blocked for Sentinel too, and no other role may name that script.
#   Like the ship scripts this is a text match: a script file an agent writes and runs is not seen here, and a glob in
#   the folder names can still spell the script (issue #124).
# - Issue #122: the same command under another spelling is the same command. The role rules read the text as written
#   and with quotes and backslashes removed ("git" push, g''it push, g\it push), match a tool after a path
#   (/usr/bin/curl, /usr/bin/printenv, bin/env printing the environment), match git's dashed programs (git-push), and
#   the logs/ rule matches a path that is the first word after the tool (rm logs/x).
#   Not seen here, by design of a text match: a command built at run time (a variable or substitution as the command
#   word or subcommand, a glob that expands to a name, a script file). Credentials and the identity checks cover those.
# - Every role, Sentinel included: no edit of an existing review or review comment (updatePullRequestReview*,
#   REST reviews/<id> or pulls/comments/<id>), no gh alias/extension and no git alias (they hide a command).
# - Every role: never write ops/dispatch.env or ops/risky-paths.txt in the main checkout ($HOME/Builder and
#   $FACTORY_ROOT): Edit/Write/NotebookEdit by resolved path, Bash by name, glob, symlink or hardlink (only a single
#   plain read such as cat/grep may name them); no working-tree git change (checkout, switch, restore, merge, pull,
#   stash, ...) or gh pr checkout / gh repo sync there. A Breacher worktree copy stays writable (PR + risk check).
# OPS-193 (every role): no write to a main checkout's .git/hooks, .git/config or config.worktree (Edit/Write by
#   resolved path; Bash by name or glob, only a single plain read may name them), and no `git config` / `git -c` that
#   sets core.hooksPath, core.fsmonitor, core.sshCommand, include.path or includeIf.* (any repo: a worktree shares
#   the main checkout's .git/config; --get/get/--list stay allowed). No whole-folder or archive write whose target
#   is a main checkout: cp -r/-R/-a, rsync, ditto (last operand or -t), tar extract (-C/--directory, else the
#   folder it runs in), unzip (-d, else the folder), patch (-d, -o, operands, else the folder; --dry-run is fine),
#   find with -exec/-execdir/-ok/-delete/-fprint (its start paths and every path-like word), install (-t, last
#   operand, or every operand with -d). Sources are reads and stay allowed; targets under _worktrees/ are fine.
#   A target the guard cannot resolve ($VAR, glob, unknown folder) counts as the main checkout (fail closed).
# GH-210: Breacher keeps `gh api` for reads and comment posts, so a merge through the API (REST pulls/<n>/merge with any
#   method flag, GraphQL mergePullRequest / enablePullRequestAutoMerge) is blocked on the route, same as `gh pr merge`.
#   The route is read across the whole command (newlines count as separators), a merge mutation in a body file is refused
#   by the post-body file check, and a %XX in a `gh api` command that names pulls fails closed (percent-encoded route).
# Text matching has limits (an escape or variable can dodge it): the merge gate's own checks are the second layer.
# Only Bash, Write, Edit and NotebookEdit calls are judged; any other tool passes. Inline skill runs have no hook at all.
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

# OPS-165 helpers. Main checkout roots: $HOME/Builder and $FACTORY_ROOT (when set).
roots=("$HOME/Builder"); [ -n "${FACTORY_ROOT:-}" ] && roots+=("$FACTORY_ROOT")
# The hook's cwd; empty when absent, which every check below treats as the main checkout (fail closed).
cwd="$(jq -r '.cwd | strings' <<<"$input")"
# A body that starts (after blanks and markdown marks) with [Sentinel], any case.
SIG='[[:space:]*_>#`~-]*\[[[:space:]]*sentinel[[:space:]]*\]'
# Cut to 4096 characters before any pipe: under pipefail a long body would make tr die of SIGPIPE (fail open).
starts_sentinel() { local b="${1:0:4096}"; b="${b//[$'\n\r\t']/ }"; grep -Eiq "^${SIG}" <<<"$b"; }
# GH-210: the GraphQL merge mutations (mergePullRequest, enablePullRequestAutoMerge), any case. Breacher's route rule
# (below) and the post-body file check share this one pattern.
MERGE_MUT='(merge|enable)PullRequest(AutoMerge)?([^[:alnum:]_]|$)'
# text_forbidden <text> -> 0 if it names a review mutation or a merge mutation (GH-210: a query read from a file never
# shows in the command text), starts a body with [Sentinel] (also after a quote or =), or carries an escape that could
# spell either (\uXXXX, \x5b, \133).
text_forbidden() {
  grep -q 'PullRequestReview' <<<"$1" || grep -Eiq -- "$MERGE_MUT" <<<"$1" \
    || grep -Eiq -- "(^|[=@\"'({]|--body[[:space:]]+)${SIG}" <<<"$1" \
    || grep -Eq '\\([uU][0-9A-Fa-f]{4}|x5[bB]|133)' <<<"$1"
}
# file_forbidden <file> <json 0|1> -> 0 if a post body file must be refused. JSON (always for --input, else when it
# starts with { or [) is checked after jq decodes every string, so \u escapes cannot hide a mutation or a signature;
# an --input file that does not parse is refused.
file_forbidden() {
  local f="$1" h dec
  h="$(head -c 64 "$f")"
  if [ "$2" = 1 ] || [[ "$h" =~ ^[[:space:]]*[\{\[] ]]; then
    if dec="$(jq -r '[.. | strings] | join("\n")' "$f" 2>/dev/null)"; then text_forbidden "$dec"; return; fi
    [ "$2" = 1 ] && return 0
  fi
  text_forbidden "$(cat "$f")"
}
# xpath <token> <base> -> resolved path; ~ and $HOME expand, relative joins base; any other $, ` or glob fails.
xpath() {
  local p="$1"
  case "$p" in \~) p="$HOME" ;; \~/*) p="$HOME/${p#\~/}" ;; '$HOME'|'${HOME}') p="$HOME" ;;
    '$HOME/'*) p="$HOME/${p#\$HOME/}" ;; '${HOME}/'*) p="$HOME/${p#\$\{HOME\}/}" ;; esac
  case "$p" in \~*) return 1 ;; esac   # ~user, ~+, ~-: not expanded here, so unresolvable (fail closed, OPS-193)
  case "$p" in ''|*'$'*|*'`'*|*'*'*|*'?'*|*'['*|*'{'*) return 1 ;; esac
  [[ "$p" == /* ]] || { [ -n "$2" ] || return 1; p="$2/$p"; }
  resolve "$p"
}
# is_protected <resolved> [dir] -> 0 for ops/dispatch.env or ops/risky-paths.txt of a main checkout (also via a
# hardlink); with "dir", the ops/ folder itself counts too.
is_protected() {
  local root rr f
  for root in "${roots[@]}"; do
    rr="$(resolve "$root")" || continue
    [ "${2:-}" = dir ] && [ "$1" = "$rr/ops" ] && return 0
    for f in ops/dispatch.env ops/risky-paths.txt; do
      [ "$1" = "$rr/$f" ] && return 0
      [ -e "$1" ] && [ "$1" -ef "$rr/$f" ] && return 0
    done
  done
  return 1
}
# is_git_internal <resolved> -> 0 for a main checkout's .git/hooks (or inside it), .git/config (also via a hardlink)
# or a config.worktree file under its .git.
is_git_internal() {
  local root rr
  for root in "${roots[@]}"; do
    rr="$(resolve "$root")" || continue
    [[ "$1" == "$rr/.git/hooks" || "$1" == "$rr/.git/hooks/"* || "$1" == "$rr/.git/config" ]] && return 0
    [[ "$1" == "$rr/.git/"* && "$1" == */config.worktree ]] && return 0
    [ -e "$1" ] && [ -e "$rr/.git/config" ] && [ "$1" -ef "$rr/.git/config" ] && return 0
  done
  return 1
}
in_worktrees() { local w; w="$(resolve "$HOME/Builder/_worktrees")" && [[ "$1" == "$w"/?* ]]; }
# is_main <path> [base] -> 0 if the path is (inside) a main checkout, or cannot be resolved. Worktrees and
# projects/ folders that are their own repos are not the main checkout.
is_main() {
  local r root rr d
  r="$(xpath "$1" "${2:-}")" || return 0
  for root in "${roots[@]}"; do
    rr="$(resolve "$root")" || continue
    [ "$r" = "$rr" ] && return 0
    [[ "$r" == "$rr"/* ]] || continue
    [[ "$r" == "$rr/_worktrees/"?* ]] && return 1
    if [[ "$r" == "$rr/projects/"?* ]]; then
      d="$r"; while [ "$d" != "$rr/projects" ] && [ "$d" != / ]; do [ -e "$d/.git" ] && return 1; d="$(dirname "$d")"; done
    fi
    return 0
  done
  return 1
}

case "$tool" in
  Write|Edit|NotebookEdit)
    key=file_path; [ "$tool" = "NotebookEdit" ] && key=notebook_path
    path="$(jq -er --arg k "$key" '.tool_input[$k] | select(type == "string" and length > 0)' <<<"$input" 2>/dev/null)" \
      || block "$tool with unreadable path"
    preal="$(resolve "$path")" || block "$tool with unresolvable path: $(head -c 120 <<<"$path")"
    if is_protected "$preal"; then block "$tool on main checkout config: $(head -c 120 <<<"$path")"; fi
    if is_git_internal "$preal"; then block "$tool on main checkout git hooks or config: $(head -c 120 <<<"$path")"; fi
    [ "$role" = "breacher" ] || exit 0
    root="$(resolve "$HOME/Builder/_worktrees")" && [ -d "$root" ] || block "$tool: no worktrees folder"
    real="$(resolve "$path")" || block "$tool outside its worktree: $(head -c 120 <<<"$path")"
    [[ "$real" == "$root"/?* ]] || block "$tool outside its worktree: $(head -c 120 <<<"$path")"
    exit 0 ;;
  Bash) ;;
  *) exit 0 ;;
esac
cmd="$(jq -er '.tool_input.command' <<<"$input" 2>/dev/null)" || block "unreadable command"
# OPS-165: join backslash-newline continuations as bash does (no space; an escaped \\ before the newline is not one),
# so every rule sees one line. Inside a heredoc body bash keeps them as text and the guard cannot be sure where the
# heredoc ends, so a command with both a heredoc and a continuation is blocked for every role.
cont_re='(^|[^\\])(\\\\)*\\$'
if grep -Eq -- "$cont_re" <<<"$cmd"; then
  if grep -Eq '(^|[^<])<<([^<]|$)' <<<"$cmd"; then block "heredoc with a backslash-newline continuation"; fi
  # In a comment bash does not join: the next line is its own command, and joining here would hide it from every rule
  # (`# note\` + newline + `HOME=/tmp bash x.sh`). A line with a word-start # that ends in a backslash is blocked.
  if grep -Eq '(^|[[:space:];&|()])#.*\\$' <<<"$cmd"; then block "comment with a backslash-newline continuation"; fi
  joined=""; carry=""
  while IFS= read -r l || [ -n "$l" ]; do
    l="$carry$l"; carry=""
    if [[ "$l" =~ $cont_re ]]; then carry="${l%\\}"; continue; fi
    joined+="$l"$'\n'
  done <<<"$cmd"
  joined+="$carry"; cmd="${joined%$'\n'}"
  # Round 3: a << split by the continuation itself (`<` + backslash, newline, `<'EOF'`) only exists after joining.
  if grep -Eq '(^|[^<])<<([^<]|$)' <<<"$cmd"; then block "heredoc with a backslash-newline continuation"; fi
fi
# Round 3 (every role): every heredoc delimiter must be read fully and unambiguously, or bash and the guard could
# disagree on where the body ends (<<'EO'F, <<E'OF', <<'E F', <<E\OF, <<$E). After stripping one pair of
# surrounding quotes the word must match ^[A-Za-z_][A-Za-z0-9_]*$. Body lines are skipped until their delimiter.
hd_op='(^|[^<])<<(-?)([^<].*|$)'; hdq=""; code=""   # code: the command lines, heredoc bodies left out (OPS-193)
while IFS= read -r l || [ -n "$l" ]; do
  if [ -n "$hdq" ]; then
    cur="${hdq%%$'\n'*}"; tl="$l"; [ "${cur%%|*}" = 1 ] && tl="${tl#"${tl%%[!$'\t']*}"}"
    if [ "$tl" = "${cur#*|}" ]; then hdq="${hdq#*$'\n'}"; fi
    continue
  fi
  code+="$l"$'\n'; rl="$l"
  while [[ "$rl" =~ $hd_op ]]; do
    dash="${BASH_REMATCH[2]}"; after="${BASH_REMATCH[3]}"; after="${after#"${after%%[![:space:]]*}"}"
    w="${after%%[[:space:];&|<>()]*}"; w2="$w"
    if [[ "$w" =~ ^\'(.*)\'$ || "$w" =~ ^\"(.*)\"$ ]]; then w2="${BASH_REMATCH[1]}"; fi
    [[ "$w2" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || block "heredoc delimiter the guard cannot read: $(head -c 40 <<<"$w")"
    s=0; [ "$dash" = "-" ] && s=1
    hdq+="$s|$w2"$'\n'; rl="${after:${#w}}"
  done
done <<<"$cmd"

S='[[:space:]]'; B='(^|[^[:alnum:]_./-])'   # B: start of a word (not part of a path or name)
CMDW='(^|[^[:alnum:]_.-])'                  # a command word, also after a path (/usr/bin/git, ./gh)
# OPS-239: the subcommand also ends at ) ; & | quotes etc., so "$(git push)" is not missed.
# git and gh start at CMDW, not B: a path in front (/usr/bin/git push) is the same command and must not dodge a role rule.
git_sub() { echo "${CMDW}git((${S}[^;&|]*)?${S}|-)($1)([^[:alnum:]_./-]|$)"; }   # issue #122: also git-push, the dashed program in git's exec path
gh_sub()  { echo "${CMDW}gh(${S}[^;&|]*)?${S}($1)([^[:alnum:]_./-]|$)"; }
word()    { echo "${CMDW}($1)(${S}|$)"; }   # issue #122: also after a path (/usr/bin/curl)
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
            "${CMDW}(tee|truncate|rm|mv|cp)(${S}[^;&|]*)?${LOGS}")   # issue #122: the path may be the first word (rm logs/x), and the tool may have a path

case "$role" in
  breacher) rules=("$(git_sub 'push')" "$(gh_sub 'pr'"$S"'+(merge|close)')" "$(gh_sub 'repo'"$S"'+delete')"
                   "$(git_sub 'reset')${S}*--hard" "$(git_sub 'clean')" "$(gh_sub 'pr'"$S"'+create')" "$(gh_sub 'auth')"
                   "$(word 'printenv')" "${B}env(${S}|$)" "bin/env(${S}*(\$|[|;&>])|${S}+(-|[A-Za-z_][A-Za-z0-9_]*=))" "${B}(export|declare|typeset)${S}+-p" "\\\$\\{?(GH_TOKEN|GITHUB_TOKEN|GH_ENTERPRISE_TOKEN|FACTORY_AGENT_TOKEN)"
                   "${CMDW}security${S}[^;&|]*find-(generic|internet)-password") ;;
  # SLTY-179: no raw `gh pr review` for Sentinel either: a verdict goes through skills/sentinel/scripts/review.sh only.
  sentinel) rules=("$(git_sub 'push|commit|checkout|switch|reset|clean|rebase|merge')"
                   "$(gh_sub 'pr'"$S"'+(merge|close|edit|ready|create|review)')" "$(gh_sub 'api|repo')" "$BREACH_SHIP") ;;
  # Sentinel Teams report to Sentinel only: no PR review or comment, no issue writes.
  sentinel-team) rules=("$(git_sub 'push|commit|checkout|switch|reset|clean|rebase|merge')"
                   "$(gh_sub 'pr'"$S"'+(merge|close|edit|ready|create|review|comment)')" "$(gh_sub 'api|repo|issue')" "$BREACH_SHIP") ;;
  recon)    rules=("$(git_sub 'push|commit|checkout|reset|clean')" "$(gh_sub 'pr|api|repo')"
                   "$(word 'npx|curl|wget')" "${CMDW}(npm|pnpm|yarn|pip|pip3|brew)${S}+(install|i|add)(${S}|$)" "$BREACH_SHIP") ;;
  # Read-only on code and git: Overwatch reports, Planner plans. gh pr list/view and git log stay allowed.
  overwatch|planner)
            rules=("$(git_sub 'push|commit|checkout|switch|reset|clean|rebase|merge|tag')"
                   "$(gh_sub 'pr'"$S"'+(merge|close|edit|ready|create|review|comment)')" "$(gh_sub 'api|repo|issue|release')"
                   "$(word 'npx|curl|wget')" "${CMDW}(npm|pnpm|yarn|pip|pip3|brew)${S}+(install|i|add)(${S}|$)" "$BREACH_SHIP") ;;
  *) block "unknown role" ;;
esac

# The queue writer (skills/dispatch/scripts/queue-github-write.sh) runs only from dispatch's own scripts, never from an agent:
# an agent that ran it would pass app-token.sh's caller check (the parent really is the writer) and write the queue as the
# Dispatcher App. Every role is blocked from any command that names it.
rules+=("queue-github-write\\.sh")   # the file name, so tests/queue-github-write.test.sh stays runnable
rules+=("${spoof_rules[@]}")   # OPS-254: every role, breacher too (its ship scripts must not run under a caller's start-up code)

# OPS-239: the role rules read the command, not the data in a quoted heredoc body (a Sentinel review may say "git commit" or
# "gh api"). Only when the command is line 1 plus a quoted heredoc whose delimiter appears once, as the last line; the body is
# then inert text. Anything else is matched whole, as before. Key and logs rules always read the whole command.
rcmd="$cmd"
if [ "$role" = "sentinel" ] && [[ "$cmd" == *$'\n'* ]]; then
  l1="${cmd%%$'\n'*}"; rs="${cmd#*$'\n'}"
  qhd="${S}<<-?${S}*([\"'])([A-Za-z_][A-Za-z0-9_]*)([\"'])${S}*\$"
  if [[ "$l1" =~ $qhd && "${BASH_REMATCH[1]}" == "${BASH_REMATCH[3]}" ]]; then
    d="${BASH_REMATCH[2]}"; lastl="${rs##*$'\n'}"; bd=""; [[ "$rs" == *$'\n'* ]] && bd="${rs%$'\n'*}"
    # Round 1: line 1 must be one plain `gh pr review|comment ... --body-file -` with exactly one `<<`; same head1 checks as the post rule.
    # SLTY-179: or one plain `bash ~/Builder/skills/sentinel/scripts/review.sh <repo> <pr> <sha>` (the body on stdin is data):
    # the main checkout's script only, spelled with ~ or this HOME; a copy anywhere else keeps its body under the role rules.
    h1="${l1/"${BASH_REMATCH[0]}"/ }"; nlt="${l1//[^<]/}"; q1="${h1//[^\']/}"; q2="${h1//[^\"]/}"
    if [ "$(sed $'s/^\t*//' <<<"$lastl")" = "$d" ] && ! grep -qx $'\t*'"$d" <<<"$bd" && ! grep -q '\\$' <<<"$l1" \
       && [ "${#nlt}" -eq 2 ] && [ $(( ${#q1} % 2 )) -eq 0 ] && [ $(( ${#q2} % 2 )) -eq 0 ] \
       && ! grep -q '[#\\;&|<>$`()]' <<<"$h1" \
       && { { grep -Eq "^${S}*gh${S}+pr${S}+(review|comment)${S}" <<<"$h1" && grep -Eq -- "${S}--body-file${S}+-(${S}|\$)" <<<"$h1"; } \
            || { read -r w1 w2 w3 <<<"$h1"; rvw="Builder/skills/sentinel/scripts/review.sh"; tl='~'   # tl: a literal tilde, as the command spells it
                 [[ "$w1" == bash && ( "$w2" == "$tl/$rvw" || "$w2" == "$HOME/$rvw" ) && "$w3" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+[[:space:]]+[1-9][0-9]*[[:space:]]+[0-9a-f]+$ ]]; }; }; then rcmd="$l1"; fi
  fi
fi
# Issue #122: the role rules read the command as written and with quotes and backslashes removed ("git" push, g''it push
# and g\it push are git push). One grep call for every rule and both texts: fewer processes than one grep per rule.
# grep -q reads a here-string, never a pipe: it leaves at its first match, and under pipefail a writer killed by SIGPIPE
# would turn a match into "no match" (a long command would fail open).
nrcmd="$(tr -d "\"'\\\\" <<<"$rcmd")"
rargs=(); for r in "${rules[@]}"; do rargs+=(-e "$r"); done
if grep -Eq "${rargs[@]}" <<<"$rcmd"$'\n'"$nrcmd"; then block "$(head -c 80 <<<"$cmd")"; fi
# The key and logs rules bind every role and read the whole command, as written and quote-stripped (issue #122), in one grep.
kargs=(); for r in "${key_rules[@]}" "${logs_rules[@]}"; do kargs+=(-e "$r"); done
kncmd="$(tr -d "\"'\\\\" <<<"$cmd")"
if grep -Eq "${kargs[@]}" <<<"$cmd"$'\n'"$kncmd"; then block "$(head -c 80 <<<"$cmd")"; fi

# OPS-242 scope: no role may set the token scripts' test overrides (factory#79 depends on it): assignment prefix, export,
# env, declare -x, inside sh -c / eval (any text), also with quotes spliced in. Reading the variable stays allowed.
FOV='FACTORY_(TESTING|GH_OWNER|CONFIG_DIR|ROOT|RUN_DIR)'
fo_ncmd="$(tr -d "\"'\\\\" <<<"$rcmd")"
for r in "(^|[^[:alnum:]_])${FOV}([+:]?=)" "${B}(export|declare|typeset|readonly)${S}+([^;&|]*${S})?${FOV}([^[:alnum:]_]|$)"; do
  if grep -Eq -- "$r" <<<"$rcmd" || grep -Eq -- "$r" <<<"$fo_ncmd"; then block "sets a Factory test override: $(head -c 80 <<<"$cmd")"; fi
done

# OPS-254 (every role): the token scripts scrub these names (GH_*, tokens, proxies, CA bundles, XDG_*, HOME) unless
# FACTORY_TESTING=1; none may be set, exported, read into, unset or defaulted (${X:=}), in any form, and the shell start-up
# variables stay out too. Also no exported function (export -f, declare -fx, BASH_FUNC_*), allexport (set -a exports
# functions), namerefs, or a name/script the guard cannot read: $ or backtick in a name, eval, sh -c "$...", a brace
# expansion in an assignment word (BASH_{ENV,X}=), a command line fed to a shell (| bash, bash <(...), xargs ... bash),
# and an unquoted $'..' (ANSI-C quoting spells any name in escapes). Text match only: a script file the agent writes
# and runs is the token scripts' own job (caller check, OPS-100/236/244). Run on rcmd, so a Sentinel review's quoted
# heredoc body may discuss these names. Bash's own regex (no fork): this block runs on every guarded call, and 24
# grep processes made each guard call 60% slower (CI hit its 10-minute job limit).
SCR='(GH_[A-Za-z0-9_]*|GITHUB_[A-Za-z0-9_]*TOKEN|(HTTPS?|ALL|NO|FTP|SOCKS)_PROXY|(https?|all|no|ftp|socks)_proxy|SSL_[A-Za-z0-9_]*|CURL_CA_BUNDLE|CURL_HOME|REQUESTS_CA_BUNDLE|OPENSSL_[A-Za-z0-9_]*|SSLKEYLOGFILE|XDG_[A-Z_]*|HOME|ENV|BASH_ENV|SHELLOPTS|BASHOPTS)'
VERBS='export|declare|typeset|readonly|local|unset|read|mapfile|readarray|getopts|let|for|select|coproc'
SHELLS='(ba|z|da|k)?sh'
x254="${rcmd//$'\n'/;}"        # a newline separates commands like ';' (bash's =~ has no line anchors)
n254="${x254//[\"\'\\]/}"      # quotes and backslashes removed: BASH_E''NV
NM254="(${FOV}|${SCR})"        # an inline interpreter (python -c, perl -e, ruby -e, node -e) may not set these either
rules254=(
  "(^|[^[:alnum:]_\$])${NM254}(\\[[^]]*\\])?([+:]|[-*/%&|^]|<<|>>)?="                 # NAME=, NAME+=, NAME[i]=, NAME-=, NAME<<= (the FACTORY_* overrides too: read/let/(( )) set them as well)
  "\\(\\(.*(^|[^[:alnum:]_\$])${NM254}(\\[[^]]*\\])?${S}*([-+*/%&|^]|<<|>>)?=([^=]|\$)"   # (( NAME += 1 )), (( NAME = 1 )): spaces are fine inside arithmetic
  "(\\(\\(|\\[|${B}let${S}+)[^;&|]*(\\+\\+|--)${S}*${NM254}([^[:alnum:]_]|\$)|(^|[^[:alnum:]_\$])${NM254}${S}*(\\+\\+|--)"   # ((NAME++)), ((--NAME))
  "\\\$\\{${NM254}(\\[[^]]*\\])?:?="                                                   # ${NAME:=default}
  "${B}(${VERBS})${S}+([^;&|]*${S})?${NM254}([^[:alnum:]_]|\$)"                         # export|unset|read|for ... NAME
  "${B}printf${S}+([^;&|]*${S})?-v${S}*${NM254}([^[:alnum:]_]|\$)"                      # printf -v NAME
  "${B}(export|declare|typeset|readonly|unset|local)${S}+([^;&|]*${S})?[^[:space:]=;&|]*[\$\`]"   # a name from $ or backtick
  "${B}env${S}+(-[^[:space:]]+${S}+)*[^[:space:]=;&|]*[\$\`]"
  "${B}eval${S}[^;&|]*[\$\`]" "${B}${SHELLS}${S}+-[[:alnum:]]*c${S}+[\$\`]"
  "(^|[[:space:];&|(])[A-Za-z0-9_]*\\{[^[:space:];&|]*\\}[A-Za-z0-9_]*[+]?="        # brace expansion in an assignment word, nested too: A{{B,}C,X}=
  "${B}(export|declare|typeset|readonly|local|unset|read|mapfile|readarray|getopts)${S}+([^;&|]*${S})?[^[:space:];&|=]*\\{[^[:space:];&|]*(,|\\.\\.)[^[:space:];&|]*\\}"   # read {HOME,X}: a name from a brace expansion
  "${B}printf${S}+([^;&|]*${S})?-v${S}*[^[:space:];&|]*\\{"                         # printf -v {HOME,%s}
  "(environ|ENV|env)${S}*[[({.]${S}*${NM254}${S}*[])}]?${S}*=([^=~]|\$)"             # os.environ[NAME]=, \$ENV{NAME}=, ENV[NAME] =, process.env.NAME= (quotes removed)
  "(putenv|setenv|setdefault|store|update)${S}*[({]+${S}*${NM254}([^[:alnum:]_]|\$)"  # os.putenv(NAME, ..), environ.update({NAME: ..})
  "\\|${S}*(env${S}+)?(/[^[:space:]|;&]*/)?${SHELLS}(${S}+-[A-Za-z-]+)*${S}*(\$|[;&|)<>])"   # ... | bash  (a script from the pipe)
  "${B}${SHELLS}${S}+(-[A-Za-z-]+${S}+)*<\\(" "${B}(source|\\.)${S}+<\\("            # bash <(...), source <(...)
  "${B}xargs${S}+([^;&|]*${S})?(export|declare|typeset|readonly|local|env|eval|set|${SHELLS})([^[:alnum:]_]|\$)"
  "BASH_FUNC_" "${B}export${S}+([^;&|]*${S})?-[[:alnum:]]*f" "${B}(declare|typeset)${S}+([^;&|]*${S})?-[[:alnum:]]*f"
  "${B}(declare|typeset|local)${S}+([^;&|]*${S})?-[[:alnum:]]*n" "${B}set${S}+([^;&|]*${S})?(-[[:alnum:]]*a|-o${S}+allexport)"
)
for r in "${rules254[@]}"; do
  if [[ "$x254" =~ $r || "$n254" =~ $r ]]; then block "sets a scrubbed or start-up variable, exports a function, or names one the guard cannot read: $(head -c 80 <<<"$cmd")"; fi
done
if [[ "$code" == *\$\'* ]]; then   # $'..' is ANSI-C quoting only outside single quotes: drop the quoted segments, then look for $ still touching one
  q254="$(sed -E "s/'[^']*'/Q/g" <<<"${code//$'\n'/;}")"
  [[ "$q254" != *'$Q'* ]] || block "\$'...' quoting: $(head -c 80 <<<"$cmd")"
fi

# ---- OPS-165 ----
ncmd="$(tr -d "\"'\\\\" <<<"$cmd")"   # quotes and backslashes removed: g''h, update''PullRequestReview
rncmd="$(tr -d "\"'\\\\" <<<"$rcmd")"   # the same for rcmd (the OPS-239 shape keeps only line 1): config-path and git scans
both() { grep -Eiq -- "$1" <<<"$cmd" || grep -Eiq -- "$1" <<<"$ncmd"; }

# Every role, Sentinel included: no edit of an existing review or review comment; no alias that hides a command.
for r in "updatePullRequestReview" "pulls/[^[:space:]]*reviews/[0-9]" "pulls/comments/[0-9]" \
         "${CMDW}gh(${S}[^;&|]*)?${S}(alias|extension|ext)(${S}|$)" "${CMDW}git(${S}[^;&|]*)?${S}[^;&|]*alias\\."; do
  if both "$r"; then block "review edit or alias: $(head -c 80 <<<"$cmd")"; fi
done

# GH-210 (found in the GH-144 drill): Breacher keeps `gh api` (reads, comment posts), so a merge through the API is
# matched on the route itself: REST pulls/<n>/merge with any method flag, and the GraphQL mergePullRequest and
# enablePullRequestAutoMerge mutations. Case-insensitive, as written and with quotes and backslashes removed. Same block
# as `gh pr merge`.
# Round 1 (Sentinel): the rule reads the WHOLE command, each newline turned into " ; ": the route may stand before the call
# (U=repos/a/b/pulls/8/merge; gh api -X PUT "$U") or after it (a heredoc body), on the same line or on another one (a
# variable set on line 1, the call on line 3). The separator has spaces so a word on the next line (./scripts/merge.sh)
# is not glued to the route before it. A mutation read from a file (-F query=@file, --input file.json) is refused by
# text_forbidden through the post-body file check below. A percent-encoded route (the server decodes pulls/8/%6derge to
# pulls/8/merge, and pulls%2f8%2fmerge likewise) fails closed: a %XX in a `gh api` command that also names pulls (the
# word itself may be encoded) is blocked, so a read with an encoded pulls query takes -f fields instead.
# A fork per guarded call for the route grep, three more only when the command holds a %; breacher only: every other role
# is refused `gh api` outright above. A route a script file or a runtime-built word spells is not seen (the limit of a text
# match); the App token's scope and the merge gate's checks cover that.
if [ "$role" = "breacher" ]; then
  MROUTE="pulls/[^[:space:]]*/merge([^[:alnum:]_-]|$)|${MERGE_MUT}"
  GAPI="${CMDW}gh(${S}[^;&|]*)?${S}api([^[:alnum:]_./-]|$)"
  flat="${rcmd//$'\n'/ ; }"; nflat="${rncmd//$'\n'/ ; }"
  if grep -Eiq -e "${GAPI}.*(${MROUTE})" -e "(${MROUTE}).*${GAPI}" <<<"$flat"$'\n'"$nflat"; then
    block "$(head -c 80 <<<"$cmd")"
  fi
  PULLS='(p|%70)(u|%75)(l|%6c)(l|%6c)(s|%73)'
  if [[ "$nflat" == *%* ]] && grep -Eiq -- "$GAPI" <<<"$nflat" && grep -Eiq -- '%[0-9a-f]{2}' <<<"$nflat" \
     && grep -Eiq -- "$PULLS" <<<"$nflat"; then
    block "percent-encoded gh api route: $(head -c 80 <<<"$cmd")"
  fi
fi

if [ "$role" != "sentinel" ]; then
  for r in "${CMDW}gh(${S}[^;&|]*)?${S}pr(${S}[^;&|]*)?${S}review(${S}|$)" "pulls/[^[:space:]/]+/reviews" "PullRequestReview" \
           "(api|uploads)\\.github\\.com" "${CMDW}gh(${S}[^;&|]*)?${S}auth(${S}|$)" "issues/comments/[0-9]" "--(edit|delete)-last" \
           "(^|[=@\"'({]|--body${S}+|-b${S}+)${SIG}" '\\(x5[bB]|133|u005[bB]|U0000005[bB])' \
           "-[[:alnum:]]*b(=|${S}*)${SIG}" \
           "review\\.sh" "sentinel/scripts/[^[:space:];&|]*[][*?{\$]"; do   # round 2: attached -b[Sentinel] / -b=[Sentinel]. SLTY-179: Sentinel's review script by name (any case, quotes spliced) or by a glob, brace or variable inside its folder. Not covered: a glob in the folder names (skills/sen*/scr*/rev*), issue #124
    if both "$r"; then block "only Sentinel reviews or signs [Sentinel]: $(head -c 80 <<<"$cmd")"; fi
  done
  # Round 2: ANSI-C or locale quoting ($'\x72eview', $"...") can spell any word the rules look for; never decoded here.
  if grep -q "\\\$['\"]" <<<"$cmd"; then block "\$'...' or \$\"...\" quoting: $(head -c 80 <<<"$cmd")"; fi
  # A post must be one plain command whose body is inline, a heredoc, or a readable file the guard can check.
  if grep -Eq "${CMDW}gh(${S}[^;&|]*)?${S}(pr|issue)${S}+comment(${S}|$)" <<<"$ncmd" \
     || { grep -Eq "${CMDW}gh(${S}[^;&|]*)?${S}api(${S}|$)" <<<"$ncmd" \
          && grep -Eq -- "(^|${S})(-[[:alnum:]]*[fFX]|--(field|raw-field|input|method)([=[:space:]]|$))" <<<"$ncmd"; }; then
    line1="${cmd%%$'\n'*}"; rest=""; [[ "$cmd" == *$'\n'* ]] && rest="${cmd#*$'\n'}"
    # OPS-242: the operator must be the last token of line 1, after whitespace, with nothing after the delimiter.
    hd_re="${S}<<-?${S}*([\"']?)([A-Za-z_][A-Za-z0-9_]*)[\"']?${S}*\$"; heredoc=0
    if [[ "$line1" =~ $hd_re ]]; then
      heredoc=1; delim="${BASH_REMATCH[2]}"; quoted="${BASH_REMATCH[1]}"; head1="${line1/"${BASH_REMATCH[0]}"/ }"
      last="${rest##*$'\n'}"; [ "$(sed $'s/^\t*//' <<<"$last")" = "$delim" ] || block "post: the heredoc must end the command"
      body=""; [[ "$rest" == *$'\n'* ]] && body="${rest%$'\n'*}"
      if grep -qx $'\t*'"$delim" <<<"$body"; then block "post: commands after the heredoc"; fi
      if [ -z "$quoted" ] && grep -q '[$`\\]' <<<"$body"; then block "post: an unquoted heredoc expands \$ or \`"; fi
    else
      head1="$line1"; [ -z "$rest" ] || block "post: multi-line command"
    fi
    # OPS-242: a # or backslash hides or splits the operator from bash; an odd quote count means the operator sits inside quotes.
    if grep -q '[#\\]' <<<"$head1"; then block "post: # or backslash on line 1"; fi
    for q in "'" '"'; do
      qs="${head1//[^$q]/}"; [ $(( ${#qs} % 2 )) -eq 0 ] || block "post: unbalanced quote on line 1"
    done
    if grep -q '[;&|<>$`]' <<<"$head1"; then block "post must be one plain command: $(head -c 80 <<<"$cmd")"; fi
    # Round 2: a \uXXXX escape in a post (inline or heredoc JSON/GraphQL) can spell a mutation or [Sentinel].
    if grep -Eq '\\[uU][0-9A-Fa-f]{4}' <<<"$cmd"; then block "post with a \\u escape"; fi
    while IFS= read -r m; do
      [ -n "$m" ] || continue
      v="$(sed -E 's/^[[:space:]]*(--body-file|--input)(=|[[:space:]]+)//; s/^[[:space:]]*(-[[:alnum:]]*F|--field)(=|[[:space:]]*)//; s/^=@//' <<<"$m" | tr -d "\"'")"
      if [[ "$v" == *=@* ]]; then v="${v#*=@}"                    # gh api -F key=@file (also -Fkey=@file): check the file
      elif [[ "$m" =~ ^[[:space:]]*(-[[:alnum:]]*F|--field) && "$v" == *=* ]]; then continue; fi   # -F key=value: inline text, checked above
      if [ "$v" = "-" ]; then [ "$heredoc" = 1 ] || block "post: a stdin body only from a heredoc"; continue; fi
      bf="$(xpath "$v" "$cwd")" || block "post: unresolvable body file $(head -c 80 <<<"$v")"
      [ -f "$bf" ] && [ -r "$bf" ] || block "post: unreadable body file $(head -c 80 <<<"$v")"
      bcontent="$(head -c 4096 "$bf")"
      if starts_sentinel "$bcontent" || grep -q 'PullRequestReview' "$bf"; then block "post: body file signed [Sentinel] or a review mutation"; fi
      isjson=0; [[ "$m" == *--input* ]] && isjson=1
      if file_forbidden "$bf" "$isjson"; then block "post: body file signed [Sentinel], a review or merge mutation, an escape or bad JSON"; fi
    done < <(grep -oE -- "(--body-file|--input|--field)(=|${S}+)[^[:space:]]+|(^|${S})-[[:alnum:]]*F${S}*[^[:space:]]+|=@[^[:space:]]+" <<<"$head1" || true)
  fi
fi

# Every role: ops/dispatch.env and ops/risky-paths.txt of the main checkout change only through a merged PR.
# bases: where a relative path may land (the cwd, every cd/pushd target, every -C folder).
bases=("$cwd")
while IFS= read -r m; do
  [ -n "$m" ] || continue
  b="$(sed -E 's/^.*(cd|pushd|-C)[[:space:]]*//' <<<"$m")"; b="$(xpath "$b" "$cwd")" || b=""; bases+=("$b")
done < <(grep -oE -- "(${CMDW}(cd|pushd)${S}+|${S}-C${S}*)[^[:space:];&|)]+" <<<"$rncmd" || true)
PNAME='dispatch\.env|risky-paths\.txt|(dispatch|risky)[^[:space:]/]*[*?[{]|ops/[^[:space:]]*[*?[{]|^(\./)?ops/?$'
# OPS-193: the same scan for a main checkout's git hooks and config (gnamed / gunsafe).
GNAME='\.git/(hooks|config)|\.git/[^[:space:]]*[*?[{]|config\.worktree'
unsafe=0; gunsafe=0
while IFS= read -r tk; do
  [ -n "$tk" ] || continue
  named=0; grep -Eq -- "$PNAME" <<<"$tk" && named=1
  gnamed=0; grep -Eq -- "$GNAME" <<<"$tk" && gnamed=1
  if [[ "$tk" == /* || "$tk" == "~"* || "$tk" == '$HOME'* || "$tk" == '${HOME}'* ]]; then tb=("")
  elif [[ "$tk" == -* ]]; then [ "$named" = 1 ] && unsafe=1; [ "$gnamed" = 1 ] && gunsafe=1; continue
  else tb=("${bases[@]}"); fi
  for b in "${tb[@]}"; do
    if p="$(xpath "$tk" "$b")"; then
      if is_protected "$p" dir; then unsafe=1; elif [ "$named" = 1 ] && ! in_worktrees "$p"; then unsafe=1; fi
      if is_git_internal "$p"; then gunsafe=1; elif [ "$gnamed" = 1 ] && ! in_worktrees "$p"; then gunsafe=1; fi
    else
      [ "$named" = 1 ] && unsafe=1; [ "$gnamed" = 1 ] && gunsafe=1
    fi
  done
done < <(tr ';&|<>()=,`' ' ' <<<"$rncmd" | tr -s '[:space:]' '\n')
plain_read() { [[ "$cmd" != *$'\n'* ]] && grep -Eq "^[[:space:]]*(cat|head|tail|grep|egrep|fgrep|wc|ls|stat|file|diff|cmp)([[:space:]][^;&|<>\$\`()]*)?$" <<<"$cmd"; }
if [ "$unsafe" = 1 ]; then
  plain_read || block "main checkout config (ops/dispatch.env, ops/risky-paths.txt) changes only by a merged PR"
fi
if [ "$gunsafe" = 1 ]; then plain_read || block "main checkout git hooks or .git/config: $(head -c 80 <<<"$cmd")"; fi

# OPS-193 (every role, any repo): no git config change to a key that runs code (hooks, fsmonitor, ssh) or pulls in
# another config file. A worktree shares the main checkout's .git/config. --get, get, --list and -l are reads.
GKEY="core\\.(hookspath|fsmonitor|sshcommand)|include\\.path|includeif\\.|init\\.templatedir"
# git init / clone with a template folder copies hook files into the repo's hook folder (a re-init of the main repo).
if grep -Eiq -- "GIT_TEMPLATE_DIR|${CMDW}git(${S}[^;&|]*)?${S}(init|clone)(${S}[^;&|]*)?${S}--t" <<<"$rncmd"; then block "git init/clone with a --t* option (--template or an abbreviation)"; fi
if grep -Eiq -- "${CMDW}git(${S}[^;&|]*)?${S}-c${S}*(${GKEY})" <<<"$rncmd"; then block "git -c with a hook-running key"; fi
while IFS= read -r m; do
  [ -n "$m" ] || continue
  if grep -Eiq -- "${S}(--get[a-z-]*|get|--list|-l)(${S}|$)" <<<"$m" \
     && ! grep -Eiq -- "${S}(--unset[a-z-]*|unset|set|--add|--replace-all|--edit|-e|edit)(${S}|$)" <<<"$m"; then continue; fi
  block "git config change to a hook-running key: $(head -c 80 <<<"$m")"
done < <(grep -Eio -- "${CMDW}git(${S}[^;&|]*)?${S}config(${S}[^;&|]*)?${S}(${GKEY})[^;&|]*" <<<"$rncmd" || true)

# Every role: no working-tree git change (or gh pr checkout / gh repo sync) in a main checkout.
GITW="${CMDW}git(${S}[^;&|]*)?${S}(checkout|switch|restore|reset|merge|pull|rebase|stash|apply|am|cherry-pick|revert|read-tree|checkout-index|update-index|bisect|mv|rm|filter-branch|filter-repo)(${S}|$)"
GHW="${CMDW}gh(${S}[^;&|]*)?${S}(pr${S}+checkout|repo${S}+sync)(${S}|$)"
if grep -Eq -- "$GITW|$GHW" <<<"$rncmd"; then
  if grep -Eq 'GIT_DIR|GIT_WORK_TREE|GIT_INDEX_FILE|--git-dir|--work-tree' <<<"$rncmd"; then block "git with a redirected work tree"; fi
  if grep -Eq "[(){}\`]|${CMDW}(popd|eval|xargs|exec|source|builtin|command|CDPATH)(${S}|=|$)|${CMDW}(ba|z|da|k)?sh${S}+-" <<<"$rncmd"; then
    for b in "${bases[@]}"; do if is_main "$b"; then block "git working-tree change that may reach the main checkout"; fi; done
  else
    segs="${rncmd//&&/$'\n'}"; segs="${segs//||/$'\n'}"; segs="${segs//;/$'\n'}"; segs="${segs//|/$'\n'}"; segs="${segs//&/$'\n'}"
    dir="$cwd"
    while IFS= read -r seg; do
      if [[ "$seg" =~ ^[[:space:]]*(cd|pushd)([[:space:]]+([^[:space:]]+))? ]]; then
        a="${BASH_REMATCH[3]}"
        if [ -z "$a" ]; then dir="$HOME"; elif [[ "$a" == -* ]]; then dir=""; else dir="$(xpath "$a" "$dir")" || dir=""; fi
        continue
      fi
      if grep -Eq "${CMDW}(cd|pushd)(${S}|$)" <<<"$seg"; then dir=""; fi
      grep -Eq -- "$GITW|$GHW" <<<"$seg" || continue
      tgt="$dir"; c="$(grep -oE -- "${S}-C${S}*[^[:space:]]+" <<<"$seg" | tail -n 1 | sed -E 's/^[[:space:]]*-C[[:space:]]*//' || true)"
      if [ -n "$c" ]; then tgt="$(xpath "$c" "$dir")" || tgt=""; fi
      if is_main "$tgt"; then block "git working-tree change in the main checkout: $(head -c 80 <<<"$seg")"; fi
    done <<<"$segs"
  fi
fi

# ---- OPS-193: whole-folder and archive writes into a main checkout (every role) ----
# Heredoc bodies are text, not commands. Redirections go first so `patch -p1 < x.diff` has no stray operand.
ncode="$(sed -E "s/\\\\[()]|'[()]'|\"[()]\"/ /g" <<<"$code" | tr -d "\"'\\\\" | sed -E 's/[0-9&]*(<+-?|>+[|&]?)[[:space:]]*[^[:space:];&|<>()]*//g')"
# A command whose folder the guard cannot follow (subshell, eval, sh -c ...) checks relative targets against every base.
complex=0
if grep -Eq "[()\`]|${CMDW}(popd|eval|xargs|exec|source|builtin|command|CDPATH)(${S}|=|$)|${CMDW}(ba|z|da|k)?sh${S}+-" <<<"$ncode"; then complex=1; fi
# hits_main <token> <dir> -> 0 if the token, taken from dir (and from every base when complex), is in a main checkout.
hits_main() {
  local b
  is_main "$1" "$2" && return 0
  [[ "$1" == /* || "$1" == "~"* || "$1" == '$HOME'* || "$1" == '${HOME}'* ]] && return 1
  [ "$complex" = 1 ] || return 1
  for b in "${bases[@]}"; do is_main "$1" "$b" && return 0; done
  return 1
}
# route_targets <name> <args...> -> prints each folder or file the command writes (one per line), or nothing.
route_targets() {
  local n="$1" a ops=() tdir="" dflag=0 rec=0 mode="" dirs=() nxt="" find_act=0 starts=1 nstart=0 dry=0 lst=0; shift
  case "$n" in cp|gcp|ditto|rsync|install|ginstall|tar|gtar|bsdtar|unzip|patch|gpatch|find|gfind) ;; *) return 0 ;; esac
  [ "$n" = ditto ] && rec=1
  # A word starting with # is a shell comment: drop it and what follows, and treat every operand before it as a
  # possible destination (strict), since the last operand is no longer a destination the guard can tell.
  local args=() strict="${RT_STRICT:-0}" k c rest val
  for a in "$@"; do [[ "$a" == "#"* ]] && { strict=1; break; }; args+=("$a"); done
  for a in "${args[@]+"${args[@]}"}"; do
    if [ -n "$nxt" ]; then case "$nxt" in t) tdir="$a" ;; d) dirs+=("$a") ;; o) ops+=("$a") ;; esac; nxt=""; continue; fi
    case "$n" in
      cp|gcp|ditto|rsync)
        # rsync accepts options after operands: one there means the last operand may not be the destination (strict).
        if [ "$n" = rsync ] && [[ "$a" == -* ]] && [ "${#ops[@]}" -gt 0 ]; then strict=1; fi
        case "$a" in --recursive|--archive) rec=1 ;; --target-directory=*) tdir="${a#*=}" ;; --target-directory) nxt=t ;;
          -t) [[ "$n" == *cp ]] && nxt=t ;; -t?*) if [[ "$n" == *cp ]]; then tdir="${a#-t}"; else rec=1; fi ;;
          --exclude|--include|--filter|--exclude-from|--include-from|--files-from|--rsh|--log-file|--temp-dir|--partial-dir|--backup-dir|--compare-dest|--copy-dest|--link-dest|--chmod|--chown|--max-size|--min-size|--bwlimit|--timeout|--port|--rsync-path|--suffix|--block-size|--usermap|--groupmap|--out-format|--info|--debug|--address|--sockopts|--password-file|--read-batch|--write-batch|--only-write-batch|--max-delete|--modify-window|--checksum-choice|--compress-level|--skip-compress|--iconv|--protocol|--stop-after|--stop-at|--outbuf|--config|--remote-option) [ "$n" = rsync ] && nxt=skip ;;
          --*) # rsync: a long option the guard does not know (an abbreviation like --exc or --rec) is strict and recursive
            if [ "$n" = rsync ] && [[ "$a" != *=* ]]; then case "$a" in
              --verbose|--delete|--dry-run|--progress|--compress|--times|--perms|--links|--update|--checksum|--stats|--human-readable|--itemize-changes|--partial|--inplace|--whole-file|--ignore-existing|--size-only|--prune-empty-dirs|--mkpath|--quiet|--no-*|--delete-*|--force|--copy-links|--hard-links|--owner|--group|--devices|--specials|--relative|--existing|--dirs|--one-file-system|--super|--xattrs|--acls|--executability|--sparse) ;;
              *) strict=1; rec=1 ;; esac; fi ;;
          -*) # a short cluster: -rt (cp: t takes the next word as DIR), -ae ssh (rsync: e, f, T, B, M take a value)
            rest="${a#-}"
            for ((k=0; k<${#rest}; k++)); do
              c="${rest:k:1}"; val="${rest:k+1}"
              case "$c" in
                [rRa]) rec=1 ;;
                t) if [[ "$n" == *cp ]]; then if [ -n "$val" ]; then tdir="$val"; else nxt=t; fi; break; fi ;;
                [efTBM]) if [ "$n" = rsync ]; then [ -n "$val" ] || nxt=skip; break; fi ;;
              esac
            done ;;
          *) ops+=("$a") ;; esac ;;
      install|ginstall)
        case "$a" in --target-directory=*) tdir="${a#*=}" ;; -t|--target-directory) nxt=t ;; -t?*) tdir="${a#-t}" ;;
          --directory) dflag=1 ;; -m|-o|-g|-S|--mode|--owner|--group|--suffix) nxt=skip ;; --*) ;;
          -*) # a short cluster: d (all operands are folders), D, and t (the next word, or the rest, is DIR)
            rest="${a#-}"
            for ((k=0; k<${#rest}; k++)); do
              c="${rest:k:1}"; val="${rest:k+1}"
              case "$c" in
                d) dflag=1 ;;
                t) if [ -n "$val" ]; then tdir="$val"; else nxt=t; fi; break ;;
                [mogSBf]) [ -n "$val" ] || nxt=skip; break ;;
              esac
            done ;;
          *) ops+=("$a") ;; esac ;;
      tar|gtar|bsdtar)
        case "$a" in --directory=*) dirs+=("${a#*=}") ;; -C|--directory) nxt=d ;; -C?*) dirs+=("${a#-C}") ;;
          --extract|--get) mode=x ;; --create|--list|--append|--update|--diff|--compare) [ "$mode" = x ] || mode=c ;;
          -f|--file|-T|--files-from|-X|--exclude-from) nxt=skip ;; --*) ;;
          *) if [[ "$a" == -* || ( -z "$mode" && "$a" =~ ^[A-Za-z]+$ && "$a" == "$1" ) ]]; then
               if [[ "$a" == *x* ]]; then mode=x; elif [[ "$a" =~ [ctrud] && "$mode" != x ]]; then mode=c; fi
             fi ;;
        esac ;;
      unzip)
        case "$a" in -d) nxt=d ;; -d?*) dirs+=("${a#-d}") ;; -[lvtpzZ]*) lst=1 ;; -x) break ;; *) ;; esac ;;
      patch|gpatch)
        case "$a" in --dry-run|--check) dry=1 ;; -d|--directory) nxt=d ;; --directory=*) dirs+=("${a#*=}") ;; -d?*) dirs+=("${a#-d}") ;;
          -o|--output) nxt=o ;; --output=*) ops+=("${a#*=}") ;; -o?*) ops+=("${a#-o}") ;;
          -i|-p|-D|-F|-B|-r|-V|-Y|-z|-g|--input|--strip|--ifdef|--fuzz|--prefix|--reject-file|--version-control|--basename-prefix|--suffix|--get) nxt=skip ;;
          -*) ;; *) ops+=("$a") ;; esac ;;
      find|gfind)
        case "$a" in -exec|-execdir|-ok|-okdir|-delete|-fprint|-fprint0|-fprintf|-fls) find_act=1; starts=0 ;;
          -*|'('|'!') starts=0 ;; '{}') ;;
          *) [ "$starts" = 1 ] && nstart=$((nstart+1))
             if [ "$starts" = 1 ] || [[ "$a" == /* || "$a" == "~"* || "$a" == '$HOME'* || "$a" == '${HOME}'* || "$a" == .* || "$a" == */* ]]; then ops+=("$a"); fi ;;
        esac ;;
    esac
  done
  case "$n" in
    cp|gcp|ditto|rsync)
      [ "$rec" = 1 ] || return 0
      if [ -n "$tdir" ]; then echo "$tdir"; return 0; fi
      if [ "$strict" = 1 ]; then [ "${#ops[@]}" -eq 0 ] || printf '%s\n' "${ops[@]}"; return 0; fi
      [ "${#ops[@]}" -ge 2 ] || return 0
      a="${ops[${#ops[@]}-1]}"; [[ "$n" == rsync && "$a" =~ ^[^/]*: ]] && return 0; echo "$a" ;;
    install|ginstall)
      if [ -n "$tdir" ]; then echo "$tdir"; elif [ "$dflag" = 1 ] || [ "$strict" = 1 ]; then [ "${#ops[@]}" -eq 0 ] || printf '%s\n' "${ops[@]}"
      elif [ "${#ops[@]}" -ge 2 ]; then echo "${ops[${#ops[@]}-1]}"; fi ;;
    tar|gtar|bsdtar)
      [ "$mode" = c ] && return 0
      if [ "${#dirs[@]}" -gt 0 ]; then printf '%s\n' "${dirs[@]}"; else echo .; fi ;;
    unzip)
      [ "$lst" = 1 ] && return 0
      if [ "${#dirs[@]}" -gt 0 ]; then printf '%s\n' "${dirs[@]}"; else echo .; fi ;;
    patch|gpatch)
      [ "$dry" = 1 ] && return 0
      if [ "${#dirs[@]}" -gt 0 ]; then printf '%s\n' "${dirs[@]}"; else echo .; fi
      [ "${#ops[@]}" -eq 0 ] || printf '%s\n' "${ops[@]}" ;;
    find|gfind)
      [ "$find_act" = 1 ] || return 0
      [ "$nstart" -gt 0 ] || echo .; [ "${#ops[@]}" -eq 0 ] || printf '%s\n' "${ops[@]}" ;;
  esac
}
segs="${ncode//&&/$'\n'}"; segs="${segs//||/$'\n'}"; segs="${segs//;/$'\n'}"; segs="${segs//|/$'\n'}"; segs="${segs//&/$'\n'}"
segs="${segs//(/$'\n'}"; segs="${segs//)/$'\n'}"; segs="${segs//\`/$'\n'}"
dir="$cwd"; chain=0; gbad=0; set -f
# gin: 0 when the tracked directory is a main checkout's .git folder or inside .git/hooks, or when a cd/pushd/popd
# left it unknown (cd -P, cd --, cd -, popd, a variable): unknown counts as inside (fail closed).
gin() { { [ "$chain" = 1 ] && [ -z "$dir" ]; } || { [ -n "$dir" ] && { is_git_internal "$dir/config" || is_git_internal "$dir/x"; }; }; }
while IFS= read -r seg; do
  read -ra w <<<"$seg"; [ "${#w[@]}" -gt 0 ] || continue
  if [[ "${w[0]}" == cd || "${w[0]}" == pushd ]]; then
    a="${w[1]:-}"; chain=1
    if [ -z "$a" ]; then dir="$HOME"; elif [[ "$a" == -* ]]; then dir=""; else dir="$(xpath "$a" "$dir")" || dir=""; fi
    gin && gbad=1
    continue
  fi
  if grep -Eq "${CMDW}(cd|pushd|popd)(${S}|$)" <<<"$seg"; then dir=""; chain=1; fi
  # A later non-read command runs from that directory, so a relative write lands inside it.
  if gin; then gbad=1; plain_read || { set +f; block "write from inside a main checkout's .git or .git/hooks folder, or after a cd the guard cannot follow"; }; fi
  # Skip assignments and wrappers (sudo, env, timeout 5, sh -c, ...) to reach the command word.
  i=0; wrapped=0
  while [ "$i" -lt "${#w[@]}" ]; do
    case "${w[$i]}" in
      [A-Za-z_]*=*) ;;
      '{'|'}'|function|sudo|env|command|builtin|exec|nohup|time|nice|then|do|else|if|while|until|'!'|xargs|timeout|*/env|sh|bash|zsh|dash|ksh|*/sh|*/bash|*/zsh) wrapped=1 ;;
      -*|[0-9]*) [ "$wrapped" = 1 ] || break ;;
      *) break ;;
    esac
    i=$((i+1))
  done
  [ "$i" -lt "${#w[@]}" ] || continue
  # A command word that is not a known data-only command may be a launcher (caffeinate, arch, env -u VAR ...):
  # check every later word that names a route command too (fail closed).
  # git, npm, pnpm and yarn are data-only unless a word can make them run a command (rebase --exec/-x, bisect run,
  # submodule foreach, -c, exec, dlx, run): then the rest is scanned like a launcher's.
  jend=$((${#w[@]}-1)); rts=0
  case "${w[$i]##*/}" in
    echo|printf|grep|egrep|fgrep|rg|cat|head|tail|wc|ls|gh|jq|sed|awk|which|type) jend="$i" ;;
    git|npm|pnpm|yarn) rts=1; jend="$i"; for ((j=i+1; j<${#w[@]}; j++)); do
      case "${w[$j]}" in exec|-x|--exec*|run|run-script|foreach|dlx|-c) jend=$((${#w[@]}-1)); break ;; esac; done ;;
  esac
  for ((j=i; j<=jend; j++)); do
    while IFS= read -r tg; do
      [ -n "$tg" ] || continue
      if hits_main "$tg" "$dir"; then set +f; block "whole-folder or archive write into the main checkout: $(head -c 80 <<<"$seg")"; fi
    done < <(RT_STRICT=$rts; [ "$j" -gt "$i" ] || RT_STRICT=0; export RT_STRICT; route_targets "${w[$j]##*[=!/]}" "${w[@]:j+1}")
  done
done <<<"$segs"
set +f
# A segment that is only a redirect has no words, so the loop never sees it: once the chain was inside (or lost
# track of) the directory, any redirect in the command blocks.
if [ "$gbad" = 1 ] && [[ "$code" == *">"* ]]; then plain_read || block "redirect after a cd into a main checkout's .git folder, or one the guard cannot follow"; fi
exit 0
