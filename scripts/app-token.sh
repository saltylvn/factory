#!/usr/bin/env bash
# Mints a short-lived (1 hour, GitHub's fixed lifetime) GitHub App installation token for ONE role (OPS-176;
# generalises the breacher-only skills/breach/scripts/ token script of OPS-46), scoped to ONE repo and the
# role's minimum permissions. Prints the token on stdout, nothing else; never logs it or the key.
# Usage: app-token.sh <role> <owner/repo>
# Roles and what they may do (least privilege):
#   breacher  contents:write  pull_requests:write   callers: breach-push.sh, breach-pr.sh
#   sentinel  contents:read   pull_requests:write   callers: skills/sentinel/scripts/review.sh (arrives with Identities 2)
#   merger    contents:write  pull_requests:write   callers: skills/dispatch/scripts/merge-gate.sh
# Other roles (commander, overwatch, planner, recon) have no GitHub App token: exit 2.
# Config in ${FACTORY_CONFIG_DIR:-~/.config/factory}: breacher uses app.env + agent-app.pem (unchanged);
#   other roles use app-<role>.env + app-<role>.pem. The .env holds FACTORY_APP_ID, FACTORY_APP_INSTALLATION_ID,
#   optional FACTORY_APP_KEY (path to the key).
# Caller check (OPS-100): the parent process must be bash running one of the role's allowlisted scripts at its
#   exact path under this checkout. The agent guard's text match can be dodged with wildcards or quotes, so this
#   checks the parent process too.
# Trusted root (OPS-236): the checkout this script lives in must be the MAIN checkout (git common dir's parent,
#   never a path under _worktrees/), and the caller script and this script must be tracked by git, not symlinks,
#   and byte-identical to origin/main's copy (hash compare, no network). Else exit 10.
# Test-only overrides (OPS-241): FACTORY_GH_OWNER, FACTORY_CONFIG_DIR, FACTORY_ROOT and FACTORY_RUN_DIR are honoured
#   only when FACTORY_TESTING=1; otherwise they are ignored (unset). Under FACTORY_TESTING a checkout that is not a git
#   repo skips the git checks (test fixtures). GUARD TICKET NOTE: add FACTORY_TESTING and those four names to the
#   agent guard's parent-environment denylist (scripts/agent-guard.sh is not edited here).
# Exit: 2 bad input · 8 key/config missing or unreadable, or the API failed (fails closed) · 10 caller not allowed
set -euo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
[[ "${FACTORY_TESTING:-}" == 1 ]] || unset FACTORY_GH_OWNER FACTORY_CONFIG_DIR FACTORY_ROOT FACTORY_RUN_DIR

role="${1:-}"; repo="${2:-}"
usage() { echo "usage: app-token.sh <role> <owner/repo>" >&2; exit 2; }
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || usage
# The installation decides the account; this only rejects a repo that is not the Factory owner's (override for tests).
[[ "${repo%%/*}" == "${FACTORY_GH_OWNER:-saltylvn}" ]] || usage
case "$role" in
  breacher) perms='{"contents":"write","pull_requests":"write"}'
            allowed="skills/breach/scripts/breach-push.sh skills/breach/scripts/breach-pr.sh"
            envname=app.env; keyname=agent-app.pem ;;
  sentinel) perms='{"contents":"read","pull_requests":"write"}'
            allowed="skills/sentinel/scripts/review.sh"
            envname=app-sentinel.env; keyname=app-sentinel.pem ;;
  merger)   perms='{"contents":"write","pull_requests":"write"}'
            allowed="skills/dispatch/scripts/merge-gate.sh"
            envname=app-merger.env; keyname=app-merger.pem ;;
  *) usage ;;
esac
die() { echo "app-token: $1" >&2; exit 8; }

