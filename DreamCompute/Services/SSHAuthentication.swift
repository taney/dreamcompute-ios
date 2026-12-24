import Citadel
import Crypto
import CryptoKit
import Foundation
import NIO
import NIOSSH

final class SSHPasswordAuthDelegate: NIOSSHClientUserAuthenticationDelegate {
    private let username: String
    private let password: String
    private var offeredPassword = false
    private var offeredKeyboardInteractive = false

    init(username: String, password: String) {
        self.username = username
        self.password = password
    }

    func nextAuthenticationType(
        availableMethods: NIOSSHAvailableUserAuthenticationMethods,
        nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
    ) {
        if !offeredPassword && (availableMethods.contains(.password) || availableMethods == .all) {
            offeredPassword = true
            nextChallengePromise.succeed(
                NIOSSHUserAuthenticationOffer(
                    username: username,
                    serviceName: "ssh-connection",
                    offer: .password(.init(password: password))
                )
            )
            return
        }
        if !offeredKeyboardInteractive && (availableMethods.contains(.keyboardInteractive) || availableMethods == .all || !offeredPassword) {
            offeredKeyboardInteractive = true
            nextChallengePromise.succeed(
                NIOSSHUserAuthenticationOffer(
                    username: username,
                    serviceName: "ssh-connection",
                    offer: .keyboardInteractive(.init())
                )
            )
            return
        }
        if !offeredPassword {
            offeredPassword = true
            nextChallengePromise.succeed(
                NIOSSHUserAuthenticationOffer(
                    username: username,
                    serviceName: "ssh-connection",
                    offer: .password(.init(password: password))
                )
            )
            return
        }
        nextChallengePromise.succeed(nil)
    }

    func respondToKeyboardInteractiveChallenge(
        _ challenge: NIOSSHKeyboardInteractiveChallenge,
        responsePromise: EventLoopPromise<[String]>
    ) {
        let answers = challenge.prompts.map { prompt -> String in
            prompt.echo ? username : password
        }
        responsePromise.succeed(answers)
    }
}

enum SSHKeyLoader {
    static func authentication(username: String, keyText: String, passphrase: String) throws -> SSHAuthenticationMethod {
        let key = SSHKeyImport.normalized(keyText)
        let decryption = passphrase.data(using: .utf8)
        let decryptionKey = (decryption?.isEmpty == false) ? decryption : nil

        if key.contains("BEGIN OPENSSH PRIVATE KEY") {
            return try openSSH(username: username, key: key, decryptionKey: decryptionKey)
        }
        if SSHKeyImport.looksLikePEM(key) {
            return try pem(username: username, key: key)
        }
        throw SSHSessionError.key(SSHKeyImport.ImportError.unsupported.localizedDescription)
    }

    private static func openSSH(username: String, key: String, decryptionKey: Data?) throws -> SSHAuthenticationMethod {
        if let type = try? SSHKeyDetection.detectPrivateKeyType(from: key) {
            switch type {
            case .ed25519:
                let privateKey = try Curve25519.Signing.PrivateKey(sshEd25519: key, decryptionKey: decryptionKey)
                return .ed25519(username: username, privateKey: privateKey)
            case .rsa:
                let privateKey = try Insecure.RSA.PrivateKey(sshRsa: key, decryptionKey: decryptionKey)
                return .rsa(username: username, privateKey: privateKey)
            case .ecdsaP256:
                return .p256(username: username, privateKey: try SSHOpenSSHECDSA.p256(from: key, decryptionKey: decryptionKey))
            case .ecdsaP384:
                return .p384(username: username, privateKey: try SSHOpenSSHECDSA.p384(from: key, decryptionKey: decryptionKey))
            case .ecdsaP521:
                return .p521(username: username, privateKey: try SSHOpenSSHECDSA.p521(from: key, decryptionKey: decryptionKey))
            default:
                break
            }
        }
        if let ed = try? Curve25519.Signing.PrivateKey(sshEd25519: key, decryptionKey: decryptionKey) {
            return .ed25519(username: username, privateKey: ed)
        }
        if let rsa = try? Insecure.RSA.PrivateKey(sshRsa: key, decryptionKey: decryptionKey) {
            return .rsa(username: username, privateKey: rsa)
        }
        throw SSHSessionError.key(SSHKeyImport.ImportError.unsupported.localizedDescription)
    }

