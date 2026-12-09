#!/usr/bin/env bash
# Desktop notification hook (Notification). Observe-only: always exits 0.
# Shows the event type only, never the message (it can carry ticket text). No-op without osascript.
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
. "$here/lib.sh"

hook_read_input observe
command -v osascript >/dev/null 2>&1 || exit 0
kind="$(hook_field .notification_type)"
[[ -n "$kind" ]] || kind="$(hook_field .hook_event_name)"
# Event types are short identifiers; anything else is shown as a generic label.
[[ "$kind" =~ ^[A-Za-z0-9_.-]{1,40}$ ]] || kind="Notification"
osascript -e 'on run argv' -e 'display notification (item 1 of argv) with title "Factory"' -e 'end run' "Claude Code: $kind" >/dev/null 2>&1 || true
exit 0
