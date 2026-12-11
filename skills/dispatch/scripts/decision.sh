#!/usr/bin/env bash
# Decision record v1: one hash-chained, idempotent record per approval, merge, hold or outcome.
# Schema, vocabularies and keys: playbook/patterns/decision-record.md. jq only, like evals/lib/record.sh.
# Usage:
#   decision.sh validate <file|->   check a record; silent and exit 0 when valid
#   decision.sh build               gate facts JSON on stdin -> a valid record (adds version, prev=genesis,
#                                   key when absent, at=now when absent, null/empty defaults) on stdout
#   decision.sh append              record on stdin -> logs/decisions.jsonl with prev = sha256 of the previous
#                                   record's canonical JSON (jq -S -c), or genesis; a key already in the log
#                                   is skipped (exit 0, no write)
#   decision.sh emit                gate facts JSON on stdin -> tier by the fixed rules (design 3.9), then build | append.
#                                   Optional facts: lines (changed lines of a merged PR; > 200 adds cap lines-over-200),
#                                   firstMerge (true adds first-merge-in-repo); both are removed before the record is built.
#                                   tier: approve for held or by commander; notify when caps has lines-over-200,
#                                   first-merge-in-repo or identity-warn; else autonomous. A tier in the facts is kept.
#   decision.sh comment <file>      the Factory decision log comment body for a valid record
#   decision.sh chain <file>        verify every prev and record; first break on stderr, exit 1
# Env: FACTORY_ROOT (default ~/Builder), DECISION_LOG (default $FACTORY_ROOT/logs/decisions.jsonl).
# Fails closed: first problem on stderr, exit 2 (bad input or state); chain break exits 1. Nothing here calls the queue or
# Old tracker: the vocabularies keep "linear" (system, linear.app URLs) so the hash chain of earlier records still verifies.
# Mirror to GitHub (not wired yet): `comment <file>` is the body; the writer posts it with `queue-github-write.sh comment
# GH-<decision log issue> <key>`, and a record's key (it has # and /) is not a valid writer key: use decision-<24 hex of its sha256>.
set -euo pipefail
die() { echo "decision.sh: $*" >&2; exit 2; }
root="${FACTORY_ROOT:-$HOME/Builder}"
log="${DECISION_LOG:-$root/logs/decisions.jsonl}"

read -r -d '' DEFS <<'JQ' || true
def isint: type == "number" and . == floor;
def isscore: isint and . >= 1 and . <= 3;
def nullable(f): if . == null then empty else f end;
def sha40: type == "string" and test("\\A[0-9a-f]{40}\\z");
def iso: type == "string"
  and test("\\A[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](\\.[0-9]{1,9})?Z\\z");
def keys_only($path; $allowed; $required):
  (($required - keys)[] | "missing key: \($path)\(.)"),
  ((keys - $allowed)[] | "unknown key: \($path)\(.)");
def one_of($p; $list):
  if type == "string" and (. as $x | $list | index($x) != null) then empty
  else "\($p) must be one of: \($list | join(", "))" end;
def scores($p; $names):
  if type != "object" then "\($p) must be an object"
  else keys_only("\($p)."; $names; $names),
       (. as $o | $names[] | select(($o[.] | isscore) | not) | "\($p).\(.) must be an integer 1-3") end;
def url_ok($repo): type == "string"
  and (startswith("https://github.com/" + $repo + "/") or startswith("https://linear.app/saltylvn/"))
  and test("\\Ahttps://[a-z.]+/[A-Za-z0-9._~/?#=&%+:@-]*\\z") and (contains("..") | not);
def expected_key:
  if .kind == "approve" then "approve:\(.subject.ticket):\(.scope.hash)"
  elif .kind == "outcome" then "outcome:main-ci:\(.subject.mergeSha)"
  elif .decision == "merged" then "merge:\(.subject.repo)#\(.subject.pr):\(.subject.headSha)"
  else "hold:\(.subject.repo)#\(.subject.pr):\(.subject.headSha):\(.holdReason)" end;
JQ

