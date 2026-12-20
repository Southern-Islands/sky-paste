import AppKit
import ImageIO
import Carbon.HIToolbox

// One global shortcut. Equality ignores the display name.
struct HotKey: Equatable {
    static let handled: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
    let keyCode: Int
    let modifiers: NSEvent.ModifierFlags
    let key: String

    init(keyCode: Int, modifiers: NSEvent.ModifierFlags, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(Self.handled)
        self.key = key
    }
    static func == (a: HotKey, b: HotKey) -> Bool { a.keyCode == b.keyCode && a.modifiers == b.modifiers }

    var label: String {
        let order: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return order.filter { modifiers.contains($0.0) }.map(\.1).joined() + key
    }
    var carbonModifiers: UInt32 {
        var value = 0
        if modifiers.contains(.command) { value |= cmdKey }
        if modifiers.contains(.option) { value |= optionKey }
        if modifiers.contains(.control) { value |= controlKey }
        if modifiers.contains(.shift) { value |= shiftKey }
        return UInt32(value)
    }

    // Earlier builds stored one of these names, always with Control-Option.
    static func legacy(_ name: String) -> HotKey? {
        Shortcut.keys[name].map { HotKey(keyCode: $0, modifiers: [.control, .option], key: name) }
    }
    static let standard = HotKey(keyCode: kVK_ANSI_V, modifiers: [.control, .option], key: "V")
    static let presets = [standard, HotKey(keyCode: kVK_Space, modifiers: [.control, .option], key: "Space"),
                          HotKey(keyCode: kVK_ANSI_V, modifiers: [.shift, .command], key: "V")]

    var stored: String { "\(keyCode):\(modifiers.rawValue):\(key)" }
    init?(stored: String) {
        let parts = stored.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3, let code = Int(parts[0]), (0...0x7f).contains(code),
              let raw = UInt(parts[1]), !parts[2].isEmpty, parts[2].count <= 12 else { return nil }
        let flags = NSEvent.ModifierFlags(rawValue: raw)
        guard flags.subtracting(Self.handled).isEmpty, Self.acceptable(flags) else { return nil }
        self.init(keyCode: code, modifiers: flags, key: String(parts[2]))
    }

    enum Problem: Error, Equatable {
        case needsModifier, unsupportedKey
        var message: String {
            switch self {
            case .needsModifier: "Use two modifiers including Control or Option, or Shift-Command, so typing and app shortcuts keep working."
            case .unsupportedKey: "That key can’t be used. Try a letter, number, Space or function key."
            }
        }
    }
    // A single modifier would take keys from every app: Option-V types a character,
    // Control-A moves the cursor and Command alone is an app shortcut.
    static func acceptable(_ flags: NSEvent.ModifierFlags) -> Bool {
        let m = flags.intersection(handled)
        return (!m.intersection([.control, .option]).isEmpty && m.subtracting([.control, .option, .shift, .command]).isEmpty
                && [NSEvent.ModifierFlags.control, .option, .shift, .command].filter { m.contains($0) }.count >= 2)
            || m == [.shift, .command]
    }
    static let named: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"
    ]
    static func record(keyCode: Int, flags: NSEvent.ModifierFlags, characters: String?) -> Result<HotKey, Problem> {
        let modifierKeys = [kVK_Command, kVK_RightCommand, kVK_Shift, kVK_RightShift, kVK_Option,
                            kVK_RightOption, kVK_Control, kVK_RightControl, kVK_CapsLock, kVK_Function, kVK_Escape]
        guard (0...0x7f).contains(keyCode), !modifierKeys.contains(keyCode) else { return .failure(.unsupportedKey) }
        let name: String
        if let known = named[keyCode] {
            name = known
        } else if let text = characters?.uppercased(), text.count == 1,
                  let scalar = text.unicodeScalars.first, !scalar.properties.isWhitespace,
                  ![.control, .format, .privateUse, .unassigned, .surrogate, .lineSeparator, .paragraphSeparator]
                    .contains(scalar.properties.generalCategory) {
            name = text
        } else {
            return .failure(.unsupportedKey)
        }
        guard acceptable(flags) else { return .failure(.needsModifier) }
        return .success(HotKey(keyCode: keyCode, modifiers: flags, key: name))
    }
}

