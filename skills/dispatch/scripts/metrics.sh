#!/usr/bin/env bash
# Per-run metrics summary from the local dispatch log (written by budget.sh log).
#   metrics.sh summary [days]  -> one TSV row per agent/action over the last <days> days (default 7,
#                                 today included): count, ok, failed, dur_median, dur_max (seconds),
#                                 tok_total, fix_mean, round_mean. "-" = nothing reported (tokens are
#                                 never estimated). Old items without metrics count toward count/ok/failed.
#                                 Output holds counts and durations only, never ticket ids or text.
# "Today" is the local date of DISPATCH_NOW. Env: DISPATCH_LOG (default ~/Builder/logs/dispatch.log),
# DISPATCH_NOW (tests). Exit 2 = bad usage or a malformed log line (fails closed, like budget.sh).
set -euo pipefail
die() { echo "metrics.sh: $*" >&2; exit 2; }
log="${DISPATCH_LOG:-$HOME/Builder/logs/dispatch.log}"
now="${DISPATCH_NOW:-$(date +%Y-%m-%dT%H:%M:%S%z)}"
TS='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}([+-][0-9]{4}|Z)$'
# Same item rule as budget.sh (one shared file).
# shellcheck source=item-rule.sh
source "$(dirname "$0")/item-rule.sh"
[[ "$now" =~ $TS ]] || die "DISPATCH_NOW must be ISO with offset"

[ "${1:-}" = summary ] || die "usage: metrics.sh summary [days]"
days="${2:-7}"
[[ "$days" =~ ^[0-9]+$ ]] && [ "$days" -ge 1 ] && [ "$days" -le 3660 ] || die "days must be an integer from 1 to 3660"
# Calendar math only (no time zones): the first local date in the window.
since="$(jq -nr --arg d "${now:0:10}" --argjson n "$days" '($d + "T00:00:00Z" | fromdate) - ($n - 1) * 86400 | strftime("%Y-%m-%d")')"
empty="metrics: no actions in the last $days days"
[ -f "$log" ] || { echo "$empty"; exit 0; }

# Portable awk (mawk/bwk): no asort, no length(array). TS/ITEM use ERE intervals ({4}); very old mawk lacks them.
out="$(awk -F'\t' -v since="$since" -v ts="$TS" -v item="$ITEM" '
  function fmt(x,  s) { s = sprintf("%.1f", x); sub(/\.0$/, "", s); return s }
  $0 == "" { next }
  $1 !~ ts { bad = 1; exit }
  NF == 2 && ($2 == "event=cap-reached" || $2 ~ /^MODE=(guarded|express)$/) { next }
  NF == 2 && $2 ~ /^\[Overwatch\] Auto-merged [A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+#[0-9]+$/ { next }
  NF != 4 || $2 !~ /^actions=[0-9]+$/ || $3 !~ /^deferred=[0-9]+$/ { bad = 1; exit }
  substr($1, 1, 10) < since || $4 == "-" { next }
  {
    k = split($4, it, ",")
    for (i = 1; i <= k; i++) {
      if (it[i] !~ item) { bad = 1; exit }
      split(it[i], f, ":"); g = f[2] "\t" f[3]
      if (!(g in cnt)) { keys[++nk] = g }
      cnt[g]++; if (f[4] == "ok") okc[g]++; else flc[g]++
      if (f[5] !~ /^dur=/) continue   # no metrics (old item, or only the :ord= key)
      d = substr(f[5], 5) + 0; nd[g]++; dur[g, nd[g]] = d; if (d > dmax[g] || nd[g] == 1) dmax[g] = d
      v = substr(f[6], 5); if (v != "-") { tok[g] += v; ntok[g]++ }
      v = substr(f[7], 5); if (v != "-") { fix[g] += v; nfix[g]++ }
      v = substr(f[8], 7); if (v != "-") { rnd[g] += v; nrnd[g]++ }
    }
  }
  END {
    if (bad) exit 1
    if (nk == 0) exit 0
    # sort group keys (insertion sort)
    for (i = 2; i <= nk; i++) { x = keys[i]; j = i - 1; while (j > 0 && keys[j] > x) { keys[j + 1] = keys[j]; j-- } keys[j + 1] = x }
    print "agent\taction\tcount\tok\tfailed\tdur_median\tdur_max\ttok_total\tfix_mean\tround_mean"
    for (i = 1; i <= nk; i++) {
      g = keys[i]; n = nd[g] + 0; med = "-"; mx = "-"
      if (n > 0) {
        for (a = 1; a <= n; a++) s[a] = dur[g, a]
        for (a = 2; a <= n; a++) { x = s[a]; b = a - 1; while (b > 0 && s[b] > x) { s[b + 1] = s[b]; b-- } s[b + 1] = x }
        med = (n % 2) ? fmt(s[(n + 1) / 2]) : fmt((s[n / 2] + s[n / 2 + 1]) / 2); mx = dmax[g]
      }
      print g "\t" cnt[g] "\t" (okc[g] + 0) "\t" (flc[g] + 0) "\t" med "\t" mx "\t" (ntok[g] ? tok[g] : "-") "\t" \
        (nfix[g] ? fmt(fix[g] / nfix[g]) : "-") "\t" (nrnd[g] ? fmt(rnd[g] / nrnd[g]) : "-")
    }
  }' "$log")" || die "run log is corrupt: $log"
if [ -z "$out" ]; then echo "$empty"; else printf '%s\n' "$out"; fi
