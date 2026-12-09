#!/usr/bin/env bash
# Reads the agent registry ops/identities.tsv (OPS-176 identities, OPS-196 roster). Fails closed: any bad row stops every command.
# Usage: identity.sh validate                         (same as: registry validate)
#        identity.sh get <role> <field>               (same as: registry get)
#        identity.sh role-of <system> <id>            system: github (login or user id) | github-app | linear
#        identity.sh registry validate
#        identity.sh registry get <role> <field>      role: the row key (breacher) or the role id (build)
#        identity.sh registry resolve <token> <iso>   alias table: role id(s) a token meant at that UTC time; may print several, one per line
#   get and role-of match the row key only (a role id is not a second name); registry get matches the row key or the role id.
# Fields, in column order: role github_login github_user_id github_app_id linear_app_user_id role_id display_name
#   kind stage model escalate_model skills reports_to tools_profile aliases   (role itself is the lookup key, not a field)
# Registry path: <repo> (FACTORY_ROOT only under FACTORY_TESTING=1)/ops/identities.tsv
# One parser: every command runs rows() (awk, -F'\t'), which validates the whole file and then prints it, so
# validate, get, role-of and resolve can never read the same bytes differently. A row is exactly 15 tab-separated
# fields; none empty, none containing whitespace except display_name (single spaces between words); the role key is one
# of the 11 known keys and the role_id one of the 11 known ids, each once; kind human|agent|script; stage
# approve|plan|build|review|merge|complete|all; model and escalate_model opus|sonnet|haiku|-; reports_to a role_id or "-"
# with no cycle; aliases token@from..to (UTC ISO or "-"), and every Overwatch alias carries the same one cutover time;
# a non-"-" id belongs to one role; a value that looks like a secret (token, key, .pem path, long opaque string) fails.
# Exit: 0 ok · 1 not found · 2 bad usage · 3 registry missing or invalid
# resolve prints every matching role id, one per line, in row order: "Overwatch" before its cutover is report and dispatch.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
[[ "${FACTORY_TESTING:-}" != 1 || -z "${FACTORY_ROOT:-}" ]] || root="$FACTORY_ROOT"   # test-only override (OPS-241)
reg="$root/ops/identities.tsv"
roles="commander breacher sentinel merger overwatch planner recon build-team review-team complete dispatch"
role_ids="plan research commander build build-team review review-team merge report complete dispatch"
fields="role github_login github_user_id github_app_id linear_app_user_id role_id display_name kind stage model escalate_model skills reports_to tools_profile aliases"

