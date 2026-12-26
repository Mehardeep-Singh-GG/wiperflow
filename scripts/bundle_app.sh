#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

BUILD_CONFIG="${1:-release}"
WIPERFLOW_VERSION="${WIPERFLOW_VERSION:-1.1.0}"
WIPERFLOW_BUILD="${WIPERFLOW_BUILD:-2}"
APP_DIR="$ROOT/build/WiperFlow.app"
CONTENTS="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RES_DIR="$CONTENTS/Resources"
HELPER_DIR="$CONTENTS/Helpers/whisper"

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

# Choose stable local signing cert if trusted, otherwise fall back cleanly to ad-hoc "-".
PREFERRED_ID="${WIPERFLOW_CODESIGN_IDENTITY:-WiperFlow Local Dev}"
if security find-identity -v -p codesigning | grep -q "\"$PREFERRED_ID\""; then
  SIGN_ID="$PREFERRED_ID"
else
  SIGN_ID="-"
fi
echo "==> Signing identity: $SIGN_ID"

# Bundle whisper-server + ggml Metal/CPU/BLAS backends if installed via Homebrew.
if [[ -x /opt/homebrew/bin/whisper-server ]]; then
  echo "==> Bundling whisper-server & ggml Metal backends..."
  WS_REAL="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' /opt/homebrew/bin/whisper-server)"
  WS_LIB_DIR="$(cd "$(dirname "$WS_REAL")/../lib" && pwd)"
  GGML_LIB_DIR="/opt/homebrew/opt/ggml/lib"
  GGML_LIBEXEC_DIR="$(python3 -c 'import os,glob; m=sorted(glob.glob("/opt/homebrew/Cellar/ggml/*/libexec")); print(m[-1] if m else "")')"

  mkdir -p "$HELPER_DIR"
  cp "$WS_REAL" "$HELPER_DIR/whisper-server"
  chmod u+w,a+x "$HELPER_DIR/whisper-server"

  for dylib in "$WS_LIB_DIR/libwhisper.1.dylib" "$GGML_LIB_DIR/libggml.1.dylib" "$GGML_LIB_DIR/libggml-base.1.dylib"; do
    if [[ -f "$dylib" ]]; then
      base="$(basename "$dylib")"
      cp -L "$dylib" "$HELPER_DIR/$base"
      chmod u+w "$HELPER_DIR/$base"
    fi
  done

  if [[ -n "$GGML_LIBEXEC_DIR" && -d "$GGML_LIBEXEC_DIR" ]]; then
    for so in "$GGML_LIBEXEC_DIR"/libggml-*.so; do
      [[ -f "$so" ]] || continue
      base="$(basename "$so")"
      cp -L "$so" "$HELPER_DIR/$base"
      chmod u+w "$HELPER_DIR/$base"
    done
  fi

  # Rewrite absolute Homebrew dylib references to @loader_path so the app is self-contained.
  rewrite_refs() {
    local target="$1"
    install_name_tool -add_rpath "@loader_path" "$target" 2>/dev/null || true
    for libname in libwhisper.1.dylib libggml.1.dylib libggml-base.1.dylib; do
      local matches
      matches="$(otool -L "$target" | awk -v n="$libname" '$1 ~ n {print $1}')"
      for oldref in $matches; do
        if [[ "$oldref" != "@rpath/$libname" && "$oldref" != "@loader_path/$libname" ]]; then
          install_name_tool -change "$oldref" "@loader_path/$libname" "$target" 2>/dev/null || true
        fi
      done
    done
  }

  for f in "$HELPER_DIR"/*.dylib "$HELPER_DIR"/*.so "$HELPER_DIR/whisper-server"; do
    [[ -f "$f" ]] || continue
    if [[ "$f" == *.dylib ]]; then
      install_name_tool -id "@loader_path/$(basename "$f")" "$f" 2>/dev/null || true
    fi
    rewrite_refs "$f"
    codesign --force --sign "$SIGN_ID" "$f" >/dev/null
  done

  # Smoke-test bundled whisper-server loads Metal backend cleanly without Homebrew paths.
  if GGML_BACKEND_DIR="$HELPER_DIR" "$HELPER_DIR/whisper-server" --help >/dev/null 2>&1; then
    echo "==> Bundled whisper-server smoke test PASSED!"
  else
    echo "WARN: Bundled whisper-server smoke test failed; removing helper so app uses Homebrew fallback."
    rm -rf "$CONTENTS/Helpers"
  fi
fi

cat > "$CONTENTS/Info.plist" << EOF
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
    <string>${WIPERFLOW_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${WIPERFLOW_BUILD}</string>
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

echo "==> Codesigning WiperFlow.app..."
codesign --force --deep --sign "$SIGN_ID" "$APP_DIR"

echo "==> Done: $APP_DIR"
ls -lh "$MACOS_DIR/WiperFlow" "$RES_DIR/AppIcon.icns"
