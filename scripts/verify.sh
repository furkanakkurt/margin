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

failed=0
report() {
    if [[ "$2" == 0 ]]; then
        echo "passed   $1"
    else
        echo "FAILED   $1, see build/verify/$1.log"
        failed=1
    fi
}
for index in "${!pids[@]}"; do
    wait "${pids[$index]}"
    report "${names[$index]}" $?
done

# Chrome can stop answering on a small machine while the builds run, so this check runs after them.
node ChromeCapture/tests/browser.mjs > build/verify/capture-browser.log 2>&1
report capture-browser $?

if xcodebuild -version > /dev/null 2>&1; then
    xcodebuild -project Margin.xcodeproj -scheme Margin -configuration Debug -destination 'platform=macOS' \
        -derivedDataPath build/DerivedData test > build/verify/xcode.log 2>&1
    report xcode $?
else
    echo "NOT RUN  xcode: no full Xcode is selected"
    [[ "${1:-}" == "--without-xcode" ]] || failed=1
fi
exit "$failed"
