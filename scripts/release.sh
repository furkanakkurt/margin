#!/bin/bash
# Produces build/Release/Margin.app, build/Margin-macOS.zip and build/Margin-<version>.dmg.
# The app is ad hoc signed. With --notarize, it is signed with the Developer ID in the keychain and approved by Apple.
# That needs a login saved with `xcrun notarytool store-credentials margin`.
set -euo pipefail
cd "$(dirname "$0")/.."

app=build/Release/Margin.app
archive=build/Margin-macOS.zip
binary="$app/Contents/MacOS/Margin"
fail() { echo "release: $1" >&2; exit 1; }

notarize=false
if [[ "${1:-}" == --notarize ]]; then
    notarize=true
    export MARGIN_IDENTITY="Developer ID Application"
elif (( $# )); then
    fail "unknown option $1"
fi

# Sends a file to Apple and waits for the result. Prints Apple's log when the file is refused.
submit() {
    local result id
    result="$(xcrun notarytool submit "$1" --keychain-profile margin --wait --timeout 30m --output-format json)" || true
    [[ "$(plutil -extract status raw - <<<"$result" 2>/dev/null)" == Accepted ]] && return
    echo "$result" >&2
    id="$(plutil -extract id raw - <<<"$result" 2>/dev/null)" && xcrun notarytool log "$id" --keychain-profile margin >&2
    fail "Apple didn't accept $1"
}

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
if $notarize; then
    # The app gets its own ticket, so it also starts offline after it was copied out of the disk image.
    submit "$archive"
    xcrun stapler staple -q "$app"
    rm "$archive"
    ditto -c -k --keepParent "$app" "$archive"
fi

version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
image="build/Margin-$version.dmg"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
chmod 755 "$stage"
ditto "$app" "$stage/Margin.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -ov -volname Margin -srcfolder "$stage" -fs HFS+ -format UDZO -imagekey zlib-level=9 "$image"
hdiutil verify -quiet "$image" || fail "the disk image is damaged"
if $notarize; then
    codesign --sign "$MARGIN_IDENTITY" --timestamp "$image"
    submit "$image"
    xcrun stapler staple -q "$image"
    spctl --assess --type execute "$app" || fail "macOS doesn't accept the app"
    spctl --assess --type open --context context:primary-signature "$image" || fail "macOS doesn't accept the disk image"
fi

echo "entitlements: $signed"
echo "app size: $size bytes"
echo "wrote $app, $archive and $image"
shasum -a 256 "$image"
