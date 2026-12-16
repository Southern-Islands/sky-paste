# Offline Clipboard

A local clipboard shelf with encrypted history for macOS 26 or later. Written in Swift, AppKit and SwiftUI with no third-party dependencies. [MIT licensed](LICENSE).

## Start using it

Quit any running demo from its gear menu, then double-click **Offline Clipboard.app** in this folder. The normal build starts paused the first time. Open Settings to review ignored apps and retention, then click **Start Capture**. Copy a harmless test phrase, open the shelf with Control–Option–V, and use Copy followed by ⌘V in your destination. The demo and normal build share an app identifier, so opening another copy while the demo is running may just reopen the demo.

macOS may prompt for local Keychain and pasteboard access. The app never changes permissions. Direct paste also needs macOS permission to post keyboard events (Accessibility). The app only preflights that permission. Manual paste works without granting it. The app doesn't configure Paste or reserve ⇧⌘X.

## Try the synthetic demo

From the project folder on a Mac with Xcode and a macOS 26 or newer SDK already available, run

```sh
bash build.sh
open -n "Offline Clipboard.app" --args --demo
```

Click the clipboard icon in the menu bar to toggle the shelf. It slides up from the bottom of the screen under the pointer and respects the Dock and Reduce Motion. The app runs without a Dock icon. Choose the gear, then **Quit Offline Clipboard**, or press ⌘Q with the shelf focused.

The demo seeds fictional clips and simulates Copy and Paste. It skips the general pasteboard integration, global shortcut, event posting, preference storage, encrypted history and Keychain. Quitting clears the demo. Use only synthetic input in the demo and in tests. As with other native text fields, avoid using system editing commands to paste private text into a field.

## Normal use

Capture only watches new copies. macOS can ask for pasteboard access and may prompt repeatedly depending on the system privacy setting. The app doesn't change permissions. Pause before copying sensitive material. Your capture preference applies on subsequent launches.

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

- Normal mode keeps encrypted history across quits. Capture, shortcut, background launch preference and ignored bundle IDs live in local preferences. Clipboard payloads, names, source names, boards, dates, retention and stack order stay out of preferences and logs. No analytics, update checker, accounts, web previews, sync, or network client. Links are displayed as text. This is an ad hoc signed local build with hardened runtime, without App Sandbox or notarization. Offline behavior is implemented in code. There is no OS-enforced network block.
- [Capture and output](Sources/Integration.swift) poll the pasteboard change count every 0.6 seconds while enabled. Rapid changes can be missed. Unknown source IDs, ignored bundle IDs, file references, multi-item copies, and recognized concealed, transient, generated and remote markers are skipped. Enter bundle IDs separated by commas or whitespace. The active application is an estimate. The app also checks a reported source ID if available. Background copies, app switching and missing or incorrect markers can defeat filtering. No automatic secret detection, secure-input detection, biometric lock, or guaranteed screen capture protection. The shelf can remain visible when focus changes.
- The app requests current-host-only output. Other apps can still read the system clipboard. This app cannot control the original copying app, Universal Clipboard, other clipboard managers, system services, swap or crash diagnostics. Clearing history doesn't clear the system pasteboard or guarantee memory zeroization.
- [Storage rules](Sources/Library.swift) retain up to 100 clips and 32 MiB of combined payloads, with a 4 MiB limit per clip. Older unpinned clips go first under capacity pressure. If pins fill the budget, new clips may be skipped. Recopying a duplicate refreshes its age. Every clip expires individually, including pins. Pruning runs approximately every ten seconds while awake, on opening, and before use. Timer delivery can be delayed during sleep or app suspension.
- Text, web addresses, RTF with a plain alternative, PNG and TIFF are supported. Text takes precedence. Images are limited to 24 megapixels and 16,384 pixels per side. No files, HTML-only data, rich editing, automatic sequential paste into other apps, bulk board management or login-item registration. Settings can start the shelf hidden on manual launch.

## History, key storage and restore

[HistoryStore.swift](Sources/HistoryStore.swift) writes a versioned binary property list sealed with Apple CryptoKit AES-256-GCM. Each changed snapshot is sealed with `AES.GCM.seal` and a new automatically generated 12-byte nonce. The file contains a public version header authenticated as additional data, then CryptoKit's combined nonce, ciphertext and 16-byte authentication tag. `AES.GCM.open` must succeed before decoding. New files use mode 0600 inside a 0700 directory. The app writes only sealed bytes to a temporary file in that directory, syncs it, then atomically renames it. A writer lock protects against competing app instances. There is no separate Data Protection file class or requirement that FileVault be enabled.

