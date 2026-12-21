import CoreGraphics
import Foundation

struct ConsoleViewportInsets: Equatable {
    var top: CGFloat = 0
    var leading: CGFloat = 0
    var bottom: CGFloat = 0
    var trailing: CGFloat = 0
}

struct ConsoleViewport: Equatable {
    var framebuffer: CGSize
    var viewSize: CGSize
    var insets: ConsoleViewportInsets
    var zoomScale: CGFloat
    var pan: CGPoint

    static let fitEpsilon: CGFloat = 0.02
    static let maxZoomMultiplier: CGFloat = 4

    init(
        framebuffer: CGSize,
        viewSize: CGSize,
        insets: ConsoleViewportInsets = ConsoleViewportInsets(),
        zoomScale: CGFloat? = nil,
        pan: CGPoint = .zero
    ) {
        self.framebuffer = framebuffer
        self.viewSize = viewSize
        self.insets = insets
        let fit = Self.fitScale(framebuffer: framebuffer, viewSize: viewSize, insets: insets)
        self.zoomScale = zoomScale ?? fit
        self.pan = pan
        clamp()
    }

    var visibleRect: CGRect {
        CGRect(
            x: insets.leading,
            y: insets.top,
            width: max(1, viewSize.width - insets.leading - insets.trailing),
            height: max(1, viewSize.height - insets.top - insets.bottom)
        )
    }

    var fitScale: CGFloat {
        Self.fitScale(framebuffer: framebuffer, viewSize: viewSize, insets: insets)
    }

    var minimumZoom: CGFloat { fitScale }

    var maximumZoom: CGFloat { max(fitScale * Self.maxZoomMultiplier, fitScale) }

    var isFitted: Bool { zoomScale <= fitScale + Self.fitEpsilon }

    var scaledSize: CGSize {
        CGSize(width: framebuffer.width * zoomScale, height: framebuffer.height * zoomScale)
    }

    var canPan: Bool {
        let scaled = scaledSize
        let visible = visibleRect
        return scaled.width > visible.width + 0.5 || scaled.height > visible.height + 0.5
    }

    static func fitScale(framebuffer: CGSize, viewSize: CGSize, insets: ConsoleViewportInsets) -> CGFloat {
        let visibleWidth = max(1, viewSize.width - insets.leading - insets.trailing)
        let visibleHeight = max(1, viewSize.height - insets.top - insets.bottom)
        guard framebuffer.width > 0, framebuffer.height > 0 else { return 1 }
        return min(visibleWidth / framebuffer.width, visibleHeight / framebuffer.height)
    }

    static func clampedZoom(_ zoom: CGFloat, fitScale: CGFloat) -> CGFloat {
        let minimum = fitScale
        let maximum = max(fitScale * maxZoomMultiplier, fitScale)
        return min(max(zoom, minimum), maximum)
    }

    mutating func updateLayout(framebuffer: CGSize, viewSize: CGSize, insets: ConsoleViewportInsets, preserveZoom: Bool) {
        let wasFitted = isFitted
        self.framebuffer = framebuffer
        self.viewSize = viewSize
        self.insets = insets
        if !preserveZoom || wasFitted {
            zoomScale = fitScale
            pan = centeredPan()
        } else {
            clamp()
        }
    }

    mutating func setZoom(_ zoom: CGFloat, anchor: CGPoint? = nil) {
        let midpoint = anchor ?? CGPoint(x: visibleRect.midX, y: visibleRect.midY)
        pinch(to: zoom, midpoint: midpoint)
    }

    mutating func pinch(to proposedZoom: CGFloat, midpoint: CGPoint) {
        let oldZoom = max(zoomScale, 0.0001)
        let framebufferX = (midpoint.x - pan.x) / oldZoom
        let framebufferY = (midpoint.y - pan.y) / oldZoom
        zoomScale = Self.clampedZoom(proposedZoom, fitScale: fitScale)
        pan = CGPoint(
            x: midpoint.x - framebufferX * zoomScale,
            y: midpoint.y - framebufferY * zoomScale
        )
        pan = clampedPan(pan)
    }

    mutating func panBy(_ delta: CGPoint) {
        pan = clampedPan(CGPoint(x: pan.x + delta.x, y: pan.y + delta.y))
    }

    mutating func resetToFit() {
        zoomScale = fitScale
        pan = centeredPan()
    }

    mutating func clamp() {
        zoomScale = Self.clampedZoom(zoomScale, fitScale: fitScale)
        pan = clampedPan(pan)
    }

    func clampedPan(_ proposed: CGPoint) -> CGPoint {
        let scaled = scaledSize
        let visible = visibleRect
        let x: CGFloat
        if scaled.width <= visible.width {
            x = visible.minX + (visible.width - scaled.width) / 2
        } else {
            let minX = visible.maxX - scaled.width
            x = min(visible.minX, max(minX, proposed.x))
        }
        let y: CGFloat
        if scaled.height <= visible.height {
            y = visible.minY + (visible.height - scaled.height) / 2
        } else {
            let minY = visible.maxY - scaled.height
            y = min(visible.minY, max(minY, proposed.y))
        }
        return CGPoint(x: x, y: y)
    }

    func centeredPan() -> CGPoint {
        clampedPan(.zero)
    }

    func framebufferPoint(from viewPoint: CGPoint) -> CGPoint {
        let zoom = max(zoomScale, 0.0001)
        let x = (viewPoint.x - pan.x) / zoom
        let y = (viewPoint.y - pan.y) / zoom
        return CGPoint(
            x: min(max(x, 0), max(framebuffer.width - 1, 0)),
            y: min(max(y, 0), max(framebuffer.height - 1, 0))
        )
    }

    func viewPoint(from framebufferPoint: CGPoint) -> CGPoint {
        CGPoint(
            x: pan.x + framebufferPoint.x * zoomScale,
            y: pan.y + framebufferPoint.y * zoomScale
        )
    }
}

enum ConsoleScrollWheel {
    static let stepPoints: CGFloat = 24

    /// Finger moving down reveals earlier content, which is wheel-up.
    static func wheelUp(forVerticalTravel dy: CGFloat) -> Bool {
        dy > 0
    }

    static func steps(accumulated: inout CGFloat, delta: CGFloat, step: CGFloat = stepPoints) -> [Bool] {
        accumulated += delta
        var directions: [Bool] = []
        while abs(accumulated) >= step {
            let up = wheelUp(forVerticalTravel: accumulated)
            directions.append(up)
            accumulated -= up ? step : -step
        }
        return directions
    }
}
