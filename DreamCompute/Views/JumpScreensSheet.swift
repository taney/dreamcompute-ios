import SwiftUI
import UIKit

struct JumpScreensSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let server: CloudServer

    @State private var host: String
    @State private var vncPort: String = "5900"
    @State private var sshPort: String = "22"
    @State private var bridgeNote: String?
    @State private var copied: String?
    @FocusState private var focused: Bool

    init(server: CloudServer) {
        self.server = server
        _host = State(initialValue: server.primaryAddress ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("OpenStack nova-novncproxy authenticates with a WebSocket token on port 6080. Jump Desktop and Screens expect raw VNC or SSH, so use a direct IP when the guest runs its own server, or the experimental local bridge for the Nova console.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Direct VNC / SSH Handoff") {
                    TextField("Host or Tailscale / WireGuard IP", text: $host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.numbersAndPunctuation)
                        .focused($focused)
                        .scrollDismissesKeyboard(.interactively)
                    TextField("VNC port", text: $vncPort)
                        .keyboardType(.numberPad)
                        .focused($focused)
                    TextField("SSH port", text: $sshPort)
                        .keyboardType(.numberPad)
                        .focused($focused)
                    if let vnc = Int(vncPort), let ssh = Int(sshPort), !host.isEmpty {
                        ForEach(JumpScreensURLBuilder.directLinks(host: host, vncPort: vnc, sshPort: ssh, title: server.name)) { link in
                            linkRow(link)
                        }
                    }
                }

                Section {
                    if model.bridge.isRunning {
                        LabeledContent("Listener", value: "127.0.0.1:\(model.bridge.port)")
                        LabeledContent("Relayed", value: "\(model.bridge.bytesRelayed) bytes")
                        Text(model.bridge.statusText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        ForEach(JumpScreensURLBuilder.bridgeLinks(port: Int(model.bridge.port), title: server.name)) { link in
                            linkRow(link)
                        }
                        Button("Stop Bridge", role: .destructive) {
                            model.bridge.stop()
                        }
                    } else {
                        Button("Start Local TCP → WebSocket Bridge") {
                            Task { await startBridge() }
                        }
                        .disabled(model.consoleSession == nil && !model.isDemo)
                    }
                    Text("iOS suspends background sockets when you leave DreamCompute full screen. The bridge works best in side-by-side or unfolded multitasking, or as a quick handoff.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let bridgeNote {
                        Text(bridgeNote).font(.footnote).foregroundStyle(.orange)
                    }
                } header: {
                    Text("Experimental Local TCP→WebSocket Bridge")
                } footer: {
                    Text("The bridge listens on 127.0.0.1 and relays raw RFB bytes to the Nova websockify token URL.")
                }
            }
            .navigationTitle("Open in Jump / Screens")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focused = false }
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private func linkRow(_ link: HandoffLink) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(link.title).font(.body.weight(.semibold))
            Text(link.subtitle).font(.caption).foregroundStyle(.secondary)
            Text(link.url.absoluteString)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(2)
            HStack {
                Button("Open") { open(link.url) }
                Button("Copy") {
                    UIPasteboard.general.string = link.url.absoluteString
                    copied = link.title
                }
                ShareLink(item: link.url) {
                    Text("Share")
                }
            }
            .buttonStyle(.bordered)
            .font(.caption)
            if copied == link.title {
                Text("Copied").font(.caption2).foregroundStyle(.green)
            }
        }
        .padding(.vertical, 4)
    }

    private func open(_ url: URL) {
        UIApplication.shared.open(url)
    }

    private func startBridge() async {
        let websocket: URL
        if let existing = model.consoleSession?.websocketURL {
            websocket = existing
        } else if model.isDemo {
            websocket = (try? ConsoleURLParser.parse(DemoData.demoConsoleURL(for: server)).websocketURL)
                ?? URL(string: "wss://iad2.dreamcompute.com:6080/websockify?token=demo")!
        } else {
            bridgeNote = "Open the built-in console once so DreamCompute can fetch a Nova token, then start the bridge."
            return
        }
        do {
            try await model.bridge.start(websocketURL: websocket)
            bridgeNote = nil
        } catch {
            bridgeNote = error.localizedDescription
        }
    }
}
