#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source ./BuildFlags.sh
configure_swift "$@"
fixture_output exchange
core=("$root"/Sources/{Library,HistoryStore}.swift "$root/Tests/RecoveryReview.swift")
compile -DRECOVERY_TEST -DREVIEW_CHECKS "${core[@]}" "$root/Tests/ExchangeWorker.swift" -o exchange-worker
python3 -B Tests/InterruptionChecks.py "$out/exchange-worker"
compile "${core[@]}" "$root/Tests/ReviewChecks.swift" -o review-checks
"$out/review-checks" --sample
