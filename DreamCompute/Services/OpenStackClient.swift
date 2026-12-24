import Foundation

enum OpenStackClientError: LocalizedError, Equatable {
    case invalidURL
    case httpStatus(Int, String)
    case unauthorized
    case decoding
    case noProjects
    case projectRequired([OpenStackProject])
    case projectScopeRequired
    case message(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "The Keystone URL is invalid."
        case .httpStatus(let code, let body):
            return "OpenStack returned HTTP \(code). \(body)"
        case .unauthorized: return "Authentication failed. Check the username and password."
        case .decoding: return "Could not parse the OpenStack response."
        case .noProjects: return "This account has no accessible projects."
        case .projectRequired: return "Choose a project to continue."
        case .projectScopeRequired:
            return "DreamCompute could not list projects for this account. Enter your Project Name or Project ID in Advanced, or tap Paste openrc.sh and import the OpenStack RC file from Horizon → API Access → Download OpenStack RC File."
        case .message(let text): return text
        }
    }
}

struct AuthenticatedSession: Equatable {
    var token: String
    var credentials: StoredCredentials
    var project: OpenStackProject
    var compute: ComputeEndpoint
}

final class OpenStackClient {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func authenticate(
        credentials: StoredCredentials,
        preferredProjectID: String? = nil
    ) async throws -> (session: AuthenticatedSession?, projects: [OpenStackProject], unscopedToken: String) {
        let keystone = try normalizedKeystone(credentials.keystoneURL)
        let unscoped = try await requestUnscopedToken(keystone: keystone, credentials: credentials)

        if let preferredProjectID, !preferredProjectID.isEmpty {
            let session = try await scopedSession(
                keystone: keystone,
                unscoped: unscoped,
                credentials: credentials,
                projectID: preferredProjectID,
                projectName: credentials.projectName
            )
            return (session, [session.project], unscoped.token)
        }

        if !credentials.projectID.isEmpty {
            let session = try await scopedSession(
                keystone: keystone,
                unscoped: unscoped,
                credentials: credentials,
                projectID: credentials.projectID,
                projectName: credentials.projectName
            )
            return (session, [session.project], unscoped.token)
        }

        if !credentials.projectName.isEmpty {
            let session = try await scopedSession(
                keystone: keystone,
                unscoped: unscoped,
                credentials: credentials,
                projectID: nil,
                projectName: credentials.projectName
            )
            return (session, [session.project], unscoped.token)
        }

        if let defaultID = KeystoneParser.defaultProjectID(in: unscoped.body) {
            if let session = try? await scopedSession(
                keystone: keystone,
                unscoped: unscoped,
                credentials: credentials,
                projectID: defaultID,
                projectName: unscoped.body.projectName ?? ""
            ) {
                return (session, [session.project], unscoped.token)
            }
        }

        let discovered = try await discoverProjects(
            keystone: keystone,
            unscoped: unscoped,
            credentials: credentials
        )
        if let session = discovered.session {
            return (session, discovered.projects, unscoped.token)
        }

        let enabled = discovered.projects.filter(\.enabled)
        if enabled.isEmpty {
            throw OpenStackClientError.noProjects
        }

        let chosen: OpenStackProject?
        if enabled.count == 1 {
            chosen = enabled[0]
        } else {
            chosen = nil
        }

        guard let chosen else {
            return (nil, enabled, unscoped.token)
        }

        let session = try await scopedSession(
            keystone: keystone,
            unscoped: unscoped,
            credentials: credentials,
            projectID: chosen.id,
            projectName: chosen.name
        )
        return (session, enabled, unscoped.token)
    }

    func listServers(session auth: AuthenticatedSession) async throws -> [CloudServer] {
        let flavors = (try? await getFlavors(session: auth)) ?? [:]
        let data = try await novaGET(auth: auth, path: "/servers/detail")
        do {
            return try NovaDecoder.decodeServers(data, flavors: flavors)
        } catch {
            throw OpenStackClientError.decoding
        }
    }

    func getFlavors(session auth: AuthenticatedSession) async throws -> [String: NovaFlavor] {
        let data = try await novaGET(auth: auth, path: "/flavors/detail")
        return NovaDecoder.decodeFlavors(data)
    }

    func performPowerAction(session auth: AuthenticatedSession, serverID: String, action: PowerAction) async throws {
        _ = try await novaPOST(
            auth: auth,
            path: "/servers/\(serverID)/action",
            body: NovaDecoder.powerActionBody(action),
            extraHeaders: [:]
        )
    }

    func consoleOutput(session auth: AuthenticatedSession, serverID: String) async throws -> String {
        let data = try await novaPOST(
            auth: auth,
            path: "/servers/\(serverID)/action",
            body: NovaDecoder.consoleOutputBody(length: 120),
            extraHeaders: [:]
        )
        do {
            return try NovaDecoder.decodeConsoleOutput(data)
        } catch {
            throw OpenStackClientError.decoding
        }
    }

