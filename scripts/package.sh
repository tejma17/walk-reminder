#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${1:-1.0.0}"
DIST_DIR="$PROJECT_DIR/dist"
PACKAGE_ROOT="$DIST_DIR/package-root"
APP_DIR="$PACKAGE_ROOT/Walk Reminder.app"
APP_CONTENTS_DIR="$APP_DIR/Contents"
APP_MACOS_DIR="$APP_CONTENTS_DIR/MacOS"
APP_RESOURCES_DIR="$APP_CONTENTS_DIR/Resources"
ZIP_PATH="$DIST_DIR/Walk-Reminder-$VERSION.zip"
SHA_PATH="$ZIP_PATH.sha256"

"$PROJECT_DIR/scripts/build.sh" >/dev/null

rm -rf "$PACKAGE_ROOT" "$ZIP_PATH" "$SHA_PATH"
mkdir -p "$APP_MACOS_DIR" "$APP_RESOURCES_DIR" "$DIST_DIR"

install -m 755 "$PROJECT_DIR/build/walk-reminder" "$APP_MACOS_DIR/walk-reminder"
install -m 644 "$PROJECT_DIR/app/Info.plist" "$APP_CONTENTS_DIR/Info.plist"

if [[ -d "$PROJECT_DIR/app/Resources" ]]; then
  /usr/bin/ditto "$PROJECT_DIR/app/Resources" "$APP_RESOURCES_DIR"
fi

/usr/bin/codesign --force --sign - "$APP_DIR" >/dev/null 2>&1 || true

(
  cd "$PACKAGE_ROOT"
  /usr/bin/ditto -c -k --sequesterRsrc --keepParent "Walk Reminder.app" "$ZIP_PATH"
)

/usr/bin/shasum -a 256 "$ZIP_PATH" > "$SHA_PATH"

echo "$ZIP_PATH"
echo "$SHA_PATH"
