import SwiftUI
import UIKit
import WebKit

struct ConsoleView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let server: CloudServer

    @State private var scale: VNCScaleMode
    @State private var pointer: PointerMode
    @State private var showKeyboardBar = true
    @State private var showClipboard = false
    @State private var clipboardText = ""
    @State private var remoteClipboard = ""
    @State private var useRawHorizon = false
    @State private var status = "Starting console…"
    @State private var sticky: Set<StickyModifier> = []
    @State private var showFunctionKeys = false
    @State private var controller = ConsoleController()
    @State private var viewport = CGSize.zero
    @State private var refitTask: Task<Void, Never>?

    init(server: CloudServer) {
        self.server = server
        _scale = State(initialValue: AppSettings.load().defaultScale)
        _pointer = State(initialValue: AppSettings.load().pointerMode)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                consoleSurface
                    .frame(width: geo.size.width, height: geo.size.height)
                    .ignoresSafeArea()

                VStack(spacing: 8) {
                    topHUD
                    Spacer()
                    if showClipboard && !useRawHorizon {
                        clipboardPanel
                    }
                    if showKeyboardBar && !useRawHorizon {
                        keyboardBar
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 8)
                .safeAreaPadding(.top)
                .safeAreaPadding(.bottom)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
            }
        }
        .ignoresSafeArea()
        .background(Color(red: 0.04, green: 0.07, blue: 0.12))
        .statusBarHidden(false)
        .sheet(isPresented: $showFunctionKeys) {
            functionKeySheet
                .presentationDetents([.medium])
        }
        .onChange(of: viewport) { _, _ in
            scheduleRefit()
        }
        .onChange(of: pointer) { _, newValue in
            controller.setMode(newValue.rawValue)
            model.settings.pointerMode = newValue
            model.persistSettings()
        }
        .onChange(of: scale) { _, newValue in
            controller.setScale(newValue.rawValue)
        }
        .onChange(of: model.settings.trackpadSensitivity) { _, value in
            controller.setSensitivity(value)
        }
        .onAppear {
            pointer = model.settings.pointerMode
            scale = model.settings.defaultScale
            controller.onStatus = { status = $0 }
            controller.onClipboard = { remoteClipboard = $0 }
            controller.setMode(pointer.rawValue)
            controller.setScale(scale.rawValue)
            controller.setSensitivity(model.settings.trackpadSensitivity)
        }
    }

    @ViewBuilder
    private var consoleSurface: some View {
        if useRawHorizon, let original = model.consoleSession?.originalURL {
            HorizonWebView(url: original, cookieURL: original)
        } else {
            ConsoleWebView(
                controller: controller,
                url: consolePageURL,
                cookieURL: model.isDemo ? nil : model.consoleSession?.originalURL
            )
                .background(
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { viewport = proxy.size }
                            .onChange(of: proxy.size) { _, newSize in
                                viewport = newSize
                            }
                    }
                )
        }
    }

    private var consolePageURL: URL {
        var components = URLComponents()
        components.scheme = "dcconsole"
        components.host = "app"
        components.path = "/console.html"
        var items = [
            URLQueryItem(name: "name", value: server.name),
            URLQueryItem(name: "scale", value: scale.rawValue),
            URLQueryItem(name: "mode", value: pointer.rawValue),
            URLQueryItem(name: "sensitivity", value: String(model.settings.trackpadSensitivity))
        ]
        if model.isDemo {
            items.append(URLQueryItem(name: "demo", value: "1"))
        } else if let ws = model.consoleSession?.websocketURL.absoluteString {
            items.append(URLQueryItem(name: "ws", value: ws))
        }
        components.queryItems = items
        return components.url ?? URL(string: "dcconsole://app/console.html?demo=1")!
    }

    private var topHUD: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.headline)
                        .frame(width: 36, height: 32)
                }
                .buttonStyle(.bordered)
                .tint(.white)

                VStack(alignment: .leading, spacing: 1) {
                    Text(server.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(status).font(.caption2).lineLimit(3)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)

                if model.consoleSession?.originalURL != nil {
                    Button(useRawHorizon ? "Bundled" : "Web Fallback") {
                        useRawHorizon.toggle()
                        status = useRawHorizon ? "Web Fallback" : "Starting console…"
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .tint(.white)
                }

                Menu {
                    ForEach(VNCScaleMode.allCases) { mode in
                        Button(mode.title) { scale = mode }
                    }
                    Button("Reset Zoom") { controller.resetZoom() }
                } label: {
                    Text(scale.title)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .tint(.white)
            }
            if !useRawHorizon {
                HStack(spacing: 8) {
                    modeButton(.touch, title: "Touch")
                    modeButton(.trackpad, title: "Trackpad")
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var clipboardPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Clipboard").font(.caption.weight(.semibold)).foregroundStyle(.white)
            TextField("Text to paste or type", text: $clipboardText, axis: .vertical)
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
                .scrollDismissesKeyboard(.interactively)
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") { hideKeyboard() }
                    }
                }
            HStack {
                Button("Paste / Sync") {
                    let text = clipboardText.isEmpty ? (UIPasteboard.general.string ?? "") : clipboardText
                    clipboardText = text
                    controller.pasteClipboard(text)
                }
                Button("Copy Remote") {
                    controller.requestRemoteClipboard()
                    let text = remoteClipboard
                    clipboardText = text
                    UIPasteboard.general.string = text
                }
                Button("Type Clipboard") {
                    let text = clipboardText.isEmpty ? (UIPasteboard.general.string ?? "") : clipboardText
                    controller.typeClipboard(text)
                }
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.bordered)
            .tint(.white)
        }
        .padding(10)
        .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var keyboardBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                barButton("keyboard", system: true) { controller.toggleKeyboard() }
                barButton("Esc") { send("Escape") }
                barButton("Tab") { send("Tab") }
                stickyButton(.ctrl, title: "Ctrl")
                stickyButton(.alt, title: "Alt")
                stickyButton(.super, title: "Super")
            }
            HStack(spacing: 6) {
                barButton("←") { send("Left") }
                barButton("↑") { send("Up") }
                barButton("↓") { send("Down") }
                barButton("→") { send("Right") }
                barButton("Paste") { showClipboard.toggle() }
                barButton("Type") {
                    let text = clipboardText.isEmpty ? (UIPasteboard.general.string ?? "") : clipboardText
                    controller.typeClipboard(text)
                }
                barButton("CAD") { controller.ctrlAltDel() }
            }
            HStack(spacing: 6) {
                barButton("Home") { send("Home") }
                barButton("End") { send("End") }
                barButton("PgUp") { send("Page_Up") }
                barButton("PgDn") { send("Page_Down") }
                barButton("F1–12") { showFunctionKeys = true }
                barButton("1:1") { controller.resetZoom() }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity)
        .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func modeButton(_ mode: PointerMode, title: String) -> some View {
        Button(title) { pointer = mode }
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(pointer == mode ? Color.white : Color.white.opacity(0.12), in: Capsule())
            .foregroundStyle(pointer == mode ? Color.black : Color.white)
    }

    private var functionKeySheet: some View {
        NavigationStack {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                ForEach(1...12, id: \.self) { index in
                    Button("F\(index)") { send("F\(index)") }
                        .buttonStyle(.bordered)
                }
            }
            .padding()
            .navigationTitle("Function Keys")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showFunctionKeys = false }
                }
            }
        }
    }

    private func barButton(_ title: String, system: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if system {
                    Image(systemName: title)
                } else {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.bordered)
        .tint(.white)
    }

    private func stickyButton(_ modifier: StickyModifier, title: String) -> some View {
        Button {
            if sticky.contains(modifier) {
                sticky.remove(modifier)
                controller.sendNamedKey(modifier.keyName, down: false)
            } else {
                sticky.insert(modifier)
                controller.sendNamedKey(modifier.keyName, down: true)
            }
        } label: {
            Text(title)
                .font(.caption.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, minHeight: 32)
        }
        .buttonStyle(.borderedProminent)
        .tint(sticky.contains(modifier) ? Color.orange : Color.white.opacity(0.15))
    }

    private func send(_ name: String) {
        controller.sendNamedKey(name, down: true)
        controller.sendNamedKey(name, down: false)
        releaseStickiesIfNeeded()
    }

    private func releaseStickiesIfNeeded() {
        for modifier in sticky {
            controller.sendNamedKey(modifier.keyName, down: false)
        }
        sticky.removeAll()
    }

    private func scheduleRefit() {
        refitTask?.cancel()
        refitTask = Task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            controller.refit()
        }
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

