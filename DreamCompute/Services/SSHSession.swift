import Citadel
import Crypto
import Foundation
import NIO
import NIOSSH

enum SSHSessionError: LocalizedError {
    case missingHost
    case missingCredentials
    case key(String)

    var errorDescription: String? {
        switch self {
        case .missingHost: return "Enter the instance IP or hostname."
        case .missingCredentials: return "Enter a password or paste an OpenSSH private key."
        case .key(let message): return message
        }
    }
}

/// Interactive SSH PTY session that feeds a terminal emulator.
final class SSHSession {
    var onOutput: ((Data) -> Void)?
    var onStatus: ((String) -> Void)?
    var onDiagnostic: ((String) -> Void)?
    var onClose: ((String) -> Void)?

    private var client: SSHClient?
    private var writer: TTYStdinWriter?
    private var runTask: Task<Void, Never>?
    private var keepaliveTask: Task<Void, Never>?
    private var cols = 80
    private var rows = 24
    private var quietConnect = false
    var isSocketActive: Bool { client?.isConnected == true && writer != nil }

    func connect(login: SSHLogin, quiet: Bool = false) {
        disconnect()
        quietConnect = quiet
        runTask = Task { [weak self] in
            await self?.run(login: login)
        }
    }

    func startKeepalives(interval: TimeInterval = SSHSessionLifecycle.keepaliveInterval) {
        keepaliveTask?.cancel()
        keepaliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard !Task.isCancelled else { break }
                await self?.sendKeepAlive()
            }
        }
    }

    func stopKeepalives() {
        keepaliveTask?.cancel()
        keepaliveTask = nil
    }

    func sendKeepAlive() async {
        guard let client, client.isConnected else { return }
        do {
            try await client.sendKeepAlive()
        } catch {
            onClose?("SSH session ended")
        }
    }

    func send(_ data: Data) {
        guard let writer else { return }
        Task {
            var buffer = ByteBufferAllocator().buffer(capacity: data.count)
            buffer.writeBytes(data)
            try? await writer.write(buffer)
        }
    }

    func resize(cols: Int, rows: Int) {
        self.cols = max(cols, 2)
        self.rows = max(rows, 2)
        guard let writer else { return }
        Task {
            try? await writer.changeSize(cols: self.cols, rows: self.rows, pixelWidth: 0, pixelHeight: 0)
        }
    }

    func disconnect() {
        stopKeepalives()
        runTask?.cancel()
        runTask = nil
        writer = nil
        let client = self.client
        self.client = nil
        Task {
            try? await client?.close()
        }
    }

    private func run(login: SSHLogin) async {
        do {
            let username = login.username.trimmingCharacters(in: .whitespacesAndNewlines)
            let hosts = candidateHosts(for: login)
            guard let first = hosts.first, !first.isEmpty else { throw SSHSessionError.missingHost }
            if !quietConnect {
                emit(SSHDiagnostics.connectingLine(login: login.withHost(first)))
            }
            onStatus?(quietConnect ? "Reconnecting…" : "Connecting \(username)@\(first):\(login.port)…")

            let authFactory = try authenticationFactory(for: login)
            var lastError: Error?
            var connected: SSHClient?
            var usedHost = first

            for host in hosts {
                if Task.isCancelled { throw CancellationError() }
                if host != first {
                    if !quietConnect {
                        emit("Retrying \(username)@\(host):\(login.port)...")
                    }
                    onStatus?("Trying \(host)…")
                }
                do {
                    var settings = SSHClientSettings(
                        host: host,
                        port: login.port,
                        authenticationMethod: authFactory,
                        hostKeyValidator: .acceptAnything()
                    )
                    settings.algorithms = .all
                    settings.connectTimeout = .seconds(12)
                    connected = try await SSHClient.connect(to: settings)
                    usedHost = host
                    break
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    lastError = error
                    emit("Failed \(host): \(SSHDiagnostics.detailedMessage(error))")
                    if !isRetryableNetworkError(error) {
                        throw error
                    }
                }
            }

            guard let client = connected else {
                throw lastError ?? SSHSessionError.missingHost
            }
            self.client = client
            if !quietConnect {
                emit("Authenticated to \(username)@\(usedHost):\(login.port)")
            }
            onStatus?("SSH connected")
            if !quietConnect {
                emit("Opening PTY xterm-256color \(cols)x\(rows)...")
            }
            startKeepalives()
            let request = SSHChannelRequestEvent.PseudoTerminalRequest(
                wantReply: true,
                term: "xterm-256color",
                terminalCharacterWidth: cols,
                terminalRowHeight: rows,
                terminalPixelWidth: 0,
                terminalPixelHeight: 0,
                terminalModes: SSHTerminalModes([.ECHO: 1, .ICANON: 1, .ISIG: 1])
            )
            try await client.withPTY(request) { inbound, outbound in
                self.writer = outbound
                for try await chunk in inbound {
                    if Task.isCancelled { break }
                    switch chunk {
                    case .stdout(let buffer), .stderr(let buffer):
                        var copy = buffer
                        if let bytes = copy.readBytes(length: copy.readableBytes) {
                            self.onOutput?(Data(bytes))
                        }
                    }
                }
            }
            writer = nil
            stopKeepalives()
            onClose?("SSH session ended")
        } catch is CancellationError {
            writer = nil
            stopKeepalives()
        } catch {
            writer = nil
            stopKeepalives()
            if quietConnect {
                onStatus?("Reconnect failed")
                onClose?("Reconnect failed")
            } else {
                let report = SSHDiagnostics.format(error, login: login)
                emit(report)
                onStatus?(SSHDiagnostics.headerStatus(for: error))
                onClose?(SSHDiagnostics.headerStatus(for: error))
            }
        }
    }

    private func candidateHosts(for login: SSHLogin) -> [String] {
        let primary = login.host.trimmingCharacters(in: .whitespacesAndNewlines)
        var hosts: [String] = []
        if !primary.isEmpty { hosts.append(primary) }
        for host in login.fallbackHosts {
            let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !hosts.contains(trimmed) {
                hosts.append(trimmed)
            }
        }
        return hosts
    }

    private func authenticationFactory(for login: SSHLogin) throws -> @Sendable () -> SSHAuthenticationMethod {
        let username = login.username.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = SSHKeyImport.normalized(login.privateKey)
        if !key.isEmpty {
            _ = try SSHKeyLoader.authentication(username: username, keyText: key, passphrase: login.passphrase)
            let passphrase = login.passphrase
            return {
                // Citadel authentication methods are single-use, so mint a fresh one per connect.
                (try? SSHKeyLoader.authentication(username: username, keyText: key, passphrase: passphrase))
                    ?? .passwordBased(username: username, password: "")
            }
        }
        guard !login.password.isEmpty else { throw SSHSessionError.missingCredentials }
        let password = login.password
        return {
            SSHAuthenticationMethod.custom(SSHPasswordAuthDelegate(username: username, password: password))
        }
    }

    private func emit(_ text: String) {
        let line = text.hasSuffix("\n") ? text : text + "\r\n"
        onDiagnostic?(line)
        onOutput?(Data(line.utf8))
    }

    private func isRetryableNetworkError(_ error: Error) -> Bool {
        if error is SSHSessionError { return false }
        if error is SSHClientError { return false }
        if error is AuthenticationFailed { return false }
        if error is NIOSSHError { return false }
        let text = (String(describing: error) + " " + error.localizedDescription).lowercased()
        return text.contains("timed out")
            || text.contains("timeout")
            || text.contains("unreachable")
            || text.contains("refused")
            || text.contains("no route")
            || text.contains("connection reset")
            || text.contains("network")
    }
}

private extension SSHLogin {
    func withHost(_ host: String) -> SSHLogin {
        var copy = self
        copy.host = host
        return copy
    }
}
