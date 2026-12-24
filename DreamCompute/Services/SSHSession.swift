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
    var onClose: ((String) -> Void)?

    private var client: SSHClient?
    private var writer: TTYStdinWriter?
    private var runTask: Task<Void, Never>?
    private var cols = 80
    private var rows = 24

    func connect(login: SSHLogin) {
        disconnect()
        runTask = Task { [weak self] in
            await self?.run(login: login)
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
            let host = login.host.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !host.isEmpty else { throw SSHSessionError.missingHost }
            onStatus?("Connecting SSH \(login.username)@\(host)…")
            let auth = try authentication(for: login)
            var settings = SSHClientSettings(
                host: host,
                port: login.port,
                authenticationMethod: { auth },
                hostKeyValidator: .acceptAnything()
            )
            settings.algorithms = .all
            let client = try await SSHClient.connect(to: settings)
            self.client = client
            onStatus?("SSH connected")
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
            onClose?("SSH session ended")
        } catch is CancellationError {
            onClose?("SSH closed")
        } catch {
            onClose?(error.localizedDescription)
        }
    }

    private func authentication(for login: SSHLogin) throws -> SSHAuthenticationMethod {
        let username = login.username.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = SSHKeyImport.normalized(login.privateKey)
        if !key.isEmpty {
            if key.contains("BEGIN RSA PRIVATE KEY") || key.contains("BEGIN PRIVATE KEY") {
                throw SSHSessionError.key(SSHKeyImport.ImportError.pemNeedsConversion.localizedDescription)
            }
            let passphrase = login.passphrase.data(using: .utf8)
            let decryption = (passphrase?.isEmpty == false) ? passphrase : nil
            if let type = try? SSHKeyDetection.detectPrivateKeyType(from: key) {
                switch type {
                case .ed25519:
                    let privateKey = try Curve25519.Signing.PrivateKey(sshEd25519: key, decryptionKey: decryption)
                    return .ed25519(username: username, privateKey: privateKey)
                case .rsa:
                    let privateKey = try Insecure.RSA.PrivateKey(sshRsa: key, decryptionKey: decryption)
                    return .rsa(username: username, privateKey: privateKey)
                default:
                    throw SSHSessionError.key(SSHKeyImport.ImportError.unsupported.localizedDescription)
                }
            }
            if let ed = try? Curve25519.Signing.PrivateKey(sshEd25519: key, decryptionKey: decryption) {
                return .ed25519(username: username, privateKey: ed)
            }
            if let rsa = try? Insecure.RSA.PrivateKey(sshRsa: key, decryptionKey: decryption) {
                return .rsa(username: username, privateKey: rsa)
            }
            throw SSHSessionError.key(SSHKeyImport.ImportError.unsupported.localizedDescription)
        }
        guard !login.password.isEmpty else { throw SSHSessionError.missingCredentials }
        return .passwordBased(username: username, password: login.password)
    }
}
