import Foundation
import SwiftUI
import UIKit

enum ScreenshotScreen: String {
    case signin
    case dashboard
    case console
    case jump
    case settings
}

@MainActor
final class AppModel: ObservableObject {
    @Published var settings: AppSettings
    @Published var isSignedIn = false
    @Published var isDemo = false
    @Published var isBusy = false
    @Published var errorMessage: String?
    @Published var username = ""
    @Published var password = ""
    @Published var endpoint = AuthEndpoint.default
    @Published var showAdvanced = false
    @Published var highlightProjectFields = false
    @Published var showOpenRCImport = false
    @Published var openRCText = ""
    @Published var projects: [OpenStackProject] = []
    @Published var selectedProject: OpenStackProject?
    @Published var needsProjectPick = false
    @Published var servers: [CloudServer] = []
    @Published var selectedServerID: String?
    @Published var showHorizon = false
    @Published var showSettings = false
    @Published var consoleServer: CloudServer?
    @Published var consoleSession: ParsedConsole?
    @Published var jumpServer: CloudServer?
    @Published var logServer: CloudServer?
    @Published var consoleLogText = ""
    @Published var pendingPower: (server: CloudServer, action: PowerAction)?
    @Published var screenshotScreen: ScreenshotScreen?

    let client = OpenStackClient()
    let bridge = VNCBridge()

    private var authSession: AuthenticatedSession?
    private var unscopedToken: String?
    private var demoServers: [CloudServer] = DemoData.servers

    init() {
        settings = AppSettings.load()
        applyLaunchArguments()
        restoreSessionIfPossible()
    }

    var selectedServer: CloudServer? {
        servers.first(where: { $0.id == selectedServerID })
    }

    var colorScheme: ColorScheme? {
        switch settings.appearance {
        case .auto: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var dynamicTypeSize: DynamicTypeSize {
        switch settings.displayZoom {
        case .small: return .small
        case .normal: return .medium
        case .large: return .xLarge
        }
    }

    func persistSettings() {
        settings.save()
    }

    func restoreSessionIfPossible() {
        if screenshotScreen != nil { return }
        guard let stored = KeychainStore.load() else { return }
        username = stored.username
        endpoint.keystoneURL = stored.keystoneURL
        endpoint.domain = stored.domain
        endpoint.projectName = stored.projectName
        endpoint.projectID = stored.projectID
        endpoint.projectDomain = stored.projectDomain
        password = stored.password
        Task { await signIn(usingStored: stored) }
    }

    func applyLaunchArguments() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-demo") || args.contains("-UITestDemo") {
            startDemo()
        }
        if let index = args.firstIndex(of: "-screen"), args.indices.contains(index + 1) {
            screenshotScreen = ScreenshotScreen(rawValue: args[index + 1])
            applyScreenshotScreen()
        }
    }

    func applyScreenshotScreen() {
        guard let screen = screenshotScreen else { return }
        switch screen {
        case .signin:
            isSignedIn = false
            isDemo = false
        case .dashboard:
            startDemo()
        case .console:
            startDemo()
            settings.pointerMode = .trackpad
            persistSettings()
            if let server = servers.first {
                consoleSession = try? ConsoleURLParser.parse(DemoData.demoConsoleURL(for: server))
                consoleServer = server
            }
        case .jump:
            startDemo()
            jumpServer = servers.first
        case .settings:
            startDemo()
            showSettings = true
        }
    }

    func startDemo() {
        isDemo = true
        isSignedIn = true
        needsProjectPick = false
        selectedProject = DemoData.project
        projects = [DemoData.project]
        servers = demoServers
        selectedServerID = servers.first?.id
        errorMessage = nil
        username = "demo"
    }

    func signOut() {
        isSignedIn = false
        isDemo = false
        servers = []
        selectedServerID = nil
        selectedProject = nil
        projects = []
        authSession = nil
        consoleServer = nil
        jumpServer = nil
        password = ""
        KeychainStore.delete()
        bridge.stop()
    }

    func signInTapped() {
        Task { await signIn() }
    }

