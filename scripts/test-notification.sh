#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALLED_BINARY="$HOME/Applications/Walk Reminder.app/Contents/MacOS/walk-reminder"

if [[ -x "$INSTALLED_BINARY" ]]; then
  BINARY="$INSTALLED_BINARY"
else
  BINARY="$("$PROJECT_DIR/scripts/build.sh")"
fi

"$BINARY" --test-notification
