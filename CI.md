# Sky Paste CI

[Sky Paste CI](.github/workflows/ci.yml) runs one job on `xcode-27` with a 30-minute timeout on pull requests and pushes to `main`. A newer run on the same ref cancels the older one. The scripts use `xcrun swiftc`, a macOS 26 deployment target and Python 3 for interruption tests. The job prints the runner's Xcode, Swift and SDK versions.

## Build outputs

[BuildFlags.sh](BuildFlags.sh) targets the host architecture, macOS 26.0 and Swift 5 language mode. Debug uses `-Onone -g -DDEBUG`. Release uses `-O -whole-module-optimization -g`. The trial adds only `-DTRIAL_PAUSED` to the configuration. Keep checks with required side effects outside Swift `assert`, whose condition is skipped in Release. Swift `precondition` remains active in both modes.

Explicit builds keep each app in a fresh directory under `.build/<mode>/app/` and fail if the executable and dSYM UUIDs differ. The last build never replaces an earlier symbol pair. These directories consume space until cleaned. Preserve the exact pair privately before clearing build outputs or discarding a CI runner.

Core, exchange, review, paste, shelf and palette checks keep each run’s executables and compiler sidecars under `.build/<mode>/<suite>/run.XXXXXXXX/`. Capacity uses a separate temporary directory for each invocation. The module cache can be shared. Graphical sample images and the render and observe outputs still use fixed paths, so run those commands serially.

All app configurations require [Artwork/SkyPaste.icon](Artwork/SkyPaste.icon). The build checks the JSON and PNG against the selected Smooth Blue hashes and compiles the icon with Xcode’s `actool` before any bundle signing. To locate a fresh normal Release and its matching symbols, use the path printed by the build.

```bash
app=$(bash build.sh release) || exit 1
symbols="${app%/*}/SkyPaste.dSYM"
```

Only the app path goes to stdout. Keep the dSYM and compiler sidecars out of any public artifact. Explicit builds skip the legacy ad hoc bundle signing and copy steps. This workflow does not archive, distribute or publish builds.

For a signed Sky Paste candidate, [BundleChecks.py](Tests/BundleChecks.py) requires the trusted manifest to include both `Contents/Resources/Assets.car` and `Contents/Resources/SkyPaste.icns`. Retained previews keep their original names and resource-free layout. The checker compares files and hashes only. It does not evaluate signature trust.

## SwiftLint

The workflow downloads the [official portable SwiftLint 0.65.1 release](https://github.com/realm/SwiftLint/releases/tag/0.65.1) into runner scratch and verifies its SHA-256 before extraction. CI passes the executable path to [lint.sh](lint.sh) through `SWIFTLINT_BIN`. The script checks the version and runs strict linting without a cache. Update the script's required version and the workflow's version and checksum together.

For a project-local installation, run `bash lint.sh --install` once from the project root with network access. It verifies the same archive checksum as CI and installs the executable in the ignored `.build/tools/` directory. Keep the version and checksum in both files in sync.

The lint command runs offline. It uses `SWIFTLINT_BIN` when set, then the project-local executable, then `swiftlint` on `PATH`. From the project root, run

```sh
bash lint.sh
```

[The configuration](.swiftlint.yml) selects 27 rules for Swift files under `Sources/` and `Tests/`, including nested fixtures. New warnings fail the job. The initial default-rule scan reported 2,660 findings in 49 files, including 1,277 comma and 991 colon findings. Formatting, naming and complexity limits are outside this gate.

[The baseline](.swiftlint-baseline.json) covers six existing findings under the selected rules. Two are forced casts in `Sources/Inspector.swift`. Four are `try!` calls for image writes in `Tests/PaletteChecks.swift`, `Tests/Render.swift` and `Tests/ShelfChecks.swift`. To audit them, run the SwiftLint command from the end of `lint.sh` separately without `--baseline .swiftlint-baseline.json`. Remove entries as they are fixed. Keep paths relative to the project and review each exception instead of regenerating the baseline on every run.

## What runs

Use a disposable checkout to reproduce the [shell steps](.github/workflows/ci.yml). The normal build writes `Sky Paste.app` at the project root.

- `bash build.sh` and `bash build.sh trial` compile, ad hoc sign and verify the normal and paused Debug bundles without opening them.
- `bash build.sh release` and `bash build.sh trial release` build both optimized variants. All four app builds verify matching symbols.
- CI runs the following four groups in both Debug and Release. Each command accepts an optional final `debug` (default) or `release` argument.
  - `bash build.sh test` and `bash Tests/CapacityChecks.sh` exercise synthetic clips, storage, recovery, expiry and capacity. The core fixture verifies the requested mode against `DEBUG` and actual assertion evaluation. These are separate executables and do not run the app.
  - `bash Tests/ExchangeChecks.sh` and `bash Tests/ReviewChecks.sh` exercise interrupted writes and recovery choices. The 96 MiB review fixture requires more than 2 GiB of available memory.
  - `bash Tests/PasteChecks.sh` and `bash Tests/PasteChecks.sh paused` exercise paste and lifecycle behavior with fake destinations, injected keys and inert event attempts. Use `bash Tests/PasteChecks.sh paused release` for the optimized paused variant.
  - `bash build.sh shelf-headless` shares the `shelf-test` compilation step, adds `-DSHELF_TEST` to the selected configuration and runs `--stack-only` and `--drag-only` separately. This exercises Stack recovery, drag formats, drop handling and capacity without creating an application or window.
- `bash build.sh palette-test` and `bash Tests/AttributionChecks.sh` check colors, symbols, synthetic attribution, artwork and offscreen rendering. Cross-version admission and restart comparisons require a trusted prior snapshot and are skipped.

CI skips the shelf panel and keyboard tests as well as the graphical `render` and `observe` commands. CI does not validate the live clipboard, real history or Keychain, permissions, event delivery or network behavior. It produces no code coverage percentage.