# Caller check. BEST-EFFORT, defence in depth only: a process cannot reliably prove its parent's identity to a
# same-user child in bash. The main controls are agent-guard.sh and each agent's tool list.
# What it checks about the parent process P (Linux: /proc; macOS: ps and lsof); any doubt is refused:
#   1. P's real executable is bash (not argv0, which `exec -a` sets);
#   2. P's argv0 has no whitespace (an `exec -a 'bash <dir>/breach-pr.sh'` spoof has some);
#   3. P's argv[1] and the script bash holds open (fd 255) are the same file, and it is one of this role's
#      allowed scripts under this checkout (a `bash -c` with `exec 255<` has argv[1] = -c);
#   4. P's start-up environment is readable and has none of the variables that run caller code inside the
#      real ship script, or leak what it does, before its first line can refuse:
#      BASH_ENV, ENV (sourced at start-up; fd 255 is not open yet), BASH_FUNC_* (exported functions),
#      SHELLOPTS / BASHOPTS (e.g. xtrace from line 1) with PS4 (expanded with $(...) on every traced line;
#      xtrace alone would also print `token=...` to the caller) and BASH_XTRACEFD (where that trace goes),
#      LD_PRELOAD / LD_AUDIT / LD_LIBRARY_PATH / DYLD_* (the loader runs a library inside bash itself).
#      Not code: IFS (bash ignores it from the environment), PROMPT_COMMAND / PS0 / PS1 (interactive only).
# Not covered (follow-up): a caller that controls FACTORY_ROOT or PATH for the ship scripts.
refuse() { echo "app-token: refused: $role token: caller not allowed ($1)" >&2; exit 10; }
root="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd -P)" || refuse "own folder"
# Trusted root (OPS-236). The main checkout is the parent of git's common dir (a worktree shares it).
common="$(cd -P -- "$root" && cd -P -- "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P)" || common=""
git_trust=""
if [[ -n "$common" ]]; then
  [[ "$common" == */.git ]] || refuse "not a normal checkout"
  [[ "$root" == "${common%/.git}" && "$root/" != */_worktrees/* ]] || refuse "this script is not in the main checkout"
  git_trust=1
else
  [[ "${FACTORY_TESTING:-}" == 1 ]] || refuse "not in a git checkout"
fi
# trusted <repo-relative path> <abs file> : tracked, not a symlink, identical to origin/main's copy
trusted() { local h w
  git -C "$root" ls-files --error-unmatch -- "$1" >/dev/null 2>&1 && [[ -f "$2" && ! -L "$2" ]] \
    && h="$(git -C "$root" hash-object -- "$2" 2>/dev/null)" && w="$(git -C "$root" rev-parse -q --verify "origin/main:$1" 2>/dev/null)" \
    && [[ -n "$h" && "$h" == "$w" ]]; }
p="$PPID"
phys() { local f="$1" d; [[ "$f" == /* ]] || f="$pcwd/$f"; d="$(cd -P -- "$(dirname "$f")" 2>/dev/null && pwd -P)" || return 1
         [[ -f "$d/${f##*/}" ]] && printf '%s/%s\n' "$d" "${f##*/}"; }
if [[ -d "/proc/$p" ]]; then
  exe="$(readlink "/proc/$p/exe" 2>/dev/null)" || refuse "parent executable"
  pcwd="$(readlink "/proc/$p/cwd" 2>/dev/null)" || refuse "parent cwd"
  open="$(readlink "/proc/$p/fd/255" 2>/dev/null)" || refuse "parent script fd"
  argv0="$(tr '\0' '\n' < "/proc/$p/cmdline" 2>/dev/null | sed -n 1p)"
  argv1="$(tr '\0' '\n' < "/proc/$p/cmdline" 2>/dev/null | sed -n 2p)"
  penv="$(tr '\0' '\n' < "/proc/$p/environ" 2>/dev/null)" || refuse "parent environment"
else
  lsofn() { lsof -a -p "$p" -d "$1" -Fn 2>/dev/null | sed -n 's/^n//p' | head -1; }
  exe="$(lsofn txt)"; pcwd="$(lsofn cwd)"; open="$(lsofn 255)"
  argv0="$(ps -o comm= -p "$p" 2>/dev/null)" || refuse "parent argv0"   # macOS comm = the full argv0
  args="$(ps -o args= -p "$p" 2>/dev/null)" || refuse "parent args"
  [[ "$args" == "$argv0 "* ]] || refuse "parent args"
  argv1="${args#"$argv0 "}"; argv1="${argv1%% *}"                         # a path with spaces fails closed
  penv="$(ps -E -ww -o command= -p "$p" 2>/dev/null | tr ' ' '\n')" || refuse "parent environment"
fi
[[ "${exe##*/}" =~ ^bash(-[0-9.]+)?$ ]] || refuse "parent is not bash"
[[ -n "$argv0" && ! "$argv0" =~ [[:space:]] ]] || refuse "parent argv0"
[[ "$pcwd" == /* && "$open" == /* && -n "$argv1" ]] || refuse "parent script"
open="$(phys "$open")" || refuse "parent script"
ok=""; for a in $allowed; do [[ "$open" == "$root/$a" ]] && ok=1; done
[[ -n "$ok" ]] || refuse "parent script"
if [[ -n "$git_trust" ]]; then
  a1="$argv1"; [[ "$a1" == /* ]] || a1="$pcwd/$a1"
  [[ ! -L "$a1" ]] || refuse "caller is a symlink"
  trusted "${open#"$root/"}" "$open" || refuse "caller not tracked or changed against origin/main"
  trusted scripts/app-token.sh "$root/scripts/app-token.sh" || refuse "token script changed against origin/main"
fi
[[ "$(phys "$argv1")" == "$open" ]] || refuse "parent argv"
grep -q '^PATH=' <<<"$penv" || refuse "parent environment unreadable"
! grep -Eq '^(BASH_ENV|ENV|BASH_FUNC_[^=]*|SHELLOPTS|BASHOPTS|PS4|BASH_XTRACEFD|LD_PRELOAD|LD_AUDIT|LD_LIBRARY_PATH|DYLD_[A-Z_]*)=' <<<"$penv" \
  || refuse "parent environment"

cfg="${FACTORY_CONFIG_DIR:-$HOME/.config/factory}"
envf="$cfg/$envname"
[[ -r "$envf" ]] || die "app config missing or unreadable"
# Secrets files must not be readable by group or others (mode 600): ls -l columns 5-10 must be "------".
private() { [[ "$(ls -ld "$1" 2>/dev/null | cut -c5-10)" == "------" ]]; }
private "$envf" || die "app config permissions too open (chmod 600)"
# Read values without sourcing the file (it is data, not code).
val() { sed -n "s/^$1=[\"']\{0,1\}\([^\"']*\)[\"']\{0,1\}[[:space:]]*\$/\1/p" "$envf" | tail -1; }
app_id="$(val FACTORY_APP_ID)"; inst="$(val FACTORY_APP_INSTALLATION_ID)"; key="$(val FACTORY_APP_KEY)"
[[ "$app_id" =~ ^[0-9]+$ && "$inst" =~ ^[0-9]+$ ]] || die "app id or installation id missing in app config"
key="${key:-$cfg/$keyname}"; key="${key/#\~/$HOME}"
[[ -f "$key" && -r "$key" ]] || die "private key missing or unreadable"
private "$key" || die "private key permissions too open (chmod 600)"

b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '=\n'; }
now="$(date +%s)"
header="$(printf '%s' '{"alg":"RS256","typ":"JWT"}' | b64url)" || die "jwt encode failed"
payload="$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' $((now - 60)) $((now + 540)) "$app_id" | b64url)" || die "jwt encode failed"
sig="$(printf '%s.%s' "$header" "$payload" | openssl dgst -sha256 -sign "$key" -binary 2>/dev/null | b64url)" \
  || die "jwt signing failed"
[[ -n "$sig" ]] || die "jwt signing failed"

body="$(jq -cn --arg r "${repo#*/}" --argjson p "$perms" '{repositories: [$r], permissions: $p}')"
# The JWT goes in on stdin as a header (-H @-), so it never shows in the process list.
resp="$(printf 'Authorization: Bearer %s.%s.%s\n' "$header" "$payload" "$sig" \
  | curl -sS --fail --max-time 20 -X POST -H @- \
      -H 'Accept: application/vnd.github+json' -H 'X-GitHub-Api-Version: 2022-11-28' \
      --data "$body" "https://api.github.com/app/installations/$inst/access_tokens" 2>/dev/null)" \
  || die "GitHub API error minting the installation token"
token="$(jq -er '.token | select(type == "string" and length > 0)' <<<"$resp" 2>/dev/null)" \
  || die "no token in the GitHub API response"
printf '%s\n' "$token"
