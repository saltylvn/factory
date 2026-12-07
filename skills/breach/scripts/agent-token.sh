#!/usr/bin/env bash
# Mints a short-lived GitHub App installation token (App `saltylvn-build-factory`, OPS-46)
# scoped to ONE repo with only contents:write and pull_requests:write.
# Usage: agent-token.sh <owner/repo>   (prints the token on stdout, nothing else; never logs it)
# Config: ${FACTORY_CONFIG_DIR:-~/.config/factory}/app.env (FACTORY_APP_ID, FACTORY_APP_INSTALLATION_ID,
#         optional FACTORY_APP_KEY) and the private key (default agent-app.pem in the same folder).
# Exit: 2 bad input · 8 key/config missing or unreadable, or the API failed (fails closed)
set -euo pipefail

repo="${1:-}"
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "usage: agent-token.sh <owner/repo>" >&2; exit 2; }
die() { echo "agent-token: $1" >&2; exit 8; }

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
