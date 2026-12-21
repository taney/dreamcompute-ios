import Foundation

struct OpenRCValues: Equatable {
    var authURL: String?
    var username: String?
    var password: String?
    var userDomainName: String?
    var projectName: String?
    var projectID: String?
    var projectDomainName: String?
}

enum OpenRCParser {
    static func parse(_ text: String) -> OpenRCValues {
        var values: [String: String] = [:]
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let parsed = parseAssignment(line) else { continue }
            values[parsed.key] = parsed.value
        }

        let projectName = first(values, "OS_PROJECT_NAME", "OS_TENANT_NAME")
        let projectID = first(values, "OS_PROJECT_ID", "OS_TENANT_ID")
        return OpenRCValues(
            authURL: values["OS_AUTH_URL"],
            username: values["OS_USERNAME"],
            password: values["OS_PASSWORD"],
            userDomainName: first(values, "OS_USER_DOMAIN_NAME", "OS_DOMAIN_NAME"),
            projectName: projectName,
            projectID: projectID,
            projectDomainName: first(values, "OS_PROJECT_DOMAIN_NAME", "OS_DOMAIN_NAME")
        )
    }

    static func looksLikeOpenRC(_ text: String) -> Bool {
        let upper = text.uppercased()
        return upper.contains("OS_AUTH_URL") || upper.contains("OS_USERNAME") || upper.contains("OS_PROJECT_NAME") || upper.contains("OS_TENANT_NAME")
    }

    private static func first(_ values: [String: String], _ keys: String...) -> String? {
        for key in keys {
            if let value = values[key], !value.isEmpty {
                return value
            }
        }
        return nil
    }

    private static func parseAssignment(_ line: String) -> (key: String, value: String)? {
        var text = line
        if text.hasPrefix("export ") {
            text = String(text.dropFirst("export ".count)).trimmingCharacters(in: .whitespaces)
        }
        guard let eq = text.firstIndex(of: "=") else { return nil }
        let key = String(text[..<eq]).trimmingCharacters(in: .whitespaces)
        guard key.hasPrefix("OS_") else { return nil }
        var value = String(text[text.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
        if value.hasSuffix(";") {
            value.removeLast()
            value = value.trimmingCharacters(in: .whitespaces)
        }
        if (value.hasPrefix("\"") && value.hasSuffix("\"") && value.count >= 2)
            || (value.hasPrefix("'") && value.hasSuffix("'") && value.count >= 2) {
            value = String(value.dropFirst().dropLast())
        }
        return (key, value)
    }
}
