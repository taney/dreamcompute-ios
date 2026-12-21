import Foundation

enum ConsoleKeyboardAction: Equatable {
    case text(String)
    case namedKey(String)
}

enum ConsoleKeyboardInput {
    static func actions(forInsert text: String) -> [ConsoleKeyboardAction] {
        var actions: [ConsoleKeyboardAction] = []
        var buffer = ""

        func flush() {
            if !buffer.isEmpty {
                actions.append(.text(buffer))
                buffer = ""
            }
        }

        for character in text {
            if character == "\n" || character == "\r" {
                flush()
                actions.append(.namedKey("Return"))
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
