import SwiftUI

struct InstancesListView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List {
            if model.isDemo {
                Section {
                    Label("Demo Mode · Ubuntu 24.04 sample fleet", systemImage: "sparkles")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(model.servers) { server in
                NavigationLink(value: server) {
                    InstanceRow(server: server)
                }
            }
        }
        .navigationTitle("Instances")
        .navigationDestination(for: CloudServer.self) { server in
            InstanceDetailView(server: server, embeddedConsole: false)
        }
        .toolbar { dashboardToolbar }
        .refreshable { await model.refreshServers() }
        .task { await model.refreshServers() }
        .overlay {
            if model.servers.isEmpty && !model.isBusy {
                ContentUnavailableView("No instances", systemImage: "server.rack", description: Text("This project has no DreamCompute servers."))
            }
        }
    }

    @ToolbarContentBuilder
    private var dashboardToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Sign Out") { model.signOut() }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                model.showHorizon = true
            } label: {
                Image(systemName: "safari")
            }
            Button {
                model.showSettings = true
            } label: {
                Image(systemName: "gearshape")
            }
            Button {
                Task { await model.refreshServers() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
        }
    }
}

struct InstancesSidebar: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        List(selection: $model.selectedServerID) {
            if model.isDemo {
                Text("Demo Mode")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(model.servers) { server in
                InstanceRow(server: server)
                    .tag(server.id)
            }
        }
        .navigationTitle("Instances")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Sign Out") { model.signOut() }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { model.showSettings = true } label: { Image(systemName: "gearshape") }
                Button { Task { await model.refreshServers() } } label: { Image(systemName: "arrow.clockwise") }
            }
        }
        .refreshable { await model.refreshServers() }
        .task { await model.refreshServers() }
    }
}

struct InstanceRow: View {
    var server: CloudServer

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(server.name)
                    .font(.headline)
                Spacer()
                StatusPill(status: server.status)
            }
            HStack(spacing: 10) {
                if let pub = server.publicIPs.first {
                    Label(pub, systemImage: "globe")
                }
                if let priv = server.privateIPs.first {
                    Label(priv, systemImage: "network")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Text("\(server.flavor.summary) · \(server.regionLabel)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
    }
}

struct StatusPill: View {
    var status: String

    var body: some View {
        Text(status.uppercased())
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }

    private var color: Color {
        switch ServerStatusKind(rawStatus: status) {
        case .active: return .green
        case .shutoff: return .secondary
        case .reboot: return .orange
        case .error: return .red
        case .build: return .blue
        case .paused: return .yellow
        case .other: return .purple
        }
    }
}

struct InstanceDetailView: View {
    @EnvironmentObject private var model: AppModel
    var server: CloudServer
    var embeddedConsole: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                ipBlock
                specs
                Button {
                    model.openConsole(for: server)
                } label: {
                    Label("Open Console", systemImage: "display")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    model.openSSH(for: server)
                } label: {
                    Label("Open SSH", systemImage: "terminal")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)

                Button {
                    model.openSerial(for: server)
                } label: {
                    Label("Serial Console", systemImage: "cable.connector")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    model.loadConsoleLog(for: server)
                } label: {
                    Label("Console Log", systemImage: "text.alignleft")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Text("SSH and Serial keep a full scrollback buffer. Use the top-bar Copy and Paste menus for Copy Screen, Copy All, Copy Error, Paste, and Paste & Run. VNC remains available for boot and recovery.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                powerGrid

                if embeddedConsole {
                    Text("Unfolded layout keeps the instance list beside this detail pane. Open Console for the full-screen noVNC session.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(20)
        }
        .navigationTitle(server.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { model.showSettings = true } label: { Image(systemName: "gearshape") }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text(server.name).font(.title2.weight(.bold))
                Text(server.imageName ?? "Ubuntu")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            StatusPill(status: server.status)
        }
    }

    private var ipBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            labeled("Public / floating", server.publicIPs.isEmpty ? "—" : server.publicIPs.joined(separator: ", "))
            labeled("Private", server.privateIPs.isEmpty ? "—" : server.privateIPs.joined(separator: ", "))
            labeled("Region", server.regionLabel)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var specs: some View {
        VStack(alignment: .leading, spacing: 8) {
            labeled("Flavor", server.flavor.summary)
            labeled("Instance ID", server.id)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var powerGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Power").font(.headline)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach([PowerAction.start, .stop, .softReboot, .hardReboot]) { action in
                    Button(action.title) {
                        model.confirmPower(action, on: server)
                    }
                    .buttonStyle(.bordered)
                    .tint(action.isDestructive ? .red : .accentColor)
                }
            }
        }
    }

    private func labeled(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.body.monospaced())
        }
    }
}
