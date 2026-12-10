#!/usr/bin/env bash
# Fix ledger (OPS-150): one line per Breacher fix round, written BEFORE Breacher starts (write-ahead),
# so a crashed run still counts. Read by route.sh to cap fix loops per PR and per head commit.
#   fix-ledger.sh record <OPS-N> <owner/repo#pr> <headSha> <ci|changes>
#       -> appends "<now>\t<ticket>\t<owner/repo#pr>\t<headSha>\t<trigger>" and prints it.
#          Idempotency key = ticket + PR + headSha + trigger: recording a key already in the ledger
#          is a no-op (prints nothing, exit 0), so a retried dispatch never counts a round twice.
#   fix-ledger.sh rounds <owner/repo#pr>  -> number of distinct keys recorded for that PR (0 if none)
#   fix-ledger.sh json                    -> every entry as a JSON array of {at, ticket, pr, headSha, trigger}
#                                            (route.sh reads the ledger through this; one validator)
# Ledger: logs/fix-ledger.tsv next to DISPATCH_LOG (default $FACTORY_ROOT/logs/dispatch.log).
# Validation: ticket ^[A-Z]+-[0-9]+$, PR owner/repo#<digits>, headSha 40 lowercase hex, trigger ci|changes,
# timestamp ISO with offset (as DISPATCH_NOW). Bad args or any malformed ledger line -> exit 2 (fail closed,
# like budget.sh: never guess). Env: FACTORY_ROOT, DISPATCH_LOG, DISPATCH_NOW (tests).
set -euo pipefail
die() { echo "fix-ledger.sh: $*" >&2; exit 2; }
froot="${FACTORY_ROOT:-$HOME/Builder}"
ledger="$(dirname "${DISPATCH_LOG:-$froot/logs/dispatch.log}")/fix-ledger.tsv"
now="${DISPATCH_NOW:-$(date +%Y-%m-%dT%H:%M:%S%z)}"
TS='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}([+-][0-9]{4}|Z)$'
ID='^[A-Z]+-[0-9]+$'
PR='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+#[0-9]+$'
SHA='^[0-9a-f]{40}$'
TRIG='^(ci|changes)$'

# entries -> the ledger's lines, validated (empty lines skipped); a malformed line -> exit 2.
entries() {
  [ -f "$ledger" ] || return 0
  awk -F'\t' -v ts="$TS" -v id="$ID" -v pr="$PR" -v sha="$SHA" -v trig="$TRIG" '
    $0 == "" { next }
    NF != 5 || $1 !~ ts || $2 !~ id || $3 !~ pr || $4 !~ sha || $5 !~ trig { bad = 1; exit }
    { print }
    END { if (bad) exit 1 }' "$ledger" || die "ledger is corrupt: $ledger"
}

case "${1:-}" in
  record)
    [ $# -eq 5 ] || die "usage: fix-ledger.sh record <OPS-N> <owner/repo#pr> <headSha> <ci|changes>"
    [[ "$2" =~ $ID ]] || die "bad ticket: $2"
    [[ "$3" =~ $PR ]] || die "bad PR (owner/repo#<number>): $3"
    [[ "$4" =~ $SHA ]] || die "bad headSha (40 hex): $4"
    [[ "$5" =~ $TRIG ]] || die "trigger must be ci or changes"
    [[ "$now" =~ $TS ]] || die "DISPATCH_NOW must be ISO with offset"
    all="$(entries)" || exit 2
    if awk -F'\t' -v k="$2"$'\t'"$3"$'\t'"$4"$'\t'"$5" '$2 "\t" $3 "\t" $4 "\t" $5 == k { f = 1 } END { exit !f }' <<<"$all"; then
      exit 0
    fi
    line="$(printf '%s\t%s\t%s\t%s\t%s' "$now" "$2" "$3" "$4" "$5")"
    mkdir -p "$(dirname "$ledger")"
    printf '%s\n' "$line" >> "$ledger"
    printf '%s\n' "$line" ;;
  rounds)
    [ $# -eq 2 ] || die "usage: fix-ledger.sh rounds <owner/repo#pr>"
    [[ "$2" =~ $PR ]] || die "bad PR (owner/repo#<number>): $2"
    all="$(entries)" || exit 2
    awk -F'\t' -v p="$2" '$3 == p { k[$2 "\t" $4 "\t" $5] = 1 } END { n = 0; for (i in k) n++; print n }' <<<"$all" ;;
  json)
    [ $# -eq 1 ] || die "usage: fix-ledger.sh json"
    all="$(entries)" || exit 2
    jq -Rnc '[inputs | select(. != "") | split("\t") | {at: .[0], ticket: .[1], pr: .[2], headSha: .[3], trigger: .[4]}]' <<<"$all" ;;
  *) die "usage: fix-ledger.sh record <OPS-N> <owner/repo#pr> <headSha> <ci|changes> | rounds <owner/repo#pr> | json" ;;
esac