    func remoteConsole(session auth: AuthenticatedSession, serverID: String) async throws -> ParsedConsole {
        do {
            let data = try await novaPOST(
                auth: auth,
                path: "/servers/\(serverID)/remote-consoles",
                body: NovaDecoder.remoteConsoleBody(),
                extraHeaders: ["X-OpenStack-Nova-API-Version": "2.6"]
            )
            let url = try NovaDecoder.decodeRemoteConsoleURL(data)
            return try ConsoleURLParser.parse(url)
        } catch {
            let data = try await novaPOST(
                auth: auth,
                path: "/servers/\(serverID)/action",
                body: NovaDecoder.legacyVNCConsoleBody(),
                extraHeaders: [:]
            )
            let url = try NovaDecoder.decodeRemoteConsoleURL(data)
            return try ConsoleURLParser.parse(url)
        }
    }

    func serialConsole(session auth: AuthenticatedSession, serverID: String) async throws -> ParsedConsole {
        do {
            let data = try await novaPOST(
                auth: auth,
                path: "/servers/\(serverID)/remote-consoles",
                body: NovaDecoder.serialConsoleBody(),
                extraHeaders: ["X-OpenStack-Nova-API-Version": "2.6"]
            )
            let url = try NovaDecoder.decodeRemoteConsoleURL(data)
            return try ConsoleURLParser.parse(url)
        } catch {
            let data = try await novaPOST(
                auth: auth,
                path: "/servers/\(serverID)/action",
                body: NovaDecoder.legacySerialConsoleBody(),
                extraHeaders: [:]
            )
            let url = try NovaDecoder.decodeRemoteConsoleURL(data)
            return try ConsoleURLParser.parse(url)
        }
    }

