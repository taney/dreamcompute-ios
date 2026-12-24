import Foundation

/// Nova serial console over the existing native WebSocket bridge.
final class SerialConsoleSession: NSObject, ConsoleWebSocketSessionDelegate {
    var onOutput: ((Data) -> Void)?
    var onStatus: ((String) -> Void)?
    var onClose: ((String) -> Void)?

    private let socket = ConsoleWebSocketSession()

    override init() {
        super.init()
        socket.delegate = self
    }

    func connect(_ console: ParsedConsole) {
        onStatus?("Connecting serial console…")
        socket.connect(
            websocketURL: console.websocketURL,
            consoleURL: console.originalURL,
            token: console.token,
            protocols: ["binary", "base64"]
        )
    }

    func send(_ data: Data) {
        socket.send(data)
    }

    func disconnect() {
        socket.disconnect()
    }

    func consoleWebSocketDidOpen(protocolName: String) {
        onStatus?("Serial console connected")
    }

    func consoleWebSocketDidReceive(data: Data) {
        onOutput?(data)
    }

    func consoleWebSocketDidReceive(text: String) {
        if let decoded = Data(base64Encoded: text) {
            onOutput?(decoded)
        } else {
            onOutput?(Data(text.utf8))
        }
    }

    func consoleWebSocketDidClose(code: Int, reason: String, detail: String?) {
        onClose?(ConsoleWebSocketBridge.closeStatus(code: code, reason: reason, detail: detail))
    }

    func consoleWebSocketDidUpdateStatus(_ text: String) {
        onStatus?(text)
    }
}

enum DemoTerminal {
    static func banner(server: CloudServer, kind: String) -> String {
        """
        DreamCompute demo \(kind) · \(server.name)\r
        Ubuntu 24.04.1 LTS\r
        \r
        Last login: Thu Dec 24 16:00 from 203.0.113.8\r

        """
    }

    static func history(server: CloudServer) -> String {
        """
        ubuntu@\(server.name):~$ uname -a\r
        Linux \(server.name) 6.8.0 x86_64\r
        ubuntu@\(server.name):~$ ls -l\r
        total 28\r
        drwxr-xr-x  2 root root  api\r
        drwxr-xr-x  4 root root  backups\r
        -rw-r--r--  1 root root  config\r
        -rw-r--r--  1 root root  hostkey.ser\r

        """
    }

    static func response(for command: String, server: CloudServer) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "ubuntu@\(server.name):~$ "
        }
        if trimmed == "uname -a" {
            return "Linux \(server.name) 6.8.0-51-generic #52-Ubuntu SMP x86_64 GNU/Linux\r\nubuntu@\(server.name):~$ "
        }
        if trimmed == "ls -l" || trimmed == "ls -la" {
            return """
            total 28\r
            drwxr-xr-x 2 root root 4096 Dec 23 13:01 api\r
            drwxr-xr-x 4 root root 4096 Dec 21 20:26 backups\r
            -rw-r--r-- 1 root root   62 Dec 21 20:26 config.configurable\r
            -rw-r--r-- 1 root root 1935 Dec 21 20:26 hostkey.ser\r
            ubuntu@\(server.name):~$ 
            """
        }
        if trimmed == "help" {
            return "Demo commands: uname -a, ls -l, help, clear\r\nubuntu@\(server.name):~$ "
        }
        if trimmed == "clear" {
            return "\u{1b}[2J\u{1b}[Hubuntu@\(server.name):~$ "
        }
        return "\(trimmed): command output kept in scrollback\r\nubuntu@\(server.name):~$ "
    }
}
