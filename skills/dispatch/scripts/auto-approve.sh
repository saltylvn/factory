#!/usr/bin/env bash
# Express auto-approval (OPS-85): decides which Backlog tickets dispatch moves to Todo on its own.
# Deterministic (jq only), no model judgment. Reuses approve-check.sh for the state/label gate.
# Stdin: {doc: "<Factory settings doc markdown>", tickets: [{id, state, labels[], project, blockers: [{id, state}]}]}
#        project = the Linear project name; blockers = every blockedBy issue with its status name.
# Out:   {mode, approve: [ids], skip: [{id, reason}], comment: "[Overwatch] Auto-approved (Express)"}
#        A ticket is approved only when ALL hold: mode is express; Backlog, agent-ok, not human (approve-check.sh);
#        every blocker is Done; its project's repo (ops/projects.tsv) is set to express or prototype (settings.sh,
#        so the locked rules apply). Unlisted repo = guarded. Reasons: not-backlog|human|no-agent-ok|blocked|
#        unknown-project|repo-<guarded|off>. Guarded or unreadable settings -> approve nothing.
#        Express but the doc is not the one settings-audit.sh audited this run (OPS-170) -> approve nothing and
#        print held: "settings-changed-unaudited".
# Exit 3 = kill switch on (approves nothing), 2 = bad input. Env: FACTORY_ROOT (default ~/Builder).
set -euo pipefail
root="${FACTORY_ROOT:-$HOME/Builder}"; here="$(dirname "$0")"
C='[Overwatch] Auto-approved (Express)'
none() { jq -cn --arg m "$1" --arg c "$C" '{mode: $m, approve: [], skip: [], comment: $c}'; }
if [ -e "$root/.kill-switch" ] || [ -e "$root/.stand-down" ]; then none guarded; echo "auto-approve.sh: kill switch on" >&2; exit 3; fi
die() { echo "auto-approve.sh: $*" >&2; exit 2; }

input="$(cat)"
jq -e 'type == "object" and (.doc | type) == "string" and (.tickets | type) == "array"
  and all(.tickets[]; type == "object" and (.project | type) == "string" and (.blockers | type) == "array"
    and all(.blockers[]; type == "object" and (.id | type) == "string" and (.state | type) == "string"))' \
  >/dev/null 2>&1 <<<"$input" || die "input must be {doc, tickets: [{id, state, labels, project, blockers: [{id, state}]}]}"

settings="$(jq -r .doc <<<"$input" | bash "$here/settings.sh")"
grep -qx 'MODE=express' <<<"$settings" || { none guarded; exit 0; }
# OPS-170: only the exact doc text settings-audit.sh audited this run; otherwise approve nothing.
if ! jq -r .doc <<<"$input" | bash "$here/settings-audit.sh" verify; then
  jq -cn --arg c "$C" '{mode: "express", approve: [], skip: [], comment: $c, held: "settings-changed-unaudited"}'
  echo "auto-approve.sh: settings-changed-unaudited; approving nothing" >&2; exit 0
fi
repos="$({ grep -E '^REPO ' <<<"$settings" || true; } | jq -Rn '[inputs | split(" ") | {key: (.[1] | ascii_downcase), value: .[2]}] | from_entries')"
registry="$({ grep -v '^#' "$root/ops/projects.tsv" 2>/dev/null || true; } \
  | jq -Rn '[inputs | split("\t") | select(length >= 2) | {key: .[0], value: (.[1] | ascii_downcase)}] | from_entries')"

gate="$(jq -c '[.tickets[] | {id, state, labels}]' <<<"$input" | bash "$here/../../approve/scripts/approve-check.sh" all)" || exit 2
jq -c --argjson gate "$gate" --argjson repos "$repos" --argjson reg "$registry" --arg c "$C" '
  (.tickets | map({key: .id, value: .}) | from_entries) as $t
  | [$gate.approve[] | $t[.] as $x
     | ($reg[$x.project]) as $repo | ($repos[$repo // ""] // "guarded") as $set
     | {id: ., reason: (if any($x.blockers[]; .state != "Done") then "blocked"
                        elif $repo == null then "unknown-project"
                        elif ($set | IN("express", "prototype")) then null
                        else "repo-\($set)" end)}] as $r
  | {mode: "express", approve: [$r[] | select(.reason == null) | .id],
     skip: ($gate.skip + [$r[] | select(.reason != null)]), comment: $c}' <<<"$input" || die "could not decide"
