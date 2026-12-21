import Foundation

/// QEMU Extended Key Event. RFB client message type 255, submessage 0.
enum RFBQEMUExtendedKeyEvent {
    static let messageType: UInt8 = 255
    static let submessage: UInt8 = 0
    /// Pseudo-encoding the server sends to acknowledge extended key events.
    static let encoding: Int32 = -258

    static func packet(keysym: UInt32, down: Bool, xtKeycode: UInt32) -> Data {
        var data = Data([messageType, submessage])
        var flag = UInt16(down ? 1 : 0).bigEndian
        withUnsafeBytes(of: &flag) { data.append(contentsOf: $0) }
        var symbol = keysym.bigEndian
        withUnsafeBytes(of: &symbol) { data.append(contentsOf: $0) }
        var code = rfbKeycode(xtKeycode).bigEndian
        withUnsafeBytes(of: &code) { data.append(contentsOf: $0) }
        return data
    }

    /// noVNC folds an 0xE0-prefixed XT scancode into the RFB keycode as `0x80 | code`.
    static func rfbKeycode(_ xtScanCode: UInt32) -> UInt32 {
        let upper = xtScanCode >> 8
        let lower = xtScanCode & 0xFF
        if upper == 0xE0 && lower < 0x7F {
            return lower | 0x80
        }
        return xtScanCode
    }

    static func packets(for strokes: [RFBKeyStroke]) -> [Data] {
        strokes.compactMap { stroke in
            guard let xt = xtKeycode(for: stroke.keysym) else { return nil }
            return packet(keysym: stroke.keysym, down: stroke.down, xtKeycode: xt)
        }
    }

    /// US QWERTY XT set-1 scancode for a keysym. Letters use the unshifted base key.
    static func xtKeycode(for keysym: UInt32) -> UInt32? {
        if let named = namedKeycodes[keysym] {
            return named
        }
        guard let scalar = UnicodeScalar(keysym), keysym >= 0x20, keysym <= 0x7E else {
            return nil
        }
        let character = Character(scalar)
        if let letter = letterKeycodes[character] {
            return letter
        }
        if let symbol = symbolKeycodes[character] {
            return symbol
        }
        return nil
    }

    private static let letterKeycodes: [Character: UInt32] = [
        "a": 0x1E, "b": 0x30, "c": 0x2E, "d": 0x20, "e": 0x12, "f": 0x21,
        "g": 0x22, "h": 0x23, "i": 0x17, "j": 0x24, "k": 0x25, "l": 0x26,
        "m": 0x32, "n": 0x31, "o": 0x18, "p": 0x19, "q": 0x10, "r": 0x13,
        "s": 0x1F, "t": 0x14, "u": 0x16, "v": 0x2F, "w": 0x11, "x": 0x2D,
        "y": 0x15, "z": 0x2C,
        "A": 0x1E, "B": 0x30, "C": 0x2E, "D": 0x20, "E": 0x12, "F": 0x21,
        "G": 0x22, "H": 0x23, "I": 0x17, "J": 0x24, "K": 0x25, "L": 0x26,
        "M": 0x32, "N": 0x31, "O": 0x18, "P": 0x19, "Q": 0x10, "R": 0x13,
        "S": 0x1F, "T": 0x14, "U": 0x16, "V": 0x2F, "W": 0x11, "X": 0x2D,
        "Y": 0x15, "Z": 0x2C
    ]

    private static let symbolKeycodes: [Character: UInt32] = [
        "1": 0x02, "2": 0x03, "3": 0x04, "4": 0x05, "5": 0x06,
        "6": 0x07, "7": 0x08, "8": 0x09, "9": 0x0A, "0": 0x0B,
        "!": 0x02, "@": 0x03, "#": 0x04, "$": 0x05, "%": 0x06,
        "^": 0x07, "&": 0x08, "*": 0x09, "(": 0x0A, ")": 0x0B,
        "-": 0x0C, "_": 0x0C, "=": 0x0D, "+": 0x0D,
        "[": 0x1A, "{": 0x1A, "]": 0x1B, "}": 0x1B,
        "\\": 0x2B, "|": 0x2B,
        ";": 0x27, ":": 0x27, "'": 0x28, "\"": 0x28,
        ",": 0x33, "<": 0x33, ".": 0x34, ">": 0x34,
        "/": 0x35, "?": 0x35, "`": 0x29, "~": 0x29,
        " ": 0x39
    ]

    private static let namedKeycodes: [UInt32: UInt32] = [
        0xFF1B: 0x01, // Escape
        0xFF08: 0x0E, // BackSpace
        0xFF09: 0x0F, // Tab
        0xFF0D: 0x1C, // Return
        0xFFFF: 0xE053, // Delete
        0xFF50: 0xE047, // Home
        0xFF57: 0xE04F, // End
        0xFF55: 0xE049, // Page Up
        0xFF56: 0xE051, // Page Down
        0xFF51: 0xE04B, // Left
        0xFF52: 0xE048, // Up
        0xFF53: 0xE04D, // Right
        0xFF54: 0xE050, // Down
        0xFFE1: 0x2A, // Shift_L
        0xFFE2: 0x36, // Shift_R
        0xFFE3: 0x1D, // Control_L
        0xFFE5: 0x3A, // Caps_Lock
        0xFFE9: 0x38, // Alt_L
        0xFFEB: 0xE05B, // Super_L
        0xFFBE: 0x3B, 0xFFBF: 0x3C, 0xFFC0: 0x3D, 0xFFC1: 0x3E,
        0xFFC2: 0x3F, 0xFFC3: 0x40, 0xFFC4: 0x41, 0xFFC5: 0x42,
        0xFFC6: 0x43, 0xFFC7: 0x44, 0xFFC8: 0x57, 0xFFC9: 0x58
    ]
}

/// Parses a QEMU LED State rectangle payload. The pseudo-encoding carries one byte.
enum RFBQEMULedStateRect {
    static let encoding: Int32 = -261

    static func parse(encoding: Int32, payload: Data) -> UInt8? {
        guard encoding == Self.encoding, payload.count == 1 else { return nil }
        return payload[payload.startIndex]
    }
}
