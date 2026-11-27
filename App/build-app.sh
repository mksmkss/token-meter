#!/bin/zsh
# リリースビルドして dist/Token Meter.app を作り、~/Applications に入れる
set -euo pipefail
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
APP="$ROOT/dist/Token Meter.app"
cd "$ROOT"
# この Mac の Command Line Tools は SwiftPM のマニフェストをリンクできないため、swiftc で直接ビルドする
BIN="$ROOT/.build/release"
mkdir -p "$BIN"
swiftc -O -parse-as-library -swift-version 5 \
  -target "$(uname -m)-apple-macos14.0" \
  -module-name TokenMeter \
  Sources/TokenMeter/*.swift -o "$BIN/TokenMeter"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/TokenMeter" "$APP/Contents/MacOS/TokenMeter"
cp "$SCRIPT_DIR/Info.plist" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "Built $APP"
if [[ "${1:-}" == "--install" ]]; then
  mkdir -p "$HOME/Applications"
  pkill -x TokenMeter 2>/dev/null || true
  rm -rf "$HOME/Applications/Token Meter.app"
  cp -R "$APP" "$HOME/Applications/"
  open "$HOME/Applications/Token Meter.app"
  echo "Installed to ~/Applications"
fi
