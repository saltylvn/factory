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
# Exit: 2 bad input (role not in the registry) · 8 config missing or the API failed (fails closed)
set -euo pipefail
role="${1:-}"; mode="${2:-}"
[[ "$role" =~ ^[a-z]+$ && ( -z "$mode" || "$mode" == "--revoke" ) && $# -le 2 ]] \
  || { echo "usage: linear-token.sh <role> [--revoke]" >&2; exit 2; }
die() { echo "linear-token: $1" >&2; exit 8; }
here="$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
bash "$here/identity.sh" get "$role" linear_app_user_id >/dev/null 2>&1 || { echo "linear-token: unknown role '$role'" >&2; exit 2; }

cfg="${FACTORY_CONFIG_DIR:-$HOME/.config/factory}"
run="${FACTORY_RUN_DIR:-$cfg/run}"
cache="$run/linear-$role.token"
max="${FACTORY_LINEAR_CACHE_MAX_SEC:-3600}"
[[ "$max" =~ ^[0-9]+$ ]] || die "bad FACTORY_LINEAR_CACHE_MAX_SEC"
umask 077
envf="$cfg/linear-$role.env"
private() { [[ "$(ls -ld "$1" 2>/dev/null | cut -c5-10)" == "------" ]]; }   # no group or other access (mode 600)
urlenc() { printf '%s' "$1" | jq -rRj '@uri'; }   # form values; the value goes in on stdin, not argv
val() { sed -n "s/^$1=[\"']\{0,1\}\([^\"']*\)[\"']\{0,1\}[[:space:]]*\$/\1/p" "$envf" | tail -1; }
# oauth <endpoint> <form body on stdin> : prints the response body
oauth() { curl -sS --fail --max-time 20 -X POST -H 'Content-Type: application/x-www-form-urlencoded' \
            --data @- "https://api.linear.app/oauth/$1" 2>/dev/null; }
cached() { [[ -f "$cache" && ! -L "$cache" ]] || return 1
  local age; age=$(( $(date +%s) - $(date -r "$cache" +%s) )); [[ "$age" -ge 0 && "$age" -le "$max" ]]; }

if [[ "$mode" == "--revoke" ]]; then
  [[ ! -L "$cache" ]] || die "cache is a symlink: refusing to read or send it"
  [[ -f "$cache" ]] || exit 0
  tok="$(cat "$cache")"; rm -f "$cache"
  [[ -r "$envf" ]] || die "app config missing or unreadable"
  private "$envf" || die "app config permissions too open (chmod 600)"
  printf 'token=%s&client_id=%s&client_secret=%s' "$(urlenc "$tok")" "$(urlenc "$(val LINEAR_CLIENT_ID)")" "$(urlenc "$(val LINEAR_CLIENT_SECRET)")" \
    | oauth revoke >/dev/null || die "revoke failed (cache already deleted)"
  exit 0
fi

if ! cached; then
  [[ -r "$envf" ]] || die "app config missing or unreadable"
  private "$envf" || die "app config permissions too open (chmod 600)"
  cid="$(val LINEAR_CLIENT_ID)"; sec="$(val LINEAR_CLIENT_SECRET)"
  [[ "$cid" =~ ^[A-Za-z0-9_-]+$ && -n "$sec" ]] || die "client id or secret missing in app config"
  resp="$(printf 'grant_type=client_credentials&client_id=%s&client_secret=%s&scope=read,write' "$(urlenc "$cid")" "$(urlenc "$sec")" | oauth token)" \
    || die "Linear API error minting the token"
  tok="$(jq -er '.access_token | select(type == "string" and length > 0)' <<<"$resp" 2>/dev/null)" \
    || die "no token in the Linear API response"
  mkdir -p "$run"; chmod 700 "$run"
  rm -f "$cache"; printf '%s' "$tok" > "$cache"; chmod 600 "$cache"
fi
jq -Rc '{Authorization: ("Bearer " + .)}' < "$cache"