# rows : prints the validated data rows (tab-separated), or exits 3 with the reason on stderr.
rows() {
  [[ -r "$reg" && ! -d "$reg" ]] || { echo "identity: registry invalid: missing or unreadable" >&2; exit 3; }
  # A NUL byte would end a line early in some awks, hiding the rest of the row.
  tr -d '\000' < "$reg" | cmp -s - "$reg" || { echo "identity: registry invalid: NUL byte" >&2; exit 3; }
  local out
  out="$(awk -F'\t' -v roles="$roles" -v rids="$role_ids" '
    function bad(m) { print "identity: registry invalid: line " NR ": " m > "/dev/stderr"; failed = 1; exit 3 }
    function realdate(t,   y, m, d, dm) {   # t is shaped like 2026-12-09T00:00:00Z; true when it is a real UTC time
      y = substr(t, 1, 4) + 0; m = substr(t, 6, 2) + 0; d = substr(t, 9, 2) + 0
      dm = (m == 2) ? ((y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)) ? 29 : 28) : ((m == 4 || m == 6 || m == 9 || m == 11) ? 30 : 31)
      return m >= 1 && m <= 12 && d >= 1 && d <= dm && substr(t, 12, 2) + 0 < 24 && substr(t, 15, 2) + 0 < 60 && substr(t, 18, 2) + 0 < 60
    }
    function secret(v,   l, n, p, k) {
      l = tolower(v)
      if (l ~ /[.]pem|[.]key|(^|[^a-z0-9])(ghp|gho|ghs|ghu|ghr)_|github_pat_|(^|[^a-z0-9])sk-|lin_api_|(^|[^a-z0-9])xox[a-z]-|aiza|begin|secret|passw|bearer|api[_-]?key|private/) return 1
      n = split(v, p, /[^A-Za-z0-9+\/_=]/)
      for (k = 1; k <= n; k++) if (length(p[k]) >= 32) return 1
      return 0
    }
    BEGIN {
      n = split(roles, rl, " "); for (i = 1; i <= n; i++) known[rl[i]] = 1
      n = split(rids, il, " "); for (i = 1; i <= n; i++) knownid[il[i]] = 1
      T = "[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z"
      AL = "^[A-Za-z][A-Za-z0-9_-]*@(-|" T ")[.][.](-|" T ")$"
      SK = "^(-|[a-z][a-z0-9-]*(,[a-z][a-z0-9-]*)*)$"
    }
    /^#/ || $0 == "" { next }
    {
      if (NF != 15) bad("need exactly 15 tab-separated fields, found " NF)
      for (i = 1; i <= 15; i++) {
        if ($i == "") bad("empty field " i)
        if (i != 7 && $i ~ /[[:space:]]/) bad("whitespace in field " i)
        if (secret($i)) bad("field " i " looks like a secret")
      }
      if (!($1 in known)) bad("unknown role")
      if ($1 in seen) bad("duplicate role " $1)
      seen[$1] = 1
      if ($2 !~ /^(-|[A-Za-z0-9][A-Za-z0-9-]*(\[bot\])?)$/) bad("bad github_login for " $1)
      if ($3 !~ /^(-|[0-9]+)$/ || $4 !~ /^(-|[0-9]+)$/) bad("bad numeric id for " $1)
      if ($5 !~ /^(-|[A-Za-z0-9-]+)$/) bad("bad linear_app_user_id for " $1)
      for (c = 2; c <= 5; c++) if ($c != "-") {
        k = (c <= 3 ? "gh" : c) ":" tolower($c); if (k in ids) bad("id " $c " is used by two roles"); ids[k] = 1
      }
      if (!($6 in knownid)) bad("unknown or malformed role_id for " $1)
      if ($6 in rid) bad("duplicate role_id " $6)
      rid[$6] = 1; up[$6] = $13
      if ($7 !~ /^[A-Za-z0-9][A-Za-z0-9\/_-]*( [A-Za-z0-9][A-Za-z0-9\/_-]*)*$/) bad("bad display_name for " $1)
      if ($8 !~ /^(human|agent|script)$/) bad("unknown kind for " $1)
      if ($9 !~ /^(approve|plan|build|review|merge|complete|all)$/) bad("unknown stage for " $1)
      if ($10 !~ /^(opus|sonnet|haiku|-)$/) bad("bad model for " $1)
      if ($11 !~ /^(opus|sonnet|haiku|-)$/) bad("bad escalate_model for " $1)
      if ($12 !~ SK) bad("bad skills for " $1)
      if ($13 != "-" && !($13 in knownid)) bad("reports_to is not a role id for " $1)
      if ($14 !~ /^[a-z][a-z0-9-]*$/ && $14 != "-") bad("bad tools_profile for " $1)
      if ($15 != "-") {
        na = split($15, al, ",")
        for (a = 1; a <= na; a++) {
          if (al[a] !~ AL) bad("bad alias for " $1)
          split(al[a], tk, "@"); split(tk[2], w, /[.][.]/)
          for (j = 1; j <= 2; j++) if (w[j] != "-" && !realdate(w[j])) bad("alias time is not a real date for " $1)
          if (w[1] != "-" && w[2] != "-" && !(w[1] < w[2])) bad("alias window ends before it starts for " $1)
          if (tk[1] == "Overwatch") for (j = 1; j <= 2; j++) if (w[j] != "-") cut[w[j]] = 1
        }
      }
      print
    }
    END {
      if (failed) exit 3
      for (r in known) if (!(r in seen)) { print "identity: registry invalid: missing role " r > "/dev/stderr"; exit 3 }
      for (r in knownid) if (!(r in rid)) { print "identity: registry invalid: missing role_id " r > "/dev/stderr"; exit 3 }
      for (r in rid) {
        if (up[r] != "-" && !(up[r] in rid)) { print "identity: registry invalid: reports_to " up[r] " is not a role id" > "/dev/stderr"; exit 3 }
        x = r
        for (s = 0; s < 12 && x != "-"; s++) x = up[x]
        if (x != "-") { print "identity: registry invalid: reports_to cycle at " r > "/dev/stderr"; exit 3 }
      }
      nc = 0; for (c in cut) nc++
      if (nc > 1) { print "identity: registry invalid: Overwatch aliases carry more than one cutover time" > "/dev/stderr"; exit 3 }
    }
  ' "$reg")" || exit 3
  printf '%s\n' "$out"
}

