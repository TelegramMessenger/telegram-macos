import AppKit
import QuartzCore
import WidgetRenderXPC

final class WidgetRenderStage {
    static let origin = NSPoint(x: -30000, y: -30000)
    static let step: CGFloat = 128
    static var margin: CGFloat = 512

    let window: NSWindow
    let container: NSView
    let content: NSView
    private(set) var size: CGSize
    private(set) var canvas: CGSize
    private(set) var scale: CGFloat
    private(set) var top: CGFloat = 0
    private var viewport: (top: CGFloat, height: CGFloat)?

    static func canvasHeight(for height: CGFloat) -> CGFloat {
        return max(step, (height / step).rounded(.up) * step)
    }

    init(content: NSView, size: CGSize, scale: CGFloat) {
        self.content = content
        self.size = CGSize(width: size.width.isFinite ? min(4096, max(1, size.width)) : 1, height: size.height.isFinite ? min(16384, max(1, size.height)) : 1)
        self.scale = scale.isFinite ? min(4, max(1, scale)) : 1
        self.canvas = CGSize(width: self.size.width, height: WidgetRenderStage.canvasHeight(for: self.size.height))
        let frame = NSRect(origin: WidgetRenderStage.origin, size: NSSize(width: canvas.width, height: canvas.height))
        window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.animationBehavior = .none
        window.collectionBehavior = [.transient, .ignoresCycle, .stationary]
        container = NSView(frame: NSRect(origin: .zero, size: frame.size))
        container.wantsLayer = true
        container.layer?.masksToBounds = false
        window.contentView = container
        window.setFrameOrigin(WidgetRenderStage.origin)
        window.orderFrontRegardless()
        container.addSubview(content)
        _ = update(force: true)
    }

    var root: CALayer? {
        return container.layer
    }

    var pixelSize: (width: Int, height: Int) {
        return WidgetSurfaceLayout.pixelSize(width: Double(canvas.width), height: Double(canvas.height), scale: Double(scale)) ?? (0, 0)
    }

    var windowed: Bool {
        return size.height > CGFloat(WidgetRenderXPCInterface.windowThreshold)
    }

    func resize(_ size: CGSize, scale: CGFloat) -> Bool {
        guard size.width.isFinite, size.height.isFinite, scale.isFinite, size.width > 0, size.width <= 4096, size.height > 0, size.height <= 16384, scale >= 1, scale <= 4 else { return false }
        let size = CGSize(width: max(1, size.width), height: max(1, size.height))
        let scale = max(1, scale)
        guard size != self.size || scale != self.scale else {
            return false
        }
        let rescaled = scale != self.scale
        self.size = size
        self.scale = scale
        return update(force: rescaled)
    }

    func setViewport(top: CGFloat, height: CGFloat) -> Bool {
        guard top.isFinite, height.isFinite, height > 0, height <= 16384 else { return false }
        let viewport = (top: max(0, top), height: max(1, height))
        if let current = self.viewport, abs(current.top - viewport.top) < 1, abs(current.height - viewport.height) < 1 {
            return false
        }
        self.viewport = viewport
        return update(force: false)
    }

    private func wantedCanvasHeight() -> CGFloat {
        guard windowed else {
            return WidgetRenderStage.canvasHeight(for: size.height)
        }
        let visible = viewport?.height ?? CGFloat(WidgetRenderXPCInterface.windowThreshold)
        return WidgetRenderStage.canvasHeight(for: min(size.height, visible + 2 * WidgetRenderStage.margin))
    }

    private func wantedTop(_ height: CGFloat) -> CGFloat {
        guard windowed, let viewport = viewport else {
            return 0
        }
        let limit = max(0, size.height - height)
        let slack = WidgetRenderStage.margin / 4
        let current = min(top, limit)
        let coversAbove = current == 0 || viewport.top >= current + slack
        let coversBelow = current >= limit || viewport.top + viewport.height <= current + height - slack
        if coversAbove && coversBelow {
            return current
        }
        return min(max(0, (viewport.top - WidgetRenderStage.margin).rounded(.down)), limit)
    }

    private func update(force: Bool) -> Bool {
        let wanted = wantedCanvasHeight()
        let regrow = force || size.width != canvas.width || wanted > canvas.height || wanted < canvas.height - 2 * WidgetRenderStage.step
        if regrow {
            canvas = CGSize(width: size.width, height: wanted)
            window.setContentSize(NSSize(width: canvas.width, height: canvas.height))
            window.setFrameOrigin(WidgetRenderStage.origin)
            container.frame = NSRect(origin: .zero, size: window.contentLayoutRect.size)
            applyTransform()
        }
        top = wantedTop(canvas.height)
        let placed = NSRect(x: 0, y: canvas.height + top - size.height, width: size.width, height: size.height)
        if regrow || content.frame != placed {
            content.frame = placed
            CATransaction.flush()
        }
        return regrow
    }

    private func applyTransform() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.layer?.sublayerTransform = CATransform3DConcat(CATransform3DMakeScale(scale, -scale, 1), CATransform3DMakeTranslation(0, canvas.height * scale, 0))
        CATransaction.commit()
    }

    func windowPoint(_ point: CGPoint) -> NSPoint {
        let local = content.isFlipped ? point : NSPoint(x: point.x, y: content.bounds.height - point.y)
        return content.convert(local, to: nil)
    }

    func hit(_ windowPoint: NSPoint) -> NSView? {
        return content.hitTest(container.convert(windowPoint, from: nil)) ?? container.hitTest(windowPoint)
    }

    func close() {
        content.removeFromSuperview()
        window.orderOut(nil)
        window.close()
    }
}
