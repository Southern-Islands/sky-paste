# Contributing to Sky Paste

Thanks for helping improve Sky Paste! We welcome bug reports, feature ideas and documentation suggestions.

## Start with an issue

Please search existing issues first. If you find a match, add any new details there. Otherwise, open an issue, even for a small change.

- For a bug, include your macOS version, steps using fictional clips, what you expected and what happened.
- For a suggestion, describe the problem and what would help. Mention any impact on capture, permissions, storage or recovery.

The project owner reviews proposals and coordinates coding agents to implement accepted changes. A clear issue is enough to contribute. You don’t need to write a patch or open a pull request.

Use fictional data in reports, screenshots and tests. Keep real clipboard contents, history files, keys and other secrets out of issues and agent prompts.

## Build and check accepted changes

Preserve encrypted history and offline operation. Do not add analytics, network lookups or logging of clip contents.

Use a Mac with Xcode and the macOS 26 SDK or newer. From the repository root in a disposable checkout, run

```sh
bash build.sh
bash build.sh test
```

The build writes `Sky Paste.app` at the repository root. The tests use synthetic clips, temporary storage and test keys. Neither command launches the app. **Even the paused trial uses real history and the Keychain when opened.**

Keep both source files in the [Smooth Blue icon package](Artwork/SkyPaste.icon). If the artwork changes, review its metadata and update the matching hashes in `build.sh`. Leave generated resources, app bundles and temporary build outputs out of contributions.

Run checks relevant to your change. For example, use `bash Tests/PasteChecks.sh` for paste behavior or `bash Tests/ReviewChecks.sh` for recovery review. The latter needs Python 3 and more than 2 GiB of available memory. See [CI.md](CI.md) for prerequisites, the strict SwiftLint check and coverage limits. Fix new findings without expanding the baseline.

When preparing accepted work for review, link the issue and explain the user-visible change. Include a regression test where practical. Report what you checked and what remains unverified. For storage changes, explain what happens to existing history after an upgrade.

For maintainers and coding agents, the [release guide](docs/release.md) covers the handoff from a reviewed PR to a verified draft and the separate approval to publish.
