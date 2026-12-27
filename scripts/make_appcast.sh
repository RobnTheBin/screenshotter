#!/usr/bin/env bash
# Writes dist/appcast.xml, the signed feed installed copies read to find the new version.
# Usage: SPARKLE_PRIVATE_KEY=... ./scripts/make_appcast.sh <version>   (run package_release.sh first)
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="$1"
REPO_URL="https://github.com/RobnTheBin/screenshotter"
DOWNLOAD_URL="${DOWNLOAD_URL:-$REPO_URL/releases/download/v$VERSION/}"
NAME="Screenshotter-$VERSION"

if [[ -z "${SPARKLE_PRIVATE_KEY:-}" ]]; then
  echo "Error: SPARKLE_PRIVATE_KEY is not set." >&2
  exit 1
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
cp "$ROOT_DIR/dist/$NAME.zip" "$WORK_DIR/"

# Release notes: commit subjects since the previous version tag.
PREVIOUS_TAG="$(git -C "$ROOT_DIR" describe --tags --abbrev=0 --match 'v*' --exclude "v$VERSION" 2>/dev/null || true)"
{
  echo "<ul>"
  git -C "$ROOT_DIR" log --no-merges --format='%s' ${PREVIOUS_TAG:+"$PREVIOUS_TAG..HEAD"} \
    | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's|.*|<li>&</li>|'
  echo "</ul>"
} > "$WORK_DIR/$NAME.html"

printf '%s' "$SPARKLE_PRIVATE_KEY" | "$ROOT_DIR/.build/artifacts/sparkle/Sparkle/bin/generate_appcast" \
  --ed-key-file - \
  --download-url-prefix "$DOWNLOAD_URL" \
  --link "$REPO_URL" \
  --embed-release-notes \
  "$WORK_DIR"

if ! grep -q 'sparkle:edSignature=' "$WORK_DIR/appcast.xml"; then
  echo "Error: the appcast has no update signature." >&2
  exit 1
fi
cp "$WORK_DIR/appcast.xml" "$ROOT_DIR/dist/appcast.xml"
echo "Wrote dist/appcast.xml"
