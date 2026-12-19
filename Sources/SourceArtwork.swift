import AppKit
import Combine

struct SourceBadge {
    let app: SourceApp
    let artwork: SourceIcon?
    var tag: CardTag { artwork?.tag ?? .gray }
}

struct SourceIcon {
    let icon: NSImage
    let tag: CardTag

    @MainActor init(icon: NSImage) {
        self.icon = icon
        var rect = CGRect(x: 0, y: 0, width: IconHue.side, height: IconHue.side)
        let image = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        tag = IconHue.classify(image) { hue in
            let appearances: [NSAppearance.Name] = [.aqua, .darkAqua, .accessibilityHighContrastAqua,
                                                    .accessibilityHighContrastDarkAqua]
            return appearances.compactMap { name in
                guard let appearance = NSAppearance(named: name) else { return nil }
                let color = CardHeader(tag: hue, appearance: appearance, increased: false).surface
                return [color.redComponent, color.greenComponent, color.blueComponent].map {
                    UInt8(clamping: Int(($0 * 255).rounded()))
                }
            }
        }
    }
}

// One presentation for the visible footer, heading, tooltip and accessibility element.
struct SourcePresentation {
    private let report: SourceBadge?
    private let focusHint: String?
    var badge: SourceIcon? { report?.artwork }
    init(_ clip: Clip, _ candidate: SourceBadge?, focusHint: String? = nil) {
        report = candidate?.app == clip.sourceApp ? candidate : nil
        // An unresolved report must never be downgraded to an estimate.
        self.focusHint = clip.reportedAppV1 == nil ? focusHint : nil
    }
    var tag: CardTag { badge?.tag ?? .gray }
    var label: String {
        if let report { return "Reported · " + report.app.name }
        return focusHint.map { "In focus · " + $0 } ?? "Unknown source"
    }
    var spoken: String {
        if let report { return "Reported source " + report.app.name }
        return focusHint.map { "Application in focus " + $0 + ", source unconfirmed" } ?? "Unknown source"
    }
    func accessibilityLabel(for clip: Clip) -> String {
        let description = clip.title.isEmpty ? String(clip.text.prefix(90)) : clip.title
        return [clip.kind, spoken, clip.board.map { "Pinned to " + $0 } ?? "", description]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

// Ask Launch Services for one corroborated ID, never enumerate installed apps.
// Paths come from the local registration, never from the clipboard or a saved clip.
// A bundle match corroborates a report. It cannot authenticate a pasteboard writer.
struct LocalArtwork: Sendable {
    let roots: [String]
    let lookup: @Sendable (String) -> URL?

    static let system = LocalArtwork(roots: [
        "/Applications/", "/System/Applications/", "/System/Library/CoreServices/",
        "/System/Cryptexes/App/System/Applications/",
        "/System/Volumes/Preboot/Cryptexes/App/System/Applications/",
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path + "/"
    ], lookup: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) })

    static func matches(_ app: SourceApp, path: String) -> Bool {
        system.bundle(app, observed: path) != nil
    }

    private func permitted(_ path: String) -> Bool {
        path.hasSuffix(".app") && !path.utf8.contains(0) &&
            !path.split(separator: "/").contains(where: { $0 == ".." || $0 == "." }) &&
            roots.contains { path.hasPrefix($0) }
    }

    // Reject links in any path component, non-local files, placeholders, and
    // oversized input. Bound the read even if an app is replaced concurrently.
    private func local(_ path: String, limit: Int) -> Data? {
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY | O_NOCTTY)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat(), fs = statfs()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0, info.st_size <= limit, info.st_flags & UInt32(SF_DATALESS) == 0,
              fstatfs(fd, &fs) == 0, fs.f_flags & UInt32(MNT_LOCAL) != 0,
              let bytes = try? file.read(upToCount: Int(info.st_size) + 1),
              bytes.count == info.st_size else { return nil }
        return bytes
    }

    func bundle(_ app: SourceApp, observed: String? = nil) -> (path: String, icon: String?)? {
        guard let url = lookup(app.rawValue), url.isFileURL, (url.host ?? "").isEmpty,
              permitted(url.path), observed == nil || url.path == observed,
              let data = local(url.path + "/Contents/Info.plist", limit: 2_097_152),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["CFBundlePackageType"] as? String == "APPL",
              info["CFBundleIdentifier"] as? String == app.rawValue,
              info["CFBundleName"] as? String == app.name || info["CFBundleDisplayName"] as? String == app.name
        else { return nil }
        return (url.path, info["CFBundleIconFile"] as? String)
    }

    func read(_ app: SourceApp) -> Data? {
        resolve(app)?()
    }

    // A matched bundle establishes the report even if its icon cannot be read.
    func resolve(_ app: SourceApp) -> (@Sendable () -> Data?)? {
        guard let bundle = bundle(app) else { return nil }
        return { readIcon(bundle) }
    }

    private func readIcon(_ bundle: (path: String, icon: String?)) -> Data? {
        guard let name = bundle.icon,
              (1...255).contains(name.utf8.count), !name.contains("/"), !name.utf8.contains(0) else { return nil }
        let file = name.hasSuffix(".icns") ? name : name + ".icns"
        guard let bytes = local(bundle.path + "/Contents/Resources/" + file, limit: 8_388_608),
              bytes.starts(with: "icns".utf8) else { return nil }
        return bytes
    }
}

@MainActor final class SourceArtwork: ObservableObject {
    struct Request: Hashable { let app: SourceApp?; let generation: Int }
    #if SHELF_TEST || RENDER_TEST
    static let shared = SourceArtwork(resolve: { _ in nil })
    #else
    static let shared = SourceArtwork()
    #endif
    typealias IconLoader = @Sendable () async -> Data?
    typealias Resolver = @Sendable (SourceApp) -> IconLoader?
    private let resolve: Resolver
    private var pending = [SourceApp: Task<Void, Never>]()
    private var missing = Set<SourceApp>()
    @Published private(set) var generation = 0
    @Published private var badges = [SourceApp: SourceBadge]()

    init(resolve: @escaping Resolver = { LocalArtwork.system.resolve($0) }) { self.resolve = resolve }

    func request(for clip: Clip) -> Request { Request(app: clip.sourceApp, generation: generation) }
    func badge(for clip: Clip) -> SourceBadge? { clip.sourceApp.flatMap { badges[$0] } }

    func invalidate() {
        for work in pending.values { work.cancel() }
        pending.removeAll()
        missing.removeAll()
        badges.removeAll()
        generation &+= 1
    }

    // Coalesce visible requests, bound retained artwork, and ignore late results.
    func load(_ request: Request) async {
        guard let app = request.app, request.generation == generation else { return }
        if let existing = pending[app] { return await existing.value }
        guard badges[app] == nil, !missing.contains(app) else { return }
        let work = Task { [resolve] in
            let read = await Task.detached(priority: .utility) { resolve(app) }.value
            guard request.generation == generation else { return }
            defer { if request.generation == generation { pending[app] = nil } }
            guard let read else {
                if missing.count >= 128 { missing.removeAll() }
                missing.insert(app)
                return
            }
            if badges.count >= 64, let old = badges.keys.first { badges[old] = nil }
            badges[app] = SourceBadge(app: app, artwork: nil)
            let data = await Task.detached(priority: .utility) { await read() }.value
            guard request.generation == generation, badges[app] != nil,
                  let data, let icon = NSImage(data: data), icon.isValid else { return }
            badges[app] = SourceBadge(app: app, artwork: SourceIcon(icon: icon))
        }
        pending[app] = work
        await work.value
    }
}
