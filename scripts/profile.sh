#!/bin/bash
# Measures a release build on 10,000 synthetic notes. Takes about 90 seconds and shows the panel repeatedly.
# With --focus it instead cycles the panel 20 times over the app in front and checks who has focus.
set -euo pipefail
cd "$(dirname "$0")/.."

mode="${1:---profile}"
app=build/Profile/Margin.app
scripts/bundle.sh "$app" .build/profile-app -Xswiftc -DMARGIN_PROFILE >&2

echo "machine: $(sysctl -n machdep.cpu.brand_string), $(($(sysctl -n hw.memsize) / 1073741824)) GB"
echo "macOS: $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
if ioreg -n Root -d1 | grep -q '"CGSSessionScreenIsLocked"=Yes'; then
    echo "warning: the screen is locked, so focus and frame times don't count" >&2
fi
"$app/Contents/MacOS/Margin" "$mode"
