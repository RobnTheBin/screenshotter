#!/usr/bin/env bash
# Packages build/Screenshotter.app into a drag-to-Applications DMG and a zip.
# Usage: ./scripts/package_release.sh [version]   (run build_app.sh first)
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Screenshotter"
VERSION="${1:-${APP_VERSION:-1.0.0}}"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/${APP_NAME}.app"
DIST_DIR="$ROOT_DIR/dist"

if [[ ! -f "$APP_BUNDLE/Contents/Info.plist" || ! -x "$APP_BUNDLE/Contents/MacOS/$APP_NAME" ]]; then
  echo "Error: $APP_BUNDLE is missing or incomplete. Run ./scripts/build_app.sh first." >&2
  exit 1
fi

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR"

ZIP_PATH="$DIST_DIR/${APP_NAME}-${VERSION}.zip"
DMG_PATH="$DIST_DIR/${APP_NAME}-${VERSION}.dmg"

echo "Creating ${ZIP_PATH}..."
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

echo "Creating ${DMG_PATH}..."
STAGING_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGING_DIR"' EXIT
cp -R "$APP_BUNDLE" "$STAGING_DIR/"
ln -s /Applications "$STAGING_DIR/Applications"
hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$STAGING_DIR" \
  -fs HFS+ \
  -format UDZO \
  -ov \
  "$DMG_PATH" >/dev/null

(cd "$DIST_DIR" && shasum -a 256 ./*.zip ./*.dmg > SHA256SUMS.txt)

echo "Release artifacts:"
ls -lh "$DIST_DIR"
