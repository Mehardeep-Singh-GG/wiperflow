#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

BUILD_CONFIG="${1:-release}"
APP_DIR="$ROOT/build/WiperFlow.app"
CONTENTS="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"

echo "==> Building WiperFlow ($BUILD_CONFIG)..."
swift build -c "$BUILD_CONFIG"

BIN_PATH="$ROOT/.build/$BUILD_CONFIG/WiperFlow"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "ERROR: Built binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> Assembling $APP_DIR..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/WiperFlow"
chmod +x "$MACOS_DIR/WiperFlow"

echo "==> Generating WiperFlow.icns..."
swift "$ROOT/scripts/generate_icon.swift" "$RES_DIR/AppIcon.icns"

cat > "$CONTENTS/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>WiperFlow</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.wiperflow.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>WiperFlow</string>
    <key>CFBundleDisplayName</key>
    <string>WiperFlow</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>WiperFlow needs microphone access to transcribe your speech locally on Apple Silicon.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>WiperFlow uses on-device Apple Speech for instant live dictation preview and offline transcription.</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>WiperFlow reads your calendar events to match meeting notes and one-click Notetaker sessions.</string>
    <key>NSCalendarsUsageDescription</key>
    <string>WiperFlow reads your calendar events to match meeting notes and one-click Notetaker sessions.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>WiperFlow pauses and resumes Spotify or Apple Music while you dictate.</string>
    <key>NSScreenCaptureUsageDescription</key>
    <string>WiperFlow optionally captures system audio for meeting notes and active window text when accessibility context is unavailable.</string>
</dict>
</plist>
EOF

echo "==> Ad-hoc codesigning WiperFlow.app..."
codesign --force --deep --sign - "$APP_DIR"

echo "==> Done: $APP_DIR"
ls -lh "$MACOS_DIR/WiperFlow" "$RES_DIR/AppIcon.icns"