read -r -d '' PROBLEMS <<'JQ' || true
def parts: ["risk","performance","security","correctness","reversibility"];
def shape:
  . as $r
  | ["version","key","kind","decision","at","by","tier","factorySha","subject","scope","readiness","confidence",
     "weakest","caps","checks","holdReason","evidence","actors","ref","prev"] as $top
  | keys_only(""; $top; $top),
    (select(.version != 1) | "version must be 1"),
    (.key | select(type != "string" or (test("\\A[A-Za-z0-9:#/._=-]{1,200}\\z") | not))
      | "key must be 1-200 chars of A-Z a-z 0-9 : # / . _ = -"),
    (.kind | one_of("kind"; ["approve","merge","outcome"])),
    (.decision | one_of("decision"; ["approved","merged","held","main-ci-green","main-ci-red"])),
    (.at | select(iso | not) | "at must be an ISO 8601 UTC timestamp"),
    (.by | one_of("by"; ["auto-approve","merge-gate","commander"])),
    (.tier | one_of("tier"; ["autonomous","notify","approve"])),
    (.factorySha | select(sha40 | not) | "factorySha must be 40 lowercase hex chars"),
    (.subject | if type != "object" then "subject must be an object"
      else keys_only("subject."; ["ticket","repo","pr","headSha","mergeSha"]; ["ticket","repo","pr","headSha","mergeSha"]),
        (.ticket | select(type != "string" or (test("\\A[A-Z][A-Z0-9]{1,9}-[0-9]+\\z") | not))
          | "subject.ticket must be a ticket id like GH-61"),
        (.repo | select(type != "string" or (test("\\A[A-Za-z0-9._-]+/[A-Za-z0-9._-]+\\z") | not))
          | "subject.repo must be owner/name"),
        (.pr | select(. != null and (isint and . >= 1 | not)) | "subject.pr must be an integer >= 1 or null"),
        (.headSha | select(. != null and (sha40 | not)) | "subject.headSha must be 40 lowercase hex or null"),
        (.mergeSha | select(. != null and (sha40 | not)) | "subject.mergeSha must be 40 lowercase hex or null")
      end),
    (.scope | if type != "object" then "scope must be an object"
      else keys_only("scope."; ["hash","approvedHash"]; ["hash","approvedHash"]),
        (. as $o | ("hash","approvedHash") as $k | $o[$k]
          | select(. != null and (type != "string" or (test("\\A[0-9a-f]{12}\\z") | not)))
          | "scope.\($k) must be 12 lowercase hex or null")
      end),
    (.readiness | nullable(if type != "object" then "readiness must be an object or null"
      else keys_only("readiness."; ["maker","checker","final"]; ["maker","checker","final"]),
        (.maker | scores("readiness.maker"; ["clarity","complexity","verifiability"])),
        (.checker | nullable(scores("readiness.checker"; ["clarity","complexity","verifiability"]))),
        (.final | scores("readiness.final"; ["clarity","complexity","verifiability"]))
      end)),
    (.confidence | nullable(if type != "object" then "confidence must be an object or null"
      else keys_only("confidence."; ["proposed","final"]; ["proposed","final"]),
        (.proposed | scores("confidence.proposed"; parts)),
        (.final | scores("confidence.final"; parts))
      end)),
    (.weakest | nullable(if type != "object" then "weakest must be an object or null"
      else keys_only("weakest."; ["part","score"]; ["part","score"]),
        (.part | one_of("weakest.part"; parts)),
        (.score | select(isscore | not) | "weakest.score must be an integer 1-3")
      end)),
    (.caps | if type != "array" then "caps must be an array"
      else (to_entries[] | .key as $i | .value | one_of("caps[\($i)]";
             ["risky-path","lines-over-200","ac-gap","test-only-safety-file","first-merge-in-repo",
              "identity-warn","human-label","factory-repo"])),
           (select(length != (unique | length)) | "caps has a duplicate")
      end),
    (.checks | if type != "array" then "checks must be an array"
      else to_entries[] | .key as $i | .value
        | if type != "object" then "checks[\($i)] must be an object"
          else keys_only("checks[\($i)]."; ["name","result"]; ["name","result"]),
               (.name | one_of("checks[\($i)].name"; ["ci","sentinel","risk","labels","settings","identity","scope"])),
               (.result | one_of("checks[\($i)].result"; ["pass","fail","skip"]))
          end
      end),
    (.holdReason | nullable(select(type != "string" or (test("\\A(confidence:(risk|performance|security|correctness|reversibility)=[1-2]|ci|sentinel|labels|settings|settings-dirty|settings-unreadable|settings-changed-unaudited|risk|merge|state|input|kill-switch|approval:edited|identity(:[a-z][a-z-]*)?|attest:missing)\\z") | not))
      | "holdReason must be one of the fixed reasons (playbook/patterns/decision-record.md)")),
    (.evidence | if type != "object" then "evidence must be an object"
      else keys_only("evidence."; ["ticketUrl","prUrl","reviewUrl","ciRunUrl","approvalUrl"]; ["ticketUrl","prUrl","reviewUrl","ciRunUrl","approvalUrl"]),
        (. as $o | ("ticketUrl","prUrl","reviewUrl","ciRunUrl","approvalUrl") as $k | $o[$k]
          | select(. != null and (url_ok($r.subject.repo) | not))
          | "evidence.\($k) must be a https://github.com/<repo>/... or https://linear.app/saltylvn/... URL or null")
      end),
    (.actors | if type != "array" then "actors must be an array"
      else to_entries[] | .key as $i | .value
        | if type != "object" then "actors[\($i)] must be an object"
          else keys_only("actors[\($i)]."; ["claim","system","login","id","verified"]; ["claim","system","login","id","verified"]),
               (.claim | one_of("actors[\($i)].claim"; ["planner","breacher","sentinel","overwatch","merger","commander"])),
               (.system | one_of("actors[\($i)].system"; ["github","linear"])),
               (.login | select(type != "string" or (test("\\A[A-Za-z0-9][A-Za-z0-9-]{0,38}(\\[bot\\])?\\z") | not))
                 | "actors[\($i)].login must be a GitHub login (or an old tracker login)"),
               (.id | select((isint and . >= 0) or (type == "string" and test("\\A[0-9a-f-]{36}\\z")) | not)
                 | "actors[\($i)].id must be an integer >= 0 or a uuid"),
               (.verified | select(type != "boolean") | "actors[\($i)].verified must be a boolean")
          end
      end),
    (.ref | nullable(select(type != "string" or (test("\\A[A-Za-z0-9:#/._=-]{1,200}\\z") | not))
      | "ref must be a decision key or null")),
    (.prev | select(. != "genesis" and (type != "string" or (test("\\A[0-9a-f]{64}\\z") | not)))
      | "prev must be genesis or 64 lowercase hex chars");

