#!/bin/bash
# Run only after a separate review of the prepared file and these boundaries.
set -eu
[[ $# == 2 && $1 =~ ^/private/tmp/SkyShelfIntegrated\.[a-zA-Z0-9_]+$ && $2 =~ ^[a-f0-9]{64}$ ]] || exit 64
root=$1
for folder in "$root" "$root"/{home,tmp,modules,output}; do
    [[ -d "$folder" && -O "$folder" && ! -L "$folder" ]] || exit 65
done
sourceFile="$root/Fixture.swift"
[[ -f "$sourceFile" && ! -L "$sourceFile" && -O "$sourceFile" ]] || exit 65
digest=$(/usr/bin/shasum -a 256 "$sourceFile")
[[ ${digest%% *} == "$2" ]] || exit 66
cd "$root/output"
xcode=/Applications/Xcode.app/Contents/Developer
exec /usr/bin/env -i PATH=/usr/bin:/bin HOME="$root/home" CFFIXED_USER_HOME="$root/home" \
    SDKROOT="$xcode/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk" \
    TMPDIR="$root/tmp/" CLANG_MODULE_CACHE_PATH="$root/modules" \
    "$xcode/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift" -swift-version 5 \
    -module-cache-path "$root/modules" "$sourceFile" </dev/null
