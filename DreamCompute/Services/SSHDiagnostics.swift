import Citadel
import Foundation
import NIO
import NIOSSH

enum SSHDiagnostics {
    static func connectingLine(login: SSHLogin) -> String {
        let method = login.usesKey ? "key" : "password/keyboard-interactive"
        return "Connecting to \(login.username)@\(login.host):\(login.port) (\(method))..."
    }

    static func format(_ error: Error, login: SSHLogin? = nil) -> String {
        var lines: [String] = []
        lines.append("SSH connection failed")
        if let login {
            lines.append("Target: \(login.username)@\(login.host):\(login.port)")
        }
        lines.append("Type: \(String(reflecting: type(of: error)))")
        lines.append("Message: \(detailedMessage(error))")
        if let hint = hint(for: error, login: login) {
            lines.append("Hint: \(hint)")
        }
        return lines.joined(separator: "\r\n")
    }

    static func headerStatus(for error: Error) -> String {
        let message = detailedMessage(error)
        if message.count <= 80 { return message }
        return String(message.prefix(77)) + "…"
    }

    static func detailedMessage(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription, !description.isEmpty {
            if description.hasPrefix("The operation couldn't be completed") {
                return "\(String(reflecting: type(of: error))): \(String(describing: error))"
            }
            return description
        }
        if let nioSSH = error as? NIOSSHError {
            return nioSSH.description
        }
        let described = String(describing: error)
        let localized = error.localizedDescription
        if localized.hasPrefix("The operation couldn't be completed") {
            return described.isEmpty ? localized : described
        }
        if described != localized && !described.isEmpty {
            return "\(localized) [\(described)]"
        }
        return localized
    }

    static func hint(for error: Error, login: SSHLogin?) -> String? {
        if let session = error as? SSHSessionError {
            switch session {
            case .missingHost:
                return "Pick the instance public IPv4 address, or type a reachable hostname."
            case .missingCredentials:
                return "DreamCompute Ubuntu images usually need the ubuntu user plus an SSH private key."
            case .key:
                return "Paste an OpenSSH private key (BEGIN OPENSSH PRIVATE KEY) or an unencrypted PEM key."
            }
        }
        if let client = error as? SSHClientError {
            switch client {
            case .unsupportedPasswordAuthentication:
                return "The server did not offer password authentication. Try keyboard-interactive or an SSH key."
            case .unsupportedPrivateKeyAuthentication:
                return "The server did not accept public-key authentication for this user."
            case .allAuthenticationOptionsFailed:
                return "Authentication was rejected. Check the username, password, and private key."
            default:
                break
            }
        }
        if error is AuthenticationFailed {
            return "The server rejected the credentials."
        }
        let text = (String(describing: error) + " " + error.localizedDescription).lowercased()
        if text.contains("connection refused") {
            return "Nothing accepted TCP port \(login?.port ?? 22). Confirm sshd is running and the security group allows SSH."
        }
        if text.contains("timed out") || text.contains("timeout") {
            return "The host did not respond. Prefer the public IPv4 address; private 10.x addresses are not reachable from iPhone."
        }
        if text.contains("network is unreachable") || text.contains("no route") || text.contains("host is down") {
            return "The selected address is not reachable from this iPhone. Use the public IPv4 address."
        }
        if text.contains("authentication") || text.contains("permission denied") {
            return "Ubuntu OpenSSH rejected the login. Use the ubuntu user and the matching key or password."
        }
        if login?.usesKey == true && text.contains("rsa") {
            return "RSA keys must sign with rsa-sha2-256 on Ubuntu 22.04/24.04. Ed25519 keys also work."
        }
        if SSHHostSelection.isIPv4(login?.host ?? "") && SSHHostSelection.isPrivateIPv4(login?.host ?? "") {
            return "This looks like a private address. Switch Host to the instance public IPv4."
        }
        return "Confirm the public IPv4, port 22, username ubuntu, and a password or OpenSSH/PEM private key."
    }
}
