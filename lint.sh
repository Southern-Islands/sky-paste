#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

required=0.65.1
local_bin=".build/tools/swiftlint-$required"
if [[ $# == 1 && $1 == --install ]]; then
    checksum=c1e429b0599cf1b516f369a2d9ec04eaf0e436f3c12b637df8851fa52ff694d0
    mkdir -p .build/tools
    tools=$(mktemp -d .build/tools/install.XXXXXXXX)
    trap 'rm -rf "$tools"' EXIT
    curl -fsSL --retry 3 -o "$tools/swiftlint.zip" \
        "https://github.com/realm/SwiftLint/releases/download/$required/portable_swiftlint.zip"
    (cd "$tools" && echo "$checksum  swiftlint.zip" | shasum -a 256 -c -)
    unzip -q "$tools/swiftlint.zip" swiftlint -d "$tools"
    [[ $("$tools/swiftlint" version) == "$required" ]] || { echo "Unexpected SwiftLint version" >&2; exit 1; }
    mv "$tools/swiftlint" "$local_bin"
    echo "Installed $local_bin"
    exit 0
elif [[ $# != 0 ]]; then
    echo "Usage: bash lint.sh [--install]" >&2
    exit 1
fi

swiftlint_bin=${SWIFTLINT_BIN:-}
if [[ -z $swiftlint_bin ]]; then
    if [[ -x $local_bin ]]; then swiftlint_bin=$local_bin; else swiftlint_bin=swiftlint; fi
fi
if ! actual=$("$swiftlint_bin" version); then
    echo "Run bash lint.sh --install or set SWIFTLINT_BIN to a SwiftLint $required executable." >&2
    exit 1
fi
if [[ "$actual" != "$required" ]]; then
    echo "Expected SwiftLint $required, found $actual." >&2
    exit 1
fi

exec "$swiftlint_bin" lint --strict --no-cache --config .swiftlint.yml --baseline .swiftlint-baseline.json
