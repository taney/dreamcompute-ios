import Foundation

struct RFBKeyStroke: Equatable {
    var keysym: UInt32
    var down: Bool
}

enum RFBKeyEvent {
    static let messageType: UInt8 = 4
    static let shiftL: UInt32 = 0xFFE1
    static let returnKey: UInt32 = 0xFF0D
    static let tab: UInt32 = 0xFF09
    static let backspace: UInt32 = 0xFF08
    static let escape: UInt32 = 0xFF1B
    static let paceNanoseconds: UInt64 = 12_000_000

    static let shiftedCharacters = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ!@#$%^&*()_+{}|:\"<>?~")

    static let namedKeysyms: [String: UInt32] = [
        "Escape": escape,
        "Tab": tab,
        "BackSpace": backspace,
        "Return": returnKey,
        "Delete": 0xFFFF,
        "Home": 0xFF50,
        "End": 0xFF57,
        "Page_Up": 0xFF55,
        "Page_Down": 0xFF56,
        "Left": 0xFF51,
        "Up": 0xFF52,
        "Right": 0xFF53,
        "Down": 0xFF54,
        "Control_L": 0xFFE3,
        "Alt_L": 0xFFE9,
        "Super_L": 0xFFEB,
        "Shift_L": shiftL,
        "Shift_R": 0xFFE2,
        "Caps_Lock": 0xFFE5,
        "F1": 0xFFBE, "F2": 0xFFBF, "F3": 0xFFC0, "F4": 0xFFC1,
        "F5": 0xFFC2, "F6": 0xFFC3, "F7": 0xFFC4, "F8": 0xFFC5,
        "F9": 0xFFC6, "F10": 0xFFC7, "F11": 0xFFC8, "F12": 0xFFC9
    ]

    static func packet(keysym: UInt32, down: Bool) -> Data {
        var data = Data([messageType, down ? 1 : 0, 0, 0])
        var bigEndian = keysym.bigEndian
        withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
        return data
    }

    static func packets(for strokes: [RFBKeyStroke]) -> [Data] {
        strokes.map { packet(keysym: $0.keysym, down: $0.down) }
    }

    static func normalize(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for character in text {
            switch character {
            case "\u{2018}", "\u{2019}", "\u{201A}", "\u{2032}":
                result.append("'")
            case "\u{201C}", "\u{201D}", "\u{201E}", "\u{2033}":
                result.append("\"")
            case "\u{2013}", "\u{2014}", "\u{2212}":
                result.append("-")
            default:
                result.append(character)
            }
        }
        return result
    }

    static func strokes(forText text: String) -> [RFBKeyStroke] {
        var result: [RFBKeyStroke] = []
        for character in normalize(text) {
            result.append(contentsOf: strokes(for: character))
        }
        return result
    }

    static func strokes(for character: Character) -> [RFBKeyStroke] {
        if character == "\n" || character == "\r" {
            return tap(returnKey)
        }
        if character == "\t" {
            return tap(tab)
        }
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else {
            return []
        }
        let value = scalar.value
        guard (0x20...0x7E).contains(value) else {
            return []
        }
        let keysym = UInt32(value)
        if shiftedCharacters.contains(character) {
            return [
                RFBKeyStroke(keysym: shiftL, down: true),
                RFBKeyStroke(keysym: keysym, down: true),
                RFBKeyStroke(keysym: keysym, down: false),
                RFBKeyStroke(keysym: shiftL, down: false)
            ]
        }
        return tap(keysym)
    }

    static func strokes(forNamedKey name: String, down: Bool) -> [RFBKeyStroke] {
        guard let keysym = namedKeysyms[name] else { return [] }
        return [RFBKeyStroke(keysym: keysym, down: down)]
    }

    static func tap(_ keysym: UInt32) -> [RFBKeyStroke] {
        [
            RFBKeyStroke(keysym: keysym, down: true),
            RFBKeyStroke(keysym: keysym, down: false)
        ]
    }
}

enum AppVersion {
    static var marketing: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.11"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "12"
    }

    static var display: String {
        "\(marketing) (\(build))"
    }
}
