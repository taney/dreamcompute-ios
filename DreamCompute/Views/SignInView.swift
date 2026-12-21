import SwiftUI
import UIKit

struct SignInView: View {
    @EnvironmentObject private var model: AppModel
    @FocusState private var focused: Field?

    private enum Field {
        case username, password, keystone, domain, projectDomain, projectName, projectID
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    credentialsCard
                    advancedCard
                    if let error = model.errorMessage {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .padding(.horizontal, 4)
                    }
                    actions
                }
                .padding(20)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(SignInBackground())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focused = nil }
                }
            }
            .sheet(isPresented: $model.showOpenRCImport) {
                OpenRCImportSheet()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "cloud.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Color(red: 0.24, green: 0.88, blue: 1.0))
                VStack(alignment: .leading, spacing: 2) {
                    Text("DreamCompute")
                        .font(.largeTitle.weight(.bold))
                    Text("OpenStack Ubuntu consoles")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Text("Sign in with your DreamHost DreamCompute credentials. DreamCompute discovers projects, scopes a Keystone token, and opens the Nova noVNC console.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 12)
    }

    private var credentialsCard: some View {
        VStack(spacing: 12) {
            TextField("Username", text: $model.username)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focused, equals: .username)
                .submitLabel(.next)
                .onSubmit { focused = .password }
            SecureField("Password", text: $model.password)
                .textContentType(.password)
                .focused($focused, equals: .password)
                .submitLabel(.go)
                .onSubmit { model.signInTapped() }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var advancedCard: some View {
        DisclosureGroup(isExpanded: $model.showAdvanced) {
            VStack(alignment: .leading, spacing: 12) {
                labeledField("Keystone URL", text: $model.endpoint.keystoneURL, field: .keystone)
                HStack {
                    Button("iad2.dreamcompute.com") {
                        model.endpoint.keystoneURL = AuthEndpoint.defaultKeystone
                    }
                    .buttonStyle(.bordered)
                    Button("iad2.dream.io") {
                        model.endpoint.keystoneURL = AuthEndpoint.alternateKeystone
                    }
                    .buttonStyle(.bordered)
                }
                .font(.caption)
                labeledField("Domain", text: $model.endpoint.domain, field: .domain)
                labeledField("Project Domain (optional)", text: $model.endpoint.projectDomain, field: .projectDomain)
                labeledField("Project Name (optional)", text: $model.endpoint.projectName, field: .projectName, highlight: model.highlightProjectFields)
                labeledField("Project ID (optional)", text: $model.endpoint.projectID, field: .projectID, highlight: model.highlightProjectFields)
            }
            .padding(.top, 10)
        } label: {
            Text("Advanced")
                .font(.headline)
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func labeledField(_ title: String, text: Binding<String>, field: Field, highlight: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(highlight ? Color.orange : Color.secondary)
            TextField(title, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focused, equals: field)
                .padding(highlight ? 8 : 0)
                .background(
                    highlight ? Color.orange.opacity(0.12) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(highlight ? Color.orange : Color.clear, lineWidth: 1)
                )
        }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            Button {
                model.signInTapped()
            } label: {
                HStack {
                    if model.isBusy { ProgressView().tint(.white) }
                    Text(model.isBusy ? "Signing In…" : "Sign In")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isBusy)

            Button {
                model.importOpenRCFromClipboard()
            } label: {
                Label("Paste openrc.sh", systemImage: "doc.on.clipboard")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.bordered)

            Button {
                model.startDemo()
            } label: {
                Text("Try Demo Mode")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.bordered)

            Button {
                model.showHorizon = true
            } label: {
                Label("Open Horizon Web", systemImage: "safari")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderless)
        }
    }
}

struct OpenRCImportSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editorFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("Paste the OpenStack RC file from Horizon → API Access → Download OpenStack RC File. DreamCompute fills the sign-in fields, including project name or ID.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                TextEditor(text: $model.openRCText)
                    .font(.system(.footnote, design: .monospaced))
                    .focused($editorFocused)
                    .scrollDismissesKeyboard(.interactively)
                    .padding(8)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Button("Paste from Clipboard") {
                    model.openRCText = UIPasteboard.general.string ?? model.openRCText
                }
                .buttonStyle(.bordered)
            }
            .padding()
            .navigationTitle("Paste openrc.sh")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") {
                        model.applyOpenRC(model.openRCText)
                    }
                    .disabled(model.openRCText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { editorFocused = false }
                }
            }
        }
    }
}

struct SignInBackground: View {
    var body: some View {
        LinearGradient(
            colors: [
                Color(red: 0.03, green: 0.07, blue: 0.12),
                Color(red: 0.05, green: 0.12, blue: 0.18),
                Color(red: 0.02, green: 0.05, blue: 0.09)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
    }
}

struct ProjectPickerView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationStack {
            List(model.projects) { project in
                Button {
                    model.chooseProject(project)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(project.name).font(.headline)
                        Text(project.id).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Choose Project")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        model.needsProjectPick = false
                    }
                }
            }
        }
    }
}
