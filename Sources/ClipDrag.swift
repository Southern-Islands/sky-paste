import CoreTransferable
import Foundation
import ImageIO
import UniformTypeIdentifiers

// A single, export-only snapshot. The ID is for SwiftUI, never a transfer format.
struct ClipDrag: Identifiable, Transferable {
    let id: UUID
    private let formats: [UTType: Data]
    private let authorized: @MainActor @Sendable () -> Bool

    init?(_ clip: Clip, from shelf: Shelf) {
        guard Capacity.fits(clip.bytes) else { return nil }
        id = clip.id
        // Each representation can be requested separately, long after lift.
        // A refreshed date or a longer retention period cannot renew the lift.
        authorized = { [weak shelf, hours = shelf.hours] in
            guard let shelf, shelf.canExportClip,
                  shelf.library.clips.first(where: { $0.id == clip.id }) == clip else { return false }
            return !Retention.expired(clip.date, hours: min(hours, shelf.hours), now: Date())
        }
        if let image = clip.image {
            // Offer the original image, never the shelf thumbnail.
            guard let source = CGImageSourceCreateWithData(image as CFData, nil),
                  let identifier = CGImageSourceGetType(source) as String?,
                  let type = UTType(identifier), type == .png || type == .tiff else { return nil }
            formats = [type: image]
        } else {
            guard !clip.text.isEmpty else { return nil }
            let text = Data(clip.text.utf8)
            var types: [UTType: Data] = [.utf8PlainText: text]
            types[.rtf] = clip.rich
            // Validate locally, but never rewrite the saved URL or request metadata.
            if clip.linkHost != nil,
               let url = URL(string: clip.text, encodingInvalidCharacters: false),
               url.host?.isEmpty == false {
                types[.url] = text
            }
            formats = types
        }
    }

    @MainActor func data(for type: UTType) throws -> Data {
        guard let data = formats[type], authorized() else { throw CocoaError(.coderValueNotFound) }
        return data
    }

    private static func representation(_ type: UTType) -> some TransferRepresentation<Self> {
        DataRepresentation(exportedContentType: type) { (drag: Self) in
            try await drag.data(for: type)
        }.exportingCondition { $0.formats[type] != nil }
    }

    static var transferRepresentation: some TransferRepresentation {
        representation(.png)
        representation(.tiff)
        representation(.rtf)
        representation(.url)
        representation(.utf8PlainText)
    }
}

extension Shelf {
    // Resolve at lift time. Neither dropping nor cancelling should invoke use(),
    // prune history, dequeue the Stack, or change the selection.
    func dragPayload(for id: UUID, now: Date = Date()) -> ClipDrag? {
        guard let clip = draggableClip(for: id, now: now) else { return nil }
        let payload = ClipDrag(clip, from: self)
        if payload == nil { message = "Drag unavailable. Check memory and clip format." }
        return payload
    }

    private func draggableClip(for id: UUID, now: Date) -> Clip? {
        guard open, canExportClip, !settings, inspecting == nil, pendingDeletion == nil,
              let clip = library.clips.first(where: { $0.id == id }), clip.matches(query),
              tab == "History" || results.contains(where: { $0.id == id }),
              !Retention.expired(clip.date, hours: hours, now: now) else { return nil }
        return clip
    }
}

// Match the concrete types already exported for other apps. Only the native
// local session can identify a card. Never decode identifiers from dropped data.
struct HistoryCardDrop: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .utf8PlainText) { _ in Self() }
        DataRepresentation(importedContentType: .png) { _ in Self() }
        DataRepresentation(importedContentType: .tiff) { _ in Self() }
    }
}

enum ClipDestination: Equatable {
    case stack
    case board(String)

    var name: String {
        switch self {
        case .stack: return "Stack"
        case .board(let name): return name
        }
    }
}

enum ClipDrop: Equatable {
    case add, duplicate, pinnedElsewhere(String), unavailable

    func feedback(for destination: ClipDestination) -> String {
        switch self {
        case .add: return "Add to \(destination.name)"
        case .duplicate: return "Already in \(destination.name)"
        case .pinnedElsewhere(let name): return "Pinned to \(name). Change it in Preview."
        case .unavailable: return "Clip or group unavailable"
        }
    }
}

extension Shelf {
    // Validate again at drop time. Hovering never changes the active tab or the library.
    func dropStatus(for ids: [UUID], into destination: ClipDestination, now: Date = Date()) -> ClipDrop {
        guard ids.count == 1, let id = ids.first, tab == "History", readOnly == nil,
              let clip = draggableClip(for: id, now: now) else { return .unavailable }
        switch destination {
        case .stack:
            return library.stack.contains(id) ? .duplicate : .add
        case .board(let name):
            guard !name.isEmpty, name == "Pinned" || library.clips.contains(where: {
                $0.board == name && now.timeIntervalSince($0.date) < Double(hours) * 3600
            }) else { return .unavailable }
            if clip.board == name { return .duplicate }
            if let previous = clip.board { return .pinnedElsewhere(previous) }
            return .add
        }
    }

    @discardableResult
    func acceptDrop(_ ids: [UUID], into destination: ClipDestination, now: Date = Date()) -> Bool {
        let status = dropStatus(for: ids, into: destination, now: now)
        guard status == .add, let id = ids.first,
              let index = library.clips.firstIndex(where: { $0.id == id }) else {
            message = status.feedback(for: destination)
            return false
        }
        switch destination {
        case .stack: library.stack.append(id)
        case .board(let name): library.clips[index].board = name
        }
        message = "Added to \(destination.name)"
        return true
    }
}
