#!/usr/bin/env bash
# Mints a short-lived (1 hour, GitHub's fixed lifetime) GitHub App installation token for ONE role (OPS-176;
# generalises the breacher-only skills/breach/scripts/ token script of OPS-46), scoped to ONE repo and the
# role's minimum permissions. Prints the token on stdout, nothing else; never logs it or the key.
# Usage: app-token.sh <role> <owner/repo>
# Roles and what they may do (least privilege):
#   breacher  contents:write  pull_requests:write   callers: breach-push.sh, breach-pr.sh
#   sentinel  contents:read   pull_requests:write   callers: skills/sentinel/scripts/review.sh (arrives with Identities 2)
#   merger    contents:write  pull_requests:write   callers: skills/dispatch/scripts/merge-gate.sh
#   dispatch  issues:write    (labels, comments, issues, milestones, dependencies)   callers: skills/dispatch/scripts/queue-github-write.sh
# Other roles (commander, overwatch, planner, recon) have no GitHub App token: exit 2.
# Config in ${FACTORY_CONFIG_DIR:-~/.config/factory}: breacher uses app.env + agent-app.pem (unchanged);
#   other roles use app-<role>.env + app-<role>.pem. The .env holds FACTORY_APP_ID, FACTORY_APP_INSTALLATION_ID,
#   optional FACTORY_APP_KEY (path to the key: absolute, ~/, $HOME/ or ${HOME}/, or relative to the config folder).
# Caller check (OPS-100): the parent process must be bash running one of the role's allowlisted scripts at its
#   exact path under this checkout. The agent guard's text match can be dodged with wildcards or quotes, so this
#   checks the parent process too.
# Trusted code (OPS-236): the caller, this script and scripts/trust-check.sh must be byte-identical to GitHub main's
#   copies (gh api, fixed repo and ref, hardened git, no local refs; see trust-check.sh) and not under _worktrees/. Else exit 10.
# Test-only overrides (OPS-241): FACTORY_GH_OWNER, FACTORY_CONFIG_DIR, FACTORY_ROOT and FACTORY_RUN_DIR are honoured
#   only when FACTORY_TESTING=1; otherwise they are ignored (unset). Also unless FACTORY_TESTING=1 (OPS-244): PATH is fixed and
#   GH_*, GITHUB_*TOKEN, proxy and CA-bundle variables are scrubbed. GUARD TICKET NOTE: add FACTORY_TESTING, those four names and
#   the scrubbed names to the agent guard's parent-environment denylist (scripts/agent-guard.sh is not edited here; follow-up).
# Exit: 2 bad input · 8 key/config missing or unreadable, or the API failed (fails closed) · 10 caller not allowed
set -euo pipefail
# Fixed PATH and scrubbed environment (OPS-244), unless FACTORY_TESTING=1: no caller PATH shim, and no GH_*, GITHUB_*TOKEN,
# proxy or CA-bundle variable can redirect gh or curl. Tests need their stubs on PATH, hence the flag.
if [[ "${FACTORY_TESTING:-}" != 1 ]]; then
  PATH=/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin; export PATH
  for v in $(compgen -e GH_) GITHUB_TOKEN GITHUB_ENTERPRISE_TOKEN HTTPS_PROXY https_proxy HTTP_PROXY http_proxy ALL_PROXY all_proxy NO_PROXY no_proxy SSL_CERT_FILE SSL_CERT_DIR CURL_CA_BUNDLE REQUESTS_CA_BUNDLE CURL_HOME OPENSSL_CONF OPENSSL_MODULES SSLKEYLOGFILE \
           XDG_CONFIG_HOME XDG_CONFIG_DIRS XDG_DATA_HOME XDG_CACHE_HOME XDG_STATE_HOME; do unset "$v"; done
  # HOME from the user database, not the environment: gh and curl read config under it (a planted gh config can set
  # http_unix_socket or api_host). macOS: dscl; Linux: getent.
  u="$(id -un)"; h="$(dscl . -read "/Users/$u" NFSHomeDirectory 2>/dev/null | sed -n 's/^NFSHomeDirectory: //p')" || h=""
  [[ -n "$h" ]] || h="$(getent passwd "$u" 2>/dev/null | cut -d: -f6)" || h=""
  [[ "$h" == /* && -d "$h" ]] || { echo "app-token: cannot read the home folder from the user database" >&2; exit 8; }
  HOME="$h"; export HOME
fi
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
  dispatch) perms='{"issues":"write"}'
            allowed="skills/dispatch/scripts/queue-github-write.sh"
            envname=app-dispatch.env; keyname=app-dispatch.pem ;;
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
[[ "$(phys "$argv1")" == "$open" ]] || refuse "parent argv"
grep -q '^PATH=' <<<"$penv" || refuse "parent environment unreadable"
! grep -Eq '^(BASH_ENV|ENV|BASH_FUNC_[^=]*|SHELLOPTS|BASHOPTS|PS4|BASH_XTRACEFD|LD_PRELOAD|LD_AUDIT|LD_LIBRARY_PATH|DYLD_[A-Z_]*)=' <<<"$penv" \
  || refuse "parent environment"
# Trusted code only (OPS-236): the caller, this script and the helper must be byte-identical to the copies merged on
# GitHub main (scripts/trust-check.sh: fixed repo/ref, hardened git, no local refs). A symlink caller is refused too.
a1="$argv1"; [[ "$a1" == /* ]] || a1="$pcwd/$a1"
[[ ! -L "$a1" ]] || refuse "caller is a symlink"
m="$(bash "$root/scripts/trust-check.sh" "$open" "$root/scripts/app-token.sh" "$root/scripts/trust-check.sh" 2>&1)" \
  || refuse "${m#trust-check: refused: }"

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
# Key path (OPS-108): a leading ~/, $HOME/ or ${HOME}/ means the home folder; a relative path is under the config
# folder. Plain string matching only: no other expansion, no eval, no sourcing. Errors name the resolved path
# (a path is not a secret), never the key's contents.
key="${key:-$keyname}"
# The quoted ~/ is matched as literal text on purpose.
# shellcheck disable=SC2088
case "$key" in
  '~/'*)       key="$HOME/${key#'~/'}" ;;
  '$HOME/'*)   key="$HOME/${key#'$HOME/'}" ;;
  '${HOME}/'*) key="$HOME/${key#'${HOME}/'}" ;;
  /*)          ;;
  *)           key="$cfg/${key#./}" ;;
esac
[[ -f "$key" && -r "$key" ]] || die "private key missing or unreadable: $key"
private "$key" || die "private key permissions too open (chmod 600): $key"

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
  | curl -q -sS --max-time 20 -X POST -H @- \
      -H 'Accept: application/vnd.github+json' -H 'X-GitHub-Api-Version: 2022-11-28' \
      --data "$body" "https://api.github.com/app/installations/$inst/access_tokens" 2>/dev/null)" \
  || die "GitHub API error minting the installation token (no response)"
# No --fail, so an error answer is read: GitHub's own message (e.g. "Bad credentials", "Not Found", a permissions
# refusal) names the fix. An error body never holds a token; the message is still cut to printable text, 200 chars.
token="$(jq -er '.token | select(type == "string" and length > 0)' <<<"$resp" 2>/dev/null)" || {
  msg="$(jq -r '.message // empty | strings' <<<"$resp" 2>/dev/null | tr -cd '[:print:]' | cut -c1-200)"
  die "GitHub API error minting the installation token${msg:+: $msg}"
}
printf '%s\n' "$token"
