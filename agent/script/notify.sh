#!/usr/bin/env bash
# Push a notification to the paired phone via the local Mackl agent. Never fails the caller.
#   notify.sh "<title>" "<body>"   explicit message
#   notify.sh --hook               Claude Code hook: reads the event JSON on stdin
# Sends only when you are away from the Mac: no keyboard/mouse input for MACKL_AWAY_SECONDS (120)
# and no app keeping the display awake (a playing video holds PreventUserIdleDisplaySleep).
# MACKL_NOTIFY_ALWAYS=1 skips the away check.
set -u
bin="${MACKL_BIN:-/Applications/Mackl.app/Contents/MacOS/Mackl}"
[[ -x "$bin" ]] || exit 0
"$bin" notify "$@" || true
exit 0
