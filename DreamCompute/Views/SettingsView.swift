import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    Picker("Appearance", selection: $model.settings.appearance) {
                        ForEach(AppearancePreference.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("Default is Auto, following the system appearance.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Display Zoom") {
                    Picker("Display Zoom", selection: $model.settings.displayZoom) {
                        ForEach(DisplayZoomPreference.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text("Small, Normal, or Large type. Default is Normal.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Console") {
                    VStack(alignment: .leading) {
                        Text("Trackpad Sensitivity")
                        Slider(value: $model.settings.trackpadSensitivity, in: 0.4...2.4, step: 0.05)
                        Text(String(format: "%.2f×", model.settings.trackpadSensitivity))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Picker("Default VNC Scaling", selection: $model.settings.defaultScale) {
                        ForEach(VNCScaleMode.allCases) { mode in
                            Text(mode == .native ? "1:1 Native" : mode.title).tag(mode)
                        }
                    }
                    Picker("Pointer", selection: $model.settings.pointerMode) {
                        ForEach(PointerMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    Toggle("Reconnect SSH on Return", isOn: $model.settings.sshAutoReconnect)
                    Text("Keeps a short background grace window with SSH keepalives, then reconnects without clearing scrollback if iOS closed the socket.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Security") {
                    Toggle(model.lock.requireTitle, isOn: Binding(
                        get: { model.lock.isEnabled },
                        set: { newValue in
                            Task { await model.lock.setEnabled(newValue) }
                        }
                    ))
                    if let message = model.lock.settingsMessage {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if model.lock.isEnabled {
                        Picker("Require Unlock After", selection: Binding(
                            get: { model.lock.timeout },
                            set: { model.lock.timeout = $0 }
                        )) {
                            ForEach(LockTimeout.allCases) { item in
                                Text(item.title).tag(item)
                            }
                        }
                    }
                    Text("Saved credentials and cloud instances stay hidden until you unlock.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Account") {
                    LabeledContent("Region", value: "iad2")
                    LabeledContent("Keystone", value: model.endpoint.keystoneURL)
                    if let project = model.selectedProject {
                        LabeledContent("Project", value: project.name)
                    }
                    if model.isDemo {
                        LabeledContent("Mode", value: "Demo")
                    }
                }

                Section {
                    Button("Open Horizon Web") { model.showHorizon = true }
                    Button("Sign Out", role: .destructive) {
                        model.signOut()
                        dismiss()
                    }
                }

                Section("About") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("DreamCompute")
                            .font(.headline)
                        Text("Version \(AppVersion.display)")
                            .font(.title3.weight(.semibold))
                    }
                    .padding(.vertical, 4)
                    LabeledContent("Bundle", value: Bundle.main.bundleIdentifier ?? "co.taney.dreamcompute")
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        model.persistSettings()
                        dismiss()
                    }
                }
            }
            .onChange(of: model.settings) { _, _ in
                model.persistSettings()
            }
        }
    }
}
