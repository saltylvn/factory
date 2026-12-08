#!/usr/bin/env bash
# Eval run record v1: the contract between the Factory and War Room (fields in evals/README.md).
# Usage:
#   record.sh validate <file|->   check a record; silent and exit 0 when valid
#   record.sh comment <file>      print the Factory eval log comment body for a valid record
# Fails closed: prints the first problem on stderr and exits 2. jq only.
set -euo pipefail
die() { echo "record.sh: $*" >&2; exit 2; }

# Emits problems in order; the caller keeps the first. Shape and types first, so the
# cross-field rules below only ever see well-typed values.
read -r -d '' PROBLEMS <<'JQ' || true
def nonneg_int: type == "number" and . >= 0 and . == floor;
def nonempty_str: type == "string" and length > 0;
def iso: type == "string"
  and test("^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](\\.[0-9]{1,9})?Z$");
def keys_only($path; $allowed; $required):
  (($required - keys)[] | "missing key: \($path)\(.)"),
  ((keys - $allowed)[] | "unknown key: \($path)\(.)");
def int_fields($path; $names): . as $o | $names[] | select(($o[.] | nonneg_int) | not)
  | "\($path)\(.) must be an integer >= 0";
# C0, DEL, C1 (U+0080-U+009F, incl. NEL and CSI) and the U+2028/U+2029 line and paragraph separators.
def ctrl: explode | any(.[]; . < 32 or (. >= 127 and . <= 159) or . == 8232 or . == 8233);
# Sortable [seconds, fraction] so "...00.5Z" and "...00.25Z" compare by value, not by text.
def instant: [.[0:19], (capture("(?<f>\\.[0-9]+)?Z$").f // ".0" | "0" + . | tonumber)];
def tally: group_by(.category)
  | map({key: .[0].category, value: {planted: length, caught: (map(select(.pass)) | length)}})
  | from_entries;

def case_problems($i; $breacher):
  "cases[\($i)]" as $p
  | ["id","category","pass","durS","tok","expected","reported","evidence"] as $base
  | ["hiddenPassed","hiddenTotal","fixAttempts","diffLines","testsAdded"] as $bf
  | if type != "object" then "\($p) must be an object"
    else
      ((($base - keys)[] | "missing key: \($p).\(.)")),
      (if $breacher then (($bf - keys)[] | "\($p) missing breacher field: \(.)")
       else ((keys - $base) | map(select(IN($bf[]))))[] | "\($p).\(.) is only allowed for breacher" end),
      ((keys - $base - $bf)[] | "unknown key: \($p).\(.)"),
      (select(.id | nonempty_str | not) | "\($p).id must be a non-empty string"),
      (select(.category | nonempty_str | not) | "\($p).category must be a non-empty string"),
      (select(.pass | type != "boolean") | "\($p).pass must be a boolean"),
      (select((.durS | type == "number" and . >= 0) | not) | "\($p).durS must be a number >= 0"),
      (select((.tok == null or (.tok | nonneg_int)) | not) | "\($p).tok must be an integer >= 0 or null"),
      (select((.expected | type == "array" and all(.[]; type == "string"
          or (type == "array" and all(.[]; type == "string")))) | not)
        | "\($p).expected must be an array of strings or string arrays"),
      (select((.reported | type == "array" and all(.[]; type == "string")) | not)
        | "\($p).reported must be an array of strings"),
      (.evidence as $e
        | if ($e | type) != "array" then "\($p).evidence must be an array"
          elif ($e | length) > 5 then "\($p).evidence must have at most 5 lines"
          else $e | to_entries[] | .key as $j | .value
            | if type != "string" then "\($p).evidence[\($j)] must be a string"
              elif length > 200 then "\($p).evidence[\($j)] is longer than 200 chars"
              elif ctrl then "\($p).evidence[\($j)] has a control character"
              else empty end
          end),
      (if $breacher then
         int_fields("\($p)."; $bf),
         (select(all($bf[] as $k | .[$k]; nonneg_int)) |
           (select(.hiddenPassed > .hiddenTotal) | "\($p).hiddenPassed is more than hiddenTotal"),
           (select(.pass != (.hiddenTotal > 0 and .hiddenPassed == .hiddenTotal))
             | "\($p).pass must equal all hidden tests passed"))
       else empty end)
    end;

def problems:
  if type != "object" then "record must be an object"
  else
    ["version","suite","runId","startedAt","finishedAt","factorySha","model","aborted",
     "deterministic","cases","summary"] as $top
    | keys_only(""; $top; $top),
      (select(.version != 1) | "version must be 1"),
      (select(.suite | IN("sentinel","breacher") | not) | "suite must be \"sentinel\" or \"breacher\""),
      (select((.runId | type == "string" and test("^[A-Za-z0-9_-][A-Za-z0-9._-]{0,63}$")) | not)
        | "runId must be 1-64 chars of A-Z a-z 0-9 . _ - (not starting with .)"),
      (select(.startedAt | iso | not) | "startedAt must be an ISO 8601 UTC timestamp"),
      (select(.finishedAt | iso | not) | "finishedAt must be an ISO 8601 UTC timestamp"),
      (select((.startedAt | iso) and (.finishedAt | iso)
          and ((.finishedAt | instant) < (.startedAt | instant)))
        | "finishedAt is before startedAt"),
      (select((.factorySha | type == "string" and test("^[0-9a-f]{40}$")) | not)
        | "factorySha must be 40 lowercase hex chars"),
      (select(.model | nonempty_str | not) | "model must be a non-empty string"),
      (select(.aborted | (. == null or . == "kill-switch" or . == "cap") | not)
        | "aborted must be null, \"kill-switch\" or \"cap\""),
      (.deterministic | if type != "object" then "deterministic must be an object"
        else keys_only("deterministic."; ["suites","passed","failed"]; ["suites","passed","failed"]),
             int_fields("deterministic."; ["suites","passed","failed"]) end),
      ((.suite == "breacher") as $b
        | .cases | if type != "array" then "cases must be an array"
          else (to_entries[] | .key as $i | .value | case_problems($i; $b)),
               (select(map(.id) | length != (unique | length)) | "duplicate case id")
          end),
      (.summary | if type != "object" then "summary must be an object"
        else ["cases","passed","byCategory","controls","extraFindings"] as $s
          | keys_only("summary."; $s; $s),
            int_fields("summary."; ["cases","passed","extraFindings"]),
            (select(.byCategory | type != "object") | "summary.byCategory must be an object"),
            (select(.controls | type != "object") | "summary.controls must be an object"),
            (.controls | select(type == "object")
              | keys_only("summary.controls."; ["n","flagged"]; ["n","flagged"]),
                int_fields("summary.controls."; ["n","flagged"]))
        end),
      # Totals must equal the case list (checked once every case is well-formed).
      (.cases as $c | .summary as $s
        | select(($c | type) == "array" and ($s | type) == "object") |
          ($c | length) as $n | ($c | map(select(.pass == true)) | length) as $p |
          (select($s.cases != $n) | "summary.cases is \($s.cases) but there are \($n) cases"),
          (select($s.passed != $p) | "summary.passed is \($s.passed) but \($p) cases passed"),
          (select($s.byCategory != ($c | map(select(.category != "control")) | tally))
            | "summary.byCategory does not match the cases"),
          ($c | map(select(.category == "control"))) as $ctl
          | select($s.controls != {n: ($ctl | length), flagged: ($ctl | map(select(.pass == false)) | length)})
          | "summary.controls does not match the cases")
  end;

first(problems) // empty
JQ

validate() { # $1 = JSON text; prints nothing when valid
  jq -e . >/dev/null 2>&1 <<<"$1" || die "not valid JSON"
  [[ "$(jq -c 'type' <<<"$1")" == '"object"' ]] || die "record must be an object"
  local problem
  problem="$(jq -r "$PROBLEMS" <<<"$1")" || die "validator failed"
  [[ -z "$problem" ]] || die "$problem"
}

read_input() { # $1 = file or -
  if [[ "$1" == "-" ]]; then cat; else [[ -r "$1" ]] || die "cannot read $1"; cat -- "$1"; fi
}

cmd="${1:-}"
case "$cmd" in
  validate)
    [[ $# -eq 2 ]] || die "usage: record.sh validate <file|->"
    json="$(read_input "$2")"; validate "$json" ;;
  comment)
    [[ $# -eq 2 && "$2" != "-" ]] || die "usage: record.sh comment <file>"
    json="$(read_input "$2")"; validate "$json"
    jq -r '"[Overwatch] Eval run \(.suite) \(.runId) passed=\(.summary.passed)/\(.summary.cases)"' <<<"$json"
    echo '```json'
    jq . <<<"$json"
    echo '```' ;;
  *) die "usage: record.sh validate <file|-> | comment <file>" ;;
esac
