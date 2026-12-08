#!/usr/bin/env bash
# Mints a short-lived GitHub App installation token (App `saltylvn-build-factory`, OPS-46)
# scoped to ONE repo with only contents:write and pull_requests:write.
# Usage: agent-token.sh <owner/repo>   (prints the token on stdout, nothing else; never logs it)
# Config: ${FACTORY_CONFIG_DIR:-~/.config/factory}/app.env (FACTORY_APP_ID, FACTORY_APP_INSTALLATION_ID,
#         optional FACTORY_APP_KEY) and the private key (default agent-app.pem in the same folder).
# Caller: only breach-push.sh or breach-pr.sh in this same folder may run it (OPS-100). The agent guard's
#         text match can be dodged with wildcards or quotes, so this checks the parent process too.
# Exit: 2 bad input · 8 key/config missing or unreadable, or the API failed (fails closed) · 10 caller not allowed
set -euo pipefail

repo="${1:-}"
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "usage: agent-token.sh <owner/repo>" >&2; exit 2; }
die() { echo "agent-token: $1" >&2; exit 8; }

# Caller check (OPS-100). BEST-EFFORT, defence in depth only: a process cannot reliably prove its parent's
# identity to a same-user child in bash. The main controls are agent-guard.sh and each agent's tool list.
# What it checks about the parent process P (Linux: /proc; macOS: ps and lsof); any doubt is refused:
#   1. P's real executable is bash (not argv0, which `exec -a` sets);
#   2. P's argv0 has no whitespace (an `exec -a 'bash <dir>/breach-pr.sh'` spoof has some);
#   3. P's argv[1] and the script bash holds open (fd 255) are the same file: breach-push.sh or
#      breach-pr.sh in this folder (a `bash -c` with `exec 255<` has argv[1] = -c);
#   4. P's start-up environment is readable and has none of the variables that run caller code inside the
#      real ship script, or leak what it does, before its first line can refuse:
#      BASH_ENV, ENV (sourced at start-up; fd 255 is not open yet), BASH_FUNC_* (exported functions),
#      SHELLOPTS / BASHOPTS (e.g. xtrace from line 1) with PS4 (expanded with $(...) on every traced line;
#      xtrace alone would also print `token=...` to the caller) and BASH_XTRACEFD (where that trace goes),
#      LD_PRELOAD / LD_AUDIT / LD_LIBRARY_PATH / DYLD_* (the loader runs a library inside bash itself).
#      Not code: IFS (bash ignores it from the environment), PROMPT_COMMAND / PS0 / PS1 (interactive only).
# Not covered (follow-up): a caller that controls FACTORY_ROOT or PATH for the ship scripts.
refuse() { echo "agent-token: refused: only breach-push.sh or breach-pr.sh may mint the agent token ($1)" >&2; exit 10; }
self_dir="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" 2>/dev/null && pwd -P)" || refuse "own folder"
p="$PPID"
phys() { local f="$1" d; [[ "$f" == /* ]] || f="$pcwd/$f"; d="$(cd -P -- "$(dirname -- "$f")" 2>/dev/null && pwd -P)" || return 1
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
case "${open##*/}" in breach-push.sh|breach-pr.sh) ;; *) refuse "parent script" ;; esac
open="$(phys "$open")" && [[ "$open" == "$self_dir/"* ]] || refuse "parent script"
[[ "$(phys "$argv1")" == "$open" ]] || refuse "parent argv"
grep -q '^PATH=' <<<"$penv" || refuse "parent environment unreadable"
! grep -Eq '^(BASH_ENV|ENV|BASH_FUNC_[^=]*|SHELLOPTS|BASHOPTS|PS4|BASH_XTRACEFD|LD_PRELOAD|LD_AUDIT|LD_LIBRARY_PATH|DYLD_[A-Z_]*)=' <<<"$penv" \
  || refuse "parent environment"

cfg="${FACTORY_CONFIG_DIR:-$HOME/.config/factory}"
envf="$cfg/app.env"
[[ -r "$envf" ]] || die "app config missing or unreadable"
# Read values without sourcing the file (it is data, not code).
val() { sed -n "s/^$1=[\"']\{0,1\}\([^\"']*\)[\"']\{0,1\}[[:space:]]*\$/\1/p" "$envf" | tail -1; }
app_id="$(val FACTORY_APP_ID)"; inst="$(val FACTORY_APP_INSTALLATION_ID)"; key="$(val FACTORY_APP_KEY)"
[[ "$app_id" =~ ^[0-9]+$ && "$inst" =~ ^[0-9]+$ ]] || die "app id or installation id missing in app config"
key="${key:-$cfg/agent-app.pem}"; key="${key/#\~/$HOME}"
[[ -f "$key" && -r "$key" ]] || die "private key missing or unreadable"

b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '=\n'; }
now="$(date +%s)"
header="$(printf '%s' '{"alg":"RS256","typ":"JWT"}' | b64url)" || die "jwt encode failed"
payload="$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' $((now - 60)) $((now + 540)) "$app_id" | b64url)" || die "jwt encode failed"
sig="$(printf '%s.%s' "$header" "$payload" | openssl dgst -sha256 -sign "$key" -binary 2>/dev/null | b64url)" \
  || die "jwt signing failed"
[[ -n "$sig" ]] || die "jwt signing failed"

body="$(jq -cn --arg r "${repo#*/}" '{repositories: [$r], permissions: {contents: "write", pull_requests: "write"}}')"
# The JWT goes in on stdin as a header (-H @-), so it never shows in the process list.
resp="$(printf 'Authorization: Bearer %s.%s.%s\n' "$header" "$payload" "$sig" \
  | curl -sS --fail --max-time 20 -X POST -H @- \
      -H 'Accept: application/vnd.github+json' -H 'X-GitHub-Api-Version: 2022-11-28' \
      --data "$body" "https://api.github.com/app/installations/$inst/access_tokens" 2>/dev/null)" \
  || die "GitHub API error minting the installation token"
token="$(jq -er '.token | select(type == "string" and length > 0)' <<<"$resp" 2>/dev/null)" \
  || die "no token in the GitHub API response"
printf '%s\n' "$token"
