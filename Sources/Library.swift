import Foundation
import Darwin

enum Capacity {
    // Accounting only. Overflow is never a valid length for allocation or I/O.
    static func sum(_ a: Int, _ b: Int) -> Int {
        guard a >= 0, b >= 0, a <= Int.max - b else { return .max }
        return a + b
    }

    static func available() -> Int {
        var vm = vm_statistics64_data_t()
        let words = MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.stride
        var count = mach_msg_type_number_t(words)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: words) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS, count == words else { return 0 }
        let pages = Int(vm.free_count) + Int(vm.inactive_count)
        let (bytes, overflow) = pages.multipliedReportingOverflow(by: Int(getpagesize()))
        return overflow ? 0 : bytes
    }

    // Whole-snapshot v1 needs simultaneous plist, crypto and Foundation copies.
    // Measured peaks exceed 5x. Allow margin for conversion and concurrent work.
    static func fits(_ bytes: Int, available: Int = available()) -> Bool {
        bytes >= 0 && available > 0 && bytes <= available / 8
    }
}

// Retention stops, in hours. `unlimited` turns off age expiry only: capacity
// limits still pause capture, and deletion still removes clips.
// Readers limited to 1, 24, 168 and 720 reject the newer values.
enum Retention {
    static let year = 8760 // 365 days
    // Int.max keeps any arithmetic on hours from ever expiring a clip by accident.
    static let unlimited = Int.max
    static let stops = [1, 24, 168, 720, year, unlimited]

    static func expired(_ date: Date, hours: Int, now: Date) -> Bool {
        hours != unlimited && now.timeIntervalSince(date) >= Double(hours) * 3600
    }
    static func label(_ hours: Int) -> String {
        switch hours {
        case 1: "1 hour"
        case 24: "1 day"
        case 168: "1 week"
        case 720: "1 month (30 days)"
        case year: "1 year (365 days)"
        case unlimited: "No age limit"
        default: "\(hours) hours"
        }
    }
    static func short(_ hours: Int) -> String {
        switch hours {
        case 1: "1 hr"
        case 24: "1 day"
        case 168: "1 wk"
        case 720: "1 mo"
        case year: "1 yr"
        case unlimited: "No limit"
        default: "\(hours) hr"
        }
    }
    // Nearest stop at or above an unknown value, so a track never shortens retention.
    static func index(of hours: Int) -> Int {
        stops.firstIndex { $0 >= hours } ?? stops.count - 1
    }
    static func requiresNewReader(_ hours: Int) -> Bool {
        hours == year || hours == unlimited
    }
    static func confirmation(_ hours: Int, expiring: Int) -> String {
        var message = hours == unlimited ? "Keep clips without an age limit." : "Keep clips for \(label(hours))."
        if requiresNewReader(hours) {
            message += " Normal and paused trial builds share history. Older builds limited to 30 days can’t open history saved with this choice. Cancel if you need to use one. Shortening later can expire clips and doesn’t guarantee compatibility. Older builds may discard custom board colors when saving. Downgrade only with a compatible pre-upgrade backup and matching key. Restoring it omits newer changes."
        }
        if expiring > 0 {
            let count = expiring == 1 ? "1 older clip" : "\(expiring) older clips"
            message += " This immediately removes \(count) and any associated Stack entries. Pins also expire. This can’t be undone."
        }
        return message
    }

    enum Change: Equatable { case none, apply(Int), confirm(Int, expiring: Int) }
    // Only the final value of a drag or keystroke reaches this decision.
    static func change(from current: Int, toIndex index: Int, library: Library, now: Date = Date()) -> Change {
        let next = stops[max(0, min(stops.count - 1, index))]
        guard next != current else { return .none }
        let expiring = library.expiringCount(hours: next, now: now)
        return requiresNewReader(next) || (next < current && expiring > 0) ? .confirm(next, expiring: expiring) : .apply(next)
    }
}

// Relative card ages. Pure, so a timer can refresh labels without other state.
enum AgeLabel {
    static func text(for date: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "Just now" } // Includes small clock skew into the future.
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) min" }
        if minutes < 24 * 60 { return "\(minutes / 60) hr" }
        if calendar.isDate(date, inSameDayAs: calendar.date(byAdding: .day, value: -1, to: now) ?? now) {
            return "Yesterday"
        }
        var style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar,
                                     timeZone: calendar.timeZone)
        if seconds < 6 * 86400 { return date.formatted(style.weekday(.abbreviated)) }
        style = style.month(.abbreviated).day()
        if !calendar.isDate(date, equalTo: now, toGranularity: .year) { style = style.year() }
        return date.formatted(style)
    }
}

// The comma or space separated bundle IDs remain the stored form, read by capture.
enum ExcludedApps {
    static let defaults = "com.apple.Passwords, com.1password.1password, com.bitwarden.desktop"

    // A source token can block capture without qualifying as attribution evidence.
    static func validID(_ id: String) -> Bool {
        guard (1...255).contains(id.utf8.count) else { return false }
        var hasAlphanumeric = false
        for byte in id.utf8 {
            switch byte {
            case 48...57, 65...90, 97...122: hasAlphanumeric = true
            case 45, 46, 95: continue // Hyphen, period, underscore.
            default: return false
            }
        }
        return hasAlphanumeric
    }