    private static func pem(username: String, key: String) throws -> SSHAuthenticationMethod {
        if key.contains("BEGIN RSA PRIVATE KEY") || key.contains("BEGIN PRIVATE KEY") {
            if let privateKey = try? Insecure.RSA.PrivateKey(pemRepresentation: key) {
                return .rsa(username: username, privateKey: privateKey)
            }
        }
        if let p256 = try? CryptoKit.P256.Signing.PrivateKey(pemRepresentation: key) {
            return .p256(username: username, privateKey: p256)
        }
        if let p384 = try? CryptoKit.P384.Signing.PrivateKey(pemRepresentation: key) {
            return .p384(username: username, privateKey: p384)
        }
        if let p521 = try? CryptoKit.P521.Signing.PrivateKey(pemRepresentation: key) {
            return .p521(username: username, privateKey: p521)
        }
        throw SSHSessionError.key("Could not parse the PEM private key. If it is passphrase-protected, decrypt it or convert it with ssh-keygen -p -m openssh.")
    }
}

enum SSHOpenSSHECDSA {
    static func p256(from key: String, decryptionKey: Data?) throws -> P256.Signing.PrivateKey {
        try P256.Signing.PrivateKey(rawRepresentation: scalar(from: key, expected: "ecdsa-sha2-nistp256", decryptionKey: decryptionKey))
    }

    static func p384(from key: String, decryptionKey: Data?) throws -> P384.Signing.PrivateKey {
        try P384.Signing.PrivateKey(rawRepresentation: scalar(from: key, expected: "ecdsa-sha2-nistp384", decryptionKey: decryptionKey))
    }

    static func p521(from key: String, decryptionKey: Data?) throws -> P521.Signing.PrivateKey {
        try P521.Signing.PrivateKey(rawRepresentation: scalar(from: key, expected: "ecdsa-sha2-nistp521", decryptionKey: decryptionKey))
    }

    private static func scalar(from key: String, expected: String, decryptionKey: Data?) throws -> Data {
        if decryptionKey != nil {
            throw SSHSessionError.key("Passphrase-protected ECDSA OpenSSH keys are not supported yet. Decrypt the key first.")
        }
        let trimmed = SSHKeyImport.normalized(key)
        let body = trimmed
            .replacingOccurrences(of: "-----BEGIN OPENSSH PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "-----END OPENSSH PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
        guard let data = Data(base64Encoded: body) else {
            throw SSHSessionError.key("The ECDSA OpenSSH private key is not valid base64.")
        }
        var offset = 0
        let magic = Array("openssh-key-v1\0".utf8)
        guard data.count > magic.count, Array(data.prefix(magic.count)) == magic else {
            throw SSHSessionError.key("The ECDSA key is not an OpenSSH private key.")
        }
        offset = magic.count
        let cipher = try readSSHString(data, offset: &offset)
        guard String(data: cipher, encoding: .utf8) == "none" else {
            throw SSHSessionError.key("This ECDSA OpenSSH key is encrypted. Remove the passphrase or convert it first.")
        }
        _ = try readSSHString(data, offset: &offset) // kdf
        _ = try readSSHString(data, offset: &offset) // kdf options
        guard try readUInt32(data, offset: &offset) == 1 else {
            throw SSHSessionError.key("The ECDSA OpenSSH key must contain exactly one key.")
        }
        _ = try readSSHString(data, offset: &offset) // public key blob
        let priv = try readSSHString(data, offset: &offset)
        var privOffset = 0
        let check0 = try readUInt32(priv, offset: &privOffset)
        let check1 = try readUInt32(priv, offset: &privOffset)
        guard check0 == check1 else {
            throw SSHSessionError.key("The ECDSA OpenSSH key checksum is invalid.")
        }
        let type = String(data: try readSSHString(priv, offset: &privOffset), encoding: .utf8)
        guard type == expected else {
            throw SSHSessionError.key("Expected \(expected) but found \(type ?? "unknown").")
        }
        _ = try readSSHString(priv, offset: &privOffset) // curve
        _ = try readSSHString(priv, offset: &privOffset) // public point
        var scalar = try readSSHString(priv, offset: &privOffset)
        if scalar.first == 0 { scalar.removeFirst() }
        return scalar
    }

    private static func readUInt32(_ data: Data, offset: inout Int) throws -> UInt32 {
        guard offset + 4 <= data.count else { throw SSHSessionError.key("The ECDSA OpenSSH key is truncated.") }
        let value = data[offset..<offset + 4].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        offset += 4
        return value
    }

    private static func readSSHString(_ data: Data, offset: inout Int) throws -> Data {
        let length = Int(try readUInt32(data, offset: &offset))
        guard offset + length <= data.count else { throw SSHSessionError.key("The ECDSA OpenSSH key is truncated.") }
        let slice = data.subdata(in: offset..<offset + length)
        offset += length
        return slice
    }
}
