#!/usr/bin/env bash
# Linear access token for ONE role's app user (OPS-176), for an MCP `headersHelper`.
# Usage: linear-token.sh <role>             prints only {"Authorization": "Bearer <token>"}
#        linear-token.sh <role> --revoke    revokes the cached token and deletes the cache (run end); prints nothing
# Config: ${FACTORY_CONFIG_DIR:-~/.config/factory}/linear-<role>.env holds LINEAR_CLIENT_ID and
#         LINEAR_CLIENT_SECRET (OAuth app, client-credentials grant). Read as data, never sourced.
# Cache:  ${FACTORY_RUN_DIR:-~/.config/factory/run}/linear-<role>.token, mode 600, valid for at most one
#         dispatch run (FACTORY_LINEAR_CACHE_MAX_SEC, default 3600); an older cache is ignored and replaced.
# The client secret goes to curl on stdin, never argv. Nothing secret is written to stderr.
# ASSUMPTION to verify in the setup ticket against Linear's current OAuth docs: token endpoint
# https://api.linear.app/oauth/token (grant_type=client_credentials) and revoke endpoint .../oauth/revoke.
# Trusted code (OPS-236): this script, identity.sh and trust-check.sh must be byte-identical to GitHub main's copies
#   (fixed repo and ref, hardened git, no local refs) and not under _worktrees/; else exit 10.
# Test-only overrides (OPS-241): FACTORY_CONFIG_DIR, FACTORY_RUN_DIR, FACTORY_ROOT and FACTORY_GH_OWNER are honoured only
#   when FACTORY_TESTING=1 (otherwise ignored).
#   FACTORY_LINEAR_CACHE_MAX_SEC is clamped to 3600. The cache's mode is re-checked on every read, and a stale or
#   too-open cache is revoked before it is replaced.
# Scopes (OPS-248): overwatch, merger, commander read; recon, sentinel, planner, breacher read,write.
#   Tokens cached under older scopes live up to 1 hour: revoke each role's cache once after this lands (linear-token.sh <role> --revoke).
# Exit: 2 bad input (role not in the registry, or no scope defined for it) · 8 config missing or the API failed (fails closed) · 10 untrusted checkout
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
  [[ "$h" == /* && -d "$h" ]] || { echo "linear-token: cannot read the home folder from the user database" >&2; exit 8; }
  HOME="$h"; export HOME
fi
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
[[ "${FACTORY_TESTING:-}" == 1 ]] || unset FACTORY_GH_OWNER FACTORY_CONFIG_DIR FACTORY_ROOT FACTORY_RUN_DIR
role="${1:-}"; mode="${2:-}"
[[ "$role" =~ ^[a-z]+$ && ( -z "$mode" || "$mode" == "--revoke" ) && $# -le 2 ]] \
  || { echo "usage: linear-token.sh <role> [--revoke]" >&2; exit 2; }
die() { echo "linear-token: $1" >&2; exit 8; }
here="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# Trusted code (OPS-236): byte-identical to GitHub main, or exit 10 (scripts/trust-check.sh)
m="$(bash "$here/trust-check.sh" "$here/linear-token.sh" "$here/identity.sh" "$here/trust-check.sh" 2>&1)" || { echo "linear-token: $m" >&2; exit 10; }
bash "$here/identity.sh" get "$role" linear_app_user_id >/dev/null 2>&1 || { echo "linear-token: unknown role '$role'" >&2; exit 2; }
# Least privilege (OPS-248): one scope set per role, names checked against Linear's OAuth docs (read, write,
# issues:create, comments:create). A role with no row here gets no token (exit 2), never a default.
case "$role" in
  overwatch|merger|commander)      scope="read" ;;                   # read-only: overwatch may not comment or edit; merger makes no Linear call
  recon|sentinel|planner|breacher) scope="read,write" ;;             # edit tickets (state, labels); Linear has no narrower update scope
  *) echo "linear-token: no Linear scope defined for role '$role'" >&2; exit 2 ;;
esac

cfg="${FACTORY_CONFIG_DIR:-$HOME/.config/factory}"
run="${FACTORY_RUN_DIR:-$cfg/run}"
cache="$run/linear-$role.token"
max="${FACTORY_LINEAR_CACHE_MAX_SEC:-3600}"
[[ "$max" =~ ^[0-9]+$ ]] || die "bad FACTORY_LINEAR_CACHE_MAX_SEC"
max="${max#"${max%%[!0]*}"}"; max="${max:-0}"                     # no leading zeros (not octal)
if (( ${#max} > 4 )) || (( max > 3600 )); then max=3600; fi         # never trust a cache older than one hour
umask 077
envf="$cfg/linear-$role.env"
private() { [[ "$(ls -ld "$1" 2>/dev/null | cut -c5-10)" == "------" ]]; }   # no group or other access (mode 600)
urlenc() { printf '%s' "$1" | jq -rRj '@uri'; }   # form values; the value goes in on stdin, not argv
val() { sed -n "s/^$1=[\"']\{0,1\}\([^\"']*\)[\"']\{0,1\}[[:space:]]*\$/\1/p" "$envf" | tail -1; }
# oauth <endpoint> <form body on stdin> : prints the response body
oauth() { curl -q -sS --fail --max-time 20 -X POST -H 'Content-Type: application/x-www-form-urlencoded' \
            --data @- "https://api.linear.app/oauth/$1" 2>/dev/null; }
cached() { [[ -f "$cache" && ! -L "$cache" ]] && private "$cache" || return 1
  local age; age=$(( $(date +%s) - $(date -r "$cache" +%s) )); [[ "$age" -ge 0 && "$age" -le "$max" ]]; }

# revoke_cache : deletes the cache first, then revokes its token at Linear (a failed revoke still leaves no cache)
revoke_cache() {
  [[ ! -L "$cache" ]] || die "cache is a symlink: refusing to read or send it"
  [[ -f "$cache" ]] || return 0
  local tok; tok="$(cat "$cache")"; rm -f "$cache"
  [[ -r "$envf" ]] || die "app config missing or unreadable"
  private "$envf" || die "app config permissions too open (chmod 600)"
  printf 'token=%s&client_id=%s&client_secret=%s' "$(urlenc "$tok")" "$(urlenc "$(val LINEAR_CLIENT_ID)")" "$(urlenc "$(val LINEAR_CLIENT_SECRET)")" \
    | oauth revoke >/dev/null || die "revoke failed (cache already deleted)"
}
if [[ "$mode" == "--revoke" ]]; then revoke_cache; exit 0; fi

if ! cached; then
  if [[ -L "$cache" ]]; then rm -f "$cache"; else revoke_cache; fi   # a stale or too-open cache is revoked, not just dropped
  [[ -r "$envf" ]] || die "app config missing or unreadable"
  private "$envf" || die "app config permissions too open (chmod 600)"
  cid="$(val LINEAR_CLIENT_ID)"; sec="$(val LINEAR_CLIENT_SECRET)"
  [[ "$cid" =~ ^[A-Za-z0-9_-]+$ && -n "$sec" ]] || die "client id or secret missing in app config"
  resp="$(printf 'grant_type=client_credentials&client_id=%s&client_secret=%s&scope=%s' "$(urlenc "$cid")" "$(urlenc "$sec")" "$scope" | oauth token)" \
    || die "Linear API error minting the token"
  tok="$(jq -er '.access_token | select(type == "string" and length > 0)' <<<"$resp" 2>/dev/null)" \
    || die "no token in the Linear API response"
  mkdir -p "$run"; chmod 700 "$run"
  rm -f "$cache"; printf '%s' "$tok" > "$cache"; chmod 600 "$cache"
fi
private "$cache" || die "cache permissions too open"
jq -Rc '{Authorization: ("Bearer " + .)}' < "$cache"
