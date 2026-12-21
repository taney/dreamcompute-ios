import Foundation

enum ConsoleKeyboardAction: Equatable {
    case text(String)
    case namedKey(String)
}

enum ConsoleKeyboardInput {
    static func normalize(_ text: String) -> String {
        RFBKeyEvent.normalize(text)
    }

    static func actions(forInsert text: String) -> [ConsoleKeyboardAction] {
        var actions: [ConsoleKeyboardAction] = []
        var buffer = ""

        func flush() {
            if !buffer.isEmpty {
                actions.append(.text(buffer))
                buffer = ""
            }
        }

        for character in normalize(text) {
            if character == "\n" || character == "\r" {
                flush()
                actions.append(.namedKey("Return"))
            } else if character == "\t" {
                flush()
                actions.append(.namedKey("Tab"))
            } else {
                buffer.append(character)
            }
        }
        flush()
        return actions
    }

    static func deleteAction() -> ConsoleKeyboardAction {
        .namedKey("BackSpace")
    }
}
