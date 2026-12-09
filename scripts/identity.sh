#!/usr/bin/env bash
# Reads the identity registry ops/identities.tsv (OPS-176). Fails closed: any bad row stops every command.
# Usage: identity.sh validate
#        identity.sh get <role> <field>        field: github_login|github_user_id|github_app_id|linear_app_user_id
#        identity.sh role-of <system> <id>     system: github (login or user id) | github-app | linear
# Registry path: ${FACTORY_ROOT:-<repo>}/ops/identities.tsv
# Exit: 0 ok · 1 not found · 2 bad usage · 3 registry missing or invalid
set -euo pipefail
root="${FACTORY_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
reg="$root/ops/identities.tsv"
roles="commander breacher sentinel merger overwatch planner recon"
bad() { echo "identity: registry invalid: $1" >&2; exit 3; }

validate() {
  [[ -r "$reg" ]] || bad "missing or unreadable"
  local seen="" ids="" n=0 role login uid app lin extra
  while IFS=$'\t' read -r role login uid app lin extra || [[ -n "${role:-}" ]]; do
    [[ -z "${role//[[:space:]]/}" || "$role" == \#* ]] && continue
    [[ -z "$extra" && -n "${lin:-}" ]] || bad "row for '$role' needs exactly 5 tab-separated columns"
    [[ " $roles " == *" $role "* ]] || bad "unknown role '$role'"
    [[ " $seen " != *" $role "* ]] || bad "duplicate role '$role'"
    seen="$seen $role"; n=$((n+1))
    [[ "$login" =~ ^(-|[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\[bot\])?)$ ]] || bad "bad github_login for '$role'"
    [[ "$uid" =~ ^(-|[0-9]+)$ && "$app" =~ ^(-|[0-9]+)$ ]] || bad "bad numeric id for '$role'"
    [[ "$lin" =~ ^(-|[A-Za-z0-9-]+)$ ]] || bad "bad linear_app_user_id for '$role'"
    local v
    for v in "gl:$login" "gu:$uid" "ga:$app" "li:$lin"; do
      [[ "${v#*:}" == "-" ]] && continue
      [[ " $ids " != *" ${v%%:*}:$(tr 'A-Z' 'a-z' <<<"${v#*:}") "* ]] || bad "id '${v#*:}' is used by two roles"
      ids="$ids ${v%%:*}:$(tr 'A-Z' 'a-z' <<<"${v#*:}")"
    done
  done < "$reg"
  local r; for r in $roles; do [[ " $seen " == *" $r "* ]] || bad "missing role '$r'"; done
  return 0
}

# row <role> : prints the role's tab-separated row (registry already validated)
row() { awk -F'\t' -v r="$1" '$1 == r && $0 !~ /^#/ {print; exit}' "$reg"; }

cmd="${1:-}"
case "$cmd" in
  validate) [[ $# -eq 1 ]] || { echo "usage: identity.sh validate" >&2; exit 2; }; validate ;;
  get)
    [[ $# -eq 3 ]] || { echo "usage: identity.sh get <role> <field>" >&2; exit 2; }
    case "$3" in github_login) col=2 ;; github_user_id) col=3 ;; github_app_id) col=4 ;; linear_app_user_id) col=5 ;;
      *) validate; echo "identity: unknown field '$3'" >&2; exit 2 ;; esac
    validate
    r="$(row "$2")"; [[ -n "$r" ]] || { echo "identity: unknown role '$2'" >&2; exit 1; }
    cut -f"$col" <<<"$r" ;;
  role-of)
    [[ $# -eq 3 ]] || { echo "usage: identity.sh role-of <system> <id>" >&2; exit 2; }
    case "$2" in github) cols="2 3" ;; github-app) cols="4" ;; linear) cols="5" ;;
      *) validate; echo "identity: unknown system '$2'" >&2; exit 2 ;; esac
    validate
    [[ "$3" != "-" && -n "$3" ]] || exit 1
    for c in $cols; do
      m="$(awk -F'\t' -v c="$c" -v id="$3" '$0 !~ /^#/ && tolower($c) == tolower(id) {print $1; exit}' "$reg")"
      [[ -z "$m" ]] || { echo "$m"; exit 0; }
    done
    exit 1 ;;
  *) echo "usage: identity.sh validate | get <role> <field> | role-of <system> <id>" >&2; exit 2 ;;
esac
