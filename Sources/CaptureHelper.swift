#if CAPTURE_HELPER
import AppKit
import Darwin

@main enum CaptureHelper {
    private static func input() -> ClipboardCaptureRequest? {
        var bytes = Data()
        while true {
            let chunk: Data
            do {
                guard let next = try FileHandle.standardInput.read(upToCount: 4 << 10) else { break }
                chunk = next
            } catch { return nil }
            guard !chunk.isEmpty else { break }
            guard chunk.count <= ClipboardLimits.requestBytes - bytes.count else { return nil }
            bytes.append(chunk)
        }
        guard !bytes.isEmpty,
              let request = try? PropertyListDecoder().decode(ClipboardCaptureRequest.self, from: bytes),
              request.valid else { return nil }
        return request
    }

    private static func write(_ response: ClipboardCaptureResponse) -> Bool {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard response.valid(for: response.revision), let bytes = try? encoder.encode(response),
              bytes.count <= ClipboardLimits.responseBytes else { return false }
        do {
            try FileHandle.standardOutput.write(contentsOf: bytes)
            return true
        } catch { return false }
    }

    static func main() {
        guard CommandLine.arguments.count == 1, let request = input() else { exit(64) }
        let response = autoreleasepool { () -> ClipboardCaptureResponse in
            let board = NSPasteboard.general
            let empty = ClipboardCaptureResponse(revision: request.revision, clip: nil, marker: nil, issue: nil)
            guard board.changeCount == request.revision else { return empty }
            guard let entries = board.pasteboardItems else {
                return ClipboardCaptureResponse(revision: request.revision, clip: nil, marker: nil,
                                                issue: .unreadable)
            }
            guard entries.count == 1, let item = entries.first,
                  board.changeCount == request.revision else { return empty }
            let captured = Clipboard.read(item, revision: request.revision, bundleID: request.bundleID,
                                          ignored: request.ignored, memory: { request.available })
            return board.changeCount == request.revision ? captured : empty
        }
        guard write(response) else { exit(74) }
    }
}
#endif
