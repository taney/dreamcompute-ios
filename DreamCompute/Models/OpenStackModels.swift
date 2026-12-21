import Foundation

struct AuthEndpoint: Equatable {
    static let defaultKeystone = "https://iad2.dreamcompute.com:5000/v3"
    static let alternateKeystone = "https://iad2.dream.io:5000/v3"
    static let fallbackNova = "https://iad2.dreamcompute.com:8774/v2.1"
    static let horizonLogin = "https://iad2.dreamcompute.com/auth/login/?next=/"
    static let defaultDomain = "Default"

    var keystoneURL: String
    var domain: String
    var projectName: String
    var projectID: String
    var projectDomain: String

    static let `default` = AuthEndpoint(
        keystoneURL: AuthEndpoint.defaultKeystone,
        domain: AuthEndpoint.defaultDomain,
        projectName: "",
        projectID: "",
        projectDomain: ""
    )
}

struct StoredCredentials: Codable, Equatable {
    var username: String
    var password: String
    var keystoneURL: String
    var domain: String
    var projectName: String
    var projectID: String
    var projectDomain: String

    init(
        username: String,
        password: String,
        keystoneURL: String,
        domain: String,
        projectName: String,
        projectID: String,
        projectDomain: String = ""
    ) {
        self.username = username
        self.password = password
        self.keystoneURL = keystoneURL
        self.domain = domain
        self.projectName = projectName
        self.projectID = projectID
        self.projectDomain = projectDomain
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        username = try container.decode(String.self, forKey: .username)
        password = try container.decode(String.self, forKey: .password)
        keystoneURL = try container.decode(String.self, forKey: .keystoneURL)
        domain = try container.decode(String.self, forKey: .domain)
        projectName = try container.decode(String.self, forKey: .projectName)
        projectID = try container.decode(String.self, forKey: .projectID)
        projectDomain = try container.decodeIfPresent(String.self, forKey: .projectDomain) ?? ""
    }
}

struct OpenStackProject: Identifiable, Equatable, Codable {
    var id: String
    var name: String
    var enabled: Bool
    var domainID: String?
}

struct CatalogEndpoint: Equatable {
    var interface: String
    var region: String?
    var url: URL
}

struct ComputeEndpoint: Equatable {
    var url: URL
    var region: String?
    var usedFallback: Bool
}

struct NovaAddress: Identifiable, Equatable, Hashable, Codable {
    var id: String { "\(kind.rawValue)-\(addr)" }
    var addr: String
    var version: Int
    var kind: Kind

    enum Kind: String, Codable {
        case floating
        case fixed
        case unknown
    }

    var isPublic: Bool { kind == .floating }
}

struct NovaFlavor: Equatable, Hashable, Codable {
    var id: String
    var name: String?
    var vcpus: Int?
    var ramMB: Int?
    var diskGB: Int?

    var summary: String {
        var parts: [String] = []
        if let name, !name.isEmpty { parts.append(name) }
        if parts.isEmpty { parts.append(id) }
        var specs: [String] = []
        if let vcpus { specs.append("\(vcpus) vCPU") }
        if let ramMB { specs.append("\(ramMB) MB") }
        if let diskGB { specs.append("\(diskGB) GB") }
        if !specs.isEmpty {
            parts.append(specs.joined(separator: " · "))
        }
        return parts.joined(separator: " · ")
    }
}

struct CloudServer: Identifiable, Equatable, Hashable {
    var id: String
    var name: String
    var status: String
    var taskState: String?
    var availabilityZone: String?
    var addresses: [NovaAddress]
    var flavor: NovaFlavor
    var imageName: String?
    var created: String?

    var regionLabel: String {
        availabilityZone ?? "iad2"
    }

    var publicIPs: [String] {
        addresses.filter { $0.kind == .floating }.map(\.addr)
    }

    var privateIPs: [String] {
        addresses.filter { $0.kind != .floating }.map(\.addr)
    }

    var primaryAddress: String? {
        publicIPs.first ?? privateIPs.first
    }

    var statusKind: ServerStatusKind {
        ServerStatusKind(rawStatus: status)
    }
}

enum ServerStatusKind: Equatable {
    case active
    case shutoff
    case reboot
    case error
    case build
    case paused
    case other

    init(rawStatus: String) {
        switch rawStatus.uppercased() {
        case "ACTIVE": self = .active
        case "SHUTOFF", "STOPPED": self = .shutoff
        case "REBOOT", "HARD_REBOOT", "REBOOTING": self = .reboot
        case "ERROR": self = .error
        case "BUILD", "REBUILD", "RESIZE", "VERIFY_RESIZE": self = .build
        case "PAUSED", "SUSPENDED", "SHELVED", "SHELVED_OFFLOADED": self = .paused
        default: self = .other
        }
    }
}

enum PowerAction: String, Identifiable {
    case start
    case stop
    case softReboot
    case hardReboot

    var id: String { rawValue }

    var title: String {
        switch self {
        case .start: return "Start"
        case .stop: return "Stop"
        case .softReboot: return "Soft Reboot"
        case .hardReboot: return "Hard Reboot"
        }
    }

    var confirmMessage: String {
        switch self {
        case .start: return "Start this instance?"
        case .stop: return "Stop this instance? Running processes will be shut down."
        case .softReboot: return "Soft reboot this instance?"
        case .hardReboot: return "Hard reboot this instance? Unsaved work may be lost."
        }
    }

    var isDestructive: Bool {
        self == .stop || self == .hardReboot
    }
}

struct ParsedConsole: Equatable {
    var originalURL: URL
    var websocketURL: URL
    var token: String?
}

struct HandoffLink: Identifiable, Equatable {
    var id: String { title + url.absoluteString }
    var title: String
    var subtitle: String
    var url: URL
}