    static func ids(_ ignored: String) -> [String] {
        var seen = Set<String>()
        return ignored.split { $0.isWhitespace || $0 == "," }.map(String.init)
            .filter { seen.insert($0.lowercased()).inserted }
    }
    static func adding(_ id: String, to ignored: String) -> String {
        let list = ids(ignored)
        guard validID(id), !list.contains(where: { $0.lowercased() == id.lowercased() }) else {
            return ignored
        }
        return (list + [id]).joined(separator: ", ")
    }
    static func removing(_ id: String, from ignored: String) -> String {
        ids(ignored).filter { $0.lowercased() != id.lowercased() }.joined(separator: ", ")
    }
}

// A bounded, reported identity. A stored name alone is never source evidence.
// Keep the v1 fields on Clip so older builds can still read the snapshot.
struct SourceApp: Hashable, Sendable {
    let rawValue: String
    let name: String

    static func validID(_ id: String) -> Bool {
        guard (3...255).contains(id.utf8.count), id.contains("."),
              !id.hasPrefix("."), !id.hasSuffix("."), !id.contains("..") else { return false }
        return id.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46
        }
    }

    init?(rawValue: String, name: String) {
        guard Self.validID(rawValue), (1...256).contains(name.utf8.count),
              name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.contains("/"), !name.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
              }) else { return nil }
        self.rawValue = rawValue
        self.name = name
    }
}

