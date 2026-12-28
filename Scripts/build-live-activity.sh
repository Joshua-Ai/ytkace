#!/usr/bin/env bash
set -euo pipefail

# Builds the download Live Activity widget extension and the Swift helper
# dylib the tweak dlopens to drive it. Needs macOS/Xcode (SwiftUI,
# WidgetKit, ActivityKit). Usage: build-live-activity.sh out_dir
if [[ $# -ne 1 ]]; then
  echo "usage: build-live-activity.sh out_dir" >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT/LiveActivity"
mkdir -p "$1"
OUT="$(cd "$1" && pwd)"
SDK_PATH="$(xcrun -sdk iphoneos --show-sdk-path)"
TARGET="arm64-apple-ios16.1"
# Same module name in both binaries so ActivityKit matches the
# attributes type between the app process and the extension.
MODULE="YTKACELiveActivityShared"

APPEX="$OUT/YTKACELiveActivity.appex"
rm -rf "$APPEX"
mkdir -p "$APPEX"
cp "$SRC/Info.plist" "$APPEX/Info.plist"

xcrun -sdk iphoneos swiftc \
  -target "$TARGET" -sdk "$SDK_PATH" \
  -module-name "$MODULE" \
  -application-extension \
  -O -whole-module-optimization \
  -framework SwiftUI -framework WidgetKit -framework ActivityKit \
  -Xlinker -e -Xlinker _NSExtensionMain \
  -o "$APPEX/YTKACELiveActivity" \
  "$SRC/DownloadActivityAttributes.swift" "$SRC/Widget.swift"

xcrun -sdk iphoneos swiftc \
  -target "$TARGET" -sdk "$SDK_PATH" \
  -module-name "$MODULE" \
  -emit-library \
  -O -whole-module-optimization \
  -framework ActivityKit -framework Foundation \
  -Xlinker -install_name -Xlinker @rpath/YTKACELiveActivityHelper.dylib \
  -o "$OUT/YTKACELiveActivityHelper.dylib" \
  "$SRC/DownloadActivityAttributes.swift" "$SRC/Helper.swift"

echo "$APPEX"
echo "$OUT/YTKACELiveActivityHelper.dylib"
