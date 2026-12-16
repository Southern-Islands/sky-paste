import AppKit
import ImageIO
import Carbon.HIToolbox

final class Shortcut {
    static let keys = ["V": kVK_ANSI_V, "C": kVK_ANSI_C, "B": kVK_ANSI_B, "Space": kVK_Space, "P": kVK_ANSI_P]
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var action: () -> Void = {}

    init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, pointer in
            guard let pointer else { return OSStatus(eventNotHandledErr) }
            Unmanaged<Shortcut>.fromOpaque(pointer).takeUnretainedValue().action()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
    func register(_ key: String) -> Bool {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        guard let code = Self.keys[key] else { return key == "Off" }
        return handler != nil && RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey),
            EventHotKeyID(signature: 0x4f434c50, id: 1), GetApplicationEventTarget(), 0, &hotKey) == noErr
    }
}

enum Clipboard {
    static func read(ignored: String, revision: Int) -> Clip? {
        let board = NSPasteboard.general
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              Library.allows([], source: app.bundleIdentifier, ignored: ignored),
              let items = board.pasteboardItems, items.count == 1, let item = items.first,
              let clip = decode(item, name: app.localizedName ?? "Unknown", bundleID: app.bundleIdentifier, ignored: ignored),
              board.changeCount == revision, NSWorkspace.shared.frontmostApplication == app else { return nil }
        return clip
    }
    static func decode(_ item: NSPasteboardItem, name: String, bundleID: String?, ignored: String) -> Clip? {
        guard Library.allows(Set(item.types.map(\.rawValue)), source: bundleID, ignored: ignored),
              !item.types.contains(.fileURL) else { return nil }
        if item.types.contains(.init("org.nspasteboard.source")) {
            let reported = item.string(forType: .init("org.nspasteboard.source"))
            guard Library.allows([], source: reported, ignored: ignored) else { return nil }
        }
        var clip = Clip(text: "", source: name)
        if let text = item.string(forType: .string), !text.isEmpty {
            clip.text = text
            clip.rich = item.data(forType: .rtf)
        } else if let image = item.data(forType: .png) ?? item.data(forType: .tiff),
                  ClipImage.preview(image, size: 64) != nil {
            clip.image = image
        } else { return nil }
        guard clip.bytes <= Library.maxBytes else { return nil }
        return clip
    }
    static func write(_ clip: Clip, plain: Bool) -> Bool {
        let item = NSPasteboardItem()
        if let image = clip.image {
            let type: NSPasteboard.PasteboardType = image.first == 0x89 ? .png : .tiff
            guard item.setData(image, forType: type) else { return false }
        } else {
            guard item.setString(clip.text, forType: .string) else { return false }
            if !plain, let rich = clip.rich { item.setData(rich, forType: .rtf) }
        }
        let board = NSPasteboard.general
        board.prepareForNewContents(with: .currentHostOnly)
        return board.writeObjects([item])
    }
}
