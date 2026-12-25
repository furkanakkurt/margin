#!/bin/bash
# Produces build/Release/Margin.app, build/Margin-macOS.zip and build/Margin-<version>.dmg, all ad hoc signed.
set -euo pipefail
cd "$(dirname "$0")/.."

app=build/Release/Margin.app
archive=build/Margin-macOS.zip
binary="$app/Contents/MacOS/Margin"
fail() { echo "release: $1" >&2; exit 1; }

scripts/bundle.sh "$app" .build/release-app

codesign --verify --deep --strict "$app"
signed="$(codesign --display --entitlements - --xml "$app" 2>/dev/null | plutil -convert json -o - -- -)"
expected="$(plutil -convert json -o - Margin/Resources/Margin.entitlements)"
[[ "$signed" == "$expected" ]] || fail "unexpected entitlements: $signed"

[[ "$(lipo -archs "$binary")" == arm64 ]] || fail "the binary isn't arm64 only"
if otool -L "$binary" | tail -n +2 | awk '{print $1}' | grep -vE '^(/usr/lib/|/System/Library/)'; then
    fail "the binary links something outside macOS"
fi
if nm -u "$binary" | grep -E '^_(socket|connect|bind|listen|getaddrinfo|nw_.*|CFSocket.*|CFStreamCreatePairWithSocket.*|OBJC_CLASS_\$_NSURLSession.*)$'; then
    fail "the binary imports networking functions"
fi
if strings -a "$binary" | grep -qE 'margin-demo-|--profile'; then fail "the demo mode is in the release build"; fi
size="$(find "$app" -type f -exec stat -f %z {} + | awk '{total += $1} END {print total}')"
(( size < 10485760 )) || fail "the app is $size bytes, over 10 MiB"

rm -f "$archive"
ditto -c -k --keepParent "$app" "$archive"

version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
image="build/Margin-$version.dmg"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
chmod 755 "$stage"
ditto "$app" "$stage/Margin.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -ov -volname Margin -srcfolder "$stage" -fs HFS+ -format UDZO -imagekey zlib-level=9 "$image"
hdiutil verify -quiet "$image" || fail "the disk image is damaged"

echo "entitlements: $signed"
echo "app size: $size bytes"
echo "wrote $app, $archive and $image"
shasum -a 256 "$image"