enum StickyModifier: Hashable {
    case ctrl, alt, `super`

    var keyName: String {
        switch self {
        case .ctrl: return "Control_L"
        case .alt: return "Alt_L"
        case .super: return "Super_L"
        }
    }
}

final class ConsoleController: ObservableObject {
    weak var webView: WKWebView?
    var onStatus: ((String) -> Void)?
    var onClipboard: ((String) -> Void)?
    private var keyboardVisible = false

    func setMode(_ mode: String) { eval("window.DC && window.DC.setMode('\(mode)')") }
    func setScale(_ mode: String) { eval("window.DC && window.DC.setScale('\(mode)')") }
    func resetZoom() { eval("window.DC && window.DC.resetZoom()") }
    func setSensitivity(_ value: Double) { eval("window.DC && window.DC.setSensitivity(\(value))") }
    func refit() { eval("window.DC && window.DC.refit()") }
    func pasteClipboard(_ text: String) { eval("window.DC && window.DC.pasteClipboard(\(jsString(text)))") }
    func typeClipboard(_ text: String) { eval("window.DC && window.DC.typeClipboard(\(jsString(text)))") }
    func requestRemoteClipboard() { eval("window.DC && window.DC.requestRemoteClipboard()") }
    func ctrlAltDel() { eval("window.DC && window.DC.ctrlAltDel()") }
    func sendNamedKey(_ name: String, down: Bool) {
        eval("window.DC && window.DC.sendNamedKey('\(name)', \(down ? "true" : "false"))")
    }