    private func requestUnscopedToken(keystone: URL, credentials: StoredCredentials) async throws -> (token: String, body: KeystoneTokenBody) {
        let url = join(base: keystone, path: "/auth/tokens")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = KeystoneParser.unscopedAuthBody(
            username: credentials.username,
            password: credentials.password,
            domain: credentials.domain
        )
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OpenStackClientError.message("No HTTP response from Keystone.")
        }
        if http.statusCode == 401 {
            throw OpenStackClientError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            throw OpenStackClientError.httpStatus(http.statusCode, snippet(data))
        }
        guard let token = KeystoneParser.subjectToken(from: http) else {
            throw OpenStackClientError.message("Keystone did not return an X-Subject-Token header.")
        }
        let body = (try? KeystoneParser.decodeTokenBody(data)) ?? KeystoneTokenBody(
            expiresAt: nil,
            projectID: nil,
            projectName: nil,
            userID: nil,
            userName: nil,
            userDefaultProjectID: nil,
            catalog: nil
        )
        return (token, body)
    }

    private func discoverProjects(
        keystone: URL,
        unscoped: (token: String, body: KeystoneTokenBody),
        credentials: StoredCredentials
    ) async throws -> (session: AuthenticatedSession?, projects: [OpenStackProject]) {
        do {
            let projects = try await listProjects(keystone: keystone, path: "/auth/projects", token: unscoped.token)
            return (nil, projects)
        } catch let error as OpenStackClientError where isDiscoveryDenied(error) {
            if let userID = unscoped.body.userID, !userID.isEmpty {
                do {
                    let projects = try await listProjects(
                        keystone: keystone,
                        path: "/users/\(userID)/projects",
                        token: unscoped.token
                    )
                    return (nil, projects)
                } catch let userError as OpenStackClientError where isDiscoveryDenied(userError) {
                    // Fall through to scoping by the username.
                }
            }
            if let session = try await scopeByUsername(keystone: keystone, unscoped: unscoped, credentials: credentials) {
                return (session, [session.project])
            }
            throw OpenStackClientError.projectScopeRequired
        }
    }

    private func scopeByUsername(
        keystone: URL,
        unscoped: (token: String, body: KeystoneTokenBody),
        credentials: StoredCredentials
    ) async throws -> AuthenticatedSession? {
        let domains = projectDomainCandidates(credentials)
        for domain in domains {
            var attempt = credentials
            attempt.projectDomain = domain
            if let session = try? await scopedSession(
                keystone: keystone,
                unscoped: unscoped,
                credentials: attempt,
                projectID: nil,
                projectName: credentials.username
            ) {
                return session
            }
        }
        return nil
    }

    private func projectDomainCandidates(_ credentials: StoredCredentials) -> [String] {
        var domains: [String] = []
        let preferred = KeystoneParser.resolvedProjectDomain(
            projectDomain: credentials.projectDomain,
            userDomain: credentials.domain
        )
        domains.append(preferred)
        if preferred == "Default" {
            domains.append("default")
        } else if preferred == "default" {
            domains.append("Default")
        }
        return domains
    }

    private func isDiscoveryDenied(_ error: OpenStackClientError) -> Bool {
        switch error {
        case .unauthorized:
            return true
        case .httpStatus(let code, _):
            return code == 401 || code == 403
        default:
            return false
        }
    }

    private func scopedSession(
        keystone: URL,
        unscoped: (token: String, body: KeystoneTokenBody),
        credentials: StoredCredentials,
        projectID: String?,
        projectName: String
    ) async throws -> AuthenticatedSession {
        let scoped = try await scopeToken(
            keystone: keystone,
            unscopedToken: unscoped.token,
            projectID: projectID,
            projectName: projectName,
            domain: credentials.domain,
            projectDomain: credentials.projectDomain
        )
        let fallback = URL(string: AuthEndpoint.fallbackNova)!
        let compute = KeystoneParser.computeEndpoint(in: scoped.body, fallback: fallback)
        let resolvedID = scoped.body.projectID ?? projectID ?? ""
        let resolvedName = scoped.body.projectName ?? (projectName.isEmpty ? resolvedID : projectName)
        let project = OpenStackProject(
            id: resolvedID.isEmpty ? (projectID ?? projectName) : resolvedID,
            name: resolvedName,
            enabled: true,
            domainID: nil
        )
        var stored = credentials
        stored.projectID = project.id
        stored.projectName = project.name
        return AuthenticatedSession(
            token: scoped.token,
            credentials: stored,
            project: project,
            compute: compute
        )
    }

    private func listProjects(keystone: URL, path: String, token: String) async throws -> [OpenStackProject] {
        let url = join(base: keystone, path: path)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(token, forHTTPHeaderField: "X-Auth-Token")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OpenStackClientError.message("No HTTP response from Keystone.")
        }
        if http.statusCode == 401 {
            throw OpenStackClientError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            throw OpenStackClientError.httpStatus(http.statusCode, snippet(data))
        }
        do {
            return try KeystoneParser.decodeProjects(data)
        } catch {
            throw OpenStackClientError.decoding
        }
    }

    private func scopeToken(
        keystone: URL,
        unscopedToken: String,
        projectID: String?,
        projectName: String,
        domain: String,
        projectDomain: String
    ) async throws -> (token: String, body: KeystoneTokenBody) {
        let url = join(base: keystone, path: "/auth/tokens")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = KeystoneParser.scopedAuthBody(
            token: unscopedToken,
            projectID: projectID,
            projectName: projectName,
            domain: domain,
            projectDomain: projectDomain
        )
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OpenStackClientError.message("No HTTP response from Keystone.")
        }
        if http.statusCode == 401 {
            throw OpenStackClientError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            throw OpenStackClientError.httpStatus(http.statusCode, snippet(data))
        }
        guard let token = KeystoneParser.subjectToken(from: http) else {
            throw OpenStackClientError.message("Keystone did not return a scoped token.")
        }
        do {
            let body = try KeystoneParser.decodeTokenBody(data)
            return (token, body)
        } catch {
            throw OpenStackClientError.decoding
        }
    }

    private func novaGET(auth: AuthenticatedSession, path: String) async throws -> Data {
        try await novaRequest(auth: auth, path: path, method: "GET", body: nil, extraHeaders: [:], retried: false)
    }

    private func novaPOST(
        auth: AuthenticatedSession,
        path: String,
        body: Data,
        extraHeaders: [String: String]
    ) async throws -> Data {
        try await novaRequest(auth: auth, path: path, method: "POST", body: body, extraHeaders: extraHeaders, retried: false)
    }

    private func novaRequest(
        auth: AuthenticatedSession,
        path: String,
        method: String,
        body: Data?,
        extraHeaders: [String: String],
        retried: Bool
    ) async throws -> Data {
        let url = join(base: auth.compute.url, path: path)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(auth.token, forHTTPHeaderField: "X-Auth-Token")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        for (key, value) in extraHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw OpenStackClientError.message("No HTTP response from Nova.")
        }
        if http.statusCode == 401 && !retried {
            let refreshed = try await authenticate(credentials: auth.credentials, preferredProjectID: auth.project.id)
            guard let next = refreshed.session else {
                throw OpenStackClientError.unauthorized
            }
            return try await novaRequest(
                auth: next,
                path: path,
                method: method,
                body: body,
                extraHeaders: extraHeaders,
                retried: true
            )
        }
        if http.statusCode == 401 {
            throw OpenStackClientError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            throw OpenStackClientError.httpStatus(http.statusCode, snippet(data))
        }
        return data
    }

    private func normalizedKeystone(_ raw: String) throws -> URL {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), url.scheme != nil, url.host != nil else {
            throw OpenStackClientError.invalidURL
        }
        return url
    }

    private func join(base: URL, path: String) -> URL {
        var baseString = base.absoluteString
        if baseString.hasSuffix("/") { baseString.removeLast() }
        let suffix = path.hasPrefix("/") ? path : "/" + path
        return URL(string: baseString + suffix) ?? base.appending(path: String(path.drop(while: { $0 == "/" })))
    }

    private func snippet(_ data: Data) -> String {
        let text = String(data: data, encoding: .utf8) ?? ""
        if text.count <= 180 { return text }
        return String(text.prefix(180)) + "…"
    }
}