protocol HotKeyRegistrar: AnyObject {
    var pressed: () -> Void { get set }
    func register(_ key: HotKey, id: UInt32) -> Bool
    func unregister(id: UInt32) -> Bool
}

final class CarbonHotKeys: HotKeyRegistrar {
    private var refs = [UInt32: EventHotKeyRef]()
    private var handler: EventHandlerRef?
    var pressed: () -> Void = {}

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, pointer in
            guard let pointer else { return OSStatus(eventNotHandledErr) }
            Unmanaged<CarbonHotKeys>.fromOpaque(pointer).takeUnretainedValue().pressed()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
    func register(_ key: HotKey, id: UInt32) -> Bool {
        var ref: EventHotKeyRef?
        guard refs[id] == nil, handler != nil, RegisterEventHotKey(UInt32(key.keyCode), key.carbonModifiers,
              EventHotKeyID(signature: 0x4f434c50, id: id), GetApplicationEventTarget(), 0, &ref) == noErr,
              let ref else { return false }
        refs[id] = ref
        return true
    }
    func unregister(id: UInt32) -> Bool {
        guard let ref = refs[id], UnregisterEventHotKey(ref) == noErr else { return false }
        refs.removeValue(forKey: id)
        return true
    }
}

// Registers a replacement before releasing the working shortcut, so a failed
// change never leaves the shelf without the previous one. Registration only
// detects other global hot keys. App menus and some system shortcuts can still
// take the same keys without any error here.
final class Shortcut {
    static let keys = ["V": kVK_ANSI_V, "C": kVK_ANSI_C, "B": kVK_ANSI_B, "Space": kVK_Space, "P": kVK_ANSI_P]
    enum Outcome: Equatable {
        case active(HotKey?), failed(kept: HotKey?)
        case releaseFailed(HotKey, extra: HotKey?)
    }
    private(set) var pendingRelease: HotKey?
    private let registrar: HotKeyRegistrar
    private(set) var active: HotKey?
    private var activeID: UInt32 = 1
    var action: () -> Void = {}

    init(registrar: HotKeyRegistrar = CarbonHotKeys()) {
        self.registrar = registrar
        registrar.pressed = { [weak self] in self?.action() }
    }
    func apply(_ next: HotKey?) -> Outcome {
        // Never reuse the alternate ID while a failed rollback still owns it.
        let id: UInt32 = activeID == 1 ? 2 : 1
        if let pendingRelease, let active {
            guard registrar.unregister(id: id) else { return .releaseFailed(active, extra: pendingRelease) }
            self.pendingRelease = nil
        }
        if next == active { return .active(active) }
        guard let next else {
            if let active, !registrar.unregister(id: activeID) { return .releaseFailed(active, extra: nil) }
            active = nil
            return .active(nil)
        }
        guard registrar.register(next, id: id) else { return .failed(kept: active) }
        if let active, !registrar.unregister(id: activeID) {
            if !registrar.unregister(id: id) { pendingRelease = next }
            return .releaseFailed(active, extra: pendingRelease)
        }
        active = next
        activeID = id
        return .active(next)
    }
}

// What a shortcut change means for the saved choice and the message shown.
struct ShortcutChoice: Equatable {
    var saved: HotKey?
    var store: String?
    var problem: String?
    static func after(_ outcome: Shortcut.Outcome, requested: HotKey?, saved: HotKey?) -> ShortcutChoice {
        switch outcome {
        case .active(let key):
            return ShortcutChoice(saved: key, store: key?.stored ?? "Off", problem: nil)
        case .releaseFailed(let original, let extra):
            let detail = extra.map { "Both \(original.label) and \($0.label) may still work." }
                ?? "\(original.label) may still work."
            return ShortcutChoice(saved: saved, store: nil, problem: "Couldn’t release the shortcut. " + detail)
        case .failed(let kept):
            let name = requested?.label ?? "that shortcut"
            let rest = kept.map { " \($0.label) still opens the shelf." } ?? " No shortcut is active."
            return ShortcutChoice(saved: saved, store: nil,
                                  problem: "Couldn’t use \(name). Another app may already use it." + rest)
        }
    }
}

// This immutable value is used during one read only. Never persist process metadata.
struct CaptureIdentity {
    let pid: Int32
    let launched: Date?
    let id: String?
    let name: String?
    let path: String?
    let unique: Bool

