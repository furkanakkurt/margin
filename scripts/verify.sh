#!/bin/bash
# Runs every automated check. Fails if one fails or can't run. Without a full Xcode, pass --without-xcode to accept
# that the Xcode project and the UI tests stay unchecked.
set -uo pipefail
cd "$(dirname "$0")/.."

mkdir -p build/verify
names=()
pids=()
start() {
    local name="$1"
    shift
    "$@" > "build/verify/$name.log" 2>&1 &
    names+=("$name")
    pids+=($!)
}

start core scripts/swift-test.sh MarginCore
start app scripts/swift-test.sh .
start release scripts/release.sh
start capture node --test ChromeCapture/tests/*.test.mjs
start capture-browser node ChromeCapture/tests/browser.mjs

failed=0
for index in "${!pids[@]}"; do
    if wait "${pids[$index]}"; then
        echo "passed   ${names[$index]}"
    else
        echo "FAILED   ${names[$index]}, see build/verify/${names[$index]}.log"
        failed=1
    fi
done

if xcodebuild -version > /dev/null 2>&1; then
    if xcodebuild -project Margin.xcodeproj -scheme Margin -configuration Debug -destination 'platform=macOS' \
        -derivedDataPath build/DerivedData test > build/verify/xcode.log 2>&1; then
        echo "passed   xcode"
    else
        echo "FAILED   xcode, see build/verify/xcode.log"
        failed=1
    fi
else
    echo "NOT RUN  xcode: no full Xcode is selected"
    [[ "${1:-}" == "--without-xcode" ]] || failed=1
fi
exit "$failed"
