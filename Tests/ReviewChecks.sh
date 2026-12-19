#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source ./BuildFlags.sh
configure_swift "$@"
fixture_output review
flags+=(-warnings-as-errors)
core=("$root"/Sources/{Library,HistoryStore}.swift)
review=("$root"/Sources/{RecoveryPanel,ReviewStore}.swift)
compile "${core[@]}" "${review[@]}" "$root"/Tests/Review/PanelChecks.swift -o "$out/flow"
"$out/flow"
compile "${core[@]}" "${review[@]}" "$root"/Tests/Review/InterruptedPanel.swift -o "$out/interrupted"
for scenario in tied distinct; do
    opt=(-DRECOVERY_TEST)
    if [[ $scenario = distinct ]]; then opt+=(-DDISTINCT_REVIEW); fi
    compile "${opt[@]}" "${core[@]}" "$root"/Tests/ExchangeWorker.swift -o "$out/worker-$scenario"
    python3 -B Tests/InterruptionChecks.py "$out/worker-$scenario" "$out/interrupted" "$scenario"
done
compile "${core[@]}" "${review[@]}" "$root"/Tests/Review/LargeReview.swift -o "$out/large"
"$out/large"
