import AppKit
import Carbon.HIToolbox

// Window-local hardware positions also work on layouts whose number row needs Shift.
enum NumberKeys {
    static let row = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                      kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
    static let pad = [kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3, kVK_ANSI_Keypad4,
                      kVK_ANSI_Keypad5, kVK_ANSI_Keypad6, kVK_ANSI_Keypad7, kVK_ANSI_Keypad8, kVK_ANSI_Keypad9]

    static func index(for key: Int) -> Int? {
        row.firstIndex(of: key) ?? pad.firstIndex(of: key)
    }

    static func number(at index: Int) -> Int? {
        row.indices.contains(index) ? index + 1 : nil
    }
}
