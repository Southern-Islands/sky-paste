# Offline Clipboard

A local, memory-only clipboard shelf for macOS 26 or later. Written in Swift, AppKit and SwiftUI with no third-party dependencies. [MIT licensed](LICENSE).

## Try the synthetic demo

From the project folder on a Mac with Xcode and a macOS 26 or newer SDK already available, run

```sh
bash build.sh
open -n ".build/Offline Clipboard.app" --args --demo
```

Click the clipboard icon in the menu bar to toggle the shelf. It slides up from the bottom of the screen under the pointer and respects the Dock and Reduce Motion. The app runs without a Dock icon. Choose the gear, then **Quit Offline Clipboard**, or press ⌘Q with the shelf focused.

The demo seeds fictional clips and simulates Copy and Paste. It skips the general pasteboard integration, global shortcut, event posting, and preference storage. Use only synthetic input in the demo and in tests. As with other native text fields, avoid using system editing commands to paste private text into a field.

## Normal use

Quit the demo first. Run `open ".build/Offline Clipboard.app"` without the demo argument. Capture starts **paused** on first use. Review ignored apps in Settings before choosing **Start Capture**. Capture only watches new copies. macOS can ask for pasteboard access and may prompt repeatedly depending on the system privacy setting. The app doesn't change permissions. Pause before copying sensitive material. Your capture preference applies on subsequent launches.

| Action | How |
| --- | --- |
| Show or hide | Menu bar clipboard or ⌃⌥V. Settings offers Control–Option with V, B, C, P or Space, or Off. ⇧⌘X is never registered. |
| Find a clip | ⌘F searches text, type, source, name and pinboard in the current collection. Scroll horizontally or navigate with arrows. |
| Use a clip | Select and choose Copy, or press ⌘C outside a text field. Return or double-click attempts Paste when available and otherwise copies. More offers plain text. |
| Review or change | Space or Preview opens a larger view. Save a name, change text, or enter a pinboard name. Editing text discards RTF formatting. |
| Organize | More or right-click to pin, add to Stack, or delete. Each clip can belong to one pinboard. Stack lists clips in the order added. Copying from Stack removes the selected entry from the queue and leaves history intact. |
| Close | Escape steps back or clears search before hiding. ⌘W hides the shelf. ⌘, opens Settings. Closing leaves the app running. |
| Retention | Choose 1 hour, 1 day (default), 1 week, or 1 month (30 days). Changing the interval immediately applies it to existing clips. Clear All also removes pins and stack entries. |

Automatic paste depends on existing macOS permission to post events. The app checks availability without asking for this permission. After writing the clip it hides, rechecks the target process and clipboard revision, and sends ⌘V to that process. If unavailable, use Copy and press ⌘V in the destination. The destination can reject events or change focused fields. The app leaves the chosen clip on the system clipboard.

## Privacy and scope

- **Quitting loses all history**, including boards, edits and the stack. The app saves only capture, shortcut, retention, background launch preference and ignored bundle IDs in local preferences. It doesn't write clipboard logs. No history database, analytics, update checker, accounts, web previews, sync, or network client. Links are displayed as text. This is an ad hoc signed local build with hardened runtime, without App Sandbox or notarization. Offline behavior is implemented in code. There is no OS-enforced network block.
- [Capture and output](Sources/Integration.swift) poll the pasteboard change count every 0.6 seconds while enabled. Rapid changes can be missed. Unknown source IDs, ignored bundle IDs, file references, multi-item copies, and recognized concealed, transient, generated and remote markers are skipped. Enter bundle IDs separated by commas or whitespace. The active application is an estimate. The app also checks a reported source ID if available. Background copies, app switching and missing or incorrect markers can defeat filtering. No automatic secret detection, secure-input detection, biometric lock, or guaranteed screen capture protection. The shelf can remain visible when focus changes.
- The app requests current-host-only output. Other apps can still read the system clipboard. This app cannot control the original copying app, Universal Clipboard, other clipboard managers, system services, swap or crash diagnostics. Clearing history doesn't clear the system pasteboard or guarantee memory zeroization.
- [Storage rules](Sources/Library.swift) retain up to 100 clips and 32 MiB of combined payloads, with a 4 MiB limit per clip. Older unpinned clips go first under capacity pressure. If pins fill the budget, new clips may be skipped. Recopying a duplicate refreshes its age. Every clip expires individually, including pins. Pruning runs approximately every ten seconds while awake, on opening, and before use. Timer delivery can be delayed during sleep or app suspension.
- Text, web addresses, RTF with a plain alternative, PNG and TIFF are supported. Text takes precedence. Images are limited to 24 megapixels and 16,384 pixels per side. No files, HTML-only data, rich editing, automatic sequential paste into other apps, bulk board management or login-item registration. Settings can start the shelf hidden on manual launch.
- Persistence is deferred. Any future opt-in history storage should authenticate and encrypt payloads and metadata, keep keys separately in the local Keychain with sync disabled, enforce expiration on load, and avoid plaintext logs, caches, indexes or temporary exports.

## Verification

```sh
bash build.sh test
bash build.sh render
```

The first command uses synthetic in-process items and fixtures for filtering, editing, retention, limits and geometry. The second requires a graphical macOS session. It briefly displays a separate demo-only shelf, samples its window positions, checks the final visible frame and dismissal, and saves synthetic view samples in `.build/`. These are AppKit view renders, not desktop screenshots. Window compositing effects may be absent. Neither test uses the real clipboard or registers a shortcut.

The local build was tested on Apple silicon with macOS 27.3 and SDK 27.2. Other versions, real pasteboard access, shortcut conflicts, permission dialogs and delivery to other apps remain unverified.

## Human Interface Guidelines review

Following Apple's [Materials](https://developer.apple.com/design/human-interface-guidelines/materials) guidance, the shelf uses a standard material and solid card backgrounds with Liquid Glass on controls. The [macOS guidance](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos) informed the native search field, segmented picker, menus, keyboard navigation, labeled buttons and confirmation before clearing history.

The full-width borderless [panel](https://developer.apple.com/design/human-interface-guidelines/panels) intentionally uses a fixed height and position. Settings appear inline. The app lacks a custom app icon, full menu command coverage, and undo for deletion. VoiceOver traversal, Full Keyboard Access, contrast, reduced transparency, Reduce Motion on hardware, different Dock placements, multiple displays and full-screen Spaces still need interactive review. This is a first pass against the HIG.
