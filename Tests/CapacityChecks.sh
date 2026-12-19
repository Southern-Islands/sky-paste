#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source ./BuildFlags.sh
configure_swift "$@"
work=$(mktemp -d /private/tmp/oc-capacity.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
cp Sources/{Library,HistoryStore,CapacityPause}.swift Tests/CapacityChecks.swift "$work/"
cd "$work"
export CLANG_MODULE_CACHE_PATH="$work/modules" TMPDIR="$work/"
xcrun swiftc "${flags[@]}" Library.swift HistoryStore.swift CapacityPause.swift CapacityChecks.swift -o check
for phase in seed restore dismissed resume pressure bounds; do
    ./check "$work" "$phase"
done
