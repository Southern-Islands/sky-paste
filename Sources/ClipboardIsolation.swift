import Foundation
import Darwin

struct ClipboardCaptureRequest: Codable {
    let revision: Int
    let bundleID: String
    let ignored: String
    let available: Int

    var valid: Bool {
        Clipboard.validStartingRevision(revision) && !bundleID.isEmpty && bundleID.utf8.count <= 1_024 &&
            ignored.utf8.count <= ClipboardLimits.requestBytes / 2 && available >= 0
    }
}

private final class ClipboardOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private(set) var rejected = false

    func append(_ chunk: Data) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !rejected, chunk.count <= ClipboardLimits.responseBytes - data.count else {
            rejected = true
            return false
        }
        data.append(chunk)
        return true
    }

    func reject() {
        lock.lock()
        rejected = true
        lock.unlock()
    }

    func result() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return rejected ? nil : data
    }
}

enum ClipboardIsolation {
    private static let helperName = "SkyPasteCapture"
    private static let limiterName = "SkyPasteCaptureLimiter"
    private static let backoffLock = NSLock()
    private static var failedSource: String?
    private static var failures = 0
    private static var retryAfter = Date.distantPast

    private static func response(_ revision: Int, issue: ClipboardCaptureIssue? = nil) -> ClipboardCaptureResponse {
        ClipboardCaptureResponse(revision: revision, clip: nil, marker: nil, issue: issue)
    }

    private static func mayTry(_ source: String, now: Date) -> Bool {
        backoffLock.lock()
        defer { backoffLock.unlock() }
        return failedSource != source || now >= retryAfter
    }

    private static func failed(_ source: String, now: Date) {
        backoffLock.lock()
        defer { backoffLock.unlock() }
        failures = failedSource == source ? min(failures + 1, 3) : 1
        failedSource = source
        retryAfter = now.addingTimeInterval([0, 1, 2, 4][failures])
    }

    private static func succeeded(_ source: String) {
        backoffLock.lock()
        defer { backoffLock.unlock() }
        guard failedSource == source else { return }
        failedSource = nil
        failures = 0
        retryAfter = .distantPast
    }

    static func acquire(revision: Int, bundleID: String, ignored: String, available: Int,
                        source: String, now: Date = Date()) -> ClipboardCaptureResponse {
        guard mayTry(source, now: now) else { return response(revision) }
        let request = ClipboardCaptureRequest(revision: revision, bundleID: bundleID,
                                              ignored: ignored, available: available)
        guard request.valid, let encoded = try? PropertyListEncoder.binary.encode(request),
              encoded.count <= ClipboardLimits.requestBytes,
              let captured = run(encoded, revision: revision), captured.valid(for: revision) else {
            failed(source, now: Date())
            return response(revision, issue: .resource)
        }
        if captured.issue == .resource { failed(source, now: Date()) }
        else { succeeded(source) }
        return captured
    }

    private static func run(_ request: Data, revision: Int) -> ClipboardCaptureResponse? {
        let helpers = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers", isDirectory: true)
        let limiter = helpers.appendingPathComponent(limiterName)
        let helper = helpers.appendingPathComponent(helperName)
        guard FileManager.default.isExecutableFile(atPath: limiter.path),
              FileManager.default.isExecutableFile(atPath: helper.path) else { return nil }

        let process = Process()
        let input = Pipe()
        let output = Pipe()
        let state = ClipboardOutput()
        let terminated = DispatchSemaphore(value: 0)
        let drained = DispatchSemaphore(value: 0)
        process.executableURL = limiter
        process.arguments = [helper.path]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in terminated.signal() }
        let deadline = DispatchTime.now() + .milliseconds(ClipboardLimits.deadlineMilliseconds)
        do { try process.run() }
        catch { return nil }
        let pid = process.processIdentifier
        do {
            try input.fileHandleForReading.close()
            try output.fileHandleForWriting.close()
        } catch {
            Darwin.kill(pid, SIGKILL)
            return nil
        }
        DispatchQueue.global(qos: .userInitiated).async {
            defer { drained.signal() }
            while true {
                let chunk: Data
                do {
                    guard let next = try output.fileHandleForReading.read(upToCount: 64 << 10) else { return }
                    chunk = next
                } catch {
                    state.reject()
                    return
                }
                guard !chunk.isEmpty else { return }
                guard state.append(chunk) else {
                    Darwin.kill(pid, SIGKILL)
                    return
                }
            }
        }
        do {
            try input.fileHandleForWriting.write(contentsOf: request)
            try input.fileHandleForWriting.close()
        } catch {
            Darwin.kill(pid, SIGKILL)
            return nil
        }
        guard terminated.wait(timeout: deadline) == .success else {
            Darwin.kill(pid, SIGKILL)
            return nil
        }
        guard drained.wait(timeout: deadline) == .success,
              process.terminationReason == .exit, process.terminationStatus == 0,
              let bytes = state.result(), !bytes.isEmpty,
              let captured = try? PropertyListDecoder().decode(ClipboardCaptureResponse.self, from: bytes),
              captured.valid(for: revision) else { return nil }
        return captured
    }
}

private extension PropertyListEncoder {
    static var binary: PropertyListEncoder {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return encoder
    }
}
