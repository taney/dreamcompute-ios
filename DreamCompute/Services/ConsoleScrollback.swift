import Foundation

/// Character-accurate terminal copy helpers and VNC OCR scrollback stitching.
enum ConsoleScrollback {
    /// Last `rows` lines of a terminal dump, matching the visible screen.
    static func screenText(fromAll all: String, rows: Int) -> String {
        let lines = splitLines(all)
        guard rows > 0, lines.count > rows else {
            return trimTrailingEmpty(lines).joined(separator: "\n")
        }
        return trimTrailingEmpty(Array(lines.suffix(rows))).joined(separator: "\n")
    }

    static func copyAllText(_ all: String) -> String {
        trimTrailingEmpty(splitLines(all)).joined(separator: "\n")
    }

    /// Merge a newly captured screen into a running scrollback cache.
    /// Overlapping suffix/prefix lines are collapsed so Shift+PgUp history is kept.
    static func stitch(existing: String, incoming: String) -> String {
        let left = trimTrailingEmpty(splitLines(existing))
        let right = trimTrailingEmpty(splitLines(incoming))
        if left.isEmpty { return right.joined(separator: "\n") }
        if right.isEmpty { return left.joined(separator: "\n") }
        if left == right { return left.joined(separator: "\n") }

        let maxOverlap = min(left.count, right.count)
        var overlap = 0
        if maxOverlap > 0 {
            for size in stride(from: maxOverlap, through: 1, by: -1) {
                if Array(left.suffix(size)) == Array(right.prefix(size)) {
                    overlap = size
                    break
                }
            }
        }
        if overlap == 0 {
            // Incoming may be an earlier page (user scrolled up).
            for size in stride(from: maxOverlap, through: 1, by: -1) {
                if Array(right.suffix(size)) == Array(left.prefix(size)) {
                    return (right + left.dropFirst(size)).joined(separator: "\n")
                }
            }
            if left.joined(separator: "\n").contains(right.joined(separator: "\n")) {
                return left.joined(separator: "\n")
            }
            return (left + right).joined(separator: "\n")
        }
        return (left + right.dropFirst(overlap)).joined(separator: "\n")
    }

    static func splitLines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
    }

    private static func trimTrailingEmpty(_ lines: [String]) -> [String] {
        var result = lines
        while result.last?.trimmingCharacters(in: .whitespaces).isEmpty == true {
            result.removeLast()
        }
        return result
    }
}

/// Post-process Vision OCR so monospace console glyphs stay Latin.
enum ConsoleOCRCleanup {
    static func cleanup(_ text: String) -> String {
        splitPreservingNewlines(text)
            .map(cleanupLine)
            .joined(separator: "\n")
    }

    static func cleanupLine(_ line: String) -> String {
        let latinCount = line.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII }.count
        let nonASCIILetterCount = line.unicodeScalars.filter {
            CharacterSet.letters.contains($0) && !$0.isASCII
        }.count
        guard latinCount >= nonASCIILetterCount else { return line }

        var output = ""
        output.reserveCapacity(line.count)
        for scalar in line.unicodeScalars {
            if let mapped = lookalikes[scalar] {
                output.unicodeScalars.append(mapped)
            } else {
                output.unicodeScalars.append(scalar)
            }
        }
        return output
    }

    private static func splitPreservingNewlines(_ text: String) -> [String] {
        ConsoleScrollback.splitLines(text)
    }

    /// Common Vision mistakes on light-on-dark `ls -l` output.
    private static let lookalikes: [Unicode.Scalar: Unicode.Scalar] = [
        "Р": "r", "р": "r",
        "Ш": "w", "ш": "w",
        "Н": "H",
        "В": "B",
        "С": "C", "с": "c",
        "А": "A", "а": "a",
        "Е": "E", "е": "e",
        "О": "O", "о": "o",
        "Т": "T",
        "Х": "X", "х": "x",
        "М": "M",
        "К": "K",
        "ę": "2", "Ę": "2",
        "ą": "6", "Ą": "6",
        "ł": "l", "Ł": "L",
        "ś": "s",
        "ć": "c",
        "ń": "n",
        "ó": "o",
        "ż": "z", "ź": "z"
    ]
}

final class VNCScrollbackCache {
    private(set) var screenText = ""
    private(set) var allText = ""

    func reset() {
        screenText = ""
        allText = ""
    }

    func ingest(screen: String) {
        let cleaned = ConsoleOCRCleanup.cleanup(screen)
        screenText = ConsoleScrollback.copyAllText(cleaned)
        allText = ConsoleScrollback.stitch(existing: allText, incoming: screenText)
    }
}
