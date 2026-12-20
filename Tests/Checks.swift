import AppKit
import Carbon.HIToolbox
import ServiceManagement

@main enum Checks {
    static func main() {
        var count = 0
        func check(_ ok: Bool, _ label: String) {
            guard ok else { fatalError("Failed: " + label) }
            count += 1
        }
        // Only the probe depends on assert evaluation. All correctness checks
        // use fatalError so a Release build must still pass them.
        #if DEBUG
        let mode = "debug"
        #else
        let mode = "release"
        #endif
        var assertionsEnabled = false
        assert({ assertionsEnabled = true; return true }())
        check(CommandLine.arguments.dropFirst().first == mode, "Build configuration")
        check(assertionsEnabled == (mode == "debug"), "Assertion configuration")

        var access = BackgroundOptions()
        check(access.runInBackground && access.showMenuIcon && !access.shortcutAvailable, "Safe first launch")
        access.setMenuIcon(false)
        check(access.showMenuIcon, "Keep menu before registration")
        for background in [false, true] {
            for enabled in [false, true] {
                for registered in [false, true] {
                    for requested in [true, false] {
                        access.runInBackground = background
                        access.applyShortcut(enabled: enabled, registered: registered, wantsMenuIcon: requested)
                        check(access.showMenuIcon == (requested || !enabled || !registered)
                              && access.runInBackground == background, "Shortcut and menu visibility")
                    }
                }
            }
        }
        access.applyShortcut(enabled: true, registered: true, wantsMenuIcon: false)
        check(!access.showMenuIcon, "Allow shortcut-only background operation")
        access.applyShortcut(enabled: true, registered: false, wantsMenuIcon: false)
        check(access.showMenuIcon && !access.shortcutAvailable, "Recover after shortcut conflict")
        access.applyShortcut(enabled: true, registered: true, wantsMenuIcon: false)
        access.applyShortcut(enabled: false, registered: true, wantsMenuIcon: false)
        check(access.showMenuIcon && !access.shortcutAvailable, "Recover after shortcut disabled")
        let now = Date(timeIntervalSince1970: 10_000_000)
        for hours in [1, 24, 168, 720] {
            var store = Library()
            let boundary = now.addingTimeInterval(-3600 * Double(hours))
            let fresh = Clip(text: "Alpha", source: "Test", date: boundary.addingTimeInterval(1))
            let old = Clip(text: "Beta", source: "Test", date: boundary, board: "Pinned")
            store.add(old)
            store.add(fresh)
            store.add(Clip(text: "Gamma", source: "Test", date: boundary.addingTimeInterval(-500)))
            store.toggleStack(old.id)
            store.toggleStack(fresh.id)
            check(store.queued.map(\.id) == [old.id, fresh.id], "Stack order")
            store.prune(hours: hours, now: now)
            check(store.clips.map(\.id) == [fresh.id], "Expire each clip, including pins")
            check(store.stack == [fresh.id], "Remove expired stack references")
            store.prune(hours: hours, now: now.addingTimeInterval(1))
            check(store.clips.isEmpty && store.stack.isEmpty, "Boundary")
        }
        let ignored = "com.example.One, com.example.Two\ncom.example.Three"
        for marker in Library.markers {
            check(!Library.allows(["public.utf8-plain-text", marker], source: "test", ignored: ""), "Privacy marker")
        }
        for source in [nil, "", "com.example.one", "com.example.Two", "com.example.Three"] {
            check(!Library.allows([], source: source, ignored: ignored), "Ignored source")
        }
        check(Library.allows(["public.png"], source: "com.example.OneMore", ignored: ignored), "Exact ID")
        var store = Library()
        let clip = Clip(text: "https://example.com/abc", source: "Browser", date: now, title: "Sample", board: "Pinned")
        check(clip.kind == "Link" && clip.matches("bRow") && clip.matches("sample") && clip.matches("ABC"), "Search")
        store.add(clip)
        store.toggleStack(clip.id)
        store.add(Clip(text: clip.text, source: "Test", date: now.addingTimeInterval(10)))
        check(store.clips.count == 1 && store.clips[0].pinned && store.clips[0].id == clip.id && store.clips[0].date > now, "Dedup")
        for i in 0...105 { store.add(Clip(text: String(i), source: "Test")) }
        check(store.clips.count == 107 && store.clips.last?.id == clip.id, "No count eviction")
        let full = store
        check(store.add(Clip(text: "extra", source: "Test"), available: 0) == .full && store == full, "Pressure never evicts")
        check(store.add(Clip(text: clip.text, source: "Test")) == .refreshed && store.clips.first?.id == clip.id, "Refresh")
        check(store.add(Clip(text: "", source: "Test")) == .empty, "Empty is explicit")
        let original = Clip(text: "Bold", rich: Data("mock".utf8), source: "Test")
        var edits = Library()
        edits.add(original)
        check(edits.update(original.id, title: " Heading ", text: "Bold", board: "Work"), "Rename and pin")
        check(edits.clips[0].rich != nil && edits.clips[0].matches("WORK") && edits.clips[0].title == "Heading", "Preserve rich text on rename")
        check(!edits.update(original.id, title: "", text: "", board: nil), "Reject empty edits")
        check(edits.update(original.id, title: "", text: "New", board: nil) && edits.clips.first?.rich == nil, "Plain edited copy")
        edits.toggleStack(original.id)
        edits.delete(original.id)
        check(edits.stack.isEmpty && edits.clips.isEmpty, "Delete from stack and history")
        let large = Clip(text: String(repeating: "a", count: 5 << 20), source: "Test")
        check(edits.add(large) == .added, "Above previous single limit")
        check(!edits.update(large.id, title:"", text:"b", board:nil, available: 0) && edits.clips == [large], "Preserve edit on pressure")
        for (representation, limit) in [(ClipboardRepresentation.marker, ClipboardLimits.markerBytes),
                                        (.text, ClipboardLimits.textBytes), (.rich, ClipboardLimits.richBytes),
                                        (.image, ClipboardLimits.imageBytes)] {
            check(ClipboardLimits.permits(limit, as: representation) &&
                  !ClipboardLimits.permits(limit + 1, as: representation), "Absolute capture limit")
        }
        let bounded = ClipboardCaptureResponse(revision: 7, clip: Clip(text: "Safe", source: "Unknown"),
                                               marker: "com.example.safe", issue: nil)
        check(bounded.valid(for: 7) && !bounded.valid(for: 8), "Bounded helper protocol")
        let invalidProtocol = ClipboardCaptureResponse(revision: 7,
            clip: Clip(text: "Safe", source: "Claimed"), marker: nil, issue: nil)
        check(!invalidProtocol.valid(for: 7), "Reject helper attribution")
        let oversizedMarker = NSPasteboardItem()
        oversizedMarker.setString("Safe", forType: .string)
        oversizedMarker.setString(String(repeating: "a", count: ClipboardLimits.markerBytes + 1),
                                  forType: .init("org.nspasteboard.source"))
        var markerFailure: Library.Admission?
        let refusedMarker = Clipboard.decode(oversizedMarker, name: "fixture", bundleID: "example", ignored: "",
                                             onFailure: { markerFailure = $0 })
        check(refusedMarker == nil && markerFailure == .unreadable, "Bound source marker")
        var alert = false
        let oversized = NSPasteboardItem()
        oversized.setData(Data([0x89, 0x50]), forType: .png)
        _ = Clipboard.decode(oversized, name: "fixture", bundleID: "example", ignored: "", onFailure: { _ in alert = true })
        check(alert, "Malformed image reaches notice handler")
        alert = false
        oversized.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        _ = Clipboard.decode(oversized, name: "fixture", bundleID: "example", ignored: "", onFailure: { _ in alert = true })
        check(!alert, "Privacy filtering precedes notices")
        for rect in [CGRect(x: 0, y: 66, width: 5120, height: 1350),
                     CGRect(x: -1440, y: -200, width: 1440, height: 900),
                     CGRect(x: 80, y: 0, width: 1200, height: 760)] {
            let frame = Placement.shelf(in: rect)
            // Matching outside insets: left, right and bottom.
            check(frame.minY == rect.minY + 8 && frame.minX == rect.minX + 8 && frame.maxX == rect.maxX - 8, "Edge insets")
            check(Placement.hidden(frame).maxY == rect.minY, "Slide origin")
            for (left,right,bottom) in [(0,0,80),(72,0,0),(0,72,0),(0,0,0)] {
                let visible = CGRect(x:rect.minX+CGFloat(left),y:rect.minY+CGFloat(bottom),
                                     width:rect.width-CGFloat(left+right),height:rect.height-CGFloat(bottom+25))
                let layout = Placement.layout(on:rect,visible:visible)
                check(layout.leftInset == CGFloat(left) && layout.rightInset == CGFloat(right) &&
                      frame.minY == visible.minY-CGFloat(bottom)+8 && layout.shelfHeight == frame.height,
                      "Full screen edge with safe controls")
                // Settings grows upward, stays under the menu bar and on this display.
                let tall = Placement.shelf(in: rect, height: Placement.settingsHeight(screen: rect, visible: visible))
                check(tall.minY == frame.minY && tall.height >= frame.height &&
                      (tall.maxY <= visible.maxY - 8 || tall.height == frame.height), "Settings height capped")
                check(tall.maxY <= rect.maxY - 8 && Placement.hidden(tall).maxY == rect.minY, "Settings frame on display")
            }
            check(Placement.canSlide(frame,screens:[rect,rect.offsetBy(dx:rect.width,dy:0)]), "Side display")
            check(!Placement.canSlide(frame,screens:[rect,rect.offsetBy(dx:0,dy:-rect.height)]), "Lower display")
        }
        // In-process items only. No named or general pasteboard is used.
        let item = NSPasteboardItem()
        item.setString("Fictional text", forType: .string)
        item.setData(Data("mock".utf8), forType: .rtf)
        func decoded(_ value: NSPasteboardItem) -> Clip? {
            Clipboard.decode(value, name: "Synthetic", bundleID: "com.example.fixture", ignored: ignored)
        }
        check(decoded(item)?.kind == "Rich Text", "RTF with a plain fallback")
        item.setString("com.example.Two", forType: .init("org.nspasteboard.source"))
        check(decoded(item) == nil, "Reported source ignored")
        for marker in Library.markers {
            // AppKit can only construct UTI-based items. Legacy names are tested above.
            if marker.contains(" ") { continue }
            let marked = NSPasteboardItem()
            marked.setString("synthetic", forType: .string)
            marked.setData(Data(), forType: .init(marker))
            check(decoded(marked) == nil, "Marked item skipped")
        }
        let file = NSPasteboardItem()
        file.setString("Test", forType: .string)
        file.setString("file:///nonexistent/movie.mov", forType: .fileURL)
        check(decoded(file) == nil, "Skip file references")
        let promise = NSPasteboardItem()
        promise.setString("fallback", forType: .string)
        promise.setString("file:///missing/movie.mp4", forType: .init("com.apple.pasteboard.promised-file-url"))
        check(decoded(promise) == nil, "Skip file promises before fallback")
        let movie = NSPasteboardItem()
        check(movie.setData(Data("fixture".utf8), forType: .init("com.apple.quicktime-movie")), "Movie fixture")
        check(decoded(movie) == nil, "Unsupported movie data is skipped")
        for type in [NSPasteboard.PasteboardType.string, .URL] {
            let reference = NSPasteboardItem()
            let path = "file:///fictional/movie.mov"
            reference.setString(path, forType: type)
            let result = decoded(reference)
            check(result?.kind == "Text" && result?.text == path, "Movie references stay literal text")
        }
        let literal = NSPasteboardItem()
        literal.setString("/fictional/movie.mp4", forType: .string)
        check(decoded(literal)?.kind == "Text", "A path is not a media clip")
        var failure: Library.Admission?
        let refused = Clipboard.decode(literal, name:"Test", bundleID:"fixture", ignored:"", memory:{ 0 }) { failure = $0 }
        check(refused == nil && failure == .full, "Signal pressure during capture")
        let image = NSPasteboardItem()
        image.setData(Data("not an image".utf8), forType: .png)
        check(decoded(image) == nil, "Reject invalid image")
        func bitmap(_ width: Int, _ height: Int) -> NSBitmapImageRep {
            let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32)!
            pixels.bitmapData!.initialize(repeating: 100, count: pixels.bytesPerRow * height)
            return pixels
        }
        let pixels = bitmap(599, 343)
        pixels.size = NSSize(width: 299.5, height: 171.5)
        for format in [NSBitmapImageRep.FileType.png, .tiff] {
            let value = NSPasteboardItem()
            let type: NSPasteboard.PasteboardType = format == .png ? .png : .tiff
            let data = pixels.representation(using: format, properties: [:])!
            value.setData(data, forType: type)
            guard let clip = decoded(value), let bytes = clip.image, let preview = ClipImage(bytes, size: 64) else {
                fatalError("Missing image preview")
            }
            check(clip.kind == "Image" && preview.bitmap.width == 64, "Bounded image preview")
            check(preview.dimensions == "599 × 343", "Card shows source pixels, independent of thumbnail and points")
            check(Clipboard.output(clip, plain: false)?.data(forType: type) == data, "Reuse original image bytes")
            check(ClipImage(data.prefix(16), size: 760) == nil, "No dimensions for a truncated header")
            check(ClipImage.thumbnail(data, size:.max) == nil && ClipImage.thumbnail(data, size:-1) == nil, "Bound thumbnail")
        }
        check(ClipImage(Data(), size: 760) == nil, "No dimensions for empty data")
        let jpeg = pixels.representation(using: .jpeg, properties: [:])!
        check(ClipImage(jpeg, size: 760) == nil, "Unsupported image types stay excluded")
        let tooWide = bitmap(16_385, 1).representation(using: .png, properties: [:])!
        check(ClipImage(tooWide, size: 760) == nil, "No dimensions beyond the image limit")
        let richCopy = Clipboard.output(original, plain: false)!
        let plainCopy = Clipboard.output(original, plain: true)!
        check(richCopy.data(forType: .rtf) == original.rich && richCopy.string(forType: .string) == original.text, "Rich copy")
        check(plainCopy.data(forType: .rtf) == nil && plainCopy.string(forType: .string) == original.text, "Plain copy")
        for path in ["session?code=", "jump/", "confirm#", "movie.mp4?token="] {
            let link = NSPasteboardItem()
            let opaque = "https://local-test.invalid/" + path + UUID().uuidString
            link.setString(opaque, forType: .URL)
            link.setData(Data("unused".utf8), forType: .rtf)
            let clip = decoded(link)!
            check(clip.kind == "Link" && clip.rich == nil && clip.matches("local-test"), "Text-only link")
            let output = Clipboard.output(clip, plain: false)!
            check(output.types == [.string] && output.string(forType: .string) == opaque, "Verbatim reuse")
        }
        checkCapturePreference(check)
        checkPolish(check)
        print("Passed \(count) synthetic checks")
    }

    // In-memory only. Never opens a preferences domain.
    final class MemoryPreferences: PreferenceStore {
        var values = [String: Any]()
        func bool(forKey defaultName: String) -> Bool { values[defaultName] as? Bool ?? false }
        func string(forKey defaultName: String) -> String? { values[defaultName] as? String }
        func set(_ value: Any?, forKey defaultName: String) { values[defaultName] = value }
        func removeObject(forKey defaultName: String) { values[defaultName] = nil }
    }

    final class FakeRegistrar: HotKeyRegistrar {
        var pressed: () -> Void = {}
        var taken = Set<Int>()
        var live = [UInt32: HotKey]()
        var log = [String]()
        func register(_ key: HotKey, id: UInt32) -> Bool {
            // A combo already registered by anyone, including ourselves, fails.
            guard !taken.contains(key.keyCode), !live.values.contains(key) else { log.append("fail \(key.label)"); return false }
            live[id] = key
            log.append("register \(key.label)")
            return true
        }
        var blockedReleases = [HotKey]()
        func unregister(id: UInt32) -> Bool {
            guard let key = live[id], !blockedReleases.contains(key) else { return false }
            live.removeValue(forKey: id)
            log.append("release \(key.label)")
            return true
        }
    }

    final class FakeLogin: LoginService {
        var status: SMAppService.Status = .notRegistered
        var failure: Error?
        var next: SMAppService.Status = .enabled
        var calls = 0
        func register() throws { calls += 1; if let failure { throw failure }; status = next }
        func unregister() throws { calls += 1; if let failure { throw failure }; status = .notRegistered }
    }

    static func checkPolish(_ check: (Bool, String) -> Void) {
        // Retention stops, persistence values and expiry.
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        check(Retention.stops == [1, 24, 168, 720, 8760, Int.max], "Retention stops keep 1 hour and add a year and no limit")
        let ancient = Clip(text: "Synthetic ancient", source: "Fixture", date: now.addingTimeInterval(-3 * 365 * 86400), board: "Fixture")
        let lastYear = Clip(text: "Synthetic last year", source: "Fixture", date: now.addingTimeInterval(-200 * 86400))
        let fresh = Clip(text: "Synthetic fresh", source: "Fixture", date: now.addingTimeInterval(-60))
        var library = Library(clips: [fresh, lastYear, ancient], stack: [ancient.id, fresh.id])
        check(library.expiringCount(hours: Retention.unlimited, now: now) == 0, "No age limit expires nothing")
        check(!Retention.expired(.distantPast, hours: Retention.unlimited, now: .distantFuture), "Unlimited never expires")
        check(library.expiringCount(hours: Retention.year, now: now) == 1, "One year keeps 200 days")
        let boundary = Clip(text: "Synthetic boundary", source: "Fixture", date: now.addingTimeInterval(-8760 * 3600))
        check(Retention.expired(boundary.date, hours: Retention.year, now: now) &&
              !Retention.expired(boundary.date, hours: Retention.year, now: now.addingTimeInterval(-1)), "Year boundary")
        var kept = library
        kept.prune(hours: Retention.unlimited, now: now)
        check(kept == library, "Prune with no limit changes nothing")
        library.prune(hours: Retention.year, now: now)
        check(library.clips.map(\.id) == [fresh.id, lastYear.id] && library.stack == [fresh.id], "Year prune drops Stack entry")
        for (hours, index) in zip(Retention.stops, 0...) { check(Retention.index(of: hours) == index, "Stop index") }
        check(Retention.index(of: 2) == 1 && Retention.index(of: 9000) == 5, "Unknown values round up, never shorter")
        let all = Library(clips: [fresh, lastYear, ancient])
        check(Retention.change(from: 720, toIndex: 3, library: all, now: now) == .none, "Same stop")
        check(Retention.change(from: 720, toIndex: 5, library: all, now: now) == .confirm(Retention.unlimited, expiring: 0), "No limit requires downgrade warning")
        check(Retention.change(from: Retention.unlimited, toIndex: 4, library: all, now: now) == .confirm(8760, expiring: 1), "Shorter confirms")
        check(Retention.change(from: 720, toIndex: 0, library: Library(clips: [fresh]), now: now) == .apply(1), "Shorter without loss")
        check(Retention.change(from: 720, toIndex: 99, library: all, now: now) == .confirm(Retention.unlimited, expiring: 0), "Clamped index")
        for hours in [Retention.year, Retention.unlimited] {
            let index = Retention.index(of: hours)
            check(Retention.change(from: 24, toIndex: index, library: Library(), now: now) == .confirm(hours, expiring: 0),
                  "Warn even for empty history")
            check(Retention.change(from: hours, toIndex: index, library: all, now: now) == .none, "No repeat on load")
            check(Retention.change(from: 720, toIndex: index, library: Library(), now: now) == .confirm(hours, expiring: 0),
                  "Warn when leaving the longest legacy duration")
            for expiring in [0, 1, 2] {
                let warning = Retention.confirmation(hours, expiring: expiring)
                check(warning.contains("Normal and paused trial builds share history") &&
                      warning.contains("limited to 30 days can’t open history saved with this choice") &&
                      warning.contains("Cancel if you need to use one"), "Explain older-reader rejection")
                check(warning.contains("Shortening later can expire clips and doesn’t guarantee compatibility") &&
                      warning.contains("Older builds may discard custom board colors when saving"), "Explain downgrade risks")
                check(warning.contains("compatible pre-upgrade backup and matching key") &&
                      warning.contains("Restoring it omits newer changes"), "Explain backup requirements and loss")
                if expiring == 0 {
                    check(!warning.contains("removes"), "No immediate deletion")
                } else {
                    let clips = expiring == 1 ? "1 older clip" : "2 older clips"
                    check(warning.contains("immediately removes \(clips) and any associated Stack entries") &&
                          warning.contains("Pins also expire. This can’t be undone."), "Explain immediate expiry")
                }
            }
        }
        check(Retention.change(from: 24, toIndex: 3, library: Library(), now: now) == .apply(720), "Legacy extension")
        check(Retention.label(Retention.unlimited) == "No age limit" && Retention.label(1) == "1 hour", "Labels")

        // Ages: Just now, minutes, hours, then dates.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let locale = Locale(identifier: "en_US_POSIX")
        func age(_ seconds: TimeInterval) -> String {
            // Mid-year, so a 20-day-old date stays in the same year.
            let middle = Date(timeIntervalSince1970: 1_781_000_000)
            return AgeLabel.text(for: middle.addingTimeInterval(-seconds), now: middle, calendar: calendar, locale: locale)
        }
        check(age(0) == "Just now" && age(59) == "Just now" && age(-30) == "Just now", "Just now")
        check(age(60) == "1 min" && age(3599) == "59 min" && age(3600) == "1 hr" && age(23 * 3600) == "23 hr", "Minute and hour ages")
        check(age(86400 + 60) == "Yesterday" || age(86400 + 60).count <= 3, "Yesterday")
        check(age(3 * 86400).count <= 4, "Weekday for recent days: \(age(3 * 86400))")
        check(age(20 * 86400).contains(" ") && !age(20 * 86400).contains(","), "Month and day this year: \(age(20 * 86400))")
        check(age(400 * 86400).contains(","), "Year for older dates: \(age(400 * 86400))")

        // Excluded apps keep the stored string form.
        var ignored = "com.apple.Passwords, com.1password.1password  com.example.missing"
        check(ExcludedApps.ids(ignored) == ["com.apple.Passwords", "com.1password.1password", "com.example.missing"], "Parse")
        check(ExcludedApps.adding("COM.APPLE.PASSWORDS", to: ignored) == ignored, "No duplicate")
        check(ExcludedApps.adding("not an id", to: ignored) == ignored, "Invalid ID ignored")
        ignored = ExcludedApps.adding("com.example.notes", to: ignored)
        check(ExcludedApps.ids(ignored).last == "com.example.notes", "Added")
        ignored = ExcludedApps.removing("com.1password.1password", from: ignored)
        check(ExcludedApps.ids(ignored) == ["com.apple.Passwords", "com.example.missing", "com.example.notes"], "Removed, unresolved kept")
        check(!Library.allows(["public.utf8-plain-text"], source: "com.example.missing", ignored: ignored) &&
              Library.allows(["public.utf8-plain-text"], source: "com.1password.1password", ignored: ignored), "Capture reads the same list")

        let sender = "org.fixture.unknown_sender"
        check(ExcludedApps.validID(sender) && !SourceApp.validID(sender), "Exclusion does not imply attribution")
        check(ExcludedApps.validID("X") && ExcludedApps.validID(String(repeating: "a", count: 255)), "ID bounds")
        for invalid in ["", "._-", "id,other", "a b", "a\nb", "a/b", "a\u{0}b", "café", String(repeating: "a", count: 256)] {
            check(!ExcludedApps.validID(invalid) && ExcludedApps.adding(invalid, to: ignored) == ignored, "Invalid token")
        }
        let blocked = ExcludedApps.adding(sender, to: ignored)
        check(!Library.allows([], source: sender.uppercased(), ignored: blocked), "Exclude foreground token")
        let report = NSPasteboardItem()
        report.setString("Fictional text", forType: .string)
        report.setString("other, " + sender.uppercased(), forType: .init("org.nspasteboard.source"))
        check(Clipboard.decode(report, name: "Fixture", bundleID: "org.fixture.app", ignored: ignored) != nil &&
              Clipboard.decode(report, name: "Fixture", bundleID: "org.fixture.app", ignored: blocked) == nil,
              "Exclude declared token")

        // Shortcut recording rules and storage.
        func recorded(_ code: Int, _ flags: NSEvent.ModifierFlags, _ text: String?) -> Result<HotKey, HotKey.Problem> {
            HotKey.record(keyCode: code, flags: flags, characters: text)
        }
        check(recorded(kVK_ANSI_C, .command, "c") == .failure(.needsModifier), "Command alone rejected")
        check(recorded(kVK_ANSI_V, [], "v") == .failure(.needsModifier), "No modifier rejected")
        check(recorded(kVK_ANSI_V, .shift, "V") == .failure(.needsModifier), "Shift alone rejected")
        check(recorded(kVK_Shift, [.control, .option], nil) == .failure(.unsupportedKey), "Modifier key rejected")
        check(recorded(kVK_Escape, [.control], nil) == .failure(.unsupportedKey), "Escape rejected")
        guard case .success(let shiftCommand) = recorded(kVK_ANSI_X, [.shift, .command], "x"),
              case .success(let space) = recorded(kVK_Space, [.control, .option], " "),
              case .success(let f5) = recorded(kVK_F5, [.option, .command], nil) else { fatalError("Valid shortcuts rejected") }
        check(shiftCommand.label == "⇧⌘X" && space.label == "⌃⌥Space" && f5.label == "⌥⌘F5", "Labels")
        check(recorded(kVK_ANSI_V, .option, "v") == .failure(.needsModifier) &&
              recorded(kVK_ANSI_A, .control, "a") == .failure(.needsModifier), "One modifier with a typing key rejected")
        check(HotKey.presets.allSatisfy { HotKey(stored: $0.stored) == $0 }, "Presets are valid")
        check(HotKey(stored: shiftCommand.stored) == shiftCommand && HotKey(stored: shiftCommand.stored)?.key == "X", "Round trip")
        check(HotKey(stored: "9:1048576:V") == nil && HotKey(stored: "garbage") == nil && HotKey(stored: "999:786432:X") == nil,
              "Unsafe or malformed stored values rejected")
        let prefs = MemoryPreferences()
        check(HotKey.saved(in: prefs) == .standard, "Default ⌃⌥V")
        prefs.values["shortcut"] = "Space"
        check(HotKey.saved(in: prefs) == space, "Legacy letter migrates")
        prefs.values["shortcut"] = "Off"
        check(HotKey.saved(in: prefs) == nil, "Legacy Off")
        prefs.values[HotKey.preferenceKey] = shiftCommand.stored
        check(HotKey.saved(in: prefs) == shiftCommand && prefs.values["shortcut"] as? String == "Off", "New key wins, legacy untouched")

        // Replace before release: a failure keeps the previous working shortcut.
        let fake = FakeRegistrar()
        let shortcut = Shortcut(registrar: fake)
        var pressed = 0
        shortcut.action = { pressed += 1 }
        fake.pressed()
        check(pressed == 1, "Press reaches the action")
        check(shortcut.apply(.standard) == .active(.standard) && shortcut.active == .standard, "Initial registration")
        fake.taken = [kVK_ANSI_X]
        let failed = shortcut.apply(shiftCommand)
        check(failed == .failed(kept: .standard) && shortcut.active == .standard && fake.live.values.contains(.standard),
              "Failure keeps the working shortcut registered")
        let choice = ShortcutChoice.after(failed, requested: shiftCommand, saved: .standard)
        check(choice.saved == .standard && choice.store == nil && choice.problem?.contains("⌃⌥V still opens") == true,
              "Failure is reported and nothing is saved")
        fake.taken = []
        let originalKeys = fake.live
        fake.blockedReleases = [.standard]
        for request: HotKey? in [nil, shiftCommand] {
            let outcome = shortcut.apply(request)
            let rejected = ShortcutChoice.after(outcome, requested: request, saved: .standard)
            check(outcome == .releaseFailed(.standard, extra: nil) && shortcut.active == .standard &&
                  fake.live == originalKeys, "Failed release preserves the original ID and rolls back any replacement")
            check(rejected.saved == .standard && rejected.store == nil && rejected.problem?.contains("release") == true,
                  "Failed release reports the error without saving Off or the replacement")
        }
        fake.blockedReleases.append(shiftCommand)
        let both = shortcut.apply(shiftCommand)
        let releaseWarning = ShortcutChoice.after(both, requested: shiftCommand, saved: .standard)
        check(both == .releaseFailed(.standard, extra: shiftCommand) && releaseWarning.store == nil &&
              releaseWarning.problem?.contains(shiftCommand.label) == true, "Failed rollback identifies the second key")
        let retained = fake.live
        check(retained.count == 2 && shortcut.apply(space) == both && fake.live == retained &&
              shortcut.pendingRelease == shiftCommand, "Retry cannot overwrite either live reference")
        fake.blockedReleases = []
        check(shortcut.apply(nil) == .active(nil) && fake.live.isEmpty && shortcut.pendingRelease == nil,
              "Off retries both releases")
        check(shortcut.apply(.standard) == .active(.standard), "Restore original shortcut")
        check(shortcut.apply(shiftCommand) == .active(shiftCommand) && Array(fake.live.values) == [shiftCommand], "Exactly one active")
        check(fake.log.suffix(2) == ["register ⇧⌘X", "release ⌃⌥V"], "New registered before old released: \(fake.log)")
        check(ShortcutChoice.after(.active(shiftCommand), requested: shiftCommand, saved: .standard).store == shiftCommand.stored, "Success saved")
        check(shortcut.apply(nil) == .active(nil) && fake.live.isEmpty, "Off releases")
        check(ShortcutChoice.after(.active(nil), requested: nil, saved: shiftCommand).store == "Off", "Off saved")
        fake.taken = [kVK_Space]
        let launch = Shortcut(registrar: fake)
        check(launch.apply(space) == .failed(kept: nil) && launch.active == nil, "Launch failure leaves none active")
        check(ShortcutChoice.after(.failed(kept: nil), requested: space, saved: space).saved == space, "Launch keeps saved choice")

        // Open at Login uses only the injected service here.
        let login = FakeLogin()
        check(!LoginItemState.read(login).isOn, "Off by default")
        var state = LoginItemState.change(true, service: login)
        check(state.isOn && state.problem == nil && login.calls == 1, "Turned on")
        login.next = .requiresApproval
        login.status = .notRegistered
        state = LoginItemState.change(true, service: login)
        check(state.isOn && state.note?.contains("approval") == true, "Approval reported honestly")
        login.status = .enabled
        let calls = login.calls
        var reads = 0
        func service() -> LoginService { reads += 1; return login }
        check(state.onReturn(settingsVisible: false, service: service()) == nil && reads == 0,
              "Hidden Settings skips the login service")
        let approved = state.onReturn(settingsVisible: true, service: service())
        check(approved?.status == .enabled && approved?.note == nil && reads == 1 && login.calls == calls,
              "Returning after external approval clears the waiting note without registering")
        login.failure = POSIXError(.EPERM)
        state = LoginItemState.change(false, service: login)
        check(state.isOn && state.problem?.contains("still on") == true, "Failure keeps the real status")
        check(state.onReturn(settingsVisible: true, service: login) == nil, "Unchanged status preserves the error")
        login.status = .notRegistered
        check(state.onReturn(settingsVisible: true, service: login)?.isOn == false, "External disable updates the toggle")
        login.status = .notFound
        check(LoginItemState.read(login).note?.contains("Applications") == true, "Not found explained")

        // Overflow fade edges.
        check(EdgeOverflow(offset: 0, visible: 500, content: 400) == EdgeOverflow(), "No overflow")
        check(EdgeOverflow(offset: 0, visible: 500, content: 900) == EdgeOverflow(trailing: true), "Trailing only at start")
        check(EdgeOverflow(offset: 200, visible: 500, content: 900) == EdgeOverflow(leading: true, trailing: true), "Both mid")
        check(EdgeOverflow(offset: 400, visible: 500, content: 900) == EdgeOverflow(leading: true), "Leading only at end")
        for scale: CGFloat in [1, 1.5] {
            for (w, h) in [(1024.0, 680.0), (1440.0, 900.0), (5120.0, 1440.0)] {
                let layout = Placement(width: w, height: h, scale: scale)
                check(abs(layout.cardWidth / layout.cardHeight - 1) < 0.1 && layout.cardWidth <= w - 48, "Roughly square cards")
            }
        }
    }

    static func checkCapturePreference(_ check: (Bool, String) -> Void) {
        let shared = MemoryPreferences()
        let normal = CapturePreference(store: shared, trial: false)
        let trial = CapturePreference(store: shared, trial: true)
        check(normal.startsPaused && trial.startsPaused, "Capture starts paused without a choice")
        normal.userChose(capture: true)
        check(!normal.startsPaused && normal.choice && trial.startsPaused, "Saved choice resumes normal build only")
        // A safety stop keeps the user's choice but holds capture across relaunch.
        normal.safetyPause(.storage)
        check(normal.choice && normal.hold == .storage && normal.startsPaused, "Safety pause holds without rewriting choice")
        // The trial can neither change the choice nor release a hold.
        trial.userChose(capture: false)
        trial.userChose(capture: true)
        check(normal.choice && normal.hold == .storage && normal.startsPaused, "Trial leaves choice and hold alone")
        // Pausing is a choice and does not acknowledge the hold.
        normal.userChose(capture: false)
        check(!normal.choice && normal.hold == .storage, "Pause keeps hold")
        normal.userChose(capture: true)
        check(normal.choice && normal.hold == nil && !normal.startsPaused, "Explicit start releases hold")
        trial.safetyPause(.capacity)
        check(normal.choice && normal.hold == .capacity && normal.startsPaused, "Trial safety stop is shared")
        shared.values[CapturePreference.holdKey] = "future-reason"
        check(normal.hold == .storage && normal.startsPaused, "Unknown hold still pauses")
        check(shared.values.keys.allSatisfy { [CapturePreference.choiceKey, CapturePreference.holdKey].contains($0) },
              "Only capture keys written")
    }
}
