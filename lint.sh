#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

required=0.65.1
swiftlint_bin=${SWIFTLINT_BIN:-swiftlint}
if ! actual=$("$swiftlint_bin" version); then
    echo "SwiftLint $required is required. Put it on PATH or set SWIFTLINT_BIN to its executable path." >&2
    exit 1
fi
if [[ "$actual" != "$required" ]]; then
    echo "Expected SwiftLint $required, found $actual." >&2
    exit 1
fi

exec "$swiftlint_bin" lint --strict --no-cache --config .swiftlint.yml --baseline .swiftlint-baseline.json
