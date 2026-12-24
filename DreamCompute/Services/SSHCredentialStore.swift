import Foundation
import Security

struct SSHLogin: Codable, Equatable {
    var host: String
    var port: Int
    var username: String
    var password: String
    var privateKey: String
    var passphrase: String
    var fallbackHosts: [String]

    static func defaults(for server: CloudServer) -> SSHLogin {
        let host = SSHHostSelection.preferredHost(for: server)
        return SSHLogin(
            host: host,
            port: 22,
            username: "ubuntu",
            password: "",
            privateKey: "",
            passphrase: "",
            fallbackHosts: SSHHostSelection.fallbackHosts(for: server, preferred: host)
        )
    }

    init(
        host: String,
        port: Int,
        username: String,
        password: String,
        privateKey: String,
        passphrase: String,
        fallbackHosts: [String] = []
    ) {
        self.host = host
        self.port = port
        self.username = username
        self.password = password
        self.privateKey = privateKey
        self.passphrase = passphrase
        self.fallbackHosts = fallbackHosts
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        host = try container.decode(String.self, forKey: .host)
        port = try container.decode(Int.self, forKey: .port)
        username = try container.decode(String.self, forKey: .username)
        password = try container.decode(String.self, forKey: .password)
        privateKey = try container.decode(String.self, forKey: .privateKey)
        passphrase = try container.decode(String.self, forKey: .passphrase)
        fallbackHosts = try container.decodeIfPresent([String].self, forKey: .fallbackHosts) ?? []
    }

    var usesKey: Bool {
        !privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

enum SSHCredentialStore {
    static let service = "co.taney.dreamcompute.ssh"

    static func save(_ login: SSHLogin, serverID: String) throws {
        let data = try JSONEncoder().encode(login)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: serverID
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainStoreError.unexpectedStatus(status)
        }
    }

    static func load(serverID: String) -> SSHLogin? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: serverID,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(SSHLogin.self, from: data)
    }

    static func delete(serverID: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: serverID
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func deleteAll() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        SecItemDelete(query as CFDictionary)
    }
}

enum SSHKeyImport {
    enum ImportError: LocalizedError, Equatable {
        case empty
        case pemNeedsConversion
        case unsupported

        var errorDescription: String? {
            switch self {
            case .empty:
                return "Paste an OpenSSH private key or enter a password."
            case .pemNeedsConversion:
                return "This looks like a PEM key from Horizon. Convert it with ssh-keygen -p -f key.pem -m openssh, then paste the OpenSSH private key."
            case .unsupported:
                return "Use an OpenSSH or PEM ed25519, RSA, or ECDSA private key, or password authentication."
            }
        }
    }

    static func looksLikePEM(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.contains("BEGIN RSA PRIVATE KEY")
            || trimmed.contains("BEGIN OPENSSH PRIVATE KEY")
            || trimmed.contains("BEGIN PRIVATE KEY")
            || trimmed.contains("BEGIN EC PRIVATE KEY")
    }

    static func normalized(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
