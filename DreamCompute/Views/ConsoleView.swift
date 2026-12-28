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
    @State private var showCopySheet = false
    @State private var showPasteAsTyped = false
    @State private var copyImage: UIImage?
    @State private var recognizedText = ""
    @State private var allRecognizedText = ""
    @State private var isRecognizing = false
    @State private var scrollbackCache = VNCScrollbackCache()
    @State private var cacheTask: Task<Void, Never>?
    @State private var clipboardText = ""
    @State private var remoteClipboard = ""
    @State private var showRemoteClipboardPill = false
    @State private var remoteCapsLock: Bool?
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var useRawHorizon = false
    @State private var status = "Starting console…"
    @State private var sticky: Set<StickyModifier> = []
    @State private var showFunctionKeys = false
    @State private var isKeyboardActive = false
    @State private var scrollMode = false
    @State private var controller = ConsoleController()
    @State private var viewport = CGSize.zero
    @State private var keyboardOverlap: CGFloat = 0
    @State private var refitTask: Task<Void, Never>?

    init(server: CloudServer) {
        self.server = server
        _scale = State(initialValue: AppSettings.load().defaultScale)
        _pointer = State(initialValue: AppSettings.load().pointerMode)
    }

    var body: some View {
        ZStack {
            consoleSurface
                .ignoresSafeArea()

            ConsoleKeyboardResponder(
                isActive: isKeyboardActive,
                onInsert: { controller.insertTypedText($0) },
                onDelete: { controller.deleteBackward() },
                onDismiss: {
                    isKeyboardActive = false
                    sticky.removeAll()
                    controller.releaseRemoteModifiers()
                }
            )
            .frame(width: 1, height: 1)
            .opacity(0.01)
            .allowsHitTesting(false)

            if showRemoteClipboardPill {
                VStack {
                    Spacer()
                    Button {
                        UIPasteboard.general.string = remoteClipboard
                        showRemoteClipboardPill = false
                        showToast("Copied remote clipboard")
                    } label: {
                        Text("Remote clipboard received — Tap to Copy")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.black.opacity(0.78), in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .padding(.bottom, 108)
                }
            }

            if let toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.78), in: Capsule())
                        .foregroundStyle(.white)
                        .padding(.bottom, 64)
                }
                .allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $showCopySheet) {
            ConsoleCopySheet(
                image: $copyImage,
                recognizedText: $recognizedText,
                allRecognizedText: $allRecognizedText,
                isRecognizing: $isRecognizing,
                onCopyScreen: {
                    UIPasteboard.general.string = recognizedText
                    showToast("Copied screen · \(recognizedText.count) chars")
                },
                onCopyAll: {
                    let text = allRecognizedText.isEmpty ? recognizedText : allRecognizedText
                    UIPasteboard.general.string = text
                    showToast("Copied all · \(text.count) chars")
                }
            )
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            topHUD
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 4)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 6) {
                if showClipboard {
                    clipboardPanel
                }
                if showKeyboardBar {
                    keyboardBar
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 4)
            .padding(.bottom, 4)
        }
        .background(Color(red: 0.04, green: 0.07, blue: 0.12))
        .statusBarHidden(false)
        .sheet(isPresented: $showFunctionKeys) {
            functionKeySheet
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showPasteAsTyped) {
            PasteAsTypedSheet { text in
                controller.typeClipboard(text)
                let lines = PasteAsTypedText.lineCount(text)
                showToast(text.isEmpty ? "Nothing to type" : "Typed \(text.count) chars · \(lines) lines")
            }
        }
        .onChange(of: viewport) { _, _ in
            scheduleRefit()
        }
        .onChange(of: keyboardOverlap) { _, _ in
            scheduleRefit()
        }
        .onChange(of: scrollMode) { _, enabled in
            controller.setScrollMode(enabled)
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
            controller.onClipboard = { text in
                remoteClipboard = text
                showRemoteClipboardPill = !text.isEmpty
            }
            controller.onCapsLock = { remoteCapsLock = $0 }
            controller.onKeyboardReset = { sticky.removeAll() }
            controller.setMode(pointer.rawValue)
            controller.setScale(scale.rawValue)
            controller.setSensitivity(model.settings.trackpadSensitivity)
            controller.useFallback = useRawHorizon
            controller.setScrollMode(scrollMode)
            scheduleRefit()
            startScrollbackCache()
            if model.screenshotScreen == .pasteAsTyped {
                UIPasteboard.general.string = "uname -a\nUbuntu 24.04"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    showPasteAsTyped = true
                }
            }
        }
        .onChange(of: useRawHorizon) { _, fallback in
            controller.useFallback = fallback
            if fallback {
                controller.closeNativeSocket()
            }
        }
        .onDisappear {
            isKeyboardActive = false
            cacheTask?.cancel()
            controller.closeNativeSocket()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
            guard let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let overlap = max(0, UIScreen.main.bounds.height - frame.origin.y)
            keyboardOverlap = overlap
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardOverlap = 0
        }
    }

    @ViewBuilder
    private var consoleSurface: some View {
        if useRawHorizon, let original = model.consoleSession?.originalURL {
            HorizonWebView(url: original, cookieURL: original, controller: controller)
        } else {
            ConsoleWebView(
                controller: controller,
                url: consolePageURL,
                cookieURL: model.isDemo ? nil : model.consoleSession?.originalURL,
                websocketURL: model.isDemo ? nil : model.consoleSession?.websocketURL,
                consoleURL: model.isDemo ? nil : model.consoleSession?.originalURL,
                token: model.isDemo ? nil : model.consoleSession?.token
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

    private var keyboardVisible: Bool { isKeyboardActive || keyboardOverlap > 0 }

    private var topHUD: some View {
        HStack(spacing: 8) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 32, height: 28)
            }
            .buttonStyle(.bordered)
            .tint(.white)

            HStack(spacing: 6) {
                Text(server.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .layoutPriority(1)
                Text(status)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)

            if !keyboardVisible && !useRawHorizon {
                Button {
                    pointer = pointer == .touch ? .trackpad : .touch
                } label: {
                    Image(systemName: pointer == .trackpad ? "cursorarrow.motionlines" : "hand.tap")
                        .font(.caption.weight(.semibold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.bordered)
                .tint(.white)
                .accessibilityLabel(pointer == .trackpad ? "Trackpad" : "Touch")

                Button {
                    scale = scale == .native ? .fit : .native
                } label: {
                    Text(scale == .native ? "1:1" : "Fit")
                        .font(.caption2.weight(.semibold))
                        .frame(minWidth: 28, minHeight: 28)
                }
                .buttonStyle(.bordered)
                .tint(.white)
            }

            Menu {
                if !useRawHorizon {
                    Button(pointer == .touch ? "Trackpad" : "Touch") {
                        pointer = pointer == .touch ? .trackpad : .touch
                    }
                    ForEach(VNCScaleMode.allCases) { mode in
                        Button(mode == .native ? "1:1" : mode.title) { scale = mode }
                    }
                    Button("Reset Zoom") {
                        scale = .fit
                        controller.resetZoom()
                    }
                    Button("Copy") { beginCopyFromConsole() }
                    Button("Select Text") { beginCopyFromConsole() }
                    Button("Paste") { pasteFromClipboard() }
                    Button("Paste as Typed") { showPasteAsTyped = true }
                }
                if model.consoleSession?.originalURL != nil {
                    Button(useRawHorizon ? "Bundled Console" : "Web Fallback") {
                        useRawHorizon.toggle()
                        status = useRawHorizon ? "Web Fallback" : "Starting console…"
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 32, height: 28)
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                    let count = controller.pasteClipboard(text)
                    showToast(count == 0 ? "Clipboard is empty" : "Pasted \(count) chars")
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
            Button("Paste as Typed") { showPasteAsTyped = true }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .tint(.white)
        }
        .padding(10)
        .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var keyboardBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                compactKey(system: "keyboard", highlighted: isKeyboardActive) {
                    isKeyboardActive.toggle()
                }
                compactKey("Esc") { send("Escape") }
                compactKey("Tab") { send("Tab") }
                stickyCompact(.ctrl, title: "Ctrl")
                stickyCompact(.alt, title: "Alt")
                stickyCompact(.shift, title: "⇧")
                Button {
                    let shiftHeld = sticky.contains(.shift)
                    if shiftHeld {
                        sticky.remove(.shift)
                    }
                    controller.tapCapsLock(shiftHeld: shiftHeld)
                } label: {
                    Text("Caps")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .frame(minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .tint(remoteCapsLock == true ? Color.orange : Color.white.opacity(0.18))
                .accessibilityLabel(remoteCapsLock == true ? "Caps Lock on" : "Caps Lock")
                Button {
                    scrollMode.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down")
                        Text("Scroll")
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8)
                    .frame(minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .tint(scrollMode ? Color.orange : Color.white.opacity(0.18))
                .accessibilityLabel("Scroll")
                compactKey("↑") { send("Up") }
                compactKey("↓") { send("Down") }
                compactKey("←") { send("Left") }
                compactKey("→") { send("Right") }
                compactKey("Copy") { beginCopyFromConsole() }
                compactKey("Select") { beginCopyFromConsole() }
                compactKey("Paste") { pasteFromClipboard() }
                compactKey("Paste as Typed") { showPasteAsTyped = true }
                compactKey("Type") {
                    let text = clipboardText.isEmpty ? (UIPasteboard.general.string ?? "") : clipboardText
                    controller.typeClipboard(text)
                }
                compactKey("CAD") { controller.ctrlAltDel() }
                stickyCompact(.super, title: "Super")
                compactKey("Home") { send("Home") }
                compactKey("End") { send("End") }
                compactKey("PgUp") { send("Page_Up") }
                compactKey("PgDn") { send("Page_Down") }
                compactKey("⇧PgUp") { sendShifted("Page_Up") }
                compactKey("⇧PgDn") { sendShifted("Page_Down") }
                compactKey("F1–12") { showFunctionKeys = true }
            }
            .padding(.horizontal, 6)
        }
        .frame(height: 40)
        .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func compactKey(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .frame(minWidth: 32, minHeight: 32)
        }
        .buttonStyle(.borderedProminent)
        .tint(Color.white.opacity(0.18))
    }

    private func compactKey(system: String, highlighted: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.caption.weight(.semibold))
                .frame(width: 32, height: 32)
        }
        .buttonStyle(.borderedProminent)
        .tint(highlighted ? Color.orange : Color.white.opacity(0.18))
        .accessibilityLabel(system == "keyboard" ? "Keyboard" : "Scroll")
    }

    private func stickyCompact(_ modifier: StickyModifier, title: String) -> some View {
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
                .padding(.horizontal, 8)
                .frame(minWidth: 32, minHeight: 32)
        }
        .buttonStyle(.borderedProminent)
        .tint(sticky.contains(modifier) ? Color.orange : Color.white.opacity(0.15))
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

    private func barButton(_ title: String, system: Bool = false, highlighted: Bool = false, action: @escaping () -> Void) -> some View {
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
        .buttonStyle(.borderedProminent)
        .tint(highlighted ? Color.orange : Color.white.opacity(0.18))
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

    private func sendShifted(_ name: String) {
        let alreadyShifted = sticky.contains(.shift)
        if !alreadyShifted {
            controller.sendNamedKey("Shift_L", down: true)
        }
        controller.sendNamedKey(name, down: true)
        controller.sendNamedKey(name, down: false)
        if !alreadyShifted {
            controller.sendNamedKey("Shift_L", down: false)
        }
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
            controller.updateViewportLayout(size: viewport, insets: consoleInsets)
            controller.refit()
        }
    }

    private var consoleInsets: ConsoleViewportInsets {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let safe = scenes.flatMap(\.windows).first(where: \.isKeyWindow)?.safeAreaInsets ?? .zero
        let keyboardVisible = keyboardOverlap > 0
        return ConsoleViewportInsets(
            top: safe.top + 46,
            leading: 0,
            bottom: (keyboardVisible ? keyboardOverlap : safe.bottom) + 56,
            trailing: 0
        )
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func pasteFromClipboard() {
        let text = UIPasteboard.general.string ?? ""
        let count = controller.pasteClipboard(text)
        if count == 0 {
            showToast("Clipboard is empty")
        } else {
            showToast("Pasted \(count) chars")
        }
    }

    private func beginCopyFromConsole() {
        isRecognizing = true
        recognizedText = ""
        copyImage = nil
        showCopySheet = true
        Task { @MainActor in
            await captureAndRecognize(showProgress: true)
        }
    }

    @MainActor
    private func captureAndRecognize(showProgress: Bool) async {
        let image = await controller.captureFramebuffer()
        copyImage = image
        if let image {
            let text = await ConsoleTextRecognition.recognize(image)
            recognizedText = text
            scrollbackCache.ingest(screen: text)
            allRecognizedText = scrollbackCache.allText
        } else if showProgress {
            recognizedText = ""
        }
        if showProgress {
            isRecognizing = false
        }
    }

    private func startScrollbackCache() {
        cacheTask?.cancel()
        cacheTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_400_000_000)
                guard !Task.isCancelled, !showCopySheet else { continue }
                await captureAndRecognize(showProgress: false)
            }
        }
    }

    private func showToast(_ text: String) {
        toastTask?.cancel()
        toast = text
        toastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }
}

enum StickyModifier: Hashable {
    case ctrl, alt, shift, `super`

    var keyName: String {
        switch self {
        case .ctrl: return "Control_L"
        case .alt: return "Alt_L"
        case .shift: return "Shift_L"
        case .super: return "Super_L"
        }
    }
}

final class ConsoleController: ObservableObject {
    weak var webView: WKWebView?
    weak var fallbackWebView: WKWebView?
    weak var socketSession: ConsoleWebSocketSession?
    var useFallback = false
    var onStatus: ((String) -> Void)?
    var onClipboard: ((String) -> Void)?
    var onCapsLock: ((Bool?) -> Void)?
    var onKeyboardReset: (() -> Void)?
    private var pendingStrokes: [RFBKeyStroke] = []
    private var sendingKeys = false
    private var capsLock = ConsoleCapsLockController()
    private var capsWork: Task<Void, Never>?
    private var capsResetGeneration = 0
    private(set) var supportsQemuExtendedKeyEvent = false
    let viewportDriver = ConsoleViewportDriver()

    func setMode(_ mode: String) { eval("window.DC && window.DC.setMode('\(mode)')") }
    func setScale(_ mode: String) {
        eval("window.DC && window.DC.setScale('\(mode)')")
        viewportDriver.setScaleMode(mode)
    }
    func resetZoom() {
        viewportDriver.resetToFit()
        eval("window.DC && window.DC.resetZoom()")
    }
    func setSensitivity(_ value: Double) { eval("window.DC && window.DC.setSensitivity(\(value))") }
    func refit() {
        viewportDriver.apply()
        eval("window.DC && window.DC.refit()")
    }
    func setScrollMode(_ enabled: Bool) {
        viewportDriver.setScrollMode(enabled)
        eval("window.DC && window.DC.setScrollMode(\(enabled ? "true" : "false"))")
    }
    func updateViewportLayout(size: CGSize, insets: ConsoleViewportInsets) {
        viewportDriver.updateView(size: size, insets: insets)
    }
    func scrollWheel(up: Bool) {
        eval("window.DC && window.DC.scrollWheel(\(up ? "true" : "false"))")
    }
    func pasteClipboard(_ text: String) -> Int {
        let normalized = ConsolePasteText.normalize(text)
        guard !normalized.isEmpty else { return 0 }
        if canSendNativeKeys {
            socketSession?.send(RFBClientCutText.packet(text: normalized))
            insertTypedText(normalized)
        } else {
            eval("window.DC && window.DC.pasteClipboard(\(jsString(normalized)))")
        }
        return normalized.count
    }
    func typeClipboard(_ text: String) { insertTypedText(ConsolePasteText.normalize(text)) }
    func requestRemoteClipboard() { eval("window.DC && window.DC.requestRemoteClipboard()") }
    func ctrlAltDel() {
        if canSendNativeKeys {
            enqueue(RFBKeyEvent.strokes(forNamedKey: "Control_L", down: true))
            enqueue(RFBKeyEvent.strokes(forNamedKey: "Alt_L", down: true))
            enqueue(RFBKeyEvent.tap(0xFFFF))
            enqueue(RFBKeyEvent.strokes(forNamedKey: "Alt_L", down: false))
            enqueue(RFBKeyEvent.strokes(forNamedKey: "Control_L", down: false))
        } else {
            eval("window.DC && window.DC.ctrlAltDel()")
        }
    }
    func sendNamedKey(_ name: String, down: Bool) {
        if useFallback {
            if down { injectFallbackKey(name) }
            return
        }
        if canSendNativeKeys {
            enqueue(RFBKeyEvent.strokes(forNamedKey: name, down: down))
            return
        }
        eval("window.DC && window.DC.sendNamedKey('\(name)', \(down ? "true" : "false"))")
    }

    func insertTypedText(_ text: String) {
        let normalized = ConsoleKeyboardInput.normalize(text)
        if useFallback {
            injectFallbackText(normalized)
            return
        }
        if canSendNativeKeys {
            enqueue(RFBKeyEvent.strokes(forText: normalized))
            return
        }
        eval("window.DC && window.DC.typeClipboard(\(jsString(normalized)))")
    }

    func deleteBackward() {
        sendNamedKey("BackSpace", down: true)
        sendNamedKey("BackSpace", down: false)
    }

    func prepareKeyboardSession() {
        // A LED rectangle can arrive before the connected message. Keep that
        // report so the Caps pill stays tied to the server, and so the one-shot
        // reset is not discarded and then skipped.
        if !capsLock.sawInitialLED {
            capsLock.beginConnection()
            onCapsLock?(nil)
        } else {
            onCapsLock?(capsLock.remoteCapsLock)
        }
        releaseRemoteModifiers()
        onKeyboardReset?()
    }

    func endKeyboardSession() {
        capsResetGeneration += 1
        capsWork?.cancel()
        capsWork = nil
        capsLock.beginConnection()
        supportsQemuExtendedKeyEvent = false
        onCapsLock?(nil)
    }

    func noteQEMUExtendedKeySupport() {
        supportsQemuExtendedKeyEvent = true
    }

    func handleLED(bitmask: UInt8) {
        let shouldReset = capsLock.handleLED(QEMULedState(raw: bitmask))
        onCapsLock?(capsLock.remoteCapsLock)
        if capsLock.remoteCapsLock != true {
            capsResetGeneration += 1
        }
        if shouldReset {
            scheduleCapsLockAutoReset()
        }
    }

    func tapCapsLock(shiftHeld: Bool = false) {
        enqueueCapsWork { [weak self] in
            guard let self else { return }
            await self.sendHeldCapsLockPulse(releaseShift: shiftHeld, extended: nil)
        }
    }

    private func scheduleCapsLockAutoReset() {
        let generation = capsResetGeneration
        enqueueCapsWork { [weak self] in
            guard let self else { return }
            let started = DispatchTime.now().uptimeNanoseconds
            try? await Task.sleep(nanoseconds: ConsoleCapsLockWire.autoResetDelayNanoseconds)
            guard !Task.isCancelled, generation == self.capsResetGeneration else { return }
            guard self.capsLock.remoteCapsLock == true else { return }
            let usedExtended = await self.sendHeldCapsLockPulse(releaseShift: true, extended: nil)
            let elapsed = DispatchTime.now().uptimeNanoseconds &- started
            if elapsed < ConsoleCapsLockWire.retryDelayNanoseconds {
                try? await Task.sleep(nanoseconds: ConsoleCapsLockWire.retryDelayNanoseconds - elapsed)
            }
            guard !Task.isCancelled, generation == self.capsResetGeneration else { return }
            guard self.capsLock.beginFallbackRetry() else { return }
            await self.sendHeldCapsLockPulse(releaseShift: true, extended: !usedExtended)
        }
    }

    /// Sends one Caps Lock pulse. `extended == nil` uses the encoding the server acknowledged.
    @discardableResult
    private func sendHeldCapsLockPulse(releaseShift: Bool, extended: Bool?) async -> Bool {
        let useExtended = extended ?? supportsQemuExtendedKeyEvent
        if canSendNativeKeys {
            _ = await ConsoleCapsLockPulseRunner.send(
                extended: useExtended,
                releaseShift: releaseShift
            ) { [weak self] frame in
                self?.socketSession?.send(frame)
            }
        } else {
            if releaseShift {
                eval("window.DC && window.DC.sendNamedKey('Shift_L', false)")
            }
            eval("window.DC && window.DC.sendNamedKey('Caps_Lock', true)")
            try? await Task.sleep(nanoseconds: ConsoleCapsLockWire.holdNanoseconds)
            eval("window.DC && window.DC.sendNamedKey('Caps_Lock', false)")
        }
        return useExtended
    }

    private func enqueueCapsWork(_ work: @escaping @MainActor () async -> Void) {
        let previous = capsWork
        capsWork = Task { @MainActor in
            await previous?.value
            guard !Task.isCancelled else { return }
            await work()
        }
    }

    func releaseRemoteModifiers() {
        sendStrokes(ConsoleKeyboardSession.modifierReleaseStrokes())
    }

    @MainActor
    func captureFramebuffer() async -> UIImage? {
        guard let webView else { return nil }
        for _ in 0..<16 {
            if let image = await readCanvasFramebuffer(from: webView) {
                return image
            }
            try? await Task.sleep(nanoseconds: 120_000_000)
        }
        return await withCheckedContinuation { continuation in
            webView.takeSnapshot(with: nil) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    @MainActor
    private func readCanvasFramebuffer(from webView: WKWebView) async -> UIImage? {
        let length = await evaluateInt(webView, "window.DC && window.DC.captureFramebuffer ? window.DC.captureFramebuffer() : 0")
        guard length > 32 else { return nil }
        var dataURL = ""
        dataURL.reserveCapacity(length)
        let chunkSize = 24_000
        var offset = 0
        while offset < length {
            let chunk = await evaluateString(
                webView,
                "window.DC && window.DC.captureFramebufferChunk ? window.DC.captureFramebufferChunk(\(offset), \(chunkSize)) : ''"
            )
            guard !chunk.isEmpty else { return nil }
            dataURL += chunk
            offset += chunk.count
        }
        guard dataURL.hasPrefix("data:image"), let comma = dataURL.firstIndex(of: ",") else { return nil }
        let encoded = String(dataURL[dataURL.index(after: comma)...])
        guard let data = Data(base64Encoded: encoded, options: [.ignoreUnknownCharacters]) else { return nil }
        return UIImage(data: data)
    }

    @MainActor
    private func evaluateString(_ webView: WKWebView, _ script: String) async -> String {
        await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(script) { result, _ in
                continuation.resume(returning: result as? String ?? "")
            }
        }
    }

    @MainActor
    private func evaluateInt(_ webView: WKWebView, _ script: String) async -> Int {
        await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(script) { result, _ in
                if let number = result as? NSNumber {
                    continuation.resume(returning: number.intValue)
                } else if let value = result as? Int {
                    continuation.resume(returning: value)
                } else {
                    continuation.resume(returning: 0)
                }
            }
        }
    }

    private func sendStrokes(_ strokes: [RFBKeyStroke]) {
        guard !strokes.isEmpty else { return }
        if canSendNativeKeys {
            enqueue(strokes)
            return
        }
        for stroke in strokes {
            let name: String
            switch stroke.keysym {
            case ConsoleKeyboardSession.capsLock: name = "Caps_Lock"
            case ConsoleKeyboardSession.shiftL: name = "Shift_L"
            case ConsoleKeyboardSession.shiftR: name = "Shift_R"
            case ConsoleKeyboardSession.controlL: name = "Control_L"
            case ConsoleKeyboardSession.altL: name = "Alt_L"
            case ConsoleKeyboardSession.superL: name = "Super_L"
            default: continue
            }
            eval("window.DC && window.DC.sendNamedKey('\(name)', \(stroke.down ? "true" : "false"))")
        }
    }

    private var canSendNativeKeys: Bool {
        !useFallback && socketSession?.isOpen == true
    }

    private func enqueue(_ strokes: [RFBKeyStroke]) {
        pendingStrokes.append(contentsOf: strokes)
        drainKeyQueue()
    }

    private func drainKeyQueue() {
        guard !sendingKeys else { return }
        sendingKeys = true
        Task { @MainActor in
            while !pendingStrokes.isEmpty {
                let stroke = pendingStrokes.removeFirst()
                socketSession?.send(packet(for: stroke))
                try? await Task.sleep(nanoseconds: RFBKeyEvent.paceNanoseconds)
            }
            sendingKeys = false
        }
    }

    private func packet(for stroke: RFBKeyStroke) -> Data {
        if supportsQemuExtendedKeyEvent,
           let xt = RFBQEMUExtendedKeyEvent.xtKeycode(for: stroke.keysym) {
            return RFBQEMUExtendedKeyEvent.packet(keysym: stroke.keysym, down: stroke.down, xtKeycode: xt)
        }
        return RFBKeyEvent.packet(keysym: stroke.keysym, down: stroke.down)
    }

    func closeNativeSocket() {
        socketSession?.disconnect()
    }

    private func injectFallbackText(_ text: String) {
        let script = """
        (function(text) {
          const target = document.querySelector('canvas') || document.body;
          for (const ch of text) {
            target.dispatchEvent(new KeyboardEvent('keydown', { key: ch, bubbles: true }));
            target.dispatchEvent(new KeyboardEvent('keyup', { key: ch, bubbles: true }));
          }
        })(\(jsString(text)));
        """
        fallbackWebView?.evaluateJavaScript(script, completionHandler: nil)
    }

    private func injectFallbackKey(_ name: String) {
        let key: String
        switch name {
        case "Return": key = "Enter"
        case "BackSpace": key = "Backspace"
        case "Escape": key = "Escape"
        case "Tab": key = "Tab"
        default: key = name
        }
        let script = """
        (function(key) {
          const target = document.querySelector('canvas') || document.body;
          target.dispatchEvent(new KeyboardEvent('keydown', { key: key, bubbles: true }));
          target.dispatchEvent(new KeyboardEvent('keyup', { key: key, bubbles: true }));
        })(\(jsString(key)));
        """
        fallbackWebView?.evaluateJavaScript(script, completionHandler: nil)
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
    var websocketURL: URL?
    var consoleURL: URL?
    var token: String?

    func makeCoordinator() -> Coordinator {
        Coordinator(
            controller: controller,
            websocketURL: websocketURL,
            consoleURL: consoleURL,
            token: token
        )
    }

    func makeUIView(context: Context) -> ConsoleTouchSurface {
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
        let surface = ConsoleTouchSurface(webView: webView)
        controller.webView = webView
        context.coordinator.attachViewport(to: surface)
        context.coordinator.load(url, cookieURL: cookieURL, in: webView)
        return surface
    }

    func updateUIView(_ surface: ConsoleTouchSurface, context: Context) {
        let webView = surface.webView
        controller.webView = webView
        context.coordinator.attachViewport(to: surface)
        context.coordinator.websocketURL = websocketURL
        context.coordinator.consoleURL = consoleURL
        context.coordinator.token = token
        if context.coordinator.loadedURL != url.absoluteString {
            context.coordinator.load(url, cookieURL: cookieURL, in: webView)
        }
    }

    static func dismantleUIView(_ uiView: ConsoleTouchSurface, coordinator: Coordinator) {
        coordinator.socket.disconnect()
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, ConsoleWebSocketSessionDelegate {
        let controller: ConsoleController
        let socket = ConsoleWebSocketSession()
        var loadedURL: String?
        var websocketURL: URL?
        var consoleURL: URL?
        var token: String?
        weak var webView: WKWebView?

        init(controller: ConsoleController, websocketURL: URL?, consoleURL: URL?, token: String?) {
            self.controller = controller
            self.websocketURL = websocketURL
            self.consoleURL = consoleURL
            self.token = token
            super.init()
            socket.delegate = self
            controller.socketSession = socket
            controller.viewportDriver.onScroll = { [weak controller] up in
                controller?.scrollWheel(up: up)
            }
        }

        func attachViewport(to surface: ConsoleTouchSurface) {
            controller.viewportDriver.attach(to: surface.overlay, webView: surface.webView)
            controller.viewportDriver.updateView(size: surface.bounds.size, insets: controller.viewportDriver.viewport.insets)
        }

        func load(_ url: URL, cookieURL: URL?, in webView: WKWebView) {
            loadedURL = url.absoluteString
            self.webView = webView
            socket.disconnect()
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
                case "framebuffer":
                    let width = CGFloat((body["width"] as? NSNumber)?.doubleValue ?? 0)
                    let height = CGFloat((body["height"] as? NSNumber)?.doubleValue ?? 0)
                    self.controller.viewportDriver.updateFramebuffer(width: width, height: height)
                case "connected":
                    self.controller.onStatus?("Connected")
                    self.controller.prepareKeyboardSession()
                case "ledstate":
                    let raw = (body["ledState"] as? NSNumber)?.uint8Value ?? 0
                    self.controller.handleLED(bitmask: raw)
                case "qemuextkey":
                    self.controller.noteQEMUExtendedKeySupport()
                case "disconnected":
                    self.controller.endKeyboardSession()
                    self.controller.onStatus?(body["text"] as? String ?? "Disconnected")
                case "wsConnect":
                    self.startNativeSocket()
                case "wsSend":
                    if let encoded = body["data"] as? String, let data = ConsoleWebSocketBridge.decodeFrame(encoded) {
                        self.socket.send(data)
                    }
                case "wsClose":
                    let code = body["code"] as? Int ?? 1000
                    let reason = body["reason"] as? String ?? ""
                    self.socket.disconnect(code: code, reason: reason)
                default:
                    break
                }
            }
        }

        private func startNativeSocket() {
            guard let websocketURL, let consoleURL else {
                controller.onStatus?("Missing console WebSocket URL")
                evaluate("window.DC && window.DC.nativeWSClose(1006, 'Missing console WebSocket URL')")
                return
            }
            controller.onStatus?("Connecting native binary WebSocket…")
            socket.connect(websocketURL: websocketURL, consoleURL: consoleURL, token: token ?? ConsoleSessionAuth.token(from: consoleURL))
        }

        func consoleWebSocketDidOpen(protocolName: String) {
            evaluate("window.DC && window.DC.nativeWSOpen(\(jsString(protocolName)))")
        }

        func consoleWebSocketDidReceive(data: Data) {
            let encoded = ConsoleWebSocketBridge.encodeFrame(data)
            evaluate("window.DC && window.DC.nativeWSMessage(\(jsString(encoded)))")
        }

        func consoleWebSocketDidReceive(text: String) {
            let encoded = ConsoleWebSocketBridge.encodeFrame(Data(text.utf8))
            evaluate("window.DC && window.DC.nativeWSMessage(\(jsString(encoded)))")
        }

        func consoleWebSocketDidClose(code: Int, reason: String, detail: String?) {
            var closeReason = reason
            if let detail, !detail.isEmpty {
                closeReason = closeReason.isEmpty ? detail : closeReason + " · " + detail
            }
            evaluate("window.DC && window.DC.nativeWSClose(\(code), \(jsString(closeReason)))")
        }

        func consoleWebSocketDidUpdateStatus(_ text: String) {
            controller.onStatus?(text)
        }

        private func evaluate(_ script: String) {
            webView?.evaluateJavaScript(script, completionHandler: nil)
        }

        private func jsString(_ text: String) -> String {
            let data = try? JSONSerialization.data(withJSONObject: [text])
            let encoded = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
            return String(encoded.dropFirst().dropLast())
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
    var controller: ConsoleController

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        controller.fallbackWebView = web
        Task { @MainActor in
            await ConsoleSessionAuth.installTokenCookie(
                for: cookieURL,
                in: web.configuration.websiteDataStore.httpCookieStore
            )
            web.load(URLRequest(url: url))
        }
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        controller.fallbackWebView = uiView
    }
}

struct ConsoleKeyboardResponder: UIViewRepresentable {
    var isActive: Bool
    var onInsert: (String) -> Void
    var onDelete: () -> Void
    var onDismiss: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onInsert: onInsert, onDelete: onDelete, onDismiss: onDismiss)
    }

    func makeUIView(context: Context) -> KeyboardCaptureView {
        let view = KeyboardCaptureView()
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.coordinator = context.coordinator
        return view
    }

    func updateUIView(_ uiView: KeyboardCaptureView, context: Context) {
        context.coordinator.onInsert = onInsert
        context.coordinator.onDelete = onDelete
        context.coordinator.onDismiss = onDismiss
        uiView.coordinator = context.coordinator
        uiView.autocapitalizationType = .none
        uiView.autocorrectionType = .no
        if isActive {
            if !uiView.isFirstResponder {
                DispatchQueue.main.async { uiView.becomeFirstResponder() }
            }
        } else if uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
    }

    final class Coordinator {
        var onInsert: (String) -> Void
        var onDelete: () -> Void
        var onDismiss: () -> Void

        init(onInsert: @escaping (String) -> Void, onDelete: @escaping () -> Void, onDismiss: @escaping () -> Void) {
            self.onInsert = onInsert
            self.onDelete = onDelete
            self.onDismiss = onDismiss
        }
    }
}

final class KeyboardCaptureView: UIView, UIKeyInput {
    weak var coordinator: ConsoleKeyboardResponder.Coordinator?

    override var canBecomeFirstResponder: Bool { true }

    var hasText: Bool { true }

    var keyboardType: UIKeyboardType = .asciiCapable
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var textContentType: UITextContentType? = nil
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no

    func insertText(_ text: String) {
        coordinator?.onInsert(RFBKeyEvent.normalize(text))
    }

    func deleteBackward() {
        coordinator?.onDelete()
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            coordinator?.onDismiss()
        }
        return resigned
    }
}