struct Clip: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String
    var image: Data? = nil
    var rich: Data? = nil
    var source: String
    // Persist only a bounded canonical ID after a corroborated observation.
    // An optional string keeps missing keys and unknown future IDs harmless.
    var reportedAppV1: String? = nil
    var sourceApp: SourceApp? {
        reportedAppV1.flatMap { SourceApp(rawValue: $0, name: source) }
    }
    var date = Date()
    var title = ""
    var board: String? = nil
    var pinned: Bool { board != nil }

    // Display-only string slicing. Never follow a link or request metadata.
    var linkHost: String? {
        guard text.utf8.count <= 16384, !text.contains(where: \.isWhitespace) else { return nil }
        let prefix = text.prefix(8).lowercased()
        guard prefix.hasPrefix("https://") || prefix.hasPrefix("http://") else { return nil }
        let host = text.dropFirst(prefix.hasPrefix("https:") ? 8 : 7).prefix { !"/?#".contains($0) }
        guard !host.isEmpty, !host.contains("@") else { return nil }
        return String(host)
    }
    var kind: String {
        if image != nil { return "Image" }
        if rich != nil { return "Rich Text" }
        if linkHost != nil { return "Link" }
        return "Text"
    }
    var bytes: Int { Capacity.sum(text.utf8.count, Capacity.sum(image?.count ?? 0, rich?.count ?? 0)) }
    var estimatedBytes: Int {
        let metadata = Capacity.sum(source.utf8.count, Capacity.sum(title.utf8.count, board?.utf8.count ?? 0))
        return Capacity.sum(MemoryLayout<Clip>.stride, Capacity.sum(bytes, Capacity.sum(metadata, reportedAppV1?.utf8.count ?? 0)))
    }
    func matches(_ query: String) -> Bool {
        query.isEmpty || [title, board ?? "", source, kind, text].contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

enum BoardColor: String, Codable, CaseIterable {
    case red, orange, yellow, green, blue, purple, gray, unset
    static let palette = allCases.filter { $0 != .unset }
    var label: String { self == .unset ? "No color" : rawValue.capitalized }
}

struct Library: Codable, Equatable {
    enum Admission: Equatable { case added, refreshed, unreadable, full, empty }
    static let markers: Set<String> = [
        "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword",
        "de.petermaurer.TransientPasteboardType", "com.typeit4me.clipping",
        "Pasteboard generator type", "com.apple.is-remote-clipboard"
    ]
    static func allows(_ types: Set<String>, source: String?, ignored: String) -> Bool {
        guard let source, !source.isEmpty, types.isDisjoint(with: markers) else { return false }
        let blocked = ignored.split { $0.isWhitespace || $0 == "," }
        return !blocked.contains { $0.lowercased() == source.lowercased() }
    }
    var clips: [Clip] = []
    var stack: [UUID] = []
    // Board names are the membership keys in v1. An explicit unset survives
    // palette exhaustion, later deletions and a user's choice to clear a color.
    private(set) var boardColors: [String: BoardColor] = [:]

    init(clips: [Clip] = [], stack: [UUID] = []) {
        self.clips = clips
        self.stack = stack
        reconcileBoards()
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        clips = try fields.decode([Clip].self, forKey: .clips)
        stack = try fields.decode([UUID].self, forKey: .stack)
        boardColors = try fields.decodeIfPresent([String: BoardColor].self, forKey: .boardColors) ?? [:]
        reconcileBoards()
    }

    private mutating func reconcileBoards() {
        let names = Set(clips.compactMap(\.board)).subtracting(["Pinned"])
        boardColors = boardColors.filter { names.contains($0.key) }
        let used = Set(boardColors.values)
        var unused = BoardColor.palette.filter { !used.contains($0) }.makeIterator()
        for name in names.subtracting(boardColors.keys).sorted() {
            boardColors[name] = unused.next() ?? .unset
        }
    }

    mutating func setColor(_ color: BoardColor, for name: String) {
        guard boardColors[name] != nil else { return }
        boardColors[name] = color
    }

    mutating func renameBoard(_ name: String, to proposed: String, available: Int = Capacity.available()) -> Bool {
        let next = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let color = boardColors[name], !next.isEmpty, next.count <= 40,
              next != "Pinned", boardColors[next] == nil else { return false }
        var updated = self
        for i in updated.clips.indices where updated.clips[i].board == name {
            updated.clips[i].board = next
        }
        updated.boardColors[name] = nil
        updated.boardColors[next] = color
        guard Capacity.fits(updated.estimatedBytes(), available: available) else { return false }
        self = updated
        return true
    }

    mutating func togglePin(at index: Int) {
        clips[index].board = clips[index].pinned ? nil : "Pinned"
        reconcileBoards()
    }

    var payloadBytes: Int { clips.reduce(0) { Capacity.sum($0, $1.bytes) } }
    func estimatedBytes(excluding index: Int? = nil) -> Int {
        let (stackBytes, overflow) = stack.count.multipliedReportingOverflow(by: 36) // UUID strings
        guard !overflow else { return .max }
        let metadata = boardColors.reduce(stackBytes) { total, entry in
            Capacity.sum(total, Capacity.sum(entry.key.utf8.count, entry.value.rawValue.utf8.count))
        }
        return clips.indices.reduce(metadata) { total, i in
            i == index ? total : Capacity.sum(total, clips[i].estimatedBytes)
        }
    }

    @discardableResult
    mutating func add(_ item: Clip, available: Int = Capacity.available()) -> Admission {
        guard item.bytes > 0 else { return .empty }
        let index = clips.firstIndex { $0.text == item.text && $0.image == item.image && $0.rich == item.rich }
        var clip = index.map { clips[$0] } ?? item
        clip.date = item.date
        clip.source = item.source
        clip.reportedAppV1 = item.reportedAppV1
        if !fits(clip, replacing: index, available: available) {
            // An optional badge must not displace an otherwise admissible payload.
            guard clip.reportedAppV1 != nil else { return .full }
            clip.source = "Unknown"
            clip.reportedAppV1 = nil
            guard fits(clip, replacing: index, available: available) else { return .full }
        }
        if let index { clips.remove(at: index) }
        clips.insert(clip, at: 0)
        if index == nil, clip.pinned { reconcileBoards() }
        return index == nil ? .added : .refreshed
    }
    private func fits(_ clip: Clip, replacing index: Int?, available: Int) -> Bool {
        Capacity.fits(Capacity.sum(estimatedBytes(excluding: index), clip.estimatedBytes), available: available)
    }
    func expiringCount(hours: Int, now: Date = Date()) -> Int {
        clips.count { Retention.expired($0.date, hours: hours, now: now) }
    }
    mutating func prune(hours: Int, now: Date = Date()) {
        let count = clips.count
        clips.removeAll { Retention.expired($0.date, hours: hours, now: now) }
        if clips.count != count { reconcileBoards() }
        cleanStack()
    }
    mutating func delete(_ id: UUID) {
        delete([id])
    }
    mutating func delete(_ ids: Set<UUID>) {
        clips.removeAll { ids.contains($0.id) }
        reconcileBoards()
        stack.removeAll { ids.contains($0) }
    }
    mutating func update(_ id: UUID, title: String, text: String, board: String?, available: Int = Capacity.available()) -> Bool {
        guard let i = clips.firstIndex(where: { $0.id == id }) else { return false }
        var clip = clips[i]
        if clip.image == nil && clip.text != text {
            clip.text = text
            clip.rich = nil
            clip.source = "Unknown"
            clip.reportedAppV1 = nil
        }
        clip.title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        clip.board = board
        guard clip.bytes > 0 else { return false }
        let previous = clips[i].board
        var updated = self
        updated.clips[i] = clip
        if previous != board {
            // Moving the sole member to a fresh name is a single-clip rename.
            if let previous, let board, board != "Pinned", boardColors[board] == nil,
               let color = boardColors[previous], !updated.clips.contains(where: { $0.board == previous }) {
                updated.boardColors[board] = color
            }
            updated.reconcileBoards()
        }
        guard Capacity.fits(updated.estimatedBytes(), available: available) else { return false }
        self = updated
        return true
    }
    mutating func cleanStack() {
        let valid = Set(clips.map(\.id))
        stack.removeAll { !valid.contains($0) }
    }
    mutating func toggleStack(_ id: UUID) {
        if stack.contains(id) { stack.removeAll { $0 == id } }
        else if clips.contains(where: { $0.id == id }) { stack.append(id) }
    }
    var queued: [Clip] { stack.compactMap { id in clips.first { $0.id == id } } }
}
