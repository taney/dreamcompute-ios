import CCryptoBoringSSL
import BigInt
import Foundation
import Crypto
import NIO
import NIOSSH

public struct InvalidOpenSSHKey: Error {
    public enum UnsupportedFeature: String {
        case multipleKeys, unsupportedPublicKeyType, unsupportedKDF, unsupportedCipher
    }

    let reason: String

    static let invalidUTF8String = InvalidOpenSSHKey(reason: "invalidUTF8String")
    static let missingPublicKeyBuffer = InvalidOpenSSHKey(reason: "missingPublicKeyBuffer")
    static let missingPrivateKeyBuffer = InvalidOpenSSHKey(reason: "missingPrivateKeyBuffer")
    static let missingPublicKeyInPrivateKey = InvalidOpenSSHKey(reason: "missingPublicKeyInPrivateKey")
    static let missingComment = InvalidOpenSSHKey(reason: "missingComment")
    static let invalidCheck = InvalidOpenSSHKey(reason: "invalidCheck")
    static let invalidPublicKeyInPrivateKey = InvalidOpenSSHKey(reason: "invalidPublicKeyInPrivateKey")
    static let invalidLayout = InvalidOpenSSHKey(reason: "invalidLayout")
    static let invalidPadding = InvalidOpenSSHKey(reason: "invalidPadding")
    static let invalidOpenSSHBoundary = InvalidOpenSSHKey(reason: "invalidOpenSSHBoundary")
    static let invalidBase64Payload = InvalidOpenSSHKey(reason: "invalidBase64Payload")
    static let invalidOpenSSHPrefix = InvalidOpenSSHKey(reason: "invalidOpenSSHPrefix")
    static func unsupportedFeature(_ feature: UnsupportedFeature) -> InvalidOpenSSHKey {
        InvalidOpenSSHKey(reason: "UnsupportedFeature: \(feature.rawValue)")
    }
    static let invalidPublicKeyPrefix = InvalidOpenSSHKey(reason: "invalidPublicKeyPrefix")
    static let invalidOrUnsupportedBCryptConfig = InvalidOpenSSHKey(reason: "invalidOrUnsupportedBCryptConfig")
    static let unexpectedKDFNoneOptions = InvalidOpenSSHKey(reason: "unexpectedKDFNoneOptions")
}

public typealias InvalidKey = InvalidOpenSSHKey

extension Curve25519.Signing.PublicKey: ByteBufferConvertible {
    static func read(consuming buffer: inout ByteBuffer) throws -> Curve25519.Signing.PublicKey {
        guard var publicKeyBuffer = buffer.readSSHBuffer() else {
            throw InvalidOpenSSHKey.missingPublicKeyBuffer
        }
        
        return try self.init(rawRepresentation: publicKeyBuffer.readBytes(length: publicKeyBuffer.readableBytes)!)
    }
    
    @discardableResult
    func write(to buffer: inout ByteBuffer) -> Int {
        buffer.writeData(self.rawRepresentation)
    }
}

extension Curve25519.Signing.PrivateKey: OpenSSHPrivateKey {
    typealias PublicKey = Curve25519.Signing.PublicKey
    static var publicKeyPrefix: String { "ssh-ed25519" }
    static var privateKeyPrefix: String { "ssh-ed25519" }
    static var keyType: OpenSSH.KeyType { .sshED25519 }
    
    /// Creates a new Curve25519 private key from an OpenSSH private key string.
    /// - Parameters:
    ///  - key: The OpenSSH private key string.
    /// - decryptionKey: The key to decrypt the private key with, if any.
    public init(sshEd25519 data: Data, decryptionKey: Data? = nil) throws {
        if let string = String(data: data, encoding: .utf8) {
            try self.init(sshEd25519: string, decryptionKey: decryptionKey)
        } else {
            throw InvalidOpenSSHKey.invalidUTF8String
        }
    }
    
    /// Creates a new Curve25519 private key from an OpenSSH private key string.
    /// - Parameters:
    ///  - key: The OpenSSH private key string.
    /// - decryptionKey: The key to decrypt the private key with, if any.
    public init(sshEd25519 key: String, decryptionKey: Data? = nil) throws {
        self = try OpenSSH.PrivateKey<Curve25519.Signing.PrivateKey>.init(string: key, decryptionKey: decryptionKey).privateKey
    }
}

