#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WIPERFLOW_VERSION="${WIPERFLOW_VERSION:-1.1.0}"
APP_PATH="$ROOT/build/WiperFlow.app"
DMG_PATH="$ROOT/build/WiperFlow-v${WIPERFLOW_VERSION}-arm64.dmg"

if [[ ! -d "$APP_PATH" ]]; then
  echo "ERROR: $APP_PATH not found. Run ./scripts/bundle_app.sh release first." >&2
  exit 1
fi

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

cp -R "$APP_PATH" "$STAGE/WiperFlow.app"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG_PATH"
echo "==> Creating $DMG_PATH..."
hdiutil create -volname "WiperFlow" -srcfolder "$STAGE" -ov -format UDZO "$DMG_PATH" >/dev/null
ls -lh "$DMG_PATH"
