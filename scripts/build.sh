#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$PROJECT_DIR/build"
MODULE_CACHE_DIR="$BUILD_DIR/module-cache"

rm -rf "$MODULE_CACHE_DIR"
mkdir -p "$BUILD_DIR" "$MODULE_CACHE_DIR"

(
  cd "$PROJECT_DIR"
  swiftc \
    -module-cache-path "$MODULE_CACHE_DIR" \
    Sources/WalkReminder/WalkReminder.swift \
    -o "$BUILD_DIR/walk-reminder"
)

echo "$BUILD_DIR/walk-reminder"