The file is `~/Library/Application Support/local.offlineclipboard.Shelf/History.sealed`. A new installation uses CryptoKit `SymmetricKey(size: .bits256)`. Security's `SecItemAdd` and `SecItemCopyMatching` store and retrieve a generic password named Offline Clipboard History in the default local file-based macOS Keychain (normally login). Service `local.offlineclipboard.Shelf.history`, account `history-v1`. Sync is omitted and defaults off. No custom ACL, explicit `kSecAttrAccessible`, biometric requirement, Secure Enclave binding or ThisDeviceOnly restriction is configured. Access depends on the Keychain lock state and app access rules. A rebuild or migration can trigger another prompt. See [Apple's Keychain implementation notes](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains).

Startup authenticates and prunes every expired entry, including pins and stack references, before displaying the remaining clips. Repeated copies reset age. The app doesn't run expiration jobs while quit. The machine clock determines age. Failure to read an existing file or its key blocks capture and preserves the file. A failed write pauses capture. Use Retry before quitting, as unsaved changes including deletions can otherwise be lost. Large histories may briefly stall the UI because commits rewrite the bounded snapshot synchronously.

**System backups** are left alone. The app neither excludes its data from Time Machine nor implements a backup/export command. Restore with the app quit. You need both the sealed file and its matching, accessible Keychain item. A full account migration may bring both across. Restoring the file alone works only if the original key remains available. A restored Keychain may require its old password and explicit app access. A lost key cannot be reconstructed and the app has no escrow or recovery bypass. See [Apple's Keychain migration guidance](https://support.apple.com/en-euro/guide/keychain-access/kyca1121/mac). Backup inclusion and restoration depend on your configuration.

**Residual risks** include unlocked-session access, plaintext and key material in process memory, file sizes and modification times, and backups containing both history and Keychain. Old backups can retain deleted clips and restore an earlier retention preference. Authentication doesn't prevent replay of an older valid snapshot. Clearing or expiring history doesn't erase old backups, guarantee secure deletion, or rotate the key. No code in the app changes backup or security settings.

## Link policy

Every URL is treated as potentially single-use. The app slices local strings for display, uses system symbols and shows verbatim text. It does not resolve, visit, open or fetch URLs, metadata or icons. The plain-text preview disables data and link detection, rich imports, and writing tools. No LinkPresentation, Quick Look, WebKit or remote image loading is used. Copying or pasting can expose text to other apps with their own behavior.

## Verification

```sh
bash build.sh test
bash build.sh render
bash build.sh observe
```

The first command runs 67 checks with synthetic items, plus seven separate history processes using an injected test key in an isolated folder. These cover format reuse, markers, retention, geometry, round-trip, nonce variation, permissions, writer exclusion, corruption, missing and wrong keys, restart pruning and clear. The actual Keychain is untouched.

The other commands need a graphical session. They show a separate demo-only window, exercise search, keyboard selection, preview, simulated reuse of three synthetic one-time-like URLs, settings and dismissal. Card renders in both appearances and a settings view sample go into `.build/`. The observe command adds process-filtered `nettop -n` TCP/UDP summaries. No process rows were observed in the test interval. This sampling can miss short-lived traffic and can't prove what system services do. The app has no networking code or telemetry. The network test doesn't modify system settings.

Tested on Apple silicon, macOS 27.3, SDK 27.2. No real clipboard access, Keychain operations, global shortcut registration, paste injection, permission prompts or backup restores were tested. Live use remains unverified. The internal accessibility probe could not enumerate the SwiftUI subtree, and external inspection timed out. VoiceOver is unverified.

## Human Interface Guidelines review

Following Apple's [Materials](https://developer.apple.com/design/human-interface-guidelines/materials) guidance, the shelf uses a standard material and solid card backgrounds with Liquid Glass on Paste, Copy, Preview, Start Capture/Pause, Settings, Close, Back and Save. Search, menus, segmented controls and settings use native system styles. Header colors and SF Symbols identify types and common sources. At 5120 points wide the shelf uses 382-point cards with 21-point preview text. The [macOS guidance](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos) informed the native search field, segmented picker, menus, keyboard navigation, labeled buttons and confirmation before clearing history.

The full-width borderless [panel](https://developer.apple.com/design/human-interface-guidelines/panels) intentionally uses a screen-dependent height and fixed bottom position. Settings appear inline. The app lacks a custom app icon, full menu command coverage, and undo for deletion. VoiceOver traversal, Full Keyboard Access, contrast, reduced transparency, Reduce Motion on hardware, different Dock placements, multiple displays and full-screen Spaces still need interactive review. This is a first pass against the HIG.
