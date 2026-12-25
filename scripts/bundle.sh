#!/bin/bash
# Builds and signs an app bundle: bundle.sh <output.app> <scratch folder> [swift build arguments…]
set -euo pipefail
cd "$(dirname "$0")/.."

app="$1"
scratch="$2"
shift 2

swift build --configuration release --arch arm64 --product Margin --scratch-path "$scratch" "$@"
binary="$(swift build --configuration release --arch arm64 --product Margin --scratch-path "$scratch" "$@" --show-bin-path)/Margin"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Margin/Resources/Info.plist "$app/Contents/Info.plist"
cp Margin/Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$app/Contents/PkgInfo"
cp "$binary" "$app/Contents/MacOS/Margin"
strip "$app/Contents/MacOS/Margin"
plutil -lint -s "$app/Contents/Info.plist"
# Notarization needs a timestamp from Apple. An ad hoc signature ("-") can't have one.
identity="${MARGIN_IDENTITY:--}"
timestamp=--timestamp
[[ "$identity" == - ]] && timestamp=--timestamp=none
codesign --force --sign "$identity" "$timestamp" --options runtime --entitlements Margin/Resources/Margin.entitlements "$app"
