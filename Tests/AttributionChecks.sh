#!/bin/bash
# Optional argument is a trusted source snapshot from immediately before dynamic lookup.
set -euo pipefail
prior=""
if [[ $# == 1 ]]; then prior=$(cd "$1" && pwd -P); fi
cd "$(dirname "$0")/.."
mkdir -p .build
out=$(mktemp -d "$(pwd -P)/.build/attribution.XXXXXXXX")
export TMPDIR="$out/" CLANG_MODULE_CACHE_PATH="$PWD/.build/modules"
mkdir "$out/run" "$out/previews"
flags=(-parse-as-library -swift-version 5 -warnings-as-errors -target "$(uname -m)-apple-macosx26.0")
files=(Sources/{Library,Integration,Images,Card,IconHue,SourceArtwork,Placement}.swift Tests/Attribution/Fixtures.swift)
check() {
    local name=$1
    shift
    xcrun swiftc "${flags[@]}" "${files[@]}" "$@" "Tests/Attribution/$name.swift" -o "$out/$name"
    (cd "$out/run"; "$out/$name" "$out/run")
}
check UncorroboratedMarker
check Capture
check Cache
check Dynamic -O
check HueChecks
check Compare -DOFFSCREEN Tests/Attribution/{Previous,BadgeChecks}.swift
check Cost -O
xcrun swiftc "${flags[@]}" Sources/{Library,Images,Integration}.swift Tests/Attribution/Admission.swift -o "$out/new"
"$out/new" > "$out/current.txt"
tail -1 "$out/current.txt"
if [[ -z $prior ]]; then
    echo "No prior source supplied. Skipped differential admission and cross-version restart."
    exit 0
fi
xcrun swiftc "${flags[@]}" -DPRIOR_READER "$prior"/Sources/{Library,Images,Integration}.swift Tests/Attribution/Admission.swift -o "$out/old"
"$out/old" > "$out/prior.txt"
cmp "$out/prior.txt" "$out/current.txt"
echo "Identical capture admission, item requests and warnings"
xcrun swiftc "${flags[@]}" -DPRIOR_READER "$prior"/Sources/{Library,HistoryStore}.swift Tests/Attribution/Restart.swift -o "$out/previous"
xcrun swiftc "${flags[@]}" "${files[@]}" Sources/HistoryStore.swift Tests/Attribution/Restart.swift -o "$out/current"
"$out/previous" "$out/history" legacy
for phase in upgrade reopen missing return; do "$out/current" "$out/history" "$phase"; done
"$out/previous" "$out/history" downgrade
"$out/current" "$out/history" rollback
