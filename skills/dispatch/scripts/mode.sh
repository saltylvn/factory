#!/usr/bin/env bash
# Start of every dispatch run (OPS-85): reads the Factory settings doc (markdown on stdin) with settings.sh,
# appends "<now>\tMODE=<guarded|express>" to the run log, and applies the Express cadence.
# Prints settings.sh's lines, then RUN=go (exit 0) or RUN=skip (exit 5: Express, and the last run that went
# ahead started under 18 minutes ago: a 20-minute cadence with a 2-minute tolerance for scheduler jitter; stop the run). Guarded never skips. Unreadable settings -> guarded.
# Timestamp file: logs/dispatch-last-run (epoch seconds of the last run that went ahead); a corrupt or
# future stamp is ignored (the run goes ahead; the daily caps still bound the day).
# caps.sh reads the latest MODE line of today, so the caps follow the mode this run logged.
# Also saves settings.sh's output to logs/dispatch-settings (rewritten every run): route.sh drops missions
# whose repo is set to off. Deletes logs/settings-audited first (OPS-170): only this run's audit may stamp it.
# Env: FACTORY_ROOT (default ~/Builder), DISPATCH_LOG (default $FACTORY_ROOT/logs/dispatch.log), DISPATCH_NOW (tests).
set -euo pipefail
root="${FACTORY_ROOT:-$HOME/Builder}"
log="${DISPATCH_LOG:-$root/logs/dispatch.log}"; stamp="$(dirname "$log")/dispatch-last-run"
now="${DISPATCH_NOW:-$(date +%Y-%m-%dT%H:%M:%S%z)}"
[[ "$now" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}([+-][0-9]{4}|Z)$ ]] || { echo "mode.sh: DISPATCH_NOW must be ISO with offset" >&2; exit 2; }
GAP=1080   # 18 minutes

# OPS-170: a new run starts unaudited. The settings audit (Step 1a2) re-stamps the doc it audits; a run that skips
# it holds auto-approve and auto-merge, even if the doc matches an earlier run's stamp. Cleared before any exit.
rm -f "$(dirname "$log")/settings-audited"
settings="$(bash "$(dirname "$0")/settings.sh")"
mode="$({ grep -E '^MODE=(guarded|express)$' <<<"$settings" || true; } | head -1 | cut -d= -f2)"
[[ "$mode" =~ ^(guarded|express)$ ]] || mode=guarded
mkdir -p "$(dirname "$log")"
printf '%s\tMODE=%s\n' "$now" "$mode" >> "$log"
printf '%s\n' "$settings" | tee "$(dirname "$log")/dispatch-settings"

# Epoch seconds of $now (ISO with offset), calendar math in jq (no GNU/BSD date differences).
epoch="$(jq -nr --arg t "$now" '$t | capture("^(?<d>.{19})(?<o>Z|[+-][0-9]{4})$")
  | (.d + "Z" | fromdateiso8601) - (if .o == "Z" then 0
      else ((.o[1:3] | tonumber) * 3600 + (.o[3:5] | tonumber) * 60) * (if .o[0:1] == "-" then -1 else 1 end) end)')"
if [ "$mode" = express ] && [ -f "$stamp" ]; then
  last="$(tr -d '[:space:]' < "$stamp")"
  if [[ "$last" =~ ^[0-9]{1,12}$ ]] && [ "$last" -le "$epoch" ]; then
    if [ $(( epoch - last )) -lt "$GAP" ]; then echo RUN=skip; echo "mode.sh: express run under 18 minutes after the last one; skipping" >&2; exit 5; fi
  else echo "mode.sh: ignoring bad timestamp in $stamp" >&2
  fi
fi
printf '%s\n' "$epoch" > "$stamp"
echo RUN=go
