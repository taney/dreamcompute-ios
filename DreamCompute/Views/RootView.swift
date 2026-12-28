import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ProtectedRoot(lock: model.lock)
            .environmentObject(model)
    }
}

private struct ProtectedRoot: View {
    @ObservedObject var lock: BiometricLockManager
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Group {
                if model.isBusy && !model.isSignedIn && model.hasSavedCredentials && !lock.isLocked {
                    ProgressView("Signing in…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if model.isSignedIn {
                    AdaptiveShell()
                } else if model.needsProjectPick {
                    ProjectPickerView()
                } else {
                    SignInView()
                }
            }
        }
        .appLockOverlay(lock: lock, model: model)
        .onChange(of: scenePhase) { _, phase in
            model.handleScenePhase(phase)
        }
        .sheet(isPresented: $model.showHorizon) {
            HorizonView()
        }
        .sheet(isPresented: $model.showSettings) {
            SettingsView()
        }
        .sheet(item: $model.logServer) { server in
            ConsoleLogView(server: server)
        }
        .fullScreenCover(item: $model.consoleServer) { server in
            ConsoleView(server: server)
                .appLockOverlay(lock: lock, model: model)
        }
        .fullScreenCover(item: $model.sshServer) { server in
            TerminalConsoleView(server: server, kind: .ssh, sshLogin: model.sshLogin)
                .appLockOverlay(lock: lock, model: model)
        }
        .fullScreenCover(item: $model.serialServer) { server in
            TerminalConsoleView(server: server, kind: .serial, serialConsole: model.serialSession)
                .appLockOverlay(lock: lock, model: model)
        }
        .sheet(item: $model.pendingSSHServer) { server in
            SSHConnectSheet(server: server) { login in
                model.connectSSH(login: login, server: server)
            }
        }
        .alert("Power action", isPresented: Binding(
            get: { model.pendingPower != nil },
            set: { if !$0 { model.pendingPower = nil } }
        )) {
            Button("Cancel", role: .cancel) { model.pendingPower = nil }
            Button(model.pendingPower?.action.title ?? "Confirm", role: model.pendingPower?.action.isDestructive == true ? .destructive : nil) {
                model.performPendingPower()
            }
        } message: {
            Text(model.pendingPower?.action.confirmMessage ?? "")
        }
        .alert("DreamCompute", isPresented: Binding(
            get: {
                guard model.isSignedIn, let message = model.errorMessage else { return false }
                let lowered = message.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return lowered != "cancelled" && lowered != "canceled"
            },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .onAppear {
            model.applyScreenshotScreen()
        }
    }
}

struct AdaptiveShell: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 700
            Group {
                if wide {
                    NavigationSplitView {
                        InstancesSidebar()
                    } detail: {
                        if let server = model.selectedServer {
                            InstanceDetailView(server: server, embeddedConsole: true)
                        } else {
                            ContentUnavailableView("Select an instance", systemImage: "server.rack")
                        }
                    }
                } else {
                    NavigationStack {
                        InstancesListView()
                    }
                }
            }
            .animation(.easeInOut(duration: 0.15), value: wide)
        }
    }
}
