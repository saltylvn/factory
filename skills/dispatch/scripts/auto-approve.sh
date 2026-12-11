#!/usr/bin/env bash
# Express auto-approval (OPS-85): decides which Backlog tickets dispatch moves to Todo on its own.
# Deterministic (jq only), no model judgment. Reuses approve-check.sh for the state/label gate.
# Stdin: {tickets: [{id, state, labels[], project, blockers: [{id, state}], description}]}
#        (queue-github.sh tickets backlog) project = the project name; blockers = every blocking issue with its
#        state name; description = the ticket description exactly as the queue returns it (string or null; the key is
#        required, a missing key is bad input, exit 2, never scope=none).
#        A "doc" key is still accepted (older callers send it) and is NEVER read: the settings are not taken from the
#        caller. PR #138 finding: a stale, local or made-up doc piped in could say express while the verified copy on
#        main says guarded. The settings are ops/factory-settings.md as merged on the remote main branch, read here with
#        settings-main.sh (verified against its own git blob sha and size), the same read as the merge gate.
# Out:   {mode, approve: [ids], skip: [{id, reason}], comment: "[Overwatch] Auto-approved (Express)",
#         comments: {<approved id>: "<comment> scope=<hash|none>"}} (scope revision, OPS-140: hash by
#        skills/approve/scripts/scope-hash.sh --json; none when there is no description or no Acceptance criteria heading).
#        A ticket is approved only when ALL hold: mode is express; Backlog, agent-ok, not human (approve-check.sh);
#        every blocker is Done; its project's repo (ops/projects.tsv) is set to express or prototype (settings.sh,
#        so the locked rules apply). Unlisted repo = guarded. Reasons: not-backlog|human|no-agent-ok|blocked|
#        unknown-project|repo-<guarded|off>. Guarded or invalid settings -> approve nothing.
#        ops/factory-settings.md on disk differs from the local HEAD (OPS-192 tamper alarm) -> approve nothing, held
#        "settings-dirty"; the copy merged on the remote main branch cannot be read and verified (unreachable, missing,
#        sha/size mismatch; or no local git checkout) -> held "settings-unreadable". Either hold prints mode guarded (the
#        mode is unknown) and holds in every mode, before the mode is looked at.
#        Express but ops/dispatch.env on disk differs from the local HEAD (OPS-192) -> approve nothing, held
#        "settings-dirty". Express but the copy merged on the remote main branch cannot be read and verified (OPS-238:
#        unreachable, missing, sha/size mismatch; or no local git checkout) -> held "settings-unreadable". These holds
#        print mode express.
# Root (OPS-238): the checkout this script lives in, never FACTORY_ROOT, except under FACTORY_TEST=1 (tests);
#   exported to the child scripts.
# Exit 3 = kill switch on (approves nothing), 2 = bad input.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"; root="$(cd "$here/../../.." && pwd -P)"
if [ "${FACTORY_TEST:-0}" = 1 ] && [ -n "${FACTORY_ROOT:-}" ]; then root="$FACTORY_ROOT"; fi
export FACTORY_ROOT="$root"
C='[Overwatch] Auto-approved (Express)'
none() { jq -cn --arg m "$1" --arg c "$C" '{mode: $m, approve: [], skip: [], comment: $c, comments: {}}'; }
if [ -e "$root/.kill-switch" ] || [ -e "$root/.stand-down" ]; then none guarded; echo "auto-approve.sh: kill switch on" >&2; exit 3; fi
die() { echo "auto-approve.sh: $*" >&2; exit 2; }

input="$(cat)"
jq -e 'type == "object" and (.tickets | type) == "array"
  and all(.tickets[]; type == "object" and (.project | type) == "string" and (.blockers | type) == "array"
    and has("description") and ((.description | type) | IN("string", "null"))
    and all(.blockers[]; type == "object" and (.id | type) == "string" and (.state | type) == "string"))' \
  >/dev/null 2>&1 <<<"$input" || die "input must be {tickets: [{id, state, labels, project, blockers: [{id, state}]}]}"

# PR #138 finding: the settings are ops/factory-settings.md as merged on the remote main branch, never the piped "doc".
# A working copy that differs from the local HEAD -> approve nothing, held "settings-dirty" (OPS-192 tamper alarm); a
# remote copy that cannot be read and verified -> held "settings-unreadable". Fail closed. The mode is unknown then, so
# a settings hold prints mode guarded. Same read as merge-gate.sh: skills/dispatch/scripts/settings-main.sh.
held() { # held <reason> <mode>
  jq -cn --arg c "$C" --arg h "$1" --arg m "$2" '{mode: $m, approve: [], skip: [], comment: $c, comments: {}, held: $h}'
  echo "auto-approve.sh: $1; approving nothing" >&2; exit 0; }
