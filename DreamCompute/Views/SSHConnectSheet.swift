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
        var initial = SSHCredentialStore.load(serverID: server.id) ?? SSHLogin.defaults(for: server)
        if initial.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            initial.host = SSHHostSelection.preferredHost(for: server)
        }
        initial.fallbackHosts = SSHHostSelection.fallbackHosts(for: server, preferred: initial.host)
        _login = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Instance") {
                    TextField("Host", text: $login.host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    let addresses = SSHHostSelection.rankedAddresses(for: server)
                    if addresses.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(addresses, id: \.self) { address in
                                    Button(address) {
                                        login.host = address
                                        login.fallbackHosts = SSHHostSelection.fallbackHosts(for: server, preferred: address)
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(login.host == address ? .accentColor : .secondary)
                                }
                            }
                        }
                    }
                    Text("Defaults to the public IPv4 address. You can edit host and port.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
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
                                Text("OpenSSH or PEM private key")
                                    .foregroundStyle(.secondary)
                                    .padding(.top, 8)
                                    .allowsHitTesting(false)
                            }
                        }
                    SecureField("Key passphrase", text: $login.passphrase)
                    Text("DreamCompute images usually use the ubuntu user and an SSH key. Password login tries SSH password and keyboard-interactive/PAM. Paste an OpenSSH or PEM private key (Ed25519, RSA, or ECDSA).")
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
                        var ready = login
                        ready.fallbackHosts = SSHHostSelection.fallbackHosts(for: server, preferred: ready.host)
                        if saveCredentials {
                            try? SSHCredentialStore.save(ready, serverID: server.id)
                        }
                        onConnect(ready)
                        dismiss()
                    }
                    .disabled(login.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
