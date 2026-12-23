import Foundation

enum ConsolePasteText {
    static func normalize(_ text: String) -> String {
        let unifiedNewlines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
        return RFBKeyEvent.normalize(unifiedNewlines)
    }
}

/// Formatting applied in the Paste as Typed sheet before any key is sent.
enum PasteAsTypedText {
    /// Strips leading and trailing whitespace and blank lines.
    static func trim(_ text: String) -> String {
        var lines = ConsolePasteText.normalize(text)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeFirst()
        }
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Collapses line breaks and tabs into single spaces.
    static func singleLine(_ text: String) -> String {
        ConsolePasteText.normalize(text)
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    static func applyingEnterSuffix(_ text: String, enabled: Bool) -> String {
        let normalized = ConsolePasteText.normalize(text)
        guard enabled, !normalized.hasSuffix("\n") else { return normalized }
        return normalized + "\n"
    }

    static func textToType(_ text: String, pressEnter: Bool) -> String {
        applyingEnterSuffix(text, enabled: pressEnter)
    }

    static func lineCount(_ text: String) -> Int {
        if text.isEmpty { return 0 }
        return text.split(separator: "\n", omittingEmptySubsequences: false).count
    }
}

enum RFBClientCutText {
    static let messageType: UInt8 = 6

    static func latin1Bytes(for text: String) -> Data {
        var bytes = Data()
        bytes.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            if scalar.value <= 0xFF {
                bytes.append(UInt8(scalar.value))
            } else {
                bytes.append(0x3F)
            }
        }
        return bytes
    }

    static func packet(text: String) -> Data {
        let payload = latin1Bytes(for: text)
        var data = Data([messageType, 0, 0, 0])
        var length = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
        data.append(payload)
        return data
    }
}

enum RFBServerCutText {
    static let messageType: UInt8 = 3

    static func packet(text: String) -> Data {
        let payload = RFBClientCutText.latin1Bytes(for: text)
        var data = Data([messageType, 0, 0, 0])
        var length = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
        data.append(payload)
        return data
    }

    /// Parses a classic ServerCutText message. Extended clipboard lengths are negative and return nil.
    static func parse(_ data: Data) -> String? {
        guard data.count >= 8, data[data.startIndex] == messageType else { return nil }
        let lengthOffset = data.startIndex + 4
        let length = data[lengthOffset..<data.startIndex + 8].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        if length & 0x8000_0000 != 0 { return nil }
        let payloadStart = data.startIndex + 8
        guard data.count >= 8 + Int(length) else { return nil }
        let payload = data[payloadStart..<payloadStart + Int(length)]
        return String(bytes: payload, encoding: .isoLatin1)
    }
}

enum ConsoleOCRText {
    struct Fragment: Equatable {
        var text: String
        var minX: Double
        var midY: Double
        var height: Double
    }

    /// Joins Vision lines without rewriting commands, hashes, or addresses.
    static func assemble(_ lines: [String]) -> String {
        lines
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// Groups Vision fragments into reading-order lines. Vision's origin is bottom-left.
    static func assemble(_ fragments: [Fragment]) -> String {
        let sorted = fragments.sorted { lhs, rhs in
            if abs(lhs.midY - rhs.midY) > 0.0001 { return lhs.midY > rhs.midY }
            return lhs.minX < rhs.minX
        }
        var rows: [[Fragment]] = []
        for fragment in sorted {
            if var row = rows.last, let anchor = row.first {
                let threshold = max(anchor.height, fragment.height, 0.01) * 0.55
                if abs(anchor.midY - fragment.midY) <= threshold {
                    row.append(fragment)
                    rows[rows.count - 1] = row
                    continue
                }
            }
            rows.append([fragment])
        }
        let lines = rows.map { row in
            row.sorted { $0.minX < $1.minX }
                .map { $0.text.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }
        return assemble(lines)
    }
}
