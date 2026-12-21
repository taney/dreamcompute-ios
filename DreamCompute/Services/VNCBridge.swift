import Foundation
import Network

enum VNCBridgeError: LocalizedError {
    case alreadyRunning
    case failedToBind
    case invalidPort

    var errorDescription: String? {
        switch self {
        case .alreadyRunning: return "The local VNC bridge is already running."
        case .failedToBind: return "Could not bind a local TCP port for the VNC bridge."
        case .invalidPort: return "The local VNC bridge port is invalid."
        }
    }
}

@MainActor
final class VNCBridge: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var port: UInt16 = 0
    @Published private(set) var statusText = "Idle"
    @Published private(set) var bytesRelayed: Int = 0

    private var listener: NWListener?
    private var connections: [ObjectIdentifier: BridgeConnection] = [:]
    private var websocketURL: URL?

    func start(websocketURL: URL, preferredPort: UInt16 = 5901) async throws {
        if isRunning { throw VNCBridgeError.alreadyRunning }
        self.websocketURL = websocketURL
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredInterfaceType = .loopback

        let ports: [UInt16] = [preferredPort, 5902, 5903, 5904, 5905, 0]
        var lastError: Error = VNCBridgeError.failedToBind
        for candidate in ports {
            do {
                try await bind(port: candidate, parameters: parameters)
                return
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for connection in connections.values {
            connection.cancel()
        }
        connections.removeAll()
        isRunning = false
        port = 0
        statusText = "Stopped"
    }

    private func bind(port candidate: UInt16, parameters: NWParameters) async throws {
        let nwPort: NWEndpoint.Port
        if candidate == 0 {
            nwPort = .any
        } else if let value = NWEndpoint.Port(rawValue: candidate) {
            nwPort = value
        } else {
            throw VNCBridgeError.invalidPort
        }

        let listener = try NWListener(using: parameters, on: nwPort)
        self.listener = listener

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var resumed = false
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        let bound = listener.port?.rawValue ?? candidate
                        self.port = bound
                        self.isRunning = true
                        self.statusText = "Listening on 127.0.0.1:\(bound)"
                        if !resumed {
                            resumed = true
                            continuation.resume()
                        }
                    case .failed(let error):
                        self.statusText = "Bridge failed: \(error.localizedDescription)"
                        if !resumed {
                            resumed = true
                            continuation.resume(throwing: error)
                        }
                    case .cancelled:
                        self.isRunning = false
                    default:
                        break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in
                    self?.accept(connection)
                }
            }
            listener.start(queue: .global(qos: .userInitiated))
        }
    }

    private func accept(_ connection: NWConnection) {
        guard let websocketURL else { return }
        let bridge = BridgeConnection(tcp: connection, websocketURL: websocketURL) { [weak self] count in
            Task { @MainActor in
                self?.bytesRelayed += count
            }
        } onClose: { [weak self] id in
            Task { @MainActor in
                self?.connections.removeValue(forKey: id)
            }
        }
        connections[ObjectIdentifier(bridge)] = bridge
        statusText = "Client connected on 127.0.0.1:\(port)"
        bridge.start()
    }
}

private final class BridgeConnection {
    private let tcp: NWConnection
    private let websocketURL: URL
    private var webSocket: URLSessionWebSocketTask?
    private var session: URLSession?
    private var subprotocol: BridgeSubprotocol = .binary
    private let onBytes: (Int) -> Void
    private let onClose: (ObjectIdentifier) -> Void
    private var closed = false

    init(
        tcp: NWConnection,
        websocketURL: URL,
        onBytes: @escaping (Int) -> Void,
        onClose: @escaping (ObjectIdentifier) -> Void
    ) {
        self.tcp = tcp
        self.websocketURL = websocketURL
        self.onBytes = onBytes
        self.onClose = onClose
    }

    func start() {
        tcp.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.openWebSocket()
            case .failed, .cancelled:
                self.cancel()
            default:
                break
            }
        }
        tcp.start(queue: .global(qos: .userInitiated))
    }

    func cancel() {
        guard !closed else { return }
        closed = true
        tcp.cancel()
        webSocket?.cancel(with: .goingAway, reason: nil)
        session?.invalidateAndCancel()
        onClose(ObjectIdentifier(self))
    }

    private func openWebSocket() {
        let config = URLSessionConfiguration.ephemeral
        let session = URLSession(configuration: config)
        self.session = session
        var request = URLRequest(url: websocketURL)
        request.setValue("binary, base64", forHTTPHeaderField: "Sec-WebSocket-Protocol")
        let task = session.webSocketTask(with: request)
        self.webSocket = task
        task.resume()
        receiveTCP()
        receiveWebSocket()
    }

    private func receiveTCP() {
        tcp.receive(minimumIncompleteLength: 1, maximumLength: BridgeFraming.defaultChunkSize) { [weak self] data, _, isComplete, error in
            guard let self, !self.closed else { return }
            if let data, !data.isEmpty {
                let frames = BridgeFraming.encodeFrames(fromTCP: data, subprotocol: self.subprotocol)
                for frame in frames {
                    self.sendWebSocket(frame)
                }
                self.onBytes(data.count)
            }
            if isComplete || error != nil {
                self.cancel()
                return
            }
            self.receiveTCP()
        }
    }

    private func sendWebSocket(_ payload: Data) {
        guard let webSocket else { return }
        let message: URLSessionWebSocketTask.Message
        switch subprotocol {
        case .binary:
            message = .data(payload)
        case .base64:
            message = .string(String(data: payload, encoding: .utf8) ?? "")
        }
        webSocket.send(message) { [weak self] error in
            if error != nil {
                self?.cancel()
            }
        }
    }

    private func receiveWebSocket() {
        webSocket?.receive { [weak self] result in
            guard let self, !self.closed else { return }
            switch result {
            case .failure:
                self.cancel()
            case .success(let message):
                let payload: Data?
                switch message {
                case .data(let data):
                    payload = BridgeFraming.webSocketToTCPPayload(data, subprotocol: .binary)
                case .string(let text):
                    payload = BridgeFraming.webSocketToTCPPayload(Data(text.utf8), subprotocol: .base64)
                @unknown default:
                    payload = nil
                }
                if let payload, !payload.isEmpty {
                    self.tcp.send(content: payload, completion: .contentProcessed { [weak self] error in
                        if error != nil { self?.cancel() }
                    })
                    self.onBytes(payload.count)
                }
                self.receiveWebSocket()
            }
        }
    }
}
