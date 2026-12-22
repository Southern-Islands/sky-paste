# Sky Paste

**An offline clipboard shelf for macOS 26 and later.** Search recent copies, pin clips to named boards and queue several clips in Stack to reuse them in order. Sky Paste keeps history encrypted on your Mac.

**Version 0.1.1** · [Downloads and release notes](https://github.com/Southern-Islands/sky-paste/releases) · Swift, AppKit and SwiftUI · No third-party app dependencies · [MIT license](LICENSE)

[Try the demo](#try-the-synthetic-demo) · [Build locally](#build-configurations) · [Shortcuts](#normal-use) · [Privacy](#privacy-and-scope) · [Recovery](#history-key-storage-and-restore) · [Contribute](CONTRIBUTING.md)

If Copy Only is on or automatic paste is unavailable, the shelf shows **Return · Copy only**. Press **Return** to copy, then press **⌘V** in the destination.

Automatic paste across apps, Keychain access across upgrades and recovery from system backups remain unverified.

![Sky Paste History showing five clip cards, a search field, the Reading and Trips boards, and two clips in Stack](docs/assets/sky-paste-history.png)

*Synthetic example rendered offscreen with fictional clips held in memory.*

## Try the synthetic demo

The demo opens a shelf of fictional clips. It simulates Copy and Paste and skips clipboard monitoring, the global shortcut, event posting, saved preferences, encrypted history and Keychain access.

With Xcode and the macOS 26 SDK or newer, run these commands from the project folder.

```sh
bash build.sh && open -n "Sky Paste.app" --args --demo
```

Click the stack of cards in the menu bar and choose **Show Sky Paste** to open the shelf. Try searching with **⌘F** or previewing a clip with **Space**. Choose **… → Quit Sky Paste** to clear the demo. Quit before opening another copy because the demo and normal app share a bundle ID.

Use fictional input only. Native text fields can still accept pasted text, and dragging a card to another app can share its contents.

## Before you start

> [!WARNING]
> **The paused trial shares the normal app’s history, Keychain item and preferences.** It starts paused on every launch, but can register the shortcut, access the key and prune expired clips. Use the demo to explore the shelf with fictional clips.

**Switching builds?** Quit all copies and [back up the history folder and preserve access to its key](#history-key-storage-and-restore). Never open newer history with an older build, even with capture paused. Startup cleanup can rewrite the file and lose source IDs or board colors. Older builds can also lack recovery safeguards.

## Build configurations

All configurations produce `Sky Paste.app` with the executable `Contents/MacOS/SkyPaste`. Building alone does not launch the app.

| Command | Output |
| --- | --- |
| `bash build.sh` | Ad hoc signed Debug copy at `./Sky Paste.app` |
| `bash build.sh trial` | Ad hoc signed Debug copy at `.build/Trial/Sky Paste.app` |
| `bash build.sh debug` or `bash build.sh release` | Fresh normal bundle under `.build/<mode>/app/` |
| `bash build.sh trial debug` or `bash build.sh trial release` | Fresh paused bundle under `.build/<mode>/app/` |

Explicit Debug and Release commands print the new bundle path and check the matching `SkyPaste.dSYM`. They skip the local copy and bundle signing steps. Use the printed path for that build. The app at the project root may be older. See [CI and symbol retention](CI.md#build-outputs).

### App icon

Every app build uses the [Smooth Blue source artwork](Artwork/SkyPaste.icon). The build checks the JSON and foreground PNG against their SHA-256 digests, then uses Xcode’s `actool` to generate `Assets.car` and `SkyPaste.icns`. A missing or changed input stops the build. The menu bar’s stack of cards is drawn separately.

## Start using it

1. Open the normal **Sky Paste.app**. Capture starts paused on first use. An existing installation keeps its saved choice unless a safety hold applies.
2. Open **… → Settings** or press **⌘,**. Review **Excluded Apps** and **Keep clips for**. Read-only history locks the exclusion list until the store is writable.
3. Choose **… → Resume Capture**. Copy a harmless phrase, then press **⌃⌥V** (Control–Option–V) to open the shelf.
4. Select the clip and choose **Copy**. Switch to the destination and press **⌘V**.

macOS may ask for Keychain or clipboard access. Manual paste works without permission to post keyboard events. For automatic paste, only **Settings → Choosing a Clip → Check Access…** requests that permission. macOS controls the prompt and when access takes effect.

## Normal use

| Action | Shortcut or control |
| --- | --- |
| Toggle the shelf | **⌃⌥V** by default |
| Search the current collection | **⌘F** |
| Preview or edit | **Space** |
| Copy the selection | **⌘C** outside a text field |
| Copy one of the first nine results | Hold **⌘** to see numbers, then press **1–9** |
| Use the selected clip | **Return** or double-click. Check the Return label for copy or paste mode. |
| Hide the shelf | **⌘W** or **Close Shelf**. Capture can continue. |
| Quit Sky Paste | **⌘Q** with the shelf focused |

**Copy Only** gives you control over the destination. In **Settings → Choosing a Clip**, select **Copy the clip. I’ll paste with ⌘V.** This choice is saved and defaults to off. With automatic paste enabled, check the destination before trying again. A shortcut attempt cannot confirm insertion.

**Retention defaults to one day.** Pins and Stack entries expire too. Deletion has no undo. Pause capture before copying sensitive information, even if you have configured exclusions.

<details>
<summary>Selection, shortcuts, pinboards, Stack and retention</summary>

| Action | How |
| --- | --- |
| Show or hide | Press ⌃⌥V to toggle the shelf. To open it from the menu bar, choose **Show Sky Paste**. In Settings, record one shortcut with two modifiers including Control or Option, or with Shift-Command, choose a suggestion, or turn it off. Escape cancels recording. A replacement is registered before the working shortcut is released, so a failed change keeps the previous one. Only conflicts with other global shortcuts are detected. You can record ⇧⌘X if it’s available. |
| Find a clip | While the shelf has keyboard focus, ⌘F focuses Search and selects the current query. Search matches text, type, source, name and pinboard in the current collection. The shortcut is local to the shelf. |
| Copy by number | Hold ⌘ to see 1–9 in the first nine card headers. ⌘2 copies the second clip in the current result order, including filtered lists. It never sends Paste. Release ⌘ to restore ages. |
| Use a clip | Select and choose Copy, or press ⌘C outside a text field. Return or double-click attempts Paste when available and otherwise copies. The ellipsis menu offers plain text. |
| Drag a card | Drag one card from History, Pinned or Stack to a compatible app, even with several cards selected. The destination chooses from plain text, saved RTF, a web URL or the original PNG or TIFF. Dropping or cancelling leaves the shelf open, keeps the Stack and history intact, and leaves the general clipboard alone. |
| Add to a collection | From History, drag a card onto Stack, Pinned or a named pinboard tab. Scroll the names horizontally to see more. Hover for feedback, then drop to add just that card. Its place in History stays the same. Repeating a drop leaves membership and order unchanged. To create a board or change an existing pin, enter the board name in Preview & Edit. |
| Review or change | Space or Preview & Edit opens a larger view. Save a name, change text, or enter a pinboard name. Editing text discards RTF formatting. |
| Select cards | Click one, Shift-click a range or ⌘-click individual cards. Shift-arrow extends the range. ⌘A selects all results in the current collection or filter. Search and editing fields keep their native text commands. |
| Delete cards | Press Delete or ⌘Delete, use the counted toolbar button, or right-click a selected card. Confirm the count in the native sheet. Cancel leaves the selection intact. Deleting also removes the selected IDs from pinboards and the stack. No undo. |
| Organize | Use the ellipsis menu or right-click to pin, add to Stack, or delete. Each clip can belong to one pinboard. Stack lists clips in the order added. Copying from Stack removes the selected entry from the queue and leaves history intact. |
| Close | Click outside the shelf, or press Escape to step back or clear search before hiding. ⌘W and **Close Shelf** in the ellipsis menu hide it. A click outside keeps unsaved Inspector edits open. Use Save to keep them or Discard, Back or Escape to abandon them. While editing with storage available, resolve changes before closing the shelf, opening Settings or quitting. A click outside is ignored during a card drag, an alert, a deletion, the app chooser or a recovery write. ⌘, opens Settings, which expands the shelf upward. Closing leaves the app running. |
| Retention | Drag or use the arrow keys to choose 1 hour, 1 day (default), 1 week, 1 month (30 days), 1 year (365 days) or No age limit. Only the final position is applied. Changes that immediately remove clips require confirmation. Extending retention cannot restore a clip already due under the old limit. If the affected clips change during confirmation, review the duration again, even if the count stayed the same. No age limit never removes clips by age. Capture still pauses when storage is short. Both longer choices require confirmation. Normal and paused trial builds share history. Readers limited to 30 days reject either new value. Cancel if you need an older build. Switching back to a shorter duration can expire clips and does not establish downgrade compatibility. Clear All also removes pins and stack entries. |

</details>

<details>
<summary>Automatic paste, permissions and failed copies</summary>

While Copy Only is on, Sky Paste skips event access checks and requests. After turning it off, reopen the shelf from your destination to check automatic paste.

With one clip selected, **Return · Copy only** means you’ll need to paste manually. **Return · Attempt paste** means an eligible destination was available when the shelf opened. Opening the shelf, copying and attempting paste never request event access. Sky Paste waits for dismissal and rechecks permission before sending ⌘V.

**Check Access…** checks access first and requests it only if missing. Feedback reflects a fresh check, which can still show access as unavailable. A copy-only opening stays copy-only. The request never sends or retries ⌘V. Reopen the shelf from your destination and check the Return label before trying again. The prompt and manual Accessibility setup route remain unverified on macOS 27.3.

Hover over the Return label or use its accessibility hint for guidance. If no destination was available, reopen the shelf with the destination app active. If **Check Access…** finds that access is no longer available, the label and hint switch to copy-only guidance for the rest of this opening, even if access returns. You can still copy and press ⌘V manually. After an automatic attempt, check the destination for the result.

A brief banner reports copy only, cancellation before sending, an unverified clipboard, interruption after key-down, or a shortcut attempt. A recipient may ignore the shortcut or respond later. Check the destination before trying again. Sky Paste never retries automatically. Reopening the shelf dismisses feedback and cancels pending delivery.

[Clipboard publication](Sources/Integration.swift) checks the preparation count and the selected item's position before confirming Copy. Clearing, writing and checking are separate operations. Another app can race them. A failed copy can leave the clipboard empty. Sky Paste never reads back or restores the previous contents. If a Stack copy fails these checks, Sky Paste attempts to save the current queue again. A crash during dequeue or failed compensation can leave the position missing on disk. The clip remains in History unless deleted or expired.

Opening Settings, inspecting a card, changing tabs or requesting deletion cancels pending reuse. Returning to the cards does not resume it. A Stack save already in flight may need a compensating save. Wait for recovery if saving fails.

An unverified write might still be present. With capture on, a later poll can see it under the normal privacy checks. It can refresh a matching clip's age and source or add a separate plain-text copy. Skipping an unverified revision could also hide another app's copy.

After a confirmed copy, the Stack position stays consumed even if [automatic paste](Sources/DirectPaste.swift) is skipped. Sky Paste prepares both ⌘V events and rechecks the original app, permission, shelf state and clipboard before each attempt. If conditions change after key-down, it stops. The recipient might see an unmatched key-down. A release could itself trigger an action. Check the destination before retrying. Posting cannot confirm delivery or protect against a last-moment clipboard or focus change. Sky Paste checks the original destination app, but cannot confirm which text field is selected. If focus changes within that app, a clip could be pasted into a different field. Choose Copy Only to control exactly where it goes.

</details>

## Background operation

**Run in background** is on by default. The app uses the macOS accessory activation policy and stays out of the Dock and app switcher. Turning the option off uses the regular macOS app policy with a Dock icon. In either mode, closing the shelf leaves the process running. Use Pause to stop capture or Quit to exit.

- Click the stack of cards in the menu bar to choose **Show Sky Paste**, **Settings…** or **Quit Sky Paste**. Right-click and Control-click do nothing.
- To hide the icon, choose an available shortcut first, then turn off **Show in menu bar**. The icon comes back if you turn off the shortcut or its registration fails, including on a subsequent launch.
- Use the configured shortcut to show the shelf, then ⌘, for Settings or ⌘Q to quit. You can also reopen the running app from Finder. If the Dock icon is visible, clicking it reopens the shelf.
- **Start with the shelf hidden** applies when the app is launched. **Open at login** registers or removes the app with macOS only when you change the switch, and shows the status macOS reports, including when approval is pending in System Settings. It is unavailable in the demo and the paused trial. The demo keeps the menu bar icon visible and disables changes to background settings.

## Privacy and scope

Sky Paste has no network client, analytics, account requirement, sync or update checker. It displays links locally. Offline operation depends on the app code. The build does not enable App Sandbox or enforce an OS network block.

- **Capture is approximate.** Sky Paste checks for new copies about every 0.6 seconds. Rapid changes can be missed, and background copies or app switches can defeat exclusions. There is no automatic secret detection.
- **Source labels have different meanings.** A reported source passed local checks. *In focus* names the foreground app when Sky Paste detected a change. It cannot establish who copied the clip. *Unknown source* means the app lacks reliable evidence.
- **Encryption covers saved history.** Other apps can still read the system clipboard. Clearing history leaves the clipboard and older backups alone.

<details>
<summary>Source badges, capture limits, exclusions and supported formats</summary>

- **Reported** [source badges](Sources/SourceArtwork.swift) are best-effort reports. A clipboard source marker must match a stable, unique foreground process, a timely single revision and its registered local bundle. An exact forgery can still match.
- **In focus** appears with a generic type icon when an eligible copy lacks a source marker, the same process was in front at the previous poll and during capture, and the timing, uniqueness and local bundle checks pass. Ordinary TextEdit copies can lack a marker. Focus describes what Sky Paste observed when it detected the change. A background app could have written the clipboard, or focus could have changed between polls. Preview & Edit explains the uncertainty.
- The previous focus sample lasts one polling interval. Hints are kept in memory for up to the newest 64 clips, excluded from search and cleared on edit, removal or quit. A duplicate refresh replaces or clears the hint and a markerless copy clears earlier reported attribution. Without sufficient evidence, including when a declared marker conflicts with focus, an admitted clip shows **Unknown source**. Exclusions and changing revisions still block capture independently of hints.
- Only the reported name and bundle ID are saved with a qualified clip in encrypted history. On shelf opening, visible badges use a single-ID lookup and local ICNS artwork. No app inventory, process IDs, paths, colors or icon files are saved. If the registered bundle still matches, the reported name remains visible and accessible even while artwork loads or if the icon is unavailable. If the bundle cannot be matched, the card shows **Unknown source**. A saved name remains searchable. Reinstalling a matching bundle can change its artwork. A tight memory limit can omit attribution to keep the payload.
- [Capture and output](Sources/Integration.swift) poll the pasteboard change count every 0.6 seconds while enabled. Rapid changes can be missed. Missing foreground IDs, unreadable or empty declared source IDs, ignored bundle IDs, file references, multi-item copies, and recognized concealed, transient, generated and remote markers are skipped. The active application is an estimate. The app also checks a reported source ID if available. Background copies, app switching and missing or incorrect markers can defeat filtering. Pause capture before copying sensitive information. No automatic secret detection, secure-input detection, biometric lock, or guaranteed screen capture protection. The shelf can remain visible when focus changes.
- **Excluded Apps** in [Settings](Sources/SettingsView.swift) lists only installed apps that Sky Paste can match locally. Use **Add App…** or expand **Bundle identifiers** to see installed apps’ IDs and enter IDs separated by commas or whitespace. Each new ID must contain 1–255 ASCII characters drawn from letters, digits, periods, hyphens and underscores, including at least one letter or digit. A single component is allowed. Existing rules still apply even if hidden or outside this grammar.
- **Undo Add** removes one newly added exclusion and leaves the others in place. It works for both entry methods, even if the app has no matching row. Comparisons ignore case. Duplicates, rules present when Settings opened and built-in default IDs never get a new Undo action, even if you remove and re-add a protected rule. You can still use the minus button beside any listed app, including a default.
- Leaving Settings or hiding the shelf ends Undo Add. A storage error or read-only interruption also cancels pending Undo actions and invalidates an open chooser’s result. When editing resumes, all current rules join those already protected from Undo. New additions can be undone again. **Older hidden mistakes cannot be removed in Settings** unless a matching installed app appears.
- The app requests current-host-only output. Other apps can still read the system clipboard. This app cannot control the original copying app, Universal Clipboard, other clipboard managers, system services, swap or crash diagnostics. Clearing history doesn't clear the system pasteboard or guarantee memory zeroization.
- [Storage rules](Sources/Library.swift) check available resources instead of counting clips or limiting individual payloads. A memory refusal pauses capture with a warning. Free memory and resume manually. Saved clips remain until explicit removal or age expiry. Recopying a duplicate refreshes its age. Every clip expires individually, including pins. Pruning runs approximately every ten seconds while awake, on opening, and before use. Timer delivery can be delayed during sleep or app suspension.
- Text, web addresses, RTF with a plain alternative, PNG and TIFF are supported. Text takes precedence. Images are limited to 24 megapixels and 16,384 pixels per side. No files, HTML-only data, rich editing, automatic sequential paste into other apps or bulk board management. Settings can start the shelf hidden on manual launch.

</details>

## What persists across launches

| Storage | What the normal build saves |
| --- | --- |
| [Encrypted history](Sources/HistoryStore.swift) | `~/Library/Application Support/local.offlineclipboard.Shelf/History.sealed` holds one AES-256-GCM encrypted binary property list. It includes retention hours, clip order, IDs, timestamps, titles, estimated source names, optional corroborated source IDs, text, RTF, image bytes, board membership, board colors and Stack order. |
| macOS Keychain | The separate 256-bit history key is a generic password under service `local.offlineclipboard.Shelf.history`, account `history-v1`. [Recovery](#history-key-storage-and-restore) requires the matching key and sealed file. |
| [UserDefaults](Sources/App.swift) | macOS manages the `local.offlineclipboard.Shelf` preferences domain. The app saves `capture`, `captureSafetyHold`, `captureCapacityPause`, `copyOnly`, `ignored`, `hotKey`, `readingSize`, `startHidden`, `runInBackground` and `showMenuIcon` without app-level encryption. [Shortcut registration](Sources/Background.swift) runs again at launch. |

<details>
<summary>Boards, Stack, encryption boundaries and storage warnings</summary>

**Boards.** Each [clip](Sources/Library.swift) stores at most one board name. The shelf sorts names from existing clips, so empty named boards disappear. Click the dot beside a custom board to choose a color, clear it or rename the whole board. With the dot focused, press Space, Return or Down Arrow. Selecting the title still opens the board. Existing boards get the first available system colors in sorted name order, and new boards use the first free color. A hollow dot means no color. You can choose a color marked “in use” to share it.

Board colors are stored by board name inside encrypted history on the next save. Opening an older snapshot alone requires no rewrite. Older builds can read the clips but lose the colors if they rewrite the snapshot. Renaming a board moves its color and all its clips to an unused name. Editing a clip’s board in Preview moves just that clip. Moving the last clip to a fresh name carries its color over. Unpinning, deleting or expiring the last member frees the color without changing any other assignment. Board order remains alphabetical.

**Stack.** The queue stores clip IDs in insertion order. A Stack copy saves the dequeue before publishing the item. A failed or cancelled publication attempts to restore the current queue. Retry a failed rollback before quitting. A crash between saving and publication can lose a queue position. The clip stays in History. Deleting or expiring a clip removes its references, even if pinned.

**Encryption boundaries.** [Capture](Sources/Integration.swift) skips native file URL items and promised file URLs. A path or link copied as text is encrypted in history. The original file or linked resource remains outside that protection. The `OfflineClipboard/v1` header is readable and authenticated. Filenames, sizes and timestamps remain visible. Decrypted clips in memory and copies on the system clipboard are outside the sealed file.

**Read-only history.** If startup authenticates history but lacks resources to save expiry, you can preview and copy surviving clips from History. Editing, Stack changes, capture and changes to retention or exclusions remain unavailable. Retry closes the preview and reopens the store. If the sealed file disappeared, Retry stops. Preserve the folder and matching key before restarting.

**Draft expiry.** Editing never extends a clip’s retention period. If the clip expires, Sky Paste discards unsaved Inspector edits, even when the shelf is hidden or history needs review. Save checks the clip’s current age before accepting an edit. A notice appears on the shelf or when you next open it. Dismiss clears the notice. It contains no clip content and lasts only for this session.

**Copy and drag near expiry.** The Inspector text editor checks the current clip before Copy, Cut and selection export. The shelf also checks Copy and Cut shortcuts in the Name and Pinboard fields. Other native field-editor commands may bypass the shelf. Each requested card drag format checks the original clip and both the original and current retention limits. macOS can request data before you drop a card. Sky Paste cannot revoke bytes already handed to macOS.

**Save failures.** Capture pauses if a save fails. When storage controls replace the Inspector, ⌘W or Escape hides the shelf and keeps an unexpired draft in memory. During a recovery write, wait for the write to finish. Retry saves pending history changes only. After a successful Retry, return to the Inspector and choose Save to keep your edits. If the app reports that history changed on disk, quit and reopen to load the disk copy. Quitting discards the in-memory draft.

If you try to quit during Retry with unsaved Inspector edits, Sky Paste cancels Quit and shows a notice. It won’t quit automatically when Retry finishes. Resolve the edits or request Quit again. If storage is still unavailable, **Quit Without Saving** discards the draft and any other unsaved history changes.

</details>

## History, key storage and restore

**Before switching builds or restoring**, quit all copies and preserve the entire history folder separately. Confirm the backup includes the expected sealed file and that you have a way to recover the matching key. Keep the backup untouched and use a separate working copy for recovery. Opening a restored snapshot can immediately rewrite it to remove expired clips. An absent sealed file without interruption markers looks like a fresh start and can lead to key creation only if the matching Keychain item is also absent. If the item already exists, startup stops instead of adopting it as a fresh key. Stop if the expected file is missing. A successful open alone cannot establish that you restored the latest version.

**If a history key exists without its file**, Retry can’t help. This can follow deleting the history folder, a crash during first setup, or opening an earlier build without saving a clip. If you have a backup, quit and restore its sealed file. To start fresh, quit, open Keychain Access and find the item whose Where field is `local.offlineclipboard.Shelf.history`. Change its Account from `history-v1` to `history-v1-old`, then reopen Sky Paste. Don’t delete the old item unless you’re sure no backup needs it. To use such a backup later, its key must have the Account `history-v1` again.

**To return to an older build**, keep the newer folder intact and separate. With all copies quit, restore only a working copy of a pre-upgrade backup known to work with that build and its matching key. Changes since that backup will be missing. If you lack a compatible backup or key, stop. Never use the older build to inspect or repair newer history.

**System backups** are left alone. The app neither excludes its data from Time Machine nor implements a backup/export command. Restore with the app quit. You need both the sealed file and its matching, accessible Keychain item. A full account migration may bring both across. Restoring the file alone works only if the original key remains available. A restored Keychain may require its old password and explicit app access. A lost key cannot be reconstructed and the app has no escrow or recovery bypass. See [Apple's Keychain migration guidance](https://support.apple.com/en-euro/guide/keychain-access/kyca1121/mac). Backup inclusion and restoration depend on your configuration.

**Residual risks** include unlocked-session access, plaintext and key material in process memory, file sizes and modification times, and backups containing both history and Keychain. Old backups can retain deleted clips and restore an earlier retention preference. Authentication doesn't prevent replay of an older valid snapshot. It shows that the file and key match, not who created them. Another process running as you could plant both before first launch and then read later history. Clearing or expiring history doesn't erase old backups, guarantee secure deletion, or rotate the key. No code in the app changes backup or security settings.

**If history needs review**, keep the entire folder and matching key. Startup stops before key lookup when it finds interrupted transaction files. Never remove a marker to force startup. Capture stays paused throughout review and afterwards. An unsaved Inspector draft is inaccessible during this hold. Review only examines versions on disk. Cancelling review or preparing a separate copy cannot recover the draft. Expiry or quitting discards it.

Choose **Review versions…** to check the files on disk with the existing key. [Review](Sources/ReviewStore.swift) authenticates each file independently. Identical encrypted files share a row. You see file roles, clip, pin and Stack counts, retention and expiry. No row is selected. If different encrypted versions have identical summaries, review stops. Counts alone cannot establish which version is correct. Cancel if uncertain.

Choose a row, then **Review selection…** and **Prepare separate copy**. This rechecks the originals, writes only ciphertext to a new private sibling folder in Application Support and independently verifies the copy. It needs memory for one version at a time and space for the chosen sealed file plus filesystem overhead. Missing keys, insufficient resources, unverifiable files or detected changes stop preparation. Leave incomplete or unconfirmed output alone, including hidden pending folders. External writers and sudden power loss can still interrupt the sequence.

Success identifies a `Prepared-…` folder. No original is removed, replaced or automatically restored. Retained files can include deleted or expired clips. Opening a prepared copy as history later applies ordinary expiry to that copy, including pins and Stack entries.

<details>
<summary>Keychain prompts, encryption format, expiry and write safeguards</summary>

**Expiry while saving.** The shelf prunes before submitting history, including on Retry. The writer rechecks queued proposals before sealing, before staging and before the first rename or creation of a replacement transaction. If a proposal expires, the shelf uses the latest surviving edits. Repeated expiry can pause saving until you choose Retry. These checks cannot enforce an atomic deadline. A clip can expire during a rename or an active transaction. Sky Paste finishes the normal verification or recovery process and rechecks current history after a successful write. Authenticated recovery versions can still contain expired clips.

[HistoryStore.swift](Sources/HistoryStore.swift) writes a versioned binary property list sealed with Apple CryptoKit AES-256-GCM. Each changed snapshot is sealed with `AES.GCM.seal` and a new automatically generated 12-byte nonce. The file contains a public version header authenticated as additional data, then CryptoKit's combined nonce, ciphertext and 16-byte authentication tag. `AES.GCM.open` must succeed before decoding. New files use mode 0600 inside a 0700 directory. The first save publishes synchronized ciphertext exclusively. Replacements stage ciphertext, retain independent encrypted copies of both versions, exchange file names atomically, and compare bytes before retiring duplicates. A cooperative writer lock excludes other app instances.

There is no separate Data Protection file class or requirement that FileVault be enabled.

The file is `~/Library/Application Support/local.offlineclipboard.Shelf/History.sealed`. A new installation uses CryptoKit `SymmetricKey(size: .bits256)`. New generic password items use the label **Sky Paste History** in the default local file-based macOS Keychain (normally login). Existing items keep their previous label. Lookup uses service `local.offlineclipboard.Shelf.history` and account `history-v1`, but only when an encrypted history already exists. Fresh setup first checks every keychain in your search list and stops if a matching item is present. Otherwise it adds a new item and immediately saves an empty encrypted history. If that save fails before the file is published, setup tries to remove the new item. Sync is omitted and defaults off. No custom ACL, explicit `kSecAttrAccessible`, biometric requirement, Secure Enclave binding or ThisDeviceOnly restriction is configured. Access depends on the Keychain lock state and app access rules. A rebuild or migration can trigger another prompt. See [Apple's Keychain implementation notes](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains).

**If Keychain asks again on restart**, check the requesting app and item before responding. The app requests the history key on each normal or paused launch. Choosing Allow may authorize only that request, so the same build can prompt again. A prompt alone does not show that the key changed. An empty shelf also doesn't establish that a new key was created. If access fails, preserve the file and key. Stop on unexpected requests or missing history.

Startup authenticates and prunes every expired entry, including pins and stack references, before displaying the remaining clips. Repeated copies reset age. The app doesn't run expiration jobs while quit. The machine clock determines age. Failure to read an existing file or its key blocks capture and preserves the file. A failed write pauses capture. Use Retry when available before quitting, as unsaved changes including deletions can otherwise be lost. A serial worker rewrites the entire encrypted snapshot and combines pending saves. Quit normally waits for writes. An unsaved Inspector draft cancels Quit during Retry. A crash can lose uncommitted changes. The app estimates eight times the snapshot size for memory using free plus inactive pages and checks free disk space for one new sealed file on first save. Replacement needs extra free space for the prior file size plus twice the new sealed size. A conflicting restore may require another copy. These are estimates. Provider allocations, UI work and sudden resource changes can still cause stalls or failure. The single GCM message must fit within 64 GiB minus 32 bytes of encoded plaintext. Older versions reject sealed files over 80 MiB.

</details>

## Link policy

Every URL is treated as potentially single-use. The app slices local strings for display, uses system symbols and shows verbatim text. It does not resolve, visit, open or fetch URLs, metadata or icons. The plain-text preview disables data and link detection, rich imports, and writing tools. No LinkPresentation, Quick Look, WebKit or remote image loading is used. Copy and Paste keep links as text. [Dragging](Sources/ClipDrag.swift) also offers recognized HTTP and HTTPS links as URLs when they parse without rewriting. A receiving app may read drag data before a drop or open a link itself, including in the demo.

## Verification

The checks below use synthetic data. They do not exercise the live clipboard, real Keychain items, global shortcut registration, permission prompts or paste delivery to another app. See [CI coverage](CI.md#what-runs) for the automated subset.

Start with `bash build.sh test` for Debug or `bash build.sh test release` for optimized checks. See [Contributing](CONTRIBUTING.md) for prerequisites and privacy precautions.

<details>
<summary>Test commands, coverage and graphical checks</summary>

```sh
bash build.sh test
bash build.sh shelf-test
bash build.sh render
bash build.sh observe
```

The first command prints the number of synthetic checks that passed, then runs recovery checks and nine separate history phases using injected test keys in isolated folders. These cover background and shortcut fallback decisions, format reuse, markers, retention, geometry, round-trip, nonce variation, permissions, writer exclusion, corruption, missing and wrong keys, restart pruning, clear, batch removal and reopening.

The restore phase checks expiry and source preservation using a synthetic v1 property list specified independently of the current encoder. It also restores a current-format backup after the original history advances. Missing and incorrect test keys must leave the working copy’s sealed bytes unchanged. With the matching key, the check verifies pinned clip expiry, surviving content and source IDs, clip and Stack order, retention, and a subsequent save and reopen. Both the backup and the newer original must remain byte-for-byte intact. These checks use no real Keychain items and do not test a prior signed app or a system backup.

Use `bash Tests/CapacityChecks.sh` for synthetic pressure, expiry and length checks and `bash Tests/ExchangeChecks.sh` for the disposable interruption and recovery checks. Run `bash Tests/ReviewChecks.sh` for the headless recovery flow, including competing writes, interrupted outputs and a 96 MiB synthetic clip. The large fixture requires over 2 GiB of available memory. These tests exercise the actions behind the buttons without launching the UI.

Run `bash Tests/PasteChecks.sh` and `bash Tests/PasteChecks.sh paused` for headless copy, Stack compensation, encrypted reopen and paste checks with fake destinations and inert event attempts.

Run `bash Tests/AttributionChecks.sh` for synthetic source, privacy, lookup, artwork, cost and offscreen contrast checks. Pass the path to a trusted pre-change source snapshot as its only argument to also compare reader admission and exercise encrypted restart and rollback across both versions. The rollback fixture requires a prior reader that already supports `reportedAppV1`. It cannot verify downgrades to builds that lack the field.

The capacity, exchange, review and paste scripts accept a final `debug` (default) or `release` argument. For example, use `bash Tests/ExchangeChecks.sh release` or `bash Tests/PasteChecks.sh paused release`. Run `bash build.sh shelf-headless` or `bash build.sh shelf-headless release` for the Stack and drag subsets without creating an application or window.

The full `bash build.sh shelf-test` command prints the harness path and uses AppKit without showing a window. Synthetic events drive the panel handler with a mock pasteboard. Tests simulate a visible key panel and inactive states, exercise ⌘F with a native search field, and check that native editing keys pass through. The test covers filtered results, digit and keypad shortcuts, repeated keys, invalid choices, and compact and enlarged layouts. No keys are posted to other apps.

The shelf test also checks public drag formats, exact bytes and [collection tab](Sources/CollectionTab.swift) imports through an in-memory item provider. It tests pinboard and Stack additions, repeat drops, conflicts, stale cards and abandoned drags against a synthetic library. Run the compiled shelf test executable with `--drag-only` to skip application and window creation. The full offscreen suite also tests Escape routing during a simulated drag. These checks do not prove live drop delivery or native Escape cancellation.

The render and observe commands need a graphical session. They show a separate demo-only window, exercise search, keyboard selection, preview, simulated reuse of three synthetic one-time-like URLs, settings and dismissal. Card renders in both appearances and a settings view sample go into `.build/`. The observe command adds process-filtered `nettop -n` TCP/UDP summaries. This sampling can miss short-lived traffic and can't prove what system services do. The network test doesn't modify system settings.

`bash build.sh palette-test` checks foreground contrast and renders color samples.

</details>

<details>
<summary>Human Interface Guidelines review and open accessibility checks</summary>

Following Apple's [Materials](https://developer.apple.com/design/human-interface-guidelines/materials) guidance, the shelf keeps its frosted standard material, with an opaque surface under Reduce Transparency, and solid card backgrounds. The header centers collections and search, with status at the leading edge and the ellipsis menu at the trailing edge. Header controls are plain glyphs with a subtle hover, focus and press highlight. The ellipsis menu contains clip actions, Pause or Resume Capture, Settings, Close Shelf and Quit. A Paused label stays visible while capture is off. Search, menus, segmented controls and settings use native system styles. SF Symbols identify clip types. Header colors use the nearest supported system hue from local artwork, with gray for uncertain or blending colors. Cards are roughly square. On a wide display the default shelf is 332 points tall with 20-point preview text. The shelf keeps an 8-point inset at the left, right and bottom of each display. A card header shows the corroborated source icon, or a quiet type glyph on a neutral header, then the type and a relative age that refreshes while shown. Smaller displays use 292 or 310 points of height. Automatic sizing follows the preferred body font and scaled metrics macOS supplies. If the system reading preference is unavailable, Settings → Shelf text offers Larger (125%) and Extra Large (150%). These are minimum sizes and never reduce the system scale. The panel uses AppKit ease-out on entry and ease-in on exit. Reduce Motion skips the slide, the Settings resize animation and the slide-in of a new History card, which fades instead. A subtle fade marks list edges with more cards, never below 40 percent, and Reduce Transparency removes it. The [macOS guidance](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos) informed the native search field, segmented picker, menus, keyboard navigation, labeled buttons and confirmation before clearing history.

The horizontally inset borderless [panel](https://developer.apple.com/design/human-interface-guidelines/panels) intentionally uses a screen-dependent height and fixed bottom position. Settings appear inline. The app lacks full menu command coverage and undo for deletion. VoiceOver traversal, Full Keyboard Access, contrast, reduced transparency, Reduce Motion on hardware, different Dock placements, multiple displays and full-screen Spaces still need interactive review. This is a first pass against the HIG.

</details>