    func signIn(usingStored stored: StoredCredentials? = nil) async {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        let credentials = stored ?? StoredCredentials(
            username: username.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password,
            keystoneURL: endpoint.keystoneURL.trimmingCharacters(in: .whitespacesAndNewlines),
            domain: endpoint.domain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? AuthEndpoint.defaultDomain : endpoint.domain,
            projectName: endpoint.projectName.trimmingCharacters(in: .whitespacesAndNewlines),
            projectID: endpoint.projectID.trimmingCharacters(in: .whitespacesAndNewlines),
            projectDomain: endpoint.projectDomain.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        guard !credentials.username.isEmpty, !credentials.password.isEmpty else {
            errorMessage = "Enter your DreamCompute username and password."
            return
        }

        do {
            let result = try await client.authenticate(credentials: credentials)
            projects = result.projects
            unscopedToken = result.unscopedToken
            highlightProjectFields = false
            if let session = result.session {
                try await completeSignIn(session)
            } else {
                needsProjectPick = true
                isSignedIn = false
            }
        } catch OpenStackClientError.projectScopeRequired {
            showAdvanced = true
            highlightProjectFields = true
            errorMessage = OpenStackClientError.projectScopeRequired.errorDescription
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func importOpenRCFromClipboard() {
        let pasted = UIPasteboard.general.string ?? ""
        openRCText = pasted
        showOpenRCImport = true
        if OpenRCParser.looksLikeOpenRC(pasted) {
            applyOpenRC(pasted)
        }
    }

    func applyOpenRC(_ text: String) {
        let parsed = OpenRCParser.parse(text)
        if let authURL = parsed.authURL, !authURL.isEmpty {
            endpoint.keystoneURL = authURL
        }
        if let username = parsed.username, !username.isEmpty {
            self.username = username
        }
        if let password = parsed.password, !password.isEmpty {
            self.password = password
        }
        if let domain = parsed.userDomainName, !domain.isEmpty {
            endpoint.domain = domain
        }
        if let projectDomain = parsed.projectDomainName, !projectDomain.isEmpty {
            endpoint.projectDomain = projectDomain
        }
        if let projectName = parsed.projectName, !projectName.isEmpty {
            endpoint.projectName = projectName
        }
        if let projectID = parsed.projectID, !projectID.isEmpty {
            endpoint.projectID = projectID
        }
        if parsed.projectName != nil || parsed.projectID != nil || parsed.authURL != nil {
            showAdvanced = true
            highlightProjectFields = false
            errorMessage = nil
        }
        showOpenRCImport = false
    }

    func chooseProject(_ project: OpenStackProject) {
        Task {
            isBusy = true
            errorMessage = nil
            defer { isBusy = false }
            let credentials = StoredCredentials(
                username: username,
                password: password,
                keystoneURL: endpoint.keystoneURL,
                domain: endpoint.domain.isEmpty ? AuthEndpoint.defaultDomain : endpoint.domain,
                projectName: project.name,
                projectID: project.id,
                projectDomain: endpoint.projectDomain
            )
            do {
                let result = try await client.authenticate(credentials: credentials, preferredProjectID: project.id)
                if let session = result.session {
                    try await completeSignIn(session)
                } else {
                    errorMessage = "Could not scope a token to \(project.name)."
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func refreshServers() async {
        if isDemo {
            servers = demoServers
            return
        }
        guard let authSession else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            servers = try await withReauth { session in
                try await self.client.listServers(session: session)
            }
            if selectedServerID == nil {
                selectedServerID = servers.first?.id
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func openConsole(for server: CloudServer) {
        Task { await openConsoleAsync(for: server) }
    }

    func openConsoleAsync(for server: CloudServer) async {
        selectedServerID = server.id
        if isDemo {
            let parsed = try? ConsoleURLParser.parse(DemoData.demoConsoleURL(for: server))
            consoleSession = parsed
            consoleServer = server
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let parsed = try await withReauth { session in
                try await self.client.remoteConsole(session: session, serverID: server.id)
            }
            consoleSession = parsed
            consoleServer = server
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadConsoleLog(for server: CloudServer) {
        logServer = server
        Task {
            if isDemo {
                consoleLogText = DemoData.consoleLog(for: server)
                return
            }
            isBusy = true
            defer { isBusy = false }
            do {
                consoleLogText = try await withReauth { session in
                    try await self.client.consoleOutput(session: session, serverID: server.id)
                }
            } catch {
                consoleLogText = error.localizedDescription
            }
        }
    }

    func confirmPower(_ action: PowerAction, on server: CloudServer) {
        pendingPower = (server, action)
    }

    func performPendingPower() {
        guard let pending = pendingPower else { return }
        pendingPower = nil
        Task { await performPower(pending.action, on: pending.server) }
    }

    func performPower(_ action: PowerAction, on server: CloudServer) async {
        if isDemo {
            applyDemoPower(action, on: server)
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            try await withReauth { session in
                try await self.client.performPowerAction(session: session, serverID: server.id, action: action)
            }
            try? await Task.sleep(nanoseconds: 800_000_000)
            await refreshServers()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func openJumpSheet(for server: CloudServer) {
        jumpServer = server
        selectedServerID = server.id
    }

    private func completeSignIn(_ session: AuthenticatedSession) async throws {
        authSession = session
        selectedProject = session.project
        needsProjectPick = false
        isDemo = false
        isSignedIn = true
        try KeychainStore.save(session.credentials)
        servers = try await client.listServers(session: session)
        selectedServerID = servers.first?.id
    }

    private func withReauth<T>(_ work: (AuthenticatedSession) async throws -> T) async throws -> T {
        guard let authSession else { throw OpenStackClientError.unauthorized }
        do {
            return try await work(authSession)
        } catch OpenStackClientError.unauthorized {
            let result = try await client.authenticate(credentials: authSession.credentials, preferredProjectID: authSession.project.id)
            guard let refreshed = result.session else { throw OpenStackClientError.unauthorized }
            self.authSession = refreshed
            try KeychainStore.save(refreshed.credentials)
            return try await work(refreshed)
        }
    }

    private func applyDemoPower(_ action: PowerAction, on server: CloudServer) {
        guard let index = demoServers.firstIndex(where: { $0.id == server.id }) else { return }
        switch action {
        case .start:
            demoServers[index].status = "ACTIVE"
        case .stop:
            demoServers[index].status = "SHUTOFF"
        case .softReboot, .hardReboot:
            demoServers[index].status = "ACTIVE"
        }
        servers = demoServers
    }
}