# col_of <field> : column number of a field, or empty
col_of() { local i=1 f; for f in $fields; do [[ "$f" != "$1" ]] || { echo "$i"; return; }; i=$((i+1)); done; }

do_get() { # <role> <field> <any|key> : "key" (legacy get) matches the row key only; "any" (registry get) also the role id
  local col data
  col="$(col_of "$2")"
  if [[ -z "$col" || "$2" == role ]]; then rows >/dev/null; echo "identity: unknown field '$2'" >&2; exit 2; fi
  data="$(rows)"
  awk -F'\t' -v r="$1" -v c="$col" -v m="$3" '$1 == r || (m == "any" && $6 == r) { print $c; found = 1; exit } END { exit !found }' <<<"$data" \
    || { echo "identity: unknown role '$1'" >&2; exit 1; }
}

do_resolve() { # <token> <iso-utc-time>
  local data
  data="$(rows)"
  [[ "$1" =~ ^[A-Za-z][A-Za-z0-9_-]*$ ]] || { echo "identity: bad token '$1'" >&2; exit 2; }
  [[ "$2" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || { echo "identity: time must be UTC ISO like 2026-12-09T00:00:00Z" >&2; exit 2; }
  awk -v t="$2" 'function rd(t,   y, m, d, dm) { y = substr(t, 1, 4) + 0; m = substr(t, 6, 2) + 0; d = substr(t, 9, 2) + 0
      dm = (m == 2) ? ((y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)) ? 29 : 28) : ((m == 4 || m == 6 || m == 9 || m == 11) ? 30 : 31)
      return m >= 1 && m <= 12 && d >= 1 && d <= dm && substr(t, 12, 2) + 0 < 24 && substr(t, 15, 2) + 0 < 60 && substr(t, 18, 2) + 0 < 60 }
    BEGIN { exit !rd(t) }' || { echo "identity: not a real date: $2" >&2; exit 2; }
  awk -F'\t' -v tok="$1" -v now="$2" '
    $15 != "-" {
      n = split($15, al, ",")
      for (a = 1; a <= n; a++) {
        split(al[a], tk, "@"); if (tk[1] != tok) continue
        split(tk[2], w, /[.][.]/)
        if ((w[1] == "-" || w[1] <= now) && (w[2] == "-" || now < w[2])) { print $6; found = 1; break }
      }
    }
    END { exit !found }' <<<"$data" || exit 1
}

cmd="${1:-}"
case "$cmd" in
  validate) [[ $# -eq 1 ]] || { echo "usage: identity.sh validate" >&2; exit 2; }; rows >/dev/null ;;
  get)
    [[ $# -eq 3 ]] || { echo "usage: identity.sh get <role> <field>" >&2; exit 2; }
    do_get "$2" "$3" key ;;
  registry)
    sub="${2:-}"
    case "$sub" in
      validate) [[ $# -eq 2 ]] || { echo "usage: identity.sh registry validate" >&2; exit 2; }; rows >/dev/null ;;
      get) [[ $# -eq 4 ]] || { echo "usage: identity.sh registry get <role> <field>" >&2; exit 2; }; do_get "$3" "$4" any ;;
      resolve) [[ $# -eq 4 ]] || { echo "usage: identity.sh registry resolve <token> <iso-time>" >&2; exit 2; }; do_resolve "$3" "$4" ;;
      *) echo "usage: identity.sh registry validate | get <role> <field> | resolve <token> <iso-time>" >&2; exit 2 ;;
    esac ;;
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
  *) echo "usage: identity.sh validate | get <role> <field> | role-of <system> <id> | registry validate|get|resolve" >&2; exit 2 ;;
esac
