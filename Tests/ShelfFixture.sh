#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source BuildFlags.sh
pointer=false
if [[ ${1-} == pointer ]]; then pointer=true; shift; fi
configure_swift "$@"
root=$PWD
out=$(mktemp -d /private/tmp/SkyFixtureBuild.XXXXXXXX)
export TMPDIR="$out/" CLANG_MODULE_CACHE_PATH="$out/modules"
inputs=(-DSHELF_TEST -DSHELF_GUI_FIXTURE "$root"/Sources/*.swift "$root/Tests/ShelfFixture.swift")
if "$pointer"; then
    app="$out/ShelfPointer.app/Contents"
    mkdir -p "$app/MacOS"
    cat > "$app/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.example.ShelfPointerFixture</string>
<key>CFBundleExecutable</key><string>ShelfPointer</string>
<key>CFBundleName</key><string>ShelfPointer</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
    compile "${inputs[@]}" -DSHELF_POINTER_SMOKE "$root/Tests/ShelfPointer.swift" -o "$app/MacOS/ShelfPointer"
    echo "$app/MacOS/ShelfPointer"
    exit 0
fi
compile "${inputs[@]}" -DFIXTURE_HEADLESS -o checks

compile "${inputs[@]}" "$root/Tests/ShelfGraphical.swift" -o shelf-gui
printf '%s\n' "$out/checks" "$out/shelf-gui"
