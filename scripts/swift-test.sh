#!/bin/bash
# Runs `swift test` for a package. The Command Line Tools ship Swift Testing outside the default search paths,
# so without a full Xcode the paths have to be passed explicitly.
set -euo pipefail

package="$1"
shift
developer="$(xcode-select -p)"
flags=()
if [[ ! -d "$developer/Platforms" ]]; then
    frameworks="$developer/Library/Developer/Frameworks"
    flags=(
        -Xswiftc -F -Xswiftc "$frameworks"
        -Xlinker -F -Xlinker "$frameworks"
        -Xlinker -rpath -Xlinker "$frameworks"
        -Xlinker -rpath -Xlinker "$developer/Library/Developer/usr/lib"
    )
fi
exec swift test --package-path "$package" ${flags[@]+"${flags[@]}"} "$@"
