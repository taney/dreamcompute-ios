import Foundation

enum ConsoleURLParserError: Error, Equatable {
    case invalidURL
    case missingHost
}

enum ConsoleURLParser {
    static func parse(_ raw: String) throws -> ParsedConsole {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else {
            throw ConsoleURLParserError.invalidURL
        }
        return try parse(url)
    }

    static func parse(_ url: URL) throws -> ParsedConsole {
        guard let host = url.host, !host.isEmpty else {
            throw ConsoleURLParserError.missingHost
        }

        if url.scheme?.lowercased() == "wss" || url.scheme?.lowercased() == "ws" {
            let token = queryValue("token", in: url)
            return ParsedConsole(originalURL: url, websocketURL: url, token: token)
        }

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let items = components?.queryItems ?? []
        let pathValue = items.first(where: { $0.name == "path" })?.value
        let tokenValue = items.first(where: { $0.name == "token" })?.value

        var websocketPath = "/websockify"
        var websocketQuery: String?

        if let pathValue, !pathValue.isEmpty {
            let decoded = pathValue.removingPercentEncoding ?? pathValue
            if decoded.hasPrefix("?") {
                websocketQuery = String(decoded.dropFirst())
            } else if let qIndex = decoded.firstIndex(of: "?") {
                let pathPart = String(decoded[..<qIndex])
                websocketPath = normalizePath(pathPart)
                websocketQuery = String(decoded[decoded.index(after: qIndex)...])
            } else if decoded.contains("token=") {
                websocketQuery = decoded.hasPrefix("?") ? String(decoded.dropFirst()) : decoded
            } else {
                websocketPath = normalizePath(decoded)
            }
        } else if let tokenValue, !tokenValue.isEmpty {
            websocketQuery = "token=\(tokenValue)"
        }

        if websocketQuery == nil, let tokenValue, !tokenValue.isEmpty {
            websocketQuery = "token=\(tokenValue)"
        }

        var ws = URLComponents()
        ws.scheme = (url.scheme?.lowercased() == "http") ? "ws" : "wss"
        ws.host = host
        ws.port = url.port ?? (ws.scheme == "wss" ? 6080 : 6080)
        ws.path = websocketPath
        if let websocketQuery, !websocketQuery.isEmpty {
            ws.percentEncodedQuery = websocketQuery
        }

        guard let websocketURL = ws.url else {
            throw ConsoleURLParserError.invalidURL
        }

        let token = tokenFromQuery(websocketQuery) ?? tokenValue
        return ParsedConsole(originalURL: url, websocketURL: websocketURL, token: token)
    }

    private static func normalizePath(_ raw: String) -> String {
        var path = raw
        if path.hasPrefix("/") {
            return path.isEmpty ? "/websockify" : path
        }
        if path.isEmpty {
            return "/websockify"
        }
        return "/" + path
    }

    private static func queryValue(_ name: String, in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == name })?
            .value
    }

    private static func tokenFromQuery(_ query: String?) -> String? {
        guard let query, !query.isEmpty else { return nil }
        let items = query.split(separator: "&")
        for item in items {
            let parts = item.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.first == "token", parts.count == 2 {
                return parts[1].removingPercentEncoding ?? parts[1]
            }
        }
        return nil
    }
}
