import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        Group {
            if model.isSignedIn {
                AdaptiveShell()
            } else if model.needsProjectPick {
                ProjectPickerView()
            } else {
                SignInView()
            }
        }
        .sheet(isPresented: $model.showHorizon) {
            HorizonView()
        }
        .sheet(isPresented: $model.showSettings) {
            SettingsView()
        }
        .sheet(item: $model.jumpServer) { server in
            JumpScreensSheet(server: server)
        }
        .sheet(item: $model.logServer) { server in
            ConsoleLogView(server: server)
        }
        .fullScreenCover(item: $model.consoleServer) { server in
            ConsoleView(server: server)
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
            get: { model.errorMessage != nil && model.isSignedIn },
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