    static func current() -> CaptureIdentity? {
        guard let app = NSWorkspace.shared.frontmostApplication, !app.isTerminated else { return nil }
        var unique = false
        if let id = app.bundleIdentifier, SourceApp.validID(id) {
            let candidates = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            unique = candidates.count == 1 && candidates.first == app
        }
        return CaptureIdentity(pid: app.processIdentifier, launched: app.launchDate, id: app.bundleIdentifier,
                               name: app.localizedName, path: app.bundleURL?.path, unique: unique)
    }

    // A second instance can start or exit without changing the foreground app.
    // Keep every foreground identity check independent of that population count.
    func sameForeground(as other: CaptureIdentity) -> Bool {
        pid == other.pid && launched == other.launched && id == other.id &&
            name == other.name && path == other.path
    }

    // An observed switch breaks continuity even if the original app is back.
    // Keep the count and time for the next independently reported source.
    func finishObservation(_ sample: inout RevisionSample?, interrupted: Bool,
                           sameRevision: Bool, current: () -> CaptureIdentity?) -> CaptureIdentity? {
        if interrupted { sample?.focus = nil }
        guard sameRevision else { return nil }
        guard let final = current(), sameForeground(as: final) else {
            sample?.focus = nil
            return nil
        }
        return final
    }

    // Shared eligibility only. A verified local app is not evidence of a write.
    func eligibleApp(previous: RevisionSample?, revision: Int, now: Date,
                     verify: (SourceApp, String) -> Bool) -> SourceApp? {
        guard let previous, previous.isTimely(revision, now: now),
              let launched, launched <= previous.time, unique,
              let id, let name, let path,
              let app = SourceApp(rawValue: id, name: name), verify(app, path) else { return nil }
        return app
    }
}

// One poll only. Avoid bundle lookup and instance enumeration on idle polls.
struct FocusSample {
    let pid: Int32
    let launched: Date
    let id: String

    static func current() -> FocusSample? {
        guard let app = NSWorkspace.shared.frontmostApplication, !app.isTerminated,
              let launched = app.launchDate, let id = app.bundleIdentifier else { return nil }
        return FocusSample(pid: app.processIdentifier, launched: launched, id: id)
    }

    func matches(_ app: CaptureIdentity) -> Bool {
        pid == app.pid && launched == app.launched && id == app.id
    }
}

struct RevisionSample {
    let count: Int
    let time: Date
    var focus: FocusSample? = nil

    func isTimely(_ revision: Int, now: Date) -> Bool {
        count < Int.max && revision == count + 1 && (0...1.2).contains(now.timeIntervalSince(time))
    }
}

// Deliberately no way to read, save or restore previous pasteboard contents.
protocol CopyDestination {
    var changeCount: Int { get }
    func prepareForNewContents(with options: NSPasteboard.ContentsOptions) -> Int
    func writeObjects(_ objects: [NSPasteboardWriting]) -> Bool
    func isFirst(_ item: NSPasteboardItem) -> Bool
}

extension NSPasteboard: CopyDestination {
    func isFirst(_ item: NSPasteboardItem) -> Bool { index(of: item) == 0 }
}

// Short-lived evidence for this one write. No clipboard payload reads.
// Index zero and a stable count cannot prove exclusive or continuous ownership.
struct CopyReceipt {
    let revision: Int
    private let board: CopyDestination
    private let item: NSPasteboardItem

    fileprivate init(revision: Int, board: CopyDestination, item: NSPasteboardItem) {
        self.revision = revision
        self.board = board
        self.item = item
    }

    var sameRevision: Bool { board.changeCount == revision }
    var isCurrent: Bool { sameRevision && board.isFirst(item) && sameRevision }
}

enum CopyFailure: Error {
    case invalid, changed, writeFailed, interrupted

    var explanation: String {
        switch self {
        case .invalid:
            return "This clip couldn’t be prepared. Sky Paste didn’t change the clipboard."
        case .changed:
            return "The clipboard changed or its starting state was invalid. Sky Paste stopped without clearing it."
        case .writeFailed:
            return "The clipboard was cleared for copying. Its previous contents may be lost."
        case .interrupted:
            return "The clipboard changed or the copy could not be verified. Previous contents may be lost. Check before pasting."
        }
    }
}

