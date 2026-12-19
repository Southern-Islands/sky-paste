# Integrated shelf fixture

This is an unsigned, offscreen Swift interpreter test for macOS. It uses a private output directory and fictional clips. It does not launch Sky Paste. The driver has no production application delegate, history store, capture path, preference store, global shortcuts, event monitors or external event posting.

## Preparation and independent review

From the project root, run `python3 -I -B Tests/IntegratedShelf/prepare.py`. Preparation only writes a fresh private tree below `/private/tmp`. The two output fields identify the generated Swift source directory and its SHA-256 digest.

Before executing, have a separate reviewer inspect the exact generated `Fixture.swift`, the generator, the driver, the runner, the directory and the proposed command. Do not run a changed or unreviewed snapshot. The digest check is a change detector, not a sandbox. The runner assumes an unmodified local Xcode and a private directory without concurrent modifications.

After approval for that snapshot, use `/bin/bash Tests/IntegratedShelf/run-reviewed.sh DIRECTORY SHA256` with the two reviewed values. Use a new tree for another run. PNGs are written exclusively under its `output` directory. The script sets a clean environment, redirects the home and caches, and does not sign or install a bundle.

## Coverage and boundaries

The generator inserts current source excerpts into the test shell. It includes the real collection styling and actions, board color menu and rename completion, membership and color logic, selection movement, Stack count and header geometry. It uses a fixed synthetic memory allowance and short board names. It leaves out production startup, drag and drop, field editing, artwork lookup, the scrolling board fallback and unrelated menu actions. Cards are layout placeholders. The interpreter uses implicit SwiftUI picker identity, so switching through the pinboard picker is outside this test.

The panel never orders front or becomes key. A local event supplies each synthetic pointer coordinate. The driver tests native dot hit geometry and button actions, and invokes the SwiftUI title closures through measured background views. Keys run through the relevant production branches using local synthetic events. The menu is constructed without entering popup tracking. A native rename field receives fictional text and injected cancel or confirm responses without presenting a sheet. The host is recreated between captures.

These checks do not establish live mouse tracking, menu positioning, text input, keyboard traversal, window activation, live redraw or behavior of a signed app. A test stop names the failing generated line. Keep all artifacts private and review any new snapshot before trying it.