# Cross-field rules; reached only when every field is well-typed.
def cross:
  .kind as $k | .decision as $d | .by as $b | .subject as $s
  | ({approve: ["approved"], merge: ["merged","held"], outcome: ["main-ci-green","main-ci-red"]}) as $dk
  | ({approve: ["auto-approve","commander"], merge: ["merge-gate","commander"], outcome: ["merge-gate"]}) as $bk
  | (select(($dk[$k] | index($d)) == null) | "decision \($d) is not allowed for kind \($k)"),
    (select(($bk[$k] | index($b)) == null) | "by \($b) is not allowed for kind \($k)"),
    (select($d == "held" and .tier != "approve") | "held needs tier approve"),
    (select($b == "commander" and .tier != "approve") | "a commander decision needs tier approve"),
    (if $k == "approve" then
       (("pr","headSha","mergeSha") as $f | select($s[$f] != null) | "approve must have subject.\($f) null"),
       (select(.scope.hash == null) | "approved needs scope.hash"),
       (select(.holdReason != null) | "approve must have holdReason null"),
       (select(.ref != null) | "approve must have ref null")
     elif $k == "merge" then
       (select($s.pr == null) | "merge needs subject.pr"),
       (select($s.headSha == null) | "merge needs subject.headSha"),
       (select(.ref != null) | "merge must have ref null"),
       (if $d == "merged" then
          (select($s.mergeSha == null) | "merged needs subject.mergeSha"),
          (select(.holdReason != null) | "merged must have holdReason null")
        else
          (select($s.mergeSha != null) | "held must have subject.mergeSha null"),
          (select(.holdReason == null) | "held needs holdReason")
        end)
     else
       (select($s.mergeSha == null) | "outcome needs subject.mergeSha"),
       (select(.ref == null) | "outcome needs ref"),
       (select(.ref != null and (.ref | startswith("merge:") | not)) | "ref must be a merge key"),
       (select(.holdReason != null) | "outcome must have holdReason null")
     end),
    (expected_key as $e | select(.key != $e) | "key must be \($e)");

def problems:
  if type != "object" then "record must be an object" else (shape, cross) end;
first(problems) // empty
JQ

problem_of() { # $1 = JSON text; prints the first problem, nothing when valid
  jq -e . >/dev/null 2>&1 <<<"$1" || { echo "not valid JSON"; return; }
  [[ "$(jq -c type <<<"$1")" == '"object"' ]] || { echo "record must be an object"; return; }
  jq -r "$DEFS $PROBLEMS" <<<"$1" || echo "validator failed"
}
validate() { local p; p="$(problem_of "$1")"; [[ -z "$p" ]] || die "$p"; }
canon() { jq -S -c .; }
sha() { printf '%s' "$1" | shasum -a 256 | cut -d' ' -f1; }
read_input() { # $1 = file or -
  if [[ "$1" == "-" ]]; then cat; else [[ -r "$1" ]] || die "cannot read $1"; cat -- "$1"; fi
}