    func toggleKeyboard() {
        keyboardVisible.toggle()
        eval(keyboardVisible ? "window.DC && window.DC.focusKeyboard()" : "window.DC && window.DC.blurKeyboard()")
    }

    private func eval(_ script: String) {
        webView?.evaluateJavaScript(script, completionHandler: nil)
    }

    private func jsString(_ text: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [text])
        let encoded = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        let inner = encoded.dropFirst().dropLast()
        return String(inner)
    }
}

struct ConsoleWebView: UIViewRepresentable {
    var controller: ConsoleController
    var url: URL
    var cookieURL: URL?

    func makeCoordinator() -> Coordinator { Coordinator(controller: controller) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let handler = ConsoleSchemeHandler()
        config.setURLSchemeHandler(handler, forURLScheme: "dcconsole")
        let userContent = WKUserContentController()
        userContent.add(context.coordinator, name: "dreamcompute")
        config.userContentController = userContent
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        controller.webView = webView
        context.coordinator.load(url, cookieURL: cookieURL, in: webView)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        controller.webView = webView
        if context.coordinator.loadedURL != url.absoluteString {
            context.coordinator.load(url, cookieURL: cookieURL, in: webView)
        }
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        let controller: ConsoleController
        var loadedURL: String?
        init(controller: ConsoleController) { self.controller = controller }

        func load(_ url: URL, cookieURL: URL?, in webView: WKWebView) {
            loadedURL = url.absoluteString
            Task { @MainActor in
                if let cookieURL {
                    await ConsoleSessionAuth.installTokenCookie(
                        for: cookieURL,
                        in: webView.configuration.websiteDataStore.httpCookieStore
                    )
                }
                webView.load(URLRequest(url: url))
            }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            DispatchQueue.main.async {
                switch type {
                case "status":
                    self.controller.onStatus?(body["text"] as? String ?? "")
                case "clipboard":
                    self.controller.onClipboard?(body["text"] as? String ?? "")
                case "connected":
                    self.controller.onStatus?("Connected")
                case "disconnected":
                    self.controller.onStatus?(body["text"] as? String ?? "Disconnected")
                default:
                    break
                }
            }
        }
    }
}

final class ConsoleSchemeHandler: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }
        let relative = url.path.hasPrefix("/") ? String(url.path.dropFirst()) : url.path
        let root = Bundle.main.resourceURL?.appendingPathComponent("Console")
        let fileURL = root?.appendingPathComponent(relative)
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL) else {
            let message = "Missing console resource \(relative)".data(using: .utf8) ?? Data()
            let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/plain"])!
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(message)
            urlSchemeTask.didFinish()
            return
        }
        let mime = mimeType(for: fileURL)
        let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: [
                "Content-Type": mime,
                "Content-Length": "\(data.count)",
                "Access-Control-Allow-Origin": "*"
            ]
        )!
        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(data)
        urlSchemeTask.didFinish()
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    private func mimeType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "html": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "txt": return "text/plain"
        default: return "application/octet-stream"
        }
    }
}

struct HorizonWebView: UIViewRepresentable {
    var url: URL
    var cookieURL: URL

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        Task { @MainActor in
            await ConsoleSessionAuth.installTokenCookie(
                for: cookieURL,
                in: web.configuration.websiteDataStore.httpCookieStore
            )
            web.load(URLRequest(url: url))
        }
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
