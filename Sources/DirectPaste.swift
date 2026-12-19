import AppKit
import Carbon.HIToolbox

enum PasteNotice: String {
    case copyOnly = "Copied only. Check the destination and paste manually."
    case canceled = "Paste canceled. Check the clipboard and destination before pasting manually."
    case attempted = "⌘V attempted. Check the destination before trying again."
    case unverified = "Clipboard changed or unverified. Check before pasting."
    case interrupted = "Paste shortcut interrupted. Check the destination before retrying."
}

// Snapshot the opening check. Displaying help must not sample permission again.
enum PasteTarget {
    typealias Post = () -> Void
    case noDestination
    case permissionRequired
    case available(EligiblePasteTarget)

    var destination: EligiblePasteTarget? {
        guard case .available(let target) = self else { return nil }
        return target
    }

    var help: String {
        switch self {
        case .noDestination:
            return "Open the shelf while your destination app is active."
        case .permissionRequired:
            return "Automatic paste is unavailable for this opening. Copy the clip, then press ⌘V in the destination app."
        case .available:
            return "Return attempts ⌘V in the original destination. Check that the clip appears."
        }
    }

    init(pid: pid_t, ownPID: pid_t, livePID: @escaping () -> pid_t?,
         frontmost: @escaping () -> Bool, permitted: @escaping () -> Bool,
         make: @escaping (Bool, pid_t) -> Post?) {
        guard pid > 0, pid != ownPID else { self = .noDestination; return }
        let matches = { frontmost() && livePID() == pid }
        guard matches() else { self = .noDestination; return }
        guard permitted() else { self = .permissionRequired; return }
        self = .available(EligiblePasteTarget(eligible: { matches() && permitted() },
                                              sameTarget: matches, make: { make($0, pid) }))
    }

    static func current() -> PasteTarget {
        guard let app = NSWorkspace.shared.frontmostApplication else { return .noDestination }
        return PasteTarget(pid: app.processIdentifier, ownPID: ProcessInfo.processInfo.processIdentifier,
            livePID: { app.isTerminated ? nil : app.processIdentifier },
            frontmost: { NSWorkspace.shared.frontmostApplication == app },
            permitted: { CGPreflightPostEventAccess() },
            make: { down, pid in
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V),
                                          keyDown: down) else { return nil }
                event.flags = .maskCommand
                return { event.postToPid(pid) }
            })
    }
}

// One originally eligible application instance. Never substitute a new target.
struct EligiblePasteTarget {
    let eligible: () -> Bool
    fileprivate let sameTarget: () -> Bool
    fileprivate let make: (Bool) -> PasteTarget.Post?

    // Prebuild both halves. A void post acknowledges neither delivery nor paste.
    // These checks narrow races. Nothing locks the board, permission or focused field.
    func attempt(_ receipt: CopyReceipt, active: () -> Bool) -> PasteNotice {
        func authorized() -> Bool {
            // Preflight itself can outlive the target or item we just checked.
            // Rebind neither. Sample both again after the final permission check.
            guard active(), receipt.isCurrent, eligible(), receipt.isCurrent, eligible() else { return false }
            return receipt.isCurrent && sameTarget() && receipt.sameRevision && active()
        }
        guard active() else { return .canceled }
        guard let down = make(true), let up = make(false), authorized() else {
            return receipt.isCurrent ? .canceled : .unverified
        }
        down()
        // A receiver may now consider V held. A release can itself trigger an action.
        // Prefer interruption over sending input after losing authority. Never retarget.
        guard authorized() else { return .interrupted }
        up()
        return .attempted
    }
}
