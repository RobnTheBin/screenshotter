#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${1:-release}"
APP_NAME="Screenshotter"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

# Optional overrides (used by CI release builds):
#   APP_VERSION   - CFBundleShortVersionString (default 1.0.0)
#   BUILD_NUMBER  - CFBundleVersion (default 1)
#   ARCHS         - space-separated architectures, e.g. "arm64 x86_64" for a
#                   universal binary (default: host architecture only)
#   ENABLE_UPDATES - 1 lets the app update itself from GitHub releases (default 0,
#                    so development builds aren't replaced by a release)
#   CODESIGN_IDENTITY - signing identity, "-" for ad hoc (default: see end of script)
APP_VERSION="${APP_VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
ARCHS="${ARCHS:-}"
ENABLE_UPDATES="${ENABLE_UPDATES:-0}"

UPDATE_FEED_URL="https://github.com/RobnTheBin/screenshotter/releases/latest/download/appcast.xml"
# Public half of the key that signs updates (SPARKLE_PRIVATE_KEY in CI). Installed copies reject
# updates signed with any other key, so don't change it.
UPDATE_PUBLIC_KEY="pvfJH6PY8QBixKIGsgn1I0ZISQllW+J3fiMlMOXE7ec="

echo "Building ${APP_NAME} ${APP_VERSION} (${CONFIG})..."
cd "$ROOT_DIR"

# The Dynamic Island recording indicator needs the macOS 27.3 SDK. Older toolchains (e.g. CI)
# build without it and the app falls back to the red corner circle.
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
LIVE_ACTIVITY=0
SWIFT_FLAGS=()
if [[ "$(printf '27.3\n%s\n' "$SDK_VERSION" | sort -V | head -n 1)" == "27.3" ]]; then
  LIVE_ACTIVITY=1
  SWIFT_FLAGS=(-Xswiftc -DNATIVE_LIVE_ACTIVITY -Xlinker -weak_framework -Xlinker ActivityKit)
else
  echo "macOS SDK ${SDK_VERSION} < 27.3: building without the Dynamic Island indicator"
fi

# Fetch Sparkle without SwiftPM's keychain lookup, which can hang on a password prompt.
swift package --disable-keychain resolve

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

if [[ -z "$ARCHS" ]]; then
  swift build -c "$CONFIG" ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"}
  BIN_PATH="$(swift build -c "$CONFIG" --show-bin-path)/${APP_NAME}"
  if [[ ! -x "$BIN_PATH" ]]; then
    echo "Error: Built binary not found at $BIN_PATH" >&2
    exit 1
  fi
  cp "$BIN_PATH" "$MACOS_DIR/${APP_NAME}"
else
  ARCH_TMP_DIR="$(mktemp -d)"
  ARCH_BINS=()
  for ARCH in $ARCHS; do
    echo "Building for ${ARCH}..."
    swift build -c "$CONFIG" --arch "$ARCH" ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"}
    ARCH_BIN="$(swift build -c "$CONFIG" --arch "$ARCH" --show-bin-path)/${APP_NAME}"
    if [[ ! -x "$ARCH_BIN" ]]; then
      echo "Error: Built binary not found at $ARCH_BIN" >&2
      exit 1
    fi
    # Newer SwiftPM versions share one output directory across architectures,
    # so copy each slice out before building the next one.
    cp "$ARCH_BIN" "$ARCH_TMP_DIR/${APP_NAME}-${ARCH}"
    ARCH_BINS+=("$ARCH_TMP_DIR/${APP_NAME}-${ARCH}")
  done
  lipo -create "${ARCH_BINS[@]}" -output "$MACOS_DIR/${APP_NAME}"
  rm -rf "$ARCH_TMP_DIR"
  lipo -info "$MACOS_DIR/${APP_NAME}"
fi
chmod +x "$MACOS_DIR/${APP_NAME}"

SPARKLE_FRAMEWORK="$CONTENTS_DIR/Frameworks/Sparkle.framework"
mkdir -p "$CONTENTS_DIR/Frameworks"
ditto "$ROOT_DIR/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$SPARKLE_FRAMEWORK"
# Only sandboxed apps need the XPC services; headers are build-time only.
for ITEM in XPCServices Headers PrivateHeaders Modules; do
  rm -rf "${SPARKLE_FRAMEWORK:?}/$ITEM" "${SPARKLE_FRAMEWORK:?}/Versions/B/$ITEM"
