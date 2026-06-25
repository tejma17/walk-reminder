#!/usr/bin/env bash
set -euo pipefail

USER_ID="$(id -u)"
LABEL="local.walk-reminder"
APP_BINARY="$HOME/Applications/Walk Reminder.app/Contents/MacOS/walk-reminder"

if [[ -x "$APP_BINARY" ]]; then
  "$APP_BINARY" --uninstall-agent || true
else
  launchctl bootout "gui/$USER_ID/$LABEL" >/dev/null 2>&1 || true
  rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
fi
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Applications/Walk Reminder.app"

echo "Uninstalled $LABEL"
