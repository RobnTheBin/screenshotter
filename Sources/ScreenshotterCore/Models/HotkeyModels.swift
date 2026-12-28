import Foundation

public struct HotkeyCombo: Codable, Equatable, Hashable, Sendable {
    public var keyCode: UInt32
    /// Carbon modifier flags (cmdKey=256, shiftKey=512, optionKey=2048, controlKey=4096)
    public var modifiers: UInt32

    public static let cmdMask: UInt32 = 256
    public static let shiftMask: UInt32 = 512
    public static let optionMask: UInt32 = 2048
    public static let controlMask: UInt32 = 4096

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Default fullscreen shortcut: Control + Shift + 3
    public static let defaultFullscreen = HotkeyCombo(
        keyCode: 20, // kVK_ANSI_3
        modifiers: controlMask | shiftMask
    )

    /// Default area / recording shortcut: Control + Shift + 4
    public static let defaultArea = HotkeyCombo(
        keyCode: 21, // kVK_ANSI_4
        modifiers: controlMask | shiftMask
    )

    /// Default screen recording start / finish shortcut: Control + Shift + 5
    public static let defaultRecording = HotkeyCombo(
        keyCode: 23, // kVK_ANSI_5
        modifiers: controlMask | shiftMask
    )

    /// Default shortcut for recording the screen with commentary: Control + Shift + 6
    public static let defaultCommentary = HotkeyCombo(
        keyCode: 22, // kVK_ANSI_6
        modifiers: controlMask | shiftMask
    )

    public var displayString: String {
        var result = ""
        if modifiers & Self.controlMask != 0 { result += "⌃" }
        if modifiers & Self.optionMask != 0 { result += "⌥" }
        if modifiers & Self.shiftMask != 0 { result += "⇧" }
        if modifiers & Self.cmdMask != 0 { result += "⌘" }
        result += Self.keyName(for: keyCode)
        return result
    }

    public static func keyName(for keyCode: UInt32) -> String {
        switch keyCode {
        case 0: return "A"
        case 1: return "S"
        case 2: return "D"
        case 3: return "F"
        case 4: return "H"
        case 5: return "G"
        case 6: return "Z"
        case 7: return "X"
        case 8: return "C"
        case 9: return "V"
        case 11: return "B"
        case 12: return "Q"
        case 13: return "W"
        case 14: return "E"
        case 15: return "R"
        case 16: return "Y"
        case 17: return "T"
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 22: return "6"
        case 23: return "5"
        case 24: return "="
        case 25: return "9"
        case 26: return "7"
        case 27: return "-"
        case 28: return "8"
        case 29: return "0"
        case 30: return "]"
        case 31: return "O"
        case 32: return "U"
        case 33: return "["
        case 34: return "I"
        case 35: return "P"
        case 36: return "↩"
        case 37: return "L"
        case 38: return "J"
        case 39: return "'"
        case 40: return "K"
        case 41: return ";"
        case 42: return "\\"
        case 43: return ","
        case 44: return "/"
        case 45: return "N"
        case 46: return "M"
        case 47: return "."
        case 48: return "⇥"
        case 49: return "Space"
        case 50: return "`"
        case 51: return "⌫"
        case 53: return "⎋"
        case 96: return "F5"
        case 97: return "F6"
        case 98: return "F7"
        case 99: return "F3"
        case 100: return "F8"
        case 101: return "F9"
        case 103: return "F11"
        case 105: return "F13"
        case 107: return "F14"
        case 109: return "F10"
        case 111: return "F12"
        case 113: return "F15"
        case 118: return "F4"
        case 120: return "F2"
        case 122: return "F1"
        default: return "Key(\(keyCode))"
        }
    }
}