done

UPDATE_PLIST_KEYS=""
if [[ "$ENABLE_UPDATES" == 1 ]]; then
  UPDATE_PLIST_KEYS="    <key>SUFeedURL</key>
    <string>${UPDATE_FEED_URL}</string>
    <key>SUPublicEDKey</key>
    <string>${UPDATE_PUBLIC_KEY}</string>
    <key>SUEnableAutomaticChecks</key>
    <true/>"
fi

cat > "$CONTENTS_DIR/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Screenshotter</string>
    <key>CFBundleExecutable</key>
    <string>Screenshotter</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.screenshotter.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Screenshotter</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSSupportsLiveActivities</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Screenshotter records your microphone when you record the screen with commentary.</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>Screenshotter needs Screen Recording access to capture screenshots, GIFs, and videos.</string>
${UPDATE_PLIST_KEYS}
</dict>
</plist>
EOF

WIDGET_BUNDLE="$CONTENTS_DIR/PlugIns/RecordingActivityWidget.appex"
if [[ "$LIVE_ACTIVITY" == 1 ]]; then
  echo "Building Dynamic Island extension..."
  mkdir -p "$WIDGET_BUNDLE/Contents/MacOS"
  WIDGET_TMP_DIR="$(mktemp -d)"
  WIDGET_BINS=()
  for ARCH in ${ARCHS:-$(uname -m)}; do
    xcrun --sdk macosx swiftc -O -swift-version 6 -parse-as-library -application-extension \
      -target "${ARCH}-apple-macos27.3" -D NATIVE_LIVE_ACTIVITY \
      -module-name RecordingActivityWidget \
      -Xlinker -e -Xlinker _NSExtensionMain \
      "$ROOT_DIR/Sources/Screenshotter/Overlay/RecordingActivityAttributes.swift" \
      "$ROOT_DIR/Sources/RecordingActivityWidget/RecordingActivityWidget.swift" \
      -o "$WIDGET_TMP_DIR/$ARCH"
    WIDGET_BINS+=("$WIDGET_TMP_DIR/$ARCH")
  done
  lipo -create "${WIDGET_BINS[@]}" -output "$WIDGET_BUNDLE/Contents/MacOS/RecordingActivityWidget"
  rm -rf "$WIDGET_TMP_DIR"

  cat > "$WIDGET_BUNDLE/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDisplayName</key>
    <string>Screenshotter</string>
    <key>CFBundleExecutable</key>
    <string>RecordingActivityWidget</string>
    <key>CFBundleIdentifier</key>
    <string>com.screenshotter.app.recording-activity</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>RecordingActivityWidget</string>
    <key>CFBundlePackageType</key>
    <string>XPC!</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleSupportedPlatforms</key>
    <array>
        <string>MacOSX</string>
    </array>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>27.3</string>
    <key>NSExtension</key>
    <dict>
        <key>NSExtensionPointIdentifier</key>
        <string>com.apple.widgetkit-extension</string>
    </dict>
</dict>
</plist>
EOF
fi

# Generate AppIcon.icns from a crisp native CoreGraphics icon matching assets/icon.svg
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET_DIR"
mkdir -p "$ICONSET_DIR"

swift - "$ICONSET_DIR" << 'SWIFT_ICON'
import AppKit
import CoreGraphics
import Foundation

let outDir = CommandLine.arguments[1]
let sizes: [(name: String, px: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for item in sizes {
    let s = CGFloat(item.px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: item.px,
        pixelsHigh: item.px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let colors = [
        CGColor(red: 0.02, green: 0.62, blue: 0.90, alpha: 1.0),
        CGColor(red: 0.01, green: 0.42, blue: 0.72, alpha: 1.0)
    ] as CFArray
    let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: s), end: CGPoint(x: 0, y: 0), options: [])
    ctx.restoreGState()

    // Subtle viewfinder corners + crisp "S" monogram
    let font = NSFont.systemFont(ofSize: s * 0.48, weight: .semibold)
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: NSColor.white
    ]
    let str = "S" as NSString
    let strSize = str.size(withAttributes: attrs)
    str.draw(at: CGPoint(x: (s - strSize.width) / 2, y: (s - strSize.height) / 2), withAttributes: attrs)

    NSGraphicsContext.restoreGraphicsState()
    if let png = rep.representation(using: .png, properties: [:]) {
        try png.write(to: URL(fileURLWithPath: "\(outDir)/\(item.name)"))
    }
}
SWIFT_ICON

iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"
rm -rf "$ICONSET_DIR"

# Sign with a stable certificate (using a dedicated local keychain when needed)
# so macOS TCC preserves Screen Recording approval across rebuilds.
SIGN_KEYCHAIN="$HOME/.config/screenshotter/signing.keychain-db"
SIGN_PASS_FILE="$HOME/.config/screenshotter/signing.pass"

# Signs inside out; `codesign --deep` would drop the sandbox entitlement widget extensions require.
sign_app() {
  if [[ -d "$WIDGET_BUNDLE" ]]; then
    codesign --force "$@" --entitlements "$ROOT_DIR/scripts/widget.entitlements" "$WIDGET_BUNDLE"
  fi
  codesign --force "$@" "$SPARKLE_FRAMEWORK/Versions/B/Autoupdate"
  codesign --force "$@" "$SPARKLE_FRAMEWORK/Versions/B/Updater.app"
  codesign --force "$@" "$SPARKLE_FRAMEWORK"
  codesign --force "$@" "$APP_BUNDLE"
}

find_local_dev_hash() {
  security find-identity -p codesigning "$SIGN_KEYCHAIN" 2>/dev/null \
    | sed -En 's/^[[:space:]]*[0-9]+\) ([0-9A-Fa-f]{40}) "Screenshotter Dev".*/\1/p' \
    | head -n 1 || true
}

if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
  echo "Signing with identity: ${CODESIGN_IDENTITY}"
  sign_app --sign "$CODESIGN_IDENTITY"
else
  VALID_IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
  DEV_IDENTITY="$(printf '%s\n' "$VALID_IDENTITIES" | sed -En 's/.*"((Apple Development|Developer ID Application):[^"]*)".*/\1/p' | head -n 1 || true)"
  if [[ -z "$DEV_IDENTITY" ]] && printf '%s\n' "$VALID_IDENTITIES" | grep -q '"Screenshotter Dev"'; then
    DEV_IDENTITY="Screenshotter Dev"
  fi

  if [[ -n "$DEV_IDENTITY" ]]; then
    echo "Signing with identity: ${DEV_IDENTITY}"
    sign_app --sign "$DEV_IDENTITY"
  else
    if [[ ! -f "$SIGN_KEYCHAIN" || ! -f "$SIGN_PASS_FILE" ]]; then
      "$ROOT_DIR/scripts/setup_signing_cert.sh"
    else
      KC_PASS="$(cat "$SIGN_PASS_FILE")"
      security unlock-keychain -p "$KC_PASS" "$SIGN_KEYCHAIN" >/dev/null 2>&1 || true
      if [[ -z "$(find_local_dev_hash)" ]]; then
        "$ROOT_DIR/scripts/setup_signing_cert.sh"
      fi
    fi

    KC_PASS="$(cat "$SIGN_PASS_FILE")"
    security unlock-keychain -p "$KC_PASS" "$SIGN_KEYCHAIN" >/dev/null 2>&1
    SIGN_IDENTITY="$(find_local_dev_hash)"

    if [[ -n "$SIGN_IDENTITY" ]]; then
      echo "Signing with local certificate 'Screenshotter Dev' (${SIGN_IDENTITY})"
      sign_app --keychain "$SIGN_KEYCHAIN" --sign "$SIGN_IDENTITY"
    else
      echo "Signing with identity: -"
      sign_app --sign -
    fi
  fi
fi

codesign --verify --deep --strict "$APP_BUNDLE"

echo "Built app bundle: $APP_BUNDLE"
echo "Run with: open \"$APP_BUNDLE\""
