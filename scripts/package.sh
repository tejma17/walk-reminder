#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${1:-1.0.0}"
if (( ${#VERSION} > 96 )) || [[ ! "$VERSION" =~ ^[0-9]+[.][0-9]+[.][0-9]+([-+.][A-Za-z0-9]+)*$ ]]; then
  printf 'Use a version such as 1.0.0 or 1.0.0-beta.1.\n' >&2
  exit 2
fi

DIST_DIR="$PROJECT_DIR/dist"
PACKAGE_ROOT="$DIST_DIR/package-root"
APP_DIR="$PACKAGE_ROOT/Walk Reminder.app"
APP_CONTENTS_DIR="$APP_DIR/Contents"
APP_MACOS_DIR="$APP_CONTENTS_DIR/MacOS"
APP_RESOURCES_DIR="$APP_CONTENTS_DIR/Resources"
ZIP_PATH="$DIST_DIR/Walk-Reminder-$VERSION.zip"
SHA_PATH="$ZIP_PATH.sha256"

"$PROJECT_DIR/scripts/build.sh" >/dev/null

rm -rf "$PACKAGE_ROOT"
rm -f "$ZIP_PATH" "$SHA_PATH"
mkdir -p "$APP_MACOS_DIR" "$APP_RESOURCES_DIR" "$DIST_DIR"

install -m 755 "$PROJECT_DIR/build/walk-reminder" "$APP_MACOS_DIR/walk-reminder"
install -m 644 "$PROJECT_DIR/Resources/Info.plist" "$APP_CONTENTS_DIR/Info.plist"

if [[ -d "$PROJECT_DIR/Resources/Icons" ]]; then
  /usr/bin/ditto --norsrc --noextattr --noacl "$PROJECT_DIR/Resources/Icons" "$APP_RESOURCES_DIR"
fi

/usr/bin/codesign --force --sign - "$APP_DIR"
/usr/bin/codesign --verify --strict "$APP_DIR"

(
  cd "$PACKAGE_ROOT"
  /usr/bin/ditto -c -k --norsrc --noextattr --noacl --keepParent "Walk Reminder.app" "$ZIP_PATH"
)

(
  cd "$DIST_DIR"
  /usr/bin/shasum -a 256 "${ZIP_PATH##*/}" > "${SHA_PATH##*/}"
)

echo "$ZIP_PATH"
echo "$SHA_PATH"
