#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source ./BuildFlags.sh

usage() {
    echo "Usage: bash build.sh [debug|release|trial [debug|release]|test [debug|release]|shelf-headless [debug|release]|palette-test|shelf-test|render|observe]" >&2
    exit 64
}

mode=debug
variant=Normal
legacy=false
action=app
if [[ $# == 0 ]]; then
    legacy=true
else
    case "$1" in
        debug|release) [[ $# == 1 ]] || usage; mode=$1 ;;
        trial|test|shelf-headless)
            [[ $# -le 2 ]] || usage
            mode=${2-debug}
            if [[ $1 == trial ]]; then
                variant=Trial
                if [[ $# == 1 ]]; then legacy=true; fi
            else
                action=$1
            fi ;;
        palette-test|shelf-test|render|observe) [[ $# == 1 ]] || usage; action=$1 ;;
        *) usage ;;
    esac
fi
configure_swift "$mode"
case "$action" in
    app|render|observe)
        root=$PWD
        export CLANG_MODULE_CACHE_PATH="$root/.build/modules"
        out="$root/.build/$mode/$action"
        mkdir -p "$out" ;;
    *) fixture_output "$action" ;;
esac

case "$action" in
    palette-test)
        mkdir -p .build/preview
        compile "$root"/Sources/{Library,Card,IconHue,SourceArtwork,Placement,Images}.swift "$root/Tests/PaletteChecks.swift" -o palette
        "$out/palette"
        exit ;;
    shelf-test|shelf-headless)
        compile -DSHELF_TEST "$root"/Sources/*.swift "$root/Tests/ShelfChecks.swift" -o shelf-checks
        if [[ $action == shelf-headless ]]; then
            "$out/shelf-checks" --stack-only
            "$out/shelf-checks" --drag-only
        else
            echo "Shelf harness: $out/shelf-checks"
            "$out/shelf-checks"
        fi
        exit ;;
    render|observe)
        compile -DRENDER_TEST "$root"/Sources/*.swift "$root/Tests/Render.swift" -o "$root/.build/render"
        if [[ $action == observe ]]; then bash Tests/Observe.sh; else .build/render --demo; fi
        exit ;;
    test)
        compile "$root"/Sources/{Library,BackgroundOptions,Placement,Integration,Images,CapturePreference}.swift "$root/Tests/Checks.swift" -o checks
        "$out/checks" "$mode"
        compile "$root"/Sources/{Library,HistoryStore}.swift "$root/Tests/StoreChecks.swift" -o store-checks
        compile -DRECOVERY_TEST "$root"/Sources/{Library,HistoryStore}.swift "$root/Tests/RecoveryChecks.swift" -o recovery-checks
        "$out/recovery-checks"
        compile "$root"/Sources/{Library,HistoryStore}.swift "$root/Tests/PruneChecks.swift" -o prune-checks
        "$out/prune-checks" "$out"
        temp=$(mktemp -d "$out/synthetic.XXXXXXXX")
        for phase in seed restore failures expire reopen clear empty batch batchReopen; do
            "$out/store-checks" "$temp/history" "$phase"
        done
        unlink "$temp/history/History.sealed"
        unlink "$temp/history/.lock"
        rmdir "$temp/history" "$temp"
        exit ;;
esac

if [[ $variant == Trial ]]; then flags+=(-DTRIAL_PAUSED); fi
# Keep each binary and its symbols together, including across repeat builds.
out=$(mktemp -d "$out/$variant.XXXXXXXX")
app="$out/Sky Paste.app"
helpers="$app/Contents/Helpers"
mkdir -p "$app/Contents/MacOS" "$helpers"
cp Info.plist "$app/Contents/"

# Compile the selected Smooth Blue package before signing any app copy.
icon="$root/Artwork/SkyPaste.icon"
resources="$app/Contents/Resources"
mkdir -p "$resources"
(
    cd "$icon"
    shasum -a 256 -c - >&2 <<'EOF'
22211930ddd4932c4d8f1f952308630142350c8c55ec704958c6aca1e4f881f3  icon.json
e7bcb45dd677e11c25a9f9b6dcc17a0c70c8b63c20a31823973a0cc78847814a  Assets/Clipboard Icon Preview - Foreground.png
EOF
)
xcrun actool --compile "$resources" --platform macosx --minimum-deployment-target 26.0 \
    --app-icon SkyPaste --output-partial-info-plist "$out/assets.plist" "$icon" >&2
test -s "$resources/Assets.car"
test -s "$resources/SkyPaste.icns"
for key in CFBundleIconFile CFBundleIconName; do
    value=$(plutil -extract "$key" raw "$out/assets.plist")
    [[ $value == SkyPaste ]] || exit 1
    plutil -insert "$key" -string "$value" "$app/Contents/Info.plist"
done

compile -DCAPTURE_HELPER "$root"/Sources/{Library,Integration,Images,ClipboardIsolation,CaptureHelper}.swift -o SkyPasteCapture
xcrun clang -target "$(uname -m)-apple-macosx26.0" -Os "$root/Sources/CaptureLimiter.c" -o "$out/SkyPasteCaptureLimiter"
mv "$out/SkyPasteCapture" "$out/SkyPasteCaptureLimiter" "$helpers/"
compile "$root"/Sources/*.swift -o SkyPaste
mv "$out/SkyPaste" "$app/Contents/MacOS/"
if $legacy; then
    codesign --force --sign - --options runtime "$helpers/SkyPasteCapture" "$helpers/SkyPasteCaptureLimiter"
    codesign --force --sign - --options runtime "$app"
    codesign --verify --strict "$app"
fi

uuid() {
    xcrun dwarfdump --uuid "$1" | awk '/^UUID:/ {print $2, $3}'
}
binary_id=$(uuid "$app/Contents/MacOS/SkyPaste")
symbols_id=$(uuid "$out/SkyPaste.dSYM")
if [[ -z $binary_id || $binary_id != "$symbols_id" ]]; then
    echo "Missing or mismatched debug symbols" >&2
    exit 1
fi
echo "$mode $variant UUID $binary_id, symbols in $out/SkyPaste.dSYM" >&2

# Keep the local Debug copies in the same directories. Explicit builds
# stop at the isolated bundle, with no distribution or local install step.
if $legacy; then
    dest=".build/Sky Paste.app"
    if [[ $variant == Trial ]]; then dest=".build/Trial/Sky Paste.app"; fi
    ditto "$app" "$dest"
    codesign --verify --strict "$dest"
    if [[ $variant == Trial ]]; then
        echo "Verified paused trial in $dest"
        exit
    fi
    ditto "$dest" "Sky Paste.app"
    codesign --verify --strict "Sky Paste.app"
    app="$PWD/Sky Paste.app"
fi
echo "$app"