enum ClipboardRepresentation {
    case marker, text, rich, image
}

enum ClipboardLimits {
    static let markerBytes = 1 << 10
    static let textBytes = 16 << 20
    static let richBytes = 16 << 20
    static let imageBytes = 32 << 20
    static let payloadBytes = 32 << 20
    static let requestBytes = 64 << 10
    static let responseBytes = 40 << 20
    static let deadlineMilliseconds = 1_500

    static func permits(_ bytes: Int, as representation: ClipboardRepresentation) -> Bool {
        guard bytes >= 0 else { return false }
        switch representation {
        case .marker: bytes <= markerBytes
        case .text: bytes <= textBytes
        case .rich: bytes <= richBytes
        case .image: bytes <= imageBytes
        }
    }
}

enum ClipboardCaptureIssue: String, Codable {
    case unreadable, full, resource

    var admission: Library.Admission {
        self == .full ? .full : .unreadable
    }
}

struct ClipboardCaptureResponse: Codable {
    let revision: Int
    let clip: Clip?
    let marker: String?
    let issue: ClipboardCaptureIssue?

    func valid(for expectedRevision: Int) -> Bool {
        guard revision == expectedRevision,
              marker.map({ ClipboardLimits.permits($0.utf8.count, as: .marker) }) ?? true,
              issue == nil || clip == nil else { return false }
        guard let clip else { return true }
        guard issue == nil, clip.source == "Unknown", clip.reportedAppV1 == nil,
              clip.title.isEmpty, clip.board == nil, clip.bytes > 0,
              clip.bytes <= ClipboardLimits.payloadBytes else { return false }
        if let image = clip.image {
            return clip.text.isEmpty && clip.rich == nil &&
                ClipboardLimits.permits(image.count, as: .image)
        }
        return !clip.text.isEmpty && ClipboardLimits.permits(clip.text.utf8.count, as: .text) &&
            (clip.rich.map { ClipboardLimits.permits($0.count, as: .rich) } ?? true)
    }
}

enum Clipboard {
    // Match the original nonempty, nonignored admission rule. For a supplied
    // list or padded value, check every token against the same privacy exclusions.
    // Never trim or split the value used as positive badge evidence.
    private static func permitted(_ source: String?, ignored: String) -> Bool {
        guard let source, Library.allows([], source: source, ignored: ignored) else { return false }
        func separator(_ c: Character) -> Bool { c.isWhitespace || c == "," }
        guard !ignored.isEmpty, source.contains(where: separator) else { return true }
        let blocked = Set(ignored.split(whereSeparator: separator).map { $0.lowercased() })
        // Walk untrusted input without allocating an array for every token.
        var start = source.startIndex
        for i in source.indices where separator(source[i]) {
            if start < i && blocked.contains(source[start..<i].lowercased()) { return false }
            start = source.index(after: i)
        }
        return !blocked.contains(source[start...].lowercased())
    }

    static let reader = DispatchQueue(label: "SkyPaste.capture", qos: .userInitiated)

    // Production capture receives only this bounded value from the disposable helper.
    // The persistent process never asks an NSPasteboardItem for a representation.
    static func capture(ignored: String, revision: Int, previous: RevisionSample?, ownPID: Int32,
                        identity: () -> CaptureIdentity?, count: () -> Int,
                        acquire: () -> ClipboardCaptureResponse?, now: () -> Date,
                        verify: (SourceApp, String) -> Bool,
                        onForegroundInterruption: () -> Void = {},
                        onMissingMarker: (String?) -> Void = { _ in },
                        onFailure: (Library.Admission) -> Void = { _ in }) -> Clip? {
        guard count() == revision, let app = identity(), app.pid > 0, app.pid != ownPID,
              permitted(app.id, ignored: ignored) else { return nil }
        func recheck() -> CaptureIdentity? {
            guard let current = identity(), app.sameForeground(as: current) else {
                onForegroundInterruption()
                return nil
            }
            return current
        }
        guard count() == revision, let acquired = recheck() else { return nil }
        guard let response = acquire(), response.valid(for: revision) else {
            if recheck() != nil, count() == revision { onFailure(.unreadable) }
            return nil
        }
        guard let final = recheck(), count() == revision else { return nil }
        if let issue = response.issue { onFailure(issue.admission) }
        let time = now()
        var clip = response.clip
        if clip != nil {
            let unique = acquired.unique && final.unique
            if let marker = response.marker {
                if unique, marker == app.id,
                   let source = app.eligibleApp(previous: previous, revision: revision, now: time, verify: verify) {
                    clip?.source = source.name
                    clip?.reportedAppV1 = source.rawValue
                }
            } else {
                let stable = unique && previous?.focus?.matches(app) == true
                let hint = stable ? app.eligibleApp(previous: previous, revision: revision, now: time, verify: verify) : nil
                onMissingMarker(hint?.name)
            }
        }
        clip?.date = time
        return clip
    }