extension Insecure.RSA.PublicKey: ByteBufferConvertible {
    func write(to buffer: inout ByteBuffer) {
        let _: Int = self.write(to: &buffer)
    }
}

extension Insecure.RSA.PrivateKey: OpenSSHPrivateKey {
    typealias PublicKey = Insecure.RSA.PublicKey
    
    static var publicKeyPrefix: String { "ssh-rsa" }
    static var privateKeyPrefix: String { "ssh-rsa" }
    static var keyType: OpenSSH.KeyType { .sshRSA }
    
    /// Creates a new Curve25519 private key from an OpenSSH private key string.
    /// - Parameters:
    ///  - key: The OpenSSH private key string.
    /// - decryptionKey: The key to decrypt the private key with, if any.
    public convenience init(sshRsa data: Data, decryptionKey: Data? = nil) throws {
        if let string = String(data: data, encoding: .utf8) {
            try self.init(sshRsa: string, decryptionKey: decryptionKey)
        } else {
            throw InvalidOpenSSHKey.invalidUTF8String
        }
    }
    
    /// Creates a new Curve25519 private key from an OpenSSH private key string.
    /// - Parameters:
    ///  - key: The OpenSSH private key string.
    /// - decryptionKey: The key to decrypt the private key with, if any.
    public convenience init(sshRsa key: String, decryptionKey: Data? = nil) throws {
        let privateKey = try OpenSSH.PrivateKey<Insecure.RSA.PrivateKey>.init(string: key, decryptionKey: decryptionKey).privateKey
        let publicKey = privateKey.publicKey as! Insecure.RSA.PublicKey
        
        // Copy, so that our values stored in `privateKey` aren't freed when exciting the initializers scope
        let modulus = CCryptoBoringSSL_BN_new()!
        let publicExponent = CCryptoBoringSSL_BN_new()!
        let privateExponent = CCryptoBoringSSL_BN_new()!
        
        CCryptoBoringSSL_BN_copy(modulus, publicKey.modulus)
        CCryptoBoringSSL_BN_copy(publicExponent, publicKey.publicExponent)
        CCryptoBoringSSL_BN_copy(privateExponent, privateKey.privateExponent)
        
        self.init(privateExponent: privateExponent, publicExponent: publicExponent, modulus: modulus)
    }

    /// Parses PKCS#1 (`BEGIN RSA PRIVATE KEY`) and PKCS#8 (`BEGIN PRIVATE KEY`) PEM.
    public convenience init(pemRepresentation pem: String) throws {
        let bytes = Array(pem.utf8)
        guard let bio = CCryptoBoringSSL_BIO_new_mem_buf(bytes, bytes.count) else {
            throw RSAError(message: "invalid PEM")
        }
        defer { CCryptoBoringSSL_BIO_free(bio) }

        let parsedRSA: OpaquePointer?
        if pem.contains("BEGIN RSA PRIVATE KEY") {
            parsedRSA = CCryptoBoringSSL_PEM_read_bio_RSAPrivateKey(bio, nil, nil, nil)
        } else {
            guard let pkey = CCryptoBoringSSL_PEM_read_bio_PrivateKey(bio, nil, nil, nil) else {
                throw RSAError(message: "invalid PEM")
            }
            defer { CCryptoBoringSSL_EVP_PKEY_free(pkey) }
            parsedRSA = CCryptoBoringSSL_EVP_PKEY_get1_RSA(pkey)
        }
        guard let parsedRSA else {
            throw RSAError(message: "invalid PEM")
        }
        defer { CCryptoBoringSSL_RSA_free(parsedRSA) }

        var n: UnsafePointer<BIGNUM>?
        var e: UnsafePointer<BIGNUM>?
        var d: UnsafePointer<BIGNUM>?
        CCryptoBoringSSL_RSA_get0_key(parsedRSA, &n, &e, &d)
        guard let n, let e, let d else {
            throw RSAError(message: "invalid PEM")
        }

        let modulus = CCryptoBoringSSL_BN_dup(n)!
        let publicExponent = CCryptoBoringSSL_BN_dup(e)!
        let privateExponent = CCryptoBoringSSL_BN_dup(d)!
        self.init(privateExponent: privateExponent, publicExponent: publicExponent, modulus: modulus)
    }
}
