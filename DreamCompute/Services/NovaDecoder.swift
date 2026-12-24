import Foundation

enum NovaDecoderError: Error, Equatable {
    case malformed
    case missingConsoleURL
}

enum NovaDecoder {
    static func decodeServers(_ data: Data, flavors: [String: NovaFlavor] = [:]) throws -> [CloudServer] {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw NovaDecoderError.malformed
        }
        guard let root = object as? [String: Any],
              let servers = root["servers"] as? [[String: Any]] else {
            throw NovaDecoderError.malformed
        }
        return servers.compactMap { decodeServer($0, flavors: flavors) }
    }

    static func decodeServer(_ raw: [String: Any], flavors: [String: NovaFlavor] = [:]) -> CloudServer? {
        guard let id = raw["id"] as? String, let name = raw["name"] as? String else {
            return nil
        }
        let status = (raw["status"] as? String) ?? "UNKNOWN"
        let task = raw["OS-EXT-STS:task_state"] as? String
        let zone = raw["OS-EXT-AZ:availability_zone"] as? String
        let created = raw["created"] as? String
        let addresses = decodeAddresses(raw["addresses"])
        let flavor = decodeFlavor(raw["flavor"], catalog: flavors)
        let imageName = decodeImageName(raw["image"])
        return CloudServer(
            id: id,
            name: name,
            status: status,
            taskState: task,
            availabilityZone: zone,
            addresses: addresses,
            flavor: flavor,
            imageName: imageName,
            created: created
        )
    }

    static func decodeFlavors(_ data: Data) -> [String: NovaFlavor] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let flavors = object["flavors"] as? [[String: Any]] else {
            return [:]
        }
        var map: [String: NovaFlavor] = [:]
        for item in flavors {
            guard let id = item["id"] as? String else { continue }
            map[id] = NovaFlavor(
                id: id,
                name: item["name"] as? String,
                vcpus: intValue(item["vcpus"]),
                ramMB: intValue(item["ram"]),
                diskGB: intValue(item["disk"])
            )
        }
        return map
    }

    static func decodeConsoleOutput(_ data: Data) throws -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NovaDecoderError.malformed
        }
        if let output = object["output"] as? String {
            return output
        }
        throw NovaDecoderError.malformed
    }

    static func decodeRemoteConsoleURL(_ data: Data) throws -> URL {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NovaDecoderError.malformed
        }
        if let remote = object["remote_console"] as? [String: Any],
           let urlString = remote["url"] as? String,
           let url = URL(string: urlString) {
            return url
        }
        if let console = object["console"] as? [String: Any],
           let urlString = console["url"] as? String,
           let url = URL(string: urlString) {
            return url
        }
        throw NovaDecoderError.missingConsoleURL
    }

    static func remoteConsoleBody() -> Data {
        let body: [String: Any] = [
            "remote_console": [
                "protocol": "vnc",
                "type": "novnc"
            ]
        ]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    static func serialConsoleBody() -> Data {
        let body: [String: Any] = [
            "remote_console": [
                "protocol": "serial",
                "type": "serial"
            ]
        ]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    static func legacyVNCConsoleBody() -> Data {
        let body: [String: Any] = [
            "os-getVNCConsole": [
                "type": "novnc"
            ]
        ]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    static func legacySerialConsoleBody() -> Data {
        let body: [String: Any] = [
            "os-getSerialConsole": [
                "type": "serial"
            ]
        ]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    static func consoleOutputBody(length: Int = 120) -> Data {
        let body: [String: Any] = [
            "os-getConsoleOutput": [
                "length": length
            ]
        ]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    static func powerActionBody(_ action: PowerAction) -> Data {
        let body: [String: Any]
        switch action {
        case .start:
            body = ["os-start": NSNull()]
        case .stop:
            body = ["os-stop": NSNull()]
        case .softReboot:
            body = ["reboot": ["type": "SOFT"]]
        case .hardReboot:
            body = ["reboot": ["type": "HARD"]]
        }
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    private static func decodeAddresses(_ raw: Any?) -> [NovaAddress] {
        guard let networks = raw as? [String: Any] else { return [] }
        var result: [NovaAddress] = []
        for (_, value) in networks {
            guard let list = value as? [[String: Any]] else { continue }
            for item in list {
                guard let addr = item["addr"] as? String else { continue }
                let version = intValue(item["version"]) ?? (addr.contains(":") ? 6 : 4)
                let type = (item["OS-EXT-IPS:type"] as? String)?.lowercased()
                let kind: NovaAddress.Kind
                switch type {
                case "floating": kind = .floating
                case "fixed": kind = .fixed
                default:
                    kind = isLikelyPublic(addr) ? .floating : .fixed
                }
                result.append(NovaAddress(addr: addr, version: version, kind: kind))
            }
        }
        return result.sorted { lhs, rhs in
            if lhs.kind == rhs.kind { return lhs.addr < rhs.addr }
            return lhs.kind == .floating
        }
    }

    private static func decodeFlavor(_ raw: Any?, catalog: [String: NovaFlavor]) -> NovaFlavor {
        if let dict = raw as? [String: Any] {
            let id = (dict["id"] as? String) ?? "unknown"
            if var catalogFlavor = catalog[id] {
                if catalogFlavor.name == nil {
                    catalogFlavor.name = dict["original_name"] as? String ?? dict["name"] as? String
                }
                return catalogFlavor
            }
            return NovaFlavor(
                id: id,
                name: dict["original_name"] as? String ?? dict["name"] as? String,
                vcpus: intValue(dict["vcpus"]),
                ramMB: intValue(dict["ram"]),
                diskGB: intValue(dict["disk"])
            )
        }
        if let id = raw as? String {
            return catalog[id] ?? NovaFlavor(id: id, name: nil, vcpus: nil, ramMB: nil, diskGB: nil)
        }
        return NovaFlavor(id: "unknown", name: nil, vcpus: nil, ramMB: nil, diskGB: nil)
    }

    private static func decodeImageName(_ raw: Any?) -> String? {
        if let dict = raw as? [String: Any] {
            return dict["name"] as? String ?? dict["id"] as? String
        }
        if let id = raw as? String, !id.isEmpty {
            return id
        }
        return nil
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let value = raw as? Int { return value }
        if let value = raw as? NSNumber { return value.intValue }
        if let value = raw as? String { return Int(value) }
        return nil
    }

    private static func isLikelyPublic(_ addr: String) -> Bool {
        if addr.contains(":") { return false }
        let parts = addr.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4 else { return false }
        if parts[0] == 10 { return false }
        if parts[0] == 192 && parts[1] == 168 { return false }
        if parts[0] == 172 && (16...31).contains(parts[1]) { return false }
        if parts[0] == 127 { return false }
        return true
    }
}
