#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source ./BuildFlags.sh
paused=false
if [[ ${1-} == paused ]]; then paused=true; shift; fi
configure_swift "$@"
fixture_output paste
flags+=(-warnings-as-errors -DSHELF_TEST -DPASTE_CHECKS)
if $paused; then flags+=(-DTRIAL_PAUSED); fi
compile "$root"/Sources/*.swift "$root"/Tests/{ShelfChecks,PasteChecks,LifecycleChecks}.swift -o check
"$out/check"
