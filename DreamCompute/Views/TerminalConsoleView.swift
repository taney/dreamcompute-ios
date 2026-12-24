import SwiftTerm
import SwiftUI
import UIKit

enum TerminalTransportKind: String {
    case ssh
    case serial
}

struct TerminalConsoleView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let server: CloudServer
    let kind: TerminalTransportKind
    var sshLogin: SSHLogin?
    var serialConsole: ParsedConsole?

    @StateObject private var session = TerminalSessionController()
    @State private var toast: String?

    var body: some View {
        VStack(spacing: 0) {
            topBar
            SwiftTermHost(controller: session)
                .background(Color.black)
            accessoryBar
        }
        .background(Color.black.ignoresSafeArea())
        .onAppear { start() }
        .onDisappear { session.stop() }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.78), in: Capsule())
                    .foregroundStyle(.white)
                    .padding(.bottom, 64)
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.backward")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 32, height: 28)
            }
            .buttonStyle(.bordered)
            .tint(.white)

            VStack(alignment: .leading, spacing: 1) {
                Text(server.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text(session.status)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onTapGesture {
                if !session.lastDiagnostic.isEmpty {
                    copy(session.lastDiagnostic)
                }
            }

            Button("Copy Screen") { copy(session.copyScreen()) }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .tint(.white)
            Button("Copy All") { copy(session.copyAll()) }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
            if session.canCopyDiagnostic {
                Button("Copy Error") { copy(session.lastDiagnostic) }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .tint(.white)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.black.opacity(0.72))
    }

    private var accessoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                key("Esc") { session.sendBytes([0x1B]) }
                key("Tab") { session.sendBytes([0x09]) }
                key(session.ctrlArmed ? "Ctrl●" : "Ctrl") { session.toggleCtrl() }
                key("Ctrl-C") { session.sendBytes([0x03]) }
                key("Ctrl-D") { session.sendBytes([0x04]) }
                key("~") { session.sendText("~") }
                key("|") { session.sendText("|") }
                key("/") { session.sendText("/") }
                key("-") { session.sendText("-") }
                key("↑") { session.sendBytes([0x1B, 0x5B, 0x41]) }
                key("↓") { session.sendBytes([0x1B, 0x5B, 0x42]) }
                key("→") { session.sendBytes([0x1B, 0x5B, 0x43]) }
                key("←") { session.sendBytes([0x1B, 0x5B, 0x44]) }
                key("Paste") {
                    if let text = UIPasteboard.general.string {
                        session.sendText(text)
                    }
                }
            }
            .padding(.horizontal, 8)
        }
        .frame(height: 44)
        .background(.black.opacity(0.86))
    }

    private func key(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .tint(Color.white.opacity(0.18))
    }

    private func start() {
        session.onToast = { showToast($0) }
        if model.isDemo {
            session.startDemo(server: server, kind: kind)
            return
        }
        switch kind {
        case .ssh:
            if let sshLogin {
                session.startSSH(sshLogin)
            }
        case .serial:
            if let serialConsole {
                session.startSerial(serialConsole)
            }
        }
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
        showToast(text.isEmpty ? "Nothing to copy" : "Copied \(text.count) chars")
    }

    private func showToast(_ text: String) {
        toast = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            toast = nil
        }
    }
}

final class TerminalSessionController: ObservableObject {
    @Published var status = "Starting…"
    @Published var lastDiagnostic = ""
    @Published var ctrlArmed = false
    weak var terminalView: TerminalView?
    var onToast: ((String) -> Void)?
    var canCopyDiagnostic: Bool { !lastDiagnostic.isEmpty }

    private let ssh = SSHSession()
    private let serial = SerialConsoleSession()
    private var demo = false
    private var demoBuffer = ""
    private var demoServer: CloudServer?
    private var demoKind: TerminalTransportKind = .ssh
    private var pendingOutput = Data()
    private var started = false

    func attach(_ view: TerminalView) {
        terminalView = view
        view.nativeBackgroundColor = .black
        view.nativeForegroundColor = UIColor(white: 0.92, alpha: 1)
        view.inputAccessoryView = nil
        if !pendingOutput.isEmpty {
            let buffered = pendingOutput
            pendingOutput.removeAll()
            view.feed(byteArray: ArraySlice(buffered))
        }
    }

    func startDemo(server: CloudServer, kind: TerminalTransportKind) {
        guard !started else { return }
        started = true
        demo = true
        demoServer = server
        demoKind = kind
        status = "Demo \(kind.rawValue.uppercased()) · select text directly"
        feed(DemoTerminal.banner(server: server, kind: kind.rawValue.uppercased()))
        for index in 1...40 {
            feed("scrollback line \(index): earlier \(kind.rawValue) output\r\n")
        }
        feed("ubuntu@\(server.name):~$ ")
    }

