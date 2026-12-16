#!/bin/bash
set -eu
cd "$(dirname "$0")"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/modules"
mkdir -p .build
flags=(-target "$(uname -m)-apple-macosx26.0" -swift-version 5 -parse-as-library)
if [[ ${1:-} == test ]]; then
    xcrun swiftc "${flags[@]}" Sources/Library.swift Sources/Placement.swift Sources/Integration.swift Sources/Images.swift Tests/Checks.swift -o .build/checks
    .build/checks
    exit
fi
if [[ ${1:-} == render ]]; then
    xcrun swiftc "${flags[@]}" -DRENDER_TEST Sources/*.swift Tests/Render.swift -o .build/render
    .build/render --demo
    exit
fi
app=".build/Offline Clipboard.app"
mkdir -p "$app/Contents/MacOS"
xcrun swiftc "${flags[@]}" Sources/*.swift -o .build/OfflineClipboard
cp Info.plist "$app/Contents/"
mv .build/OfflineClipboard "$app/Contents/MacOS/"
codesign --force --sign - --options runtime "$app"
codesign --verify --strict "$app"
echo "$PWD/$app"
