import UIKit
import WebKit

final class ConsoleViewportDriver: NSObject, UIGestureRecognizerDelegate {
    private(set) var viewport = ConsoleViewport(
        framebuffer: CGSize(width: 1280, height: 800),
        viewSize: CGSize(width: 390, height: 844)
    )
    var scrollMode = false
    var pointer = CGPoint(x: 640, y: 400)
    var onScroll: ((Bool) -> Void)?
    var onReset: (() -> Void)?

    private weak var webView: WKWebView?
    private weak var gestureView: UIView?
    private var pinchStartZoom: CGFloat = 1
    private var scrollAccum: CGFloat = 0
    private var panRecognizer: UIPanGestureRecognizer?
    private var installed = false
    private var pinching = false
    private var scaleMode = "fit"
    private var hasFramebuffer = false
    private var followsFit = true

    func attach(to gestureView: UIView, webView: WKWebView) {
        self.gestureView = gestureView
        self.webView = webView
        guard !installed else { return }
        installed = true

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.delegate = self
        pinch.cancelsTouchesInView = true

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        pan.cancelsTouchesInView = true
        panRecognizer = pan

        let reset = UITapGestureRecognizer(target: self, action: #selector(handleResetTap(_:)))
        reset.numberOfTapsRequired = 2
        reset.numberOfTouchesRequired = 2
        reset.cancelsTouchesInView = true

        gestureView.addGestureRecognizer(pinch)
        gestureView.addGestureRecognizer(pan)
        gestureView.addGestureRecognizer(reset)
        gestureView.isMultipleTouchEnabled = true
        webView.isMultipleTouchEnabled = true
    }

    func setScrollMode(_ enabled: Bool) {
        scrollMode = enabled
        panRecognizer?.minimumNumberOfTouches = enabled ? 1 : 2
        panRecognizer?.maximumNumberOfTouches = enabled ? 2 : 2
        apply()
    }

    func updateFramebuffer(width: CGFloat, height: CGFloat) {
        guard width > 1, height > 1 else { return }
        let size = CGSize(width: width, height: height)
        guard size != viewport.framebuffer || !hasFramebuffer else {
            apply()
            return
        }
        hasFramebuffer = true
        viewport.updateLayout(
            framebuffer: size,
            viewSize: currentViewSize(),
            insets: viewport.insets,
            preserveZoom: false
        )
        followsFit = scaleMode != "native"
        if scaleMode == "native" {
            viewport.setZoom(1)
        }
        apply()
    }

    func updateView(size: CGSize, insets: ConsoleViewportInsets) {
        guard size.width > 1, size.height > 1 else { return }
        viewport.updateLayout(
            framebuffer: viewport.framebuffer,
            viewSize: size,
            insets: insets,
            preserveZoom: !followsFit
        )
        apply()
    }

    func resetToFit() {
        followsFit = true
        scaleMode = "fit"
        viewport.resetToFit()
        apply()
        onReset?()
    }

    func setScaleMode(_ mode: String) {
        scaleMode = mode
        if mode == "native" {
            followsFit = false
            viewport.setZoom(1)
        } else {
            followsFit = true
            viewport.resetToFit()
        }
        apply()
    }

    func apply() {
        guard let webView else { return }
        let zoom = viewport.zoomScale
        let panX = viewport.pan.x
        let panY = viewport.pan.y
        let script = "window.DC && window.DC.applyViewport(\(zoom), \(panX), \(panY))"
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        if scrollMode { return true }
        if pan.numberOfTouches < 2 { return false }
        if viewport.isFitted || !viewport.canPan {
            let velocity = pan.velocity(in: gestureView ?? webView)
            return abs(velocity.y) >= abs(velocity.x)
        }
        return true
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        guard let host = gestureView ?? webView else { return }
        let midpoint = gesture.location(in: host)
        switch gesture.state {
        case .began:
            pinching = true
            pinchStartZoom = viewport.zoomScale
        case .changed:
            followsFit = false
            viewport.pinch(to: pinchStartZoom * gesture.scale, midpoint: midpoint)
            apply()
        case .ended, .cancelled:
            viewport.pinch(to: pinchStartZoom * gesture.scale, midpoint: midpoint)
            followsFit = viewport.isFitted
            apply()
            pinching = false
        default:
            break
        }
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let host = gestureView ?? webView else { return }
        let translation = gesture.translation(in: host)
        let scrolling = !pinching && (scrollMode || ((viewport.isFitted || !viewport.canPan) && gesture.numberOfTouches >= 2))
        switch gesture.state {
        case .began:
            scrollAccum = 0
        case .changed:
            if scrolling {
                for up in ConsoleScrollWheel.steps(accumulated: &scrollAccum, delta: translation.y) {
                    onScroll?(up)
                }
            } else if gesture.numberOfTouches >= 2 {
                followsFit = false
                viewport.panBy(translation)
                apply()
            }
            gesture.setTranslation(.zero, in: host)
        case .ended, .cancelled:
            scrollAccum = 0
        default:
            break
        }
    }

    @objc private func handleResetTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        resetToFit()
    }

    private func currentViewSize() -> CGSize {
        let size = gestureView?.bounds.size ?? webView?.bounds.size ?? viewport.viewSize
        return size
    }
}

/// Sits above the console web view so pinch, pan, and wheel gestures are not swallowed by WebKit.
final class ConsoleTouchSurface: UIView {
    let webView: WKWebView
    let overlay = ConsoleTouchOverlay()

    init(webView: WKWebView) {
        self.webView = webView
        super.init(frame: .zero)
        backgroundColor = .black
        webView.translatesAutoresizingMaskIntoConstraints = true
        overlay.translatesAutoresizingMaskIntoConstraints = true
        overlay.webView = webView
        addSubview(webView)
        addSubview(overlay)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        webView.frame = bounds
        overlay.frame = bounds
    }
}

final class ConsoleTouchOverlay: UIView {
    weak var webView: WKWebView?
    private var forwarding = false
    private var lastPoint = CGPoint.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isMultipleTouchEnabled = true
        isExclusiveTouch = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let active = activeCount(event)
        if active >= 2 {
            if forwarding {
                send("cancel", point: lastPoint)
            }
            forwarding = false
            return
        }
        guard let touch = touches.first else { return }
        forwarding = true
        lastPoint = touch.location(in: self)
        send("began", point: lastPoint)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard forwarding, activeCount(event) < 2, let touch = touches.first else { return }
        lastPoint = touch.location(in: self)
        send("moved", point: lastPoint)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard forwarding else { return }
        if let touch = touches.first {
            lastPoint = touch.location(in: self)
        }
        if activeCount(event) == 0 {
            forwarding = false
            send("ended", point: lastPoint)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard forwarding else { return }
        forwarding = false
        send("cancel", point: lastPoint)
    }

    private func activeCount(_ event: UIEvent?) -> Int {
        event?.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? 0
    }

    private func send(_ phase: String, point: CGPoint) {
        let script = "window.DC && window.DC.nativeTouch('\(phase)', \(point.x), \(point.y))"
        webView?.evaluateJavaScript(script, completionHandler: nil)
    }
}
