#!/usr/bin/env bash
# Reads the identity registry ops/identities.tsv (OPS-176). Fails closed: any bad row stops every command.
# Usage: identity.sh validate
#        identity.sh get <role> <field>        field: github_login|github_user_id|github_app_id|linear_app_user_id
#        identity.sh role-of <system> <id>     system: github (login or user id) | github-app | linear
# Registry path: <repo> (FACTORY_ROOT only under FACTORY_TESTING=1)/ops/identities.tsv
# One parser: every command runs rows() (awk, -F'\t'), which validates the whole file and then prints it, so
# validate, get and role-of can never read the same bytes differently. A row is exactly 5 tab-separated
# fields; none empty, none containing whitespace (so no leading, trailing or double tab, no CR); the role is
# one of the 7 known roles, whole-field match; each role appears once; a non-"-" id belongs to one role (a login and a user id share one namespace).
# Exit: 0 ok · 1 not found · 2 bad usage · 3 registry missing or invalid
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
[[ "${FACTORY_TESTING:-}" != 1 || -z "${FACTORY_ROOT:-}" ]] || root="$FACTORY_ROOT"   # test-only override (OPS-241)
reg="$root/ops/identities.tsv"
roles="commander breacher sentinel merger overwatch planner recon"

# rows : prints the validated data rows (tab-separated), or exits 3 with the reason on stderr.
rows() {
  [[ -r "$reg" && ! -d "$reg" ]] || { echo "identity: registry invalid: missing or unreadable" >&2; exit 3; }
  # A NUL byte would end a line early in some awks, hiding the rest of the row.
  tr -d '\000' < "$reg" | cmp -s - "$reg" || { echo "identity: registry invalid: NUL byte" >&2; exit 3; }
  local out
  out="$(awk -F'\t' -v roles="$roles" '
    function bad(m) { print "identity: registry invalid: line " NR ": " m > "/dev/stderr"; failed = 1; exit 3 }
    BEGIN { n = split(roles, rl, " "); for (i = 1; i <= n; i++) known[rl[i]] = 1 }
    /^#/ || $0 == "" { next }
    {
      if (NF != 5) bad("need exactly 5 tab-separated fields, found " NF)
      for (i = 1; i <= 5; i++) if ($i == "" || $i ~ /[[:space:]]/) bad("empty field or whitespace in field " i)
      if (!($1 in known)) bad("unknown role")
      if ($1 in seen) bad("duplicate role " $1)
      seen[$1] = 1
      if ($2 !~ /^(-|[A-Za-z0-9][A-Za-z0-9-]*(\[bot\])?)$/) bad("bad github_login for " $1)
      if ($3 !~ /^(-|[0-9]+)$/ || $4 !~ /^(-|[0-9]+)$/) bad("bad numeric id for " $1)
      if ($5 !~ /^(-|[A-Za-z0-9-]+)$/) bad("bad linear_app_user_id for " $1)
      for (c = 2; c <= 5; c++) if ($c != "-") {
        k = (c <= 3 ? "gh" : c) ":" tolower($c); if (k in ids) bad("id " $c " is used by two roles"); ids[k] = 1
      }
      print
    }
    END { if (!failed) for (r in known) if (!(r in seen)) { print "identity: registry invalid: missing role " r > "/dev/stderr"; exit 3 } }
  ' "$reg")" || exit 3
  printf '%s\n' "$out"
}

cmd="${1:-}"
case "$cmd" in
  validate) [[ $# -eq 1 ]] || { echo "usage: identity.sh validate" >&2; exit 2; }; rows >/dev/null ;;
  get)
    [[ $# -eq 3 ]] || { echo "usage: identity.sh get <role> <field>" >&2; exit 2; }
    case "$3" in github_login) col=2 ;; github_user_id) col=3 ;; github_app_id) col=4 ;; linear_app_user_id) col=5 ;;
      *) rows >/dev/null; echo "identity: unknown field '$3'" >&2; exit 2 ;; esac
    data="$(rows)"
    awk -F'\t' -v r="$2" -v c="$col" '$1 == r { print $c; found = 1; exit } END { exit !found }' <<<"$data" \
      || { echo "identity: unknown role '$2'" >&2; exit 1; } ;;
  role-of)
    [[ $# -eq 3 ]] || { echo "usage: identity.sh role-of <system> <id>" >&2; exit 2; }
    case "$2" in github) cols="2 3" ;; github-app) cols="4" ;; linear) cols="5" ;;
      *) rows >/dev/null; echo "identity: unknown system '$2'" >&2; exit 2 ;; esac
    data="$(rows)"
    [[ "$3" != "-" && -n "$3" ]] || exit 1
    for c in $cols; do
      m="$(awk -F'\t' -v c="$c" -v id="$3" 'tolower($c) == tolower(id) { print $1; exit }' <<<"$data")"
      [[ -z "$m" ]] || { echo "$m"; exit 0; }
    done
    exit 1 ;;
  *) echo "usage: identity.sh validate | get <role> <field> | role-of <system> <id>" >&2; exit 2 ;;
esac
