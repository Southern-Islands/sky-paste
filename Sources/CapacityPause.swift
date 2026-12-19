// Only the pause reason is durable. Never remember the rejected clip or its size.
struct CapacityWarnings: Equatable {
    enum Pause: String { case count, budget, memory, dismissed }
    static let preference = "captureCapacityPause"

    private(set) var pause: Pause?
    var notice: String? {
        didSet {
            // Dismiss and Resume both acknowledge the pause.
            if notice == nil, pause != nil { pause = .dismissed }
        }
    }

    mutating func restore(_ saved: String?) {
        self = CapacityWarnings()
        pause = saved.flatMap(Pause.init)
        switch pause {
        case .count, .budget: notice = "Previously paused at a storage limit. Resume when ready."
        case .memory: notice = Self.lowMemory
        case nil, .dismissed: break
        }
    }

    private static let lowMemory = "Copy skipped. Free memory, then resume capture."
    mutating func record(_ result: Library.Admission) {
        switch result {
        case .full:
            pause = .memory
            notice = Self.lowMemory
        case .unreadable:
            notice = "Copy skipped. Check available memory, source data or image dimensions."
        case .empty:
            notice = "Empty clip skipped."
        case .added, .refreshed:
            notice = nil
        }
    }
}