    func startSSH(_ login: SSHLogin) {
        guard !started else { return }
        started = true
        demo = false
        lastDiagnostic = ""
        ssh.onOutput = { [weak self] data in
            DispatchQueue.main.async { self?.feed(data) }
        }
        ssh.onDiagnostic = { [weak self] text in
            DispatchQueue.main.async {
                self?.lastDiagnostic += text.replacingOccurrences(of: "\r\n", with: "\n")
            }
        }
        ssh.onStatus = { [weak self] text in
            DispatchQueue.main.async { self?.status = text }
        }
        ssh.onClose = { [weak self] text in
            DispatchQueue.main.async { self?.status = text }
        }
        ssh.connect(login: login)
    }

    func startSerial(_ console: ParsedConsole) {
        guard !started else { return }
        started = true
        demo = false
        serial.onOutput = { [weak self] data in
            DispatchQueue.main.async { self?.feed(data) }
        }
        serial.onStatus = { [weak self] text in
            DispatchQueue.main.async { self?.status = text }
        }
        serial.onClose = { [weak self] text in
            DispatchQueue.main.async { self?.status = text }
        }
        serial.connect(console)
    }

    func sendBytes(_ bytes: [UInt8]) {
        send(Data(bytes))
    }

    func sendText(_ text: String) {
        send(Data(text.utf8))
    }

    func toggleCtrl() {
        ctrlArmed.toggle()
    }

    func send(_ data: Data) {
        var payload = data
        if ctrlArmed, let first = payload.first {
            ctrlArmed = false
            if first >= 0x40 && first <= 0x7E {
                payload = Data([first & 0x1F]) + payload.dropFirst()
            } else if first >= 0x61 && first <= 0x7A {
                payload = Data([first - 0x60]) + payload.dropFirst()
            }
        }
        if demo {
            handleDemo(payload)
            return
        }
        ssh.send(payload)
        serial.send(payload)
    }

    func resize(cols: Int, rows: Int) {
        ssh.resize(cols: cols, rows: rows)
    }

    func copyScreen() -> String {
        if let page = terminalView?.accessibilityPageContent(), !page.isEmpty {
            return ConsoleScrollback.copyAllText(page)
        }
        return ConsoleScrollback.screenText(fromAll: copyAll(), rows: terminalView?.getTerminal().rows ?? 24)
    }

    func copyAll() -> String {
        guard let terminal = terminalView?.getTerminal() else { return "" }
        let data = terminal.getBufferAsData()
        return ConsoleScrollback.copyAllText(String(decoding: data, as: UTF8.self))
    }

    func stop() {
        ssh.disconnect()
        serial.disconnect()
        started = false
    }

    private func feed(_ text: String) {
        feed(Data(text.utf8))
    }

    private func feed(_ data: Data) {
        if let terminalView {
            terminalView.feed(byteArray: ArraySlice(data))
        } else {
            pendingOutput.append(data)
        }
    }

    private func handleDemo(_ data: Data) {
        if data == Data([0x7F]) || data == Data([0x08]) {
            if !demoBuffer.isEmpty {
                demoBuffer.removeLast()
                feed("\u{08} \u{08}")
            }
            return
        }
        if data == Data([0x0D]) || data == Data([0x0A]) {
            feed("\r\n")
            let server = demoServer ?? DemoData.servers[0]
            feed(DemoTerminal.response(for: demoBuffer, server: server))
            demoBuffer = ""
            return
        }
        if let text = String(data: data, encoding: .utf8) {
            demoBuffer += text
            feed(text)
        }
    }
}

private struct SwiftTermHost: UIViewRepresentable {
    @ObservedObject var controller: TerminalSessionController

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeUIView(context: Context) -> TerminalView {
        let view = TerminalView(frame: .zero, font: UIFont.monospacedSystemFont(ofSize: 13, weight: .regular))
        view.terminalDelegate = context.coordinator
        view.inputAccessoryView = nil
        controller.attach(view)
        DispatchQueue.main.async {
            _ = view.becomeFirstResponder()
        }
        return view
    }

    func updateUIView(_ uiView: TerminalView, context: Context) {
        controller.attach(uiView)
        uiView.inputAccessoryView = nil
        uiView.terminalDelegate = context.coordinator
    }

    final class Coordinator: NSObject, TerminalViewDelegate {
        let controller: TerminalSessionController

        init(controller: TerminalSessionController) {
            self.controller = controller
        }

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            controller.resize(cols: newCols, rows: newRows)
        }

        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func send(source: TerminalView, data: ArraySlice<UInt8>) {
            controller.send(Data(data))
        }
        func scrolled(source: TerminalView, position: Double) {}
        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
        func bell(source: TerminalView) {}
        func clipboardCopy(source: TerminalView, content: Data) {
            UIPasteboard.general.string = String(data: content, encoding: .utf8)
        }
        func clipboardRead(source: TerminalView) -> Data? {
            UIPasteboard.general.string?.data(using: .utf8)
        }
        func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }
}
