import Foundation

/// Linux keycode table for Kronos keyboard injection — port of key_map.py.
///
/// The Python original keys off `Qt.Key` constants. Here the equivalent lookups are split
/// by how AppKit surfaces a key: printable letters/digits/symbols map by *character*
/// (`NSEvent.charactersIgnoringModifiers`), while non-printable keys (arrows, function keys,
/// modifiers, editing keys) map by macOS *virtual keycode* (`NSEvent.keyCode`, i.e. kVK_*).
///
/// The Linux target codes and the Kronos-specific symbol remaps are copied verbatim from
/// key_map.py — see the inline comments there for why several symbols are non-obvious.
enum KeyMap {
    // macOS virtual keycodes (kVK_*) we care about.
    enum VK {
        static let returnKey: UInt16 = 0x24
        static let tab: UInt16 = 0x30
        static let space: UInt16 = 0x31
        static let backspace: UInt16 = 0x33   // kVK_Delete
        static let escape: UInt16 = 0x35
        static let forwardDelete: UInt16 = 0x75
        static let home: UInt16 = 0x73
        static let end: UInt16 = 0x77
        static let pageUp: UInt16 = 0x74
        static let pageDown: UInt16 = 0x79
        static let left: UInt16 = 0x7B
        static let right: UInt16 = 0x7C
        static let down: UInt16 = 0x7D
        static let up: UInt16 = 0x7E
        static let shift: UInt16 = 0x38
        static let control: UInt16 = 0x3B
        static let option: UInt16 = 0x3A
        static let capsLock: UInt16 = 0x39
        static let f1: UInt16 = 0x7A, f2: UInt16 = 0x78, f3: UInt16 = 0x63, f4: UInt16 = 0x76
        static let f5: UInt16 = 0x60, f6: UInt16 = 0x61, f7: UInt16 = 0x62, f8: UInt16 = 0x64
        static let f9: UInt16 = 0x65, f10: UInt16 = 0x6D, f11: UInt16 = 0x67, f12: UInt16 = 0x6F
    }

    /// Left-shift Linux keycode (used for shift bracketing on remapped keys).
    static let linuxLeftShift = 42

    // Printable character → Linux keycode.
    private static let byChar: [Character: Int] = [
        // Letters
        "a": 30, "b": 48, "c": 46, "d": 32, "e": 18, "f": 33, "g": 34, "h": 35, "i": 23,
        "j": 36, "k": 37, "l": 38, "m": 50, "n": 49, "o": 24, "p": 25, "q": 16, "r": 19,
        "s": 31, "t": 20, "u": 22, "v": 47, "w": 17, "x": 45, "y": 21, "z": 44,
        // Top-row digits
        "1": 2, "2": 3, "3": 4, "4": 5, "5": 6, "6": 7, "7": 8, "8": 9, "9": 10, "0": 11,
        // Symbols — Kronos layout remaps (see key_map.py comments)
        "-": 74,   // → KEY_KPMINUS
        "=": 13,   // (same as -)
        "[": 40,   // → KEY_APOSTROPHE
        "]": 39,   // → KEY_SEMICOLON
        "\\": 53,  // → KEY_SLASH
        ";": 27,   // → KEY_RIGHTBRACE
        "'": 26,   // → KEY_LEFTBRACE
        ",": 51,
        ".": 52,
        "/": 12,   // → KEY_MINUS
        "`": 41,
        "*": 55,
        "+": 78,
        "\u{00F7}": 98,  // ÷ division
    ]

    // macOS virtual keycode → Linux keycode (non-printable keys).
    private static let byVirtualKey: [UInt16: Int] = [
        VK.space: 57,
        VK.backspace: 14,
        VK.tab: 15,
        VK.returnKey: 28,
        VK.forwardDelete: 111,
        VK.up: 103, VK.down: 108, VK.left: 105, VK.right: 106,
        VK.home: 102, VK.end: 107, VK.pageUp: 104, VK.pageDown: 109,
        VK.shift: 42, VK.control: 29, VK.option: 56, VK.capsLock: 58,
        VK.f1: 59, VK.f2: 60, VK.f3: 61, VK.f4: 62, VK.f5: 63, VK.f6: 64,
        VK.f7: 65, VK.f8: 66, VK.f9: 67, VK.f10: 68, VK.f11: 87, VK.f12: 88,
        VK.escape: 1,
    ]

    // Shifted overrides keyed by the *base* (unshifted) character:
    // (linux_code, keepShift). keepShift=false means bracket with Shift release/re-press so
    // the Kronos receives the key without the modifier.
    private static let shiftedByChar: [Character: (code: Int, keepShift: Bool)] = [
        "8": (55, false),  // Shift+8 → *
        "=": (78, false),  // Shift+= → +
        "/": (13, true),   // Shift+/ → ?
    ]

    /// Linux keycode for a printable character (case-insensitive for letters), or nil.
    static func linux(forChar ch: Character) -> Int? {
        byChar[Character(ch.lowercased())]
    }

    /// Linux keycode for a macOS virtual keycode, or nil.
    static func linux(forVirtualKey vk: UInt16) -> Int? {
        byVirtualKey[vk]
    }

    /// Shifted override for a base character when Shift is held, or nil for normal passthrough.
    static func shifted(forChar ch: Character) -> (code: Int, keepShift: Bool)? {
        shiftedByChar[Character(ch.lowercased())]
    }

    /// Digit characters route to `BUTTON NUM0..9` rather than raw KEY events.
    static func numpadButton(forChar ch: Character) -> String? {
        guard ch.isNumber, let d = ch.wholeNumberValue, (0...9).contains(d) else { return nil }
        return "NUM\(d)"
    }
}
