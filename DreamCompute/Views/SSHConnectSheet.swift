import SwiftUI

struct SSHConnectSheet: View {
    let server: CloudServer
    var onConnect: (SSHLogin) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var login: SSHLogin
    @State private var saveCredentials = true

    init(server: CloudServer, onConnect: @escaping (SSHLogin) -> Void) {
        self.server = server
        self.onConnect = onConnect
        _login = State(initialValue: SSHCredentialStore.load(serverID: server.id) ?? SSHLogin.defaults(for: server))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Instance") {
                    TextField("Host", text: $login.host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("Port", value: $login.port, format: .number)
                        .keyboardType(.numberPad)
                    TextField("Username", text: $login.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section("Authentication") {
                    SecureField("Password", text: $login.password)
                    TextEditor(text: $login.privateKey)
                        .font(.system(.footnote, design: .monospaced))
                        .frame(minHeight: 120)
                        .overlay(alignment: .topLeading) {
                            if login.privateKey.isEmpty {
                                Text("OpenSSH private key")
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 8)
                                    .allowsHitTesting(false)
                            }
                        }
                    SecureField("Key passphrase", text: $login.passphrase)
                    Text("DreamCompute images usually use the ubuntu user and an SSH key. Paste an OpenSSH private key, or a password if you set one.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section {
                    Toggle("Save in Keychain", isOn: $saveCredentials)
                }
            }
            .navigationTitle("SSH · \(server.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Connect") {
                        if saveCredentials {
                            try? SSHCredentialStore.save(login, serverID: server.id)
                        }
                        onConnect(login)
                        dismiss()
                    }
                    .disabled(login.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
