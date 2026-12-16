#!/bin/bash
set -eu
cd "$(dirname "$0")"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/modules"
mkdir -p .build
flags=(-target "$(uname -m)-apple-macosx26.0" -swift-version 5 -parse-as-library)
if [[ ${1:-} == test ]]; then
    xcrun swiftc "${flags[@]}" Sources/Library.swift Sources/Placement.swift Sources/Integration.swift Sources/Images.swift Tests/Checks.swift -o .build/checks
    .build/checks
    xcrun swiftc "${flags[@]}" Sources/Library.swift Sources/HistoryStore.swift Tests/StoreChecks.swift -o .build/store-checks
    temp=$(mktemp -d "$PWD/.build/synthetic.XXXXXXXX")
    for phase in seed restore failures expire reopen clear empty; do
        .build/store-checks "$temp/history" "$phase"
    done
    unlink "$temp/history/History.sealed"
    unlink "$temp/history/.lock"
    rmdir "$temp/history" "$temp"
    exit
fi
if [[ ${1:-} == render || ${1:-} == observe ]]; then
    xcrun swiftc "${flags[@]}" -DRENDER_TEST Sources/*.swift Tests/Render.swift -o .build/render
    if [[ $1 == observe ]]; then bash Tests/Observe.sh; else .build/render --demo; fi
    exit
fi
app=".build/Offline Clipboard.app"
mkdir -p "$app/Contents/MacOS"
xcrun swiftc "${flags[@]}" Sources/*.swift -o .build/OfflineClipboard
cp Info.plist "$app/Contents/"
mv .build/OfflineClipboard "$app/Contents/MacOS/"
codesign --force --sign - --options runtime "$app"
codesign --verify --strict "$app"
ditto "$app" "Offline Clipboard.app"
codesign --verify --strict "Offline Clipboard.app"
echo "$PWD/Offline Clipboard.app"