set_out="$(bash "$here/settings-main.sh" "$root" ops/factory-settings.md 2>/dev/null || true)"
case "${set_out%%$'\n'*}" in
  STATE=ok) ;;
  STATE=dirty) held settings-dirty guarded ;;
  *) held settings-unreadable guarded ;;   # unreadable or any unexpected output
esac
set_text=""; [[ "$set_out" != *$'\n'* ]] || set_text="${set_out#*$'\n'}"
settings="$(printf '%s\n' "$set_text" | bash "$here/settings.sh")"
grep -qx 'MODE=express' <<<"$settings" || { none guarded; exit 0; }
# OPS-238: ops/dispatch.env is the copy merged on the remote main branch, never the local HEAD or working copy.
# A working copy that differs from the local HEAD -> approve nothing, held "settings-dirty" (OPS-192 tamper alarm);
# a remote copy that cannot be read and verified -> held "settings-unreadable". Fail closed. Same read as
# merge-gate.sh (load_cfg).
main_state="$(bash "$here/settings-main.sh" "$root" ops/dispatch.env 2>/dev/null | head -1 || true)"
case "$main_state" in
  STATE=ok) ;;
  STATE=dirty) held settings-dirty express ;;
  *) held settings-unreadable express ;;   # unreadable or any unexpected output
esac
repos="$({ grep -E '^REPO ' <<<"$settings" || true; } | jq -Rn '[inputs | split(" ") | {key: (.[1] | ascii_downcase), value: .[2]}] | from_entries')"
registry="$({ grep -v '^#' "$root/ops/projects.tsv" 2>/dev/null || true; } \
  | jq -Rn '[inputs | split("\t") | select(length >= 2) | {key: .[0], value: (.[1] | ascii_downcase)}] | from_entries')"

gate="$(jq -c '[.tickets[] | {id, state, labels}]' <<<"$input" | bash "$here/../../approve/scripts/approve-check.sh" all)" || exit 2
out="$(jq -c --argjson gate "$gate" --argjson repos "$repos" --argjson reg "$registry" --arg c "$C" '
  (.tickets | map({key: .id, value: .}) | from_entries) as $t
  | [$gate.approve[] | $t[.] as $x
     | ($reg[$x.project]) as $repo | ($repos[$repo // ""] // "guarded") as $set
     | {id: ., reason: (if any($x.blockers[]; .state != "Done") then "blocked"
                        elif $repo == null then "unknown-project"
                        elif ($set | IN("express", "prototype")) then null
                        else "repo-\($set)" end)}] as $r
  | {mode: "express", approve: [$r[] | select(.reason == null) | .id],
     skip: ($gate.skip + [$r[] | select(.reason != null)]), comment: $c}' <<<"$input")" || die "could not decide"

# Scope revision per approved ticket: scope-hash.sh exit 2 (empty) or 3 (no criteria heading) -> none; any other
# exit (5 ambiguous, 6 unreadable, 4 no sha256) stops the run with exit 2, so nothing is auto-approved.
scopes='{}'
while IFS= read -r id; do
  [ -n "$id" ] || continue
  rc=0; h="$(jq -c --arg id "$id" '[.tickets[] | select(.id == $id)][0] | {description}' <<<"$input" \
    | bash "$here/../../approve/scripts/scope-hash.sh" --json 2>/dev/null)" || rc=$?
  case "$rc" in 0) ;; 2|3) h=none ;; *) die "scope hash failed for $id" ;; esac
  scopes="$(jq -c --arg id "$id" --arg h "$h" '. + {($id): $h}' <<<"$scopes")"
  # OPS-178: one decision record per approved ticket (decision.sh emit). A scope of none has no record in v1
  # (approved needs scope.hash). A failure to record is reported and never changes the approval.
  if [[ "$h" =~ ^[0-9a-f]{12} ]]; then
    fsha="$(git -C "$root" rev-parse HEAD 2>/dev/null || true)"; [[ "$fsha" =~ ^[0-9a-f]{40}$ ]] || fsha="$(printf '0%.0s' {1..40})"
    jq -cn --argjson in "$input" --arg id "$id" --arg h "${h:0:12}" --arg f "$fsha" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --argjson reg "$registry" '
      ($in.tickets[] | select(.id == $id) | .project) as $p
      | {kind: "approve", decision: "approved", by: "auto-approve", factorySha: $f, at: $at,
         subject: {ticket: $id, repo: $reg[$p], pr: null, headSha: null, mergeSha: null},
         scope: {hash: $h, approvedHash: null},
         evidence: {ticketUrl: null, prUrl: null, reviewUrl: null, ciRunUrl: null, approvalUrl: null}}' \
      | bash "$here/decision.sh" emit 2>&1 >/dev/null | { grep -v 'key already logged' || true; } | sed 's/^/auto-approve.sh: decision record: /' >&2 || true
  fi
done < <(jq -r '.approve[]' <<<"$out")
jq -c --argjson s "$scopes" '.comment as $c | . + {comments: ($s | with_entries(.value = "\($c) scope=\(.value)"))}' <<<"$out"
