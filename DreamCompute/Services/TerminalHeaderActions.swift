import CoreGraphics
import Foundation

/// Horizontal chrome metrics for the SSH/serial terminal on compact and Duo widths.
enum TerminalChromeLayout {
    static let headerLeadingPadding: CGFloat = 16
    static let headerTrailingPadding: CGFloat = 12
    static let terminalHorizontalPadding: CGFloat = 12
    static let accessoryHorizontalPadding: CGFloat = 12

    static func contentWidth(
        containerWidth: CGFloat,
        safeLeading: CGFloat,
        safeTrailing: CGFloat,
        innerPadding: CGFloat
    ) -> CGFloat {
        max(0, containerWidth - safeLeading - safeTrailing - (innerPadding * 2))
    }

    static func columns(contentWidth: CGFloat, cellWidth: CGFloat) -> Int {
        guard cellWidth > 0 else { return 80 }
        return max(2, Int((contentWidth / cellWidth).rounded(.down)))
    }
}

/// Top-bar Copy / Paste menus for the SSH and serial terminals.
enum TerminalHeaderActions {
    static let copyButtonTitle = "Copy"
    static let pasteButtonTitle = "Paste"

    static let copyMenuItems = ["Copy Screen", "Copy All", "Copy Error"]
    static let pasteMenuItems = ["Paste", "Paste & Run"]

    enum CopyKind: String, CaseIterable {
        case screen = "Copy Screen"
        case all = "Copy All"
        case error = "Copy Error"
    }

    enum PasteKind: String, CaseIterable {
        case paste = "Paste"
        case pasteAndRun = "Paste & Run"

        var pressesEnter: Bool { self == .pasteAndRun }
    }

    enum PasteOutcome: Equatable {
        case send(String)
        case emptyClipboard
        case notConnected
    }

    static func isSessionReady(status: String, isDemo: Bool, kind: TerminalTransportKind) -> Bool {
        if isDemo { return true }
        switch kind {
        case .ssh:
            return status == "SSH connected"
        case .serial:
            return status == "Serial console connected"
        }
    }

    static func pasteOutcome(
        clipboard: String?,
        pressEnter: Bool,
        status: String,
        isDemo: Bool,
        kind: TerminalTransportKind
    ) -> PasteOutcome {
        guard isSessionReady(status: status, isDemo: isDemo, kind: kind) else {
            return .notConnected
        }
        let text = clipboard ?? ""
        guard !text.isEmpty else { return .emptyClipboard }
        return .send(payload(for: text, pressEnter: pressEnter))
    }

    /// Paste sends clipboard text unchanged. Paste & Run appends a carriage return
    /// unless the clipboard already ends with a newline.
    static func payload(for text: String, pressEnter: Bool) -> String {
        guard pressEnter else { return text }
        if text.hasSuffix("\r") || text.hasSuffix("\n") {
            return text
        }
        return text + "\r"
    }

    static func toast(for outcome: PasteOutcome, pressEnter: Bool) -> String {
        switch outcome {
        case .send(let text):
            let count = text.trimmingCharacters(in: CharacterSet(charactersIn: "\r\n")).count
            return pressEnter ? "Pasted \(count) chars and ran" : "Pasted \(count) chars"
        case .emptyClipboard:
            return "Clipboard is empty"
        case .notConnected:
            return "Session is not connected"
        }
    }

    static func copyToast(for text: String) -> String {
        text.isEmpty ? "Nothing to copy" : "Copied \(text.count) chars"
    }
}