chain() { # $1 = file; exit 1 at the first break
  local f="$1" n=0 prev=genesis line got p
  [[ -r "$f" ]] || die "cannot read $f"
  while IFS= read -r line || [[ -n "$line" ]]; do
    n=$((n+1))
    p="$(problem_of "$line")"
    [[ -z "$p" ]] || { echo "decision.sh: chain broken at line $n: $p" >&2; return 1; }
    got="$(jq -r .prev <<<"$line")"
    [[ "$got" == "$prev" ]] || { echo "decision.sh: chain broken at line $n: prev is $got, expected $prev" >&2; return 1; }
    prev="$(sha "$(canon <<<"$line")")"
  done <"$f"
}

cmd="${1:-}"
case "$cmd" in
  validate)
    [[ $# -eq 2 ]] || die "usage: decision.sh validate <file|->"
    validate "$(read_input "$2")" ;;
  build)
    [[ $# -eq 1 ]] || die "usage: decision.sh build < facts.json"
    rec="$(jq -S -c "$DEFS"'
      ({readiness: null, confidence: null, weakest: null, holdReason: null, ref: null, caps: [], checks: [], actors: []} + .)
      | . + {version: 1, prev: "genesis"}
      | .at //= (now | strftime("%Y-%m-%dT%H:%M:%SZ"))
      | .key //= expected_key' 2>/dev/null)" || die "cannot build a record from these facts"
    validate "$rec"; echo "$rec" ;;
  append)
    [[ $# -eq 1 ]] || die "usage: decision.sh append < record.json"
    rec="$(cat)"; validate "$rec"
    mkdir -p "$(dirname "$log")"; touch "$log"
    n=0; until mkdir "$log.lock" 2>/dev/null; do
      n=$((n+1)); [[ $n -le 50 ]] || die "log is locked: $log.lock"; sleep 0.1
    done
    trap 'rmdir "$log.lock" 2>/dev/null || true' EXIT
    key="$(jq -r .key <<<"$rec")"
    dup="$(jq -s --arg k "$key" 'any(.[]; .key == $k)' "$log")" || die "log is not valid JSON lines"
    if [[ "$dup" == true ]]; then echo "decision.sh: key already logged, not appended: $key" >&2; exit 0; fi
    chain "$log" || die "log chain is broken; not appending"
    last="$(tail -n 1 "$log")"; prev=genesis
    [[ -z "$last" ]] || prev="$(sha "$(canon <<<"$last")")"
    jq -S -c --arg p "$prev" '.prev = $p' <<<"$rec" >>"$log" ;;
  emit)
    [[ $# -eq 1 ]] || die "usage: decision.sh emit < facts.json"
    facts="$(jq -c '
      (.caps // []) as $c
      | .caps = ($c + (if ((.lines // 0) | type == "number" and . > 200) and .decision == "merged" then ["lines-over-200"] else [] end)
                    + (if .firstMerge == true and .decision == "merged" then ["first-merge-in-repo"] else [] end) | unique)
      | del(.lines, .firstMerge)
      | .tier //= (if .decision == "held" or .by == "commander" then "approve"
                   elif any(.caps[]; IN("lines-over-200", "first-merge-in-repo", "identity-warn")) then "notify"
                   else "autonomous" end)' 2>/dev/null)" || die "cannot read these facts"
    bash "${BASH_SOURCE[0]}" build <<<"$facts" | bash "${BASH_SOURCE[0]}" append ;;
  comment)
    [[ $# -eq 2 && "$2" != "-" ]] || die "usage: decision.sh comment <file>"
    json="$(read_input "$2")"; validate "$json"
    jq -r '"[Overwatch] Decision \(.kind) \(if .subject.pr != null then "\(.subject.repo)#\(.subject.pr)" else .subject.ticket end) \(.decision) key=\(.key)"' <<<"$json"
    echo '```json'
    jq -S . <<<"$json"
    echo '```' ;;
  chain)
    [[ $# -eq 2 ]] || die "usage: decision.sh chain <file>"
    chain "$2" ;;
  *) die "usage: decision.sh validate <file|-> | build | append | emit | comment <file> | chain <file>" ;;
esac
