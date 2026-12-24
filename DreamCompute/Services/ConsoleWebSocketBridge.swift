import Foundation

enum ConsoleWebSocketBridge {
    static let binaryProtocol = "binary"

    static func origin(for consoleURL: URL) -> String {
        let scheme = (consoleURL.scheme?.lowercased() == "http") ? "http" : "https"
        let host = consoleURL.host ?? ""
        if let port = consoleURL.port {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    static func makeRequest(
        websocketURL: URL,
        consoleURL: URL,
        token: String?,
        protocols: [String] = [binaryProtocol]
    ) -> URLRequest {
        var request = URLRequest(url: websocketURL)
        if !protocols.isEmpty {
            request.setValue(protocols.joined(separator: ", "), forHTTPHeaderField: "Sec-WebSocket-Protocol")
        }
        request.setValue(origin(for: consoleURL), forHTTPHeaderField: "Origin")
        if let token, !token.isEmpty {
            request.setValue("token=\(token)", forHTTPHeaderField: "Cookie")
        }
        return request
    }

    static func encodeFrame(_ data: Data) -> String {
        data.base64EncodedString()
    }

    static func decodeFrame(_ base64: String) -> Data? {
        Data(base64Encoded: base64)
    }

    static func closeStatus(code: Int, reason: String, detail: String? = nil) -> String {
        var parts = ["Closed (\(code))"]
        if !reason.isEmpty {
            parts.append(reason)
        }
        if let detail, !detail.isEmpty {
            parts.append(detail)
        }
        return parts.joined(separator: " · ")
    }
}

protocol ConsoleWebSocketSessionDelegate: AnyObject {
    func consoleWebSocketDidOpen(protocolName: String)
    func consoleWebSocketDidReceive(data: Data)
    func consoleWebSocketDidReceive(text: String)
    func consoleWebSocketDidClose(code: Int, reason: String, detail: String?)
    func consoleWebSocketDidUpdateStatus(_ text: String)
}

final class ConsoleWebSocketSession: NSObject, URLSessionWebSocketDelegate {
    weak var delegate: ConsoleWebSocketSessionDelegate?

    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var generation = 0
    private var opened = false

    var isOpen: Bool { opened && task?.state == .running }

    func connect(
        websocketURL: URL,
        consoleURL: URL,
        token: String?,
        protocols: [String] = [ConsoleWebSocketBridge.binaryProtocol]
    ) {
        disconnect(code: 1000, reason: "replaced")
        generation += 1
        let current = generation
        opened = false

        let request = ConsoleWebSocketBridge.makeRequest(
            websocketURL: websocketURL,
            consoleURL: consoleURL,
            token: token,
            protocols: protocols
        )
        let configuration = URLSessionConfiguration.default
        configuration.httpCookieStorage = HTTPCookieStorage.shared
        configuration.httpShouldSetCookies = true
        if let cookie = ConsoleSessionAuth.tokenCookie(for: consoleURL) {
            HTTPCookieStorage.shared.setCookie(cookie)
        }

        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        let task = session.webSocketTask(with: request)
        self.session = session
        self.task = task
        delegate?.consoleWebSocketDidUpdateStatus("Connecting native binary WebSocket…")
        task.resume()
        receiveLoop(generation: current)
    }

    func send(_ data: Data) {
        guard let task, task.state == .running else { return }
        task.send(.data(data)) { [weak self] error in
            guard let self, let error else { return }
            DispatchQueue.main.async {
                self.fail(code: 1006, reason: error.localizedDescription, detail: self.httpDetail())
            }
        }
    }

    func disconnect(code: Int = 1000, reason: String = "client closed") {
        generation += 1
        opened = false
        let closeCode = URLSessionWebSocketTask.CloseCode(rawValue: code) ?? .normalClosure
        task?.cancel(with: closeCode, reason: reason.data(using: .utf8))
        task = nil
        session?.invalidateAndCancel()
        session = nil
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        DispatchQueue.main.async {
            guard webSocketTask === self.task else { return }
            self.opened = true
            let name = (`protocol`?.isEmpty == false) ? `protocol`! : ConsoleWebSocketBridge.binaryProtocol
            self.delegate?.consoleWebSocketDidOpen(protocolName: name)
            self.delegate?.consoleWebSocketDidUpdateStatus("WebSocket open · handshaking RFB…")
        }
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        let reasonText = reason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        DispatchQueue.main.async {
            guard webSocketTask === self.task else { return }
            self.fail(code: closeCode.rawValue, reason: reasonText, detail: self.httpDetail())
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        DispatchQueue.main.async {
            guard task === self.task else { return }
            self.fail(code: 1006, reason: error.localizedDescription, detail: self.httpDetail())
        }
    }

    private func receiveLoop(generation: Int) {
        task?.receive { [weak self] result in
            guard let self else { return }
            DispatchQueue.main.async {
                guard generation == self.generation else { return }
                switch result {
                case .success(.data(let data)):
                    self.delegate?.consoleWebSocketDidReceive(data: data)
                    self.receiveLoop(generation: generation)
                case .success(.string(let text)):
                    self.delegate?.consoleWebSocketDidReceive(text: text)
                    self.receiveLoop(generation: generation)
                case .failure(let error):
                    self.fail(code: 1006, reason: error.localizedDescription, detail: self.httpDetail())
                @unknown default:
                    self.fail(code: 1006, reason: "Unknown WebSocket frame", detail: self.httpDetail())
                }
            }
        }
    }

    private func fail(code: Int, reason: String, detail: String?) {
        guard task != nil || opened else { return }
        opened = false
        let status = ConsoleWebSocketBridge.closeStatus(code: code, reason: reason, detail: detail)
        delegate?.consoleWebSocketDidClose(code: code, reason: reason, detail: detail)
        delegate?.consoleWebSocketDidUpdateStatus(status)
        task = nil
        session?.finishTasksAndInvalidate()
        session = nil
    }

    private func httpDetail() -> String? {
        guard let response = task?.response as? HTTPURLResponse else { return nil }
        return "HTTP \(response.statusCode)"
    }
}
