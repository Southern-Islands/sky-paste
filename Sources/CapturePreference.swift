import Foundation

// Only the methods used here. UserDefaults conforms. Tests use an in-memory store.
protocol PreferenceStore: AnyObject {
    func bool(forKey defaultName: String) -> Bool
    func string(forKey defaultName: String) -> String?
    func set(_ value: Any?, forKey defaultName: String)
    func removeObject(forKey defaultName: String)
}

extension UserDefaults: PreferenceStore {}

// Why capture was stopped without the user asking. Categories only, never clip data.
enum SafetyPause: String {
    case storage, capacity, access
}

// The saved capture choice belongs to the user and changes only by Start or Pause.
// A safety pause is recorded separately and survives relaunch until the user
// explicitly starts capture again. Errors never rewrite the choice.
struct CapturePreference {
    static let choiceKey = "capture"
    static let holdKey = "captureSafetyHold"
    let store: PreferenceStore
    // The paused trial shares preferences with the normal build. It never writes
    // the choice and never clears a hold, but it can still record a safety pause.
    let trial: Bool

    var choice: Bool { store.bool(forKey: Self.choiceKey) }

    var hold: SafetyPause? {
        // An unrecognized value still holds capture.
        store.string(forKey: Self.holdKey).map { SafetyPause(rawValue: $0) ?? .storage }
    }

    var startsPaused: Bool { trial || !choice || hold != nil }

    func safetyPause(_ reason: SafetyPause) {
        store.set(reason.rawValue, forKey: Self.holdKey)
    }

    func userChose(capture: Bool) {
        guard !trial else { return }
        if capture { store.removeObject(forKey: Self.holdKey) }
        store.set(capture, forKey: Self.choiceKey)
    }
}

// Recorded shortcuts use a new key. The earlier "shortcut" letter is read once and
// left unchanged, because the paused trial shares these preferences.
extension HotKey {
    static let preferenceKey = "hotKey"
    static func saved(in store: PreferenceStore) -> HotKey? {
        if let stored = store.string(forKey: preferenceKey) {
            return stored == "Off" ? nil : HotKey(stored: stored) ?? .standard
        }
        guard let legacy = store.string(forKey: "shortcut") else { return .standard }
        return legacy == "Off" ? nil : HotKey.legacy(legacy) ?? .standard
    }
}
