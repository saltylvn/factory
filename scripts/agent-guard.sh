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
#   body with [Sentinel] (inline, heredoc, --body-file/-F/--input/=@ file, Linear save_comment). A post (gh pr/issue
#   comment, gh api with fields) must be one plain command: body inline, from a heredoc, or from a readable file.
# - Every role, Sentinel included: no edit of an existing review or review comment (updatePullRequestReview*,
#   REST reviews/<id> or pulls/comments/<id>), no gh alias/extension and no git alias (they hide a command).
# - Every role: never write ops/dispatch.env or ops/risky-paths.txt in the main checkout ($HOME/Builder and
#   $FACTORY_ROOT): Edit/Write/NotebookEdit by resolved path, Bash by name, glob, symlink or hardlink (only a single
#   plain read such as cat/grep may name them); no working-tree git change (checkout, switch, restore, merge, pull,
#   stash, ...) or gh pr checkout / gh repo sync there. A Breacher worktree copy stays writable (PR + risk check).
# Text matching has limits (an escape or variable can dodge it): the merge gate's own checks are the second layer.
# Linear MCP calls reach this hook only through an agent file matcher "mcp__.*__save_comment"; inline skill runs
# have no hook at all.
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
# text_forbidden <text> -> 0 if it names a review mutation, starts a body with [Sentinel] (also after a quote or =),
# or carries an escape that could spell either (\uXXXX, \x5b, \133).
text_forbidden() {
  grep -q 'PullRequestReview' <<<"$1" || grep -Eiq -- "(^|[=@\"'({]|--body[[:space:]]+)${SIG}" <<<"$1" \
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
  mcp__*__save_comment)
    [ "$role" = "sentinel" ] && exit 0
    body="$(jq -er '.tool_input.body | strings' <<<"$input" 2>/dev/null)" || block "save_comment with unreadable body"
    if starts_sentinel "$body"; then block "save_comment signed [Sentinel] (only Sentinel signs as Sentinel)"; fi
    exit 0 ;;
  Write|Edit|NotebookEdit)
    key=file_path; [ "$tool" = "NotebookEdit" ] && key=notebook_path
    path="$(jq -er --arg k "$key" '.tool_input[$k] | select(type == "string" and length > 0)' <<<"$input" 2>/dev/null)" \
      || block "$tool with unreadable path"
    preal="$(resolve "$path")" || block "$tool with unresolvable path: $(head -c 120 <<<"$path")"
    if is_protected "$preal"; then block "$tool on main checkout config: $(head -c 120 <<<"$path")"; fi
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
hd_op='(^|[^<])<<(-?)([^<].*|$)'; hdq=""
while IFS= read -r l || [ -n "$l" ]; do
  if [ -n "$hdq" ]; then
    cur="${hdq%%$'\n'*}"; tl="$l"; [ "${cur%%|*}" = 1 ] && tl="${tl#"${tl%%[!$'\t']*}"}"
    if [ "$tl" = "${cur#*|}" ]; then hdq="${hdq#*$'\n'}"; fi
    continue
  fi
  rl="$l"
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
# OPS-239: the subcommand also ends at ) ; & | quotes etc., so "$(git push)" is not missed.
git_sub() { echo "${B}git(${S}[^;&|]*)?${S}($1)([^[:alnum:]_./-]|$)"; }
gh_sub()  { echo "${B}gh(${S}[^;&|]*)?${S}($1)([^[:alnum:]_./-]|$)"; }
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
    h1="${l1/"${BASH_REMATCH[0]}"/ }"; nlt="${l1//[^<]/}"; q1="${h1//[^\']/}"; q2="${h1//[^\"]/}"
    if [ "$(sed $'s/^\t*//' <<<"$lastl")" = "$d" ] && ! grep -qx $'\t*'"$d" <<<"$bd" && ! grep -q '\\$' <<<"$l1" \
       && [ "${#nlt}" -eq 2 ] && [ $(( ${#q1} % 2 )) -eq 0 ] && [ $(( ${#q2} % 2 )) -eq 0 ] \
       && ! grep -q '[#\\;&|<>$`()]' <<<"$h1" \
       && grep -Eq "^${S}*gh${S}+pr${S}+(review|comment)${S}" <<<"$h1" && grep -Eq -- "${S}--body-file${S}+-(${S}|\$)" <<<"$h1"; then rcmd="$l1"; fi
  fi
fi
for r in "${rules[@]}"; do
  if grep -Eq -- "$r" <<<"$rcmd"; then block "$(head -c 80 <<<"$cmd")"; fi
done
for r in "${key_rules[@]}" "${logs_rules[@]}"; do
  if grep -Eq -- "$r" <<<"$cmd"; then block "$(head -c 80 <<<"$cmd")"; fi
done

# OPS-242 scope: no role may set the token scripts' test overrides (factory#79 depends on it): assignment prefix, export,
# env, declare -x, inside sh -c / eval (any text), also with quotes spliced in. Reading the variable stays allowed.
FOV='FACTORY_(TESTING|GH_OWNER|CONFIG_DIR|ROOT|RUN_DIR)'
fo_ncmd="$(tr -d "\"'\\\\" <<<"$cmd")"
for r in "(^|[^[:alnum:]_])${FOV}([+:]?=)" "${B}(export|declare|typeset|readonly)${S}+([^;&|]*${S})?${FOV}([^[:alnum:]_]|$)"; do
  if grep -Eq -- "$r" <<<"$cmd" || grep -Eq -- "$r" <<<"$fo_ncmd"; then block "sets a Factory test override: $(head -c 80 <<<"$cmd")"; fi
done

# ---- OPS-165 ----
ncmd="$(tr -d "\"'\\\\" <<<"$cmd")"   # quotes and backslashes removed: g''h, update''PullRequestReview
CMDW='(^|[^[:alnum:]_.-])'           # a command word, also after a path (/usr/bin/git)
both() { grep -Eiq -- "$1" <<<"$cmd" || grep -Eiq -- "$1" <<<"$ncmd"; }

# Every role, Sentinel included: no edit of an existing review or review comment; no alias that hides a command.
for r in "updatePullRequestReview" "pulls/[^[:space:]]*reviews/[0-9]" "pulls/comments/[0-9]" \
         "${CMDW}gh(${S}[^;&|]*)?${S}(alias|extension|ext)(${S}|$)" "${CMDW}git(${S}[^;&|]*)?${S}[^;&|]*alias\\."; do
  if both "$r"; then block "review edit or alias: $(head -c 80 <<<"$cmd")"; fi
done

if [ "$role" != "sentinel" ]; then
  for r in "${CMDW}gh(${S}[^;&|]*)?${S}pr(${S}[^;&|]*)?${S}review(${S}|$)" "pulls/[^[:space:]/]+/reviews" "PullRequestReview" \
           "(api|uploads)\\.github\\.com" "${CMDW}gh(${S}[^;&|]*)?${S}auth(${S}|$)" "issues/comments/[0-9]" "--(edit|delete)-last" \
           "(^|[=@\"'({]|--body${S}+|-b${S}+)${SIG}" '\\(x5[bB]|133|u005[bB]|U0000005[bB])' \
           "-[[:alnum:]]*b(=|${S}*)${SIG}"; do   # round 2: attached -b[Sentinel] / -b=[Sentinel]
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
      if file_forbidden "$bf" "$isjson"; then block "post: body file signed [Sentinel], a review mutation, an escape or bad JSON"; fi
    done < <(grep -oE -- "(--body-file|--input|--field)(=|${S}+)[^[:space:]]+|(^|${S})-[[:alnum:]]*F${S}*[^[:space:]]+|=@[^[:space:]]+" <<<"$head1" || true)
  fi
fi

# Every role: ops/dispatch.env and ops/risky-paths.txt of the main checkout change only through a merged PR.
# bases: where a relative path may land (the cwd, every cd/pushd target, every -C folder).
bases=("$cwd")
while IFS= read -r m; do
  [ -n "$m" ] || continue
  b="$(sed -E 's/^.*(cd|pushd|-C)[[:space:]]*//' <<<"$m")"; b="$(xpath "$b" "$cwd")" || b=""; bases+=("$b")
done < <(grep -oE -- "(${CMDW}(cd|pushd)${S}+|${S}-C${S}*)[^[:space:];&|)]+" <<<"$ncmd" || true)
PNAME='dispatch\.env|risky-paths\.txt|(dispatch|risky)[^[:space:]/]*[*?[{]|ops/[^[:space:]]*[*?[{]|^(\./)?ops/?$'
unsafe=0
while IFS= read -r tk; do
  [ -n "$tk" ] || continue
  named=0; grep -Eq -- "$PNAME" <<<"$tk" && named=1
  if [[ "$tk" == /* || "$tk" == "~"* || "$tk" == '$HOME'* || "$tk" == '${HOME}'* ]]; then tb=("")
  elif [[ "$tk" == -* ]]; then [ "$named" = 1 ] && unsafe=1; continue
  else tb=("${bases[@]}"); fi
  for b in "${tb[@]}"; do
    if p="$(xpath "$tk" "$b")"; then
      if is_protected "$p" dir; then unsafe=1; elif [ "$named" = 1 ] && ! in_worktrees "$p"; then unsafe=1; fi
    elif [ "$named" = 1 ]; then unsafe=1; fi
  done
done < <(tr ';&|<>()=,`' ' ' <<<"$ncmd" | tr -s '[:space:]' '\n')
if [ "$unsafe" = 1 ]; then
  { [[ "$cmd" != *$'\n'* ]] && grep -Eq "^[[:space:]]*(cat|head|tail|grep|egrep|fgrep|wc|ls|stat|file|diff|cmp)([[:space:]][^;&|<>\$\`()]*)?$" <<<"$cmd"; } \
    || block "main checkout config (ops/dispatch.env, ops/risky-paths.txt) changes only by a merged PR"
fi

# Every role: no working-tree git change (or gh pr checkout / gh repo sync) in a main checkout.
GITW="${CMDW}git(${S}[^;&|]*)?${S}(checkout|switch|restore|reset|merge|pull|rebase|stash|apply|am|cherry-pick|revert|read-tree|checkout-index|update-index|bisect|mv|rm|filter-branch|filter-repo)(${S}|$)"
GHW="${CMDW}gh(${S}[^;&|]*)?${S}(pr${S}+checkout|repo${S}+sync)(${S}|$)"
if grep -Eq -- "$GITW|$GHW" <<<"$ncmd"; then
  if grep -Eq 'GIT_DIR|GIT_WORK_TREE|GIT_INDEX_FILE|--git-dir|--work-tree' <<<"$ncmd"; then block "git with a redirected work tree"; fi
  if grep -Eq "[(){}\`]|${CMDW}(popd|eval|xargs|exec|source|builtin|command|CDPATH)(${S}|=|$)|${CMDW}(ba|z|da|k)?sh${S}+-" <<<"$ncmd"; then
    for b in "${bases[@]}"; do if is_main "$b"; then block "git working-tree change that may reach the main checkout"; fi; done
  else
    segs="${ncmd//&&/$'\n'}"; segs="${segs//||/$'\n'}"; segs="${segs//;/$'\n'}"; segs="${segs//|/$'\n'}"; segs="${segs//&/$'\n'}"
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
exit 0
