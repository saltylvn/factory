# shellcheck shell=bash
# The one dispatch log item rule, sourced by budget.sh and metrics.sh (never run on its own).
# Item: <ticket>:<agent>:<action>:<ok|failed>, optionally followed by all four per-run metrics
# :dur=<s>:tok=<n|->:fix=<n|->:round=<n|-> (OPS-58). Old 4-field items stay valid.
# Optional last field :ord=p<1-4|->.d<YYYYMMDD|->.t<1-4|->: the priority order key route.sh printed (OPS-105).
# Recon logs research (OPS-72); old intel items stay valid.
# Sentinel Teams log as <ticket>:team-alpha|team-bravo:check:<outcome>; each is one action.
# shellcheck disable=SC2034  # used by the sourcing script
ITEM='^[A-Z]+-[0-9]+:((breacher|sentinel|recon|none):(build|fix|review|research|intel|escalate)|team-(alpha|bravo):check):(ok|failed)(:dur=[0-9]+:tok=([0-9]+|-):fix=([0-9]+|-):round=([0-9]+|-))?(:ord=p[1-4-]\.d([0-9]{8}|-)\.t[1-4-])?$'
