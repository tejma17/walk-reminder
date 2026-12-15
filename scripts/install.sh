#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
USER_ID="$(id -u)"
LABEL="local.walk-reminder"
APP_DIR="$HOME/Applications/Walk Reminder.app"
APP_CONTENTS_DIR="$APP_DIR/Contents"
APP_MACOS_DIR="$APP_CONTENTS_DIR/MacOS"
APP_RESOURCES_DIR="$APP_CONTENTS_DIR/Resources"

"$PROJECT_DIR/scripts/build.sh" >/dev/null

mkdir -p "$APP_MACOS_DIR" "$APP_RESOURCES_DIR" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"

install -m 755 "$PROJECT_DIR/build/walk-reminder" "$APP_MACOS_DIR/walk-reminder"
install -m 644 "$PROJECT_DIR/Resources/Info.plist" "$APP_CONTENTS_DIR/Info.plist"
if [[ -d "$PROJECT_DIR/Resources/Icons" ]]; then
  /usr/bin/ditto --norsrc --noextattr --noacl "$PROJECT_DIR/Resources/Icons" "$APP_RESOURCES_DIR"
fi

/usr/bin/codesign --force --sign - "$APP_DIR" >/dev/null 2>&1 || true

launchctl bootout "gui/$USER_ID/$LABEL" >/dev/null 2>&1 || true
for _ in {1..20}; do
  if ! launchctl print "gui/$USER_ID/$LABEL" >/dev/null 2>&1; then
    break
  fi
  sleep 0.25
done
"$APP_MACOS_DIR/walk-reminder" --install-agent

echo "Installed and started $LABEL"
echo "Grant Screen Recording permission to: $APP_DIR"