    // Unattached fixture items exercise the exact admission path without opening a pasteboard.
    static func capture(ignored: String, revision: Int, previous: RevisionSample?, ownPID: Int32,
                        identity: () -> CaptureIdentity?, count: () -> Int, items: () -> [NSPasteboardItem]?,
                        now: () -> Date, verify: (SourceApp, String) -> Bool,
                        memory: () -> Int = Capacity.available,
                        onForegroundInterruption: () -> Void = {},
                        onMissingMarker: (String?) -> Void = { _ in },
                        onFailure: (Library.Admission) -> Void = { _ in }) -> Clip? {
        guard count() == revision, let app = identity(), app.pid > 0, app.pid != ownPID,
              permitted(app.id, ignored: ignored) else { return nil }
        func recheck() -> CaptureIdentity? {
            guard let current = identity(), app.sameForeground(as: current) else {
                onForegroundInterruption()
                return nil
            }
            return current
        }
        guard let entries = items() else {
            if recheck() != nil, count() == revision { onFailure(.unreadable) }
            return nil
        }
        guard entries.count == 1, let item = entries.first,
              count() == revision, let acquired = recheck() else { return nil }
        var failure: Library.Admission?
        var marker: String?
        var clip = decode(item, bundleID: app.id, ignored: ignored,
                          report: { marker = $0 }, memory: memory,
                          onResource: { failure = .unreadable }, onFailure: { failure = $0 })
        guard let final = recheck(), count() == revision else { return nil }
        if let failure { onFailure(failure) }
        let time = now()
        // Admission and exclusions have already decided whether there is a clip.
        // A declared marker, even a conflicting one, never falls back to focus.
        if clip != nil {
            let unique = acquired.unique && final.unique
            if let marker {
                if unique, marker == app.id,
                   let source = app.eligibleApp(previous: previous, revision: revision, now: time, verify: verify) {
                    clip?.source = source.name
                    clip?.reportedAppV1 = source.rawValue
                }
            } else {
                let stable = unique && previous?.focus?.matches(app) == true
                let hint = stable ? app.eligibleApp(previous: previous, revision: revision, now: time, verify: verify) : nil
                onMissingMarker(hint?.name)
            }
        }
        clip?.date = time
        return clip
    }
    static func decode(_ item: NSPasteboardItem, name _: String, bundleID: String?, ignored: String,
                       memory: () -> Int = Capacity.available, onFailure: (Library.Admission) -> Void = { _ in }) -> Clip? {
        decode(item, bundleID: bundleID, ignored: ignored, report: { _ in }, memory: memory,
               onResource: { onFailure(.unreadable) }, onFailure: onFailure)
    }
    static func read(_ item: NSPasteboardItem, revision: Int, bundleID: String?, ignored: String,
                     memory: () -> Int) -> ClipboardCaptureResponse {
        var marker: String?
        var issue: ClipboardCaptureIssue?
        let clip = decode(item, bundleID: bundleID, ignored: ignored, report: { marker = $0 }, memory: memory,
                          onResource: { issue = .resource }, onFailure: {
                              issue = $0 == .full ? .full : .unreadable
                          })
        return ClipboardCaptureResponse(revision: revision, clip: clip, marker: marker, issue: issue)
    }
    private static func decode(_ item: NSPasteboardItem, bundleID: String?, ignored: String,
                               report: (String) -> Void, memory: () -> Int,
                               onResource: () -> Void,
                               onFailure: (Library.Admission) -> Void) -> Clip? {
        guard Library.allows(Set(item.types.map(\.rawValue)), source: bundleID, ignored: ignored),
              !item.types.contains(.fileURL), !item.types.contains(.init("com.apple.pasteboard.promised-file-url")) else { return nil }
        if item.types.contains(.init("org.nspasteboard.source")) {
            let reported = item.string(forType: .init("org.nspasteboard.source"))
            guard let reported else { return nil }
            guard ClipboardLimits.permits(reported.utf8.count, as: .marker) else { onResource(); return nil }
            guard permitted(reported, ignored: ignored) else { return nil }
            report(reported)
        }
        var clip = Clip(text: "", source: "Unknown")
        if let text = item.string(forType: .string) ?? item.string(forType: .URL), !text.isEmpty {
            guard ClipboardLimits.permits(text.utf8.count, as: .text) else { onResource(); return nil }
            clip.text = text
            guard Capacity.fits(clip.bytes, available: memory()) else { onFailure(.full); return nil }
            if clip.linkHost == nil, item.types.contains(.rtf) {
                guard let rich = item.data(forType: .rtf) else { onFailure(.unreadable); return nil }
                guard ClipboardLimits.permits(rich.count, as: .rich),
                      Capacity.sum(clip.bytes, rich.count) <= ClipboardLimits.payloadBytes else {
                    onResource()
                    return nil
                }
                clip.rich = rich
            }
        } else if let image = item.data(forType: .png) ?? item.data(forType: .tiff) {
            guard ClipboardLimits.permits(image.count, as: .image),
                  image.count <= ClipboardLimits.payloadBytes else { onResource(); return nil }
            guard Capacity.fits(image.count, available: memory()) else { onFailure(.full); return nil }
            guard ClipImage.thumbnail(image, size: 64) != nil else {
                onFailure(.unreadable)
                return nil
            }
            clip.image = image
        } else {
            if item.types.contains(where: { [.string, .URL, .png, .tiff].contains($0) }) { onFailure(.unreadable) }
            return nil
        }
        guard Capacity.fits(clip.bytes, available: memory()) else { onFailure(.full); return nil }
        return clip
    }
    static func output(_ clip: Clip, plain: Bool) -> NSPasteboardItem? {
        // Verify only the selected clip, while the item is still unattached.
        guard clip.bytes > 0, Capacity.fits(clip.bytes) else { return nil }
        let item = NSPasteboardItem()
        if let image = clip.image {
            guard ClipImage.thumbnail(image, size: 64) != nil else { return nil }
            let type: NSPasteboard.PasteboardType = image.first == 0x89 ? .png : .tiff
            guard item.setData(image, forType: type), item.data(forType: type) == image else { return nil }
        } else {
            guard !clip.text.isEmpty, item.setString(clip.text, forType: .string),
                  item.string(forType: .string)?.utf8.elementsEqual(clip.text.utf8) == true else { return nil }
            if !plain, let rich = clip.rich {
                guard !rich.isEmpty, item.setData(rich, forType: .rtf),
                      item.data(forType: .rtf) == rich else { return nil }
            }
        }
        return item
    }
    static func prepare(_ clip: Clip, plain: Bool, completion: @escaping (NSPasteboardItem?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let item = autoreleasepool { output(clip, plain: plain) }
            // Hand off the completed item once. Only the main queue publishes it.
            DispatchQueue.main.async { completion(item) }
        }
    }
    static func validStartingRevision(_ count: Int) -> Bool {
        count >= 0 && count < Int.max
    }

    static func write(_ item: NSPasteboardItem, to board: CopyDestination,
                      startingAt initial: Int, proceed: () -> Bool = { true }) -> Result<CopyReceipt, CopyFailure> {
        guard validStartingRevision(initial), board.changeCount == initial, proceed() else {
            return .failure(.changed)
        }

        // AppKit clears here. The checks narrow races but cannot make these
        // calls atomic. Never retry, clear again, or adopt another owner's count.
        let prepared = board.prepareForNewContents(with: .currentHostOnly)
        guard prepared == initial + 1, board.changeCount == prepared, proceed() else {
            return .failure(.interrupted)
        }
        let written = board.writeObjects([item])
        guard board.changeCount == prepared else { return .failure(.interrupted) }
        guard written else { return .failure(.writeFailed) }
        let receipt = CopyReceipt(revision: prepared, board: board, item: item)
        guard receipt.isCurrent else { return .failure(.interrupted) }
        return .success(receipt)
    }
}
