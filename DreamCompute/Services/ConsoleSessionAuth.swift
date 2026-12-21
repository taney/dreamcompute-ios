import Foundation
import WebKit

enum ConsoleSessionAuth {
    static let wsProtocols = ["binary"]
    static let cookieName = "token"

    static func token(from consoleURL: URL) -> String? {
        if let parsed = try? ConsoleURLParser.parse(consoleURL), let token = parsed.token, !token.isEmpty {
            return token
        }
        let items = URLComponents(url: consoleURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if let token = items.first(where: { $0.name == "token" })?.value, !token.isEmpty {
            return token
        }
        if let path = items.first(where: { $0.name == "path" })?.value {
            let decoded = path.removingPercentEncoding ?? path
            let query = decoded.hasPrefix("?") ? String(decoded.dropFirst()) : decoded
            for part in query.split(separator: "&") {
                let pieces = part.split(separator: "=", maxSplits: 1).map(String.init)
                if pieces.first == "token", pieces.count == 2, !pieces[1].isEmpty {
                    return pieces[1].removingPercentEncoding ?? pieces[1]
                }
            }
        }
        return nil
    }

    static func tokenCookie(for consoleURL: URL) -> HTTPCookie? {
        guard let host = consoleURL.host, !host.isEmpty,
              let token = token(from: consoleURL) else {
            return nil
        }
        return HTTPCookie(properties: [
            .domain: host,
            .path: "/",
            .name: cookieName,
            .value: token,
            .secure: "TRUE"
        ])
    }

    @MainActor
    static func installTokenCookie(for consoleURL: URL, in store: WKHTTPCookieStore) async {
        guard let cookie = tokenCookie(for: consoleURL) else { return }
        await store.setCookie(cookie)
    }
}
