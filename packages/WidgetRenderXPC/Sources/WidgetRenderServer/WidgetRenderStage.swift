import AppKit
import QuartzCore
import WidgetRenderCore
import WidgetRenderXPC

final class WidgetRenderStage {
    static let origin = NSPoint(x: -30000, y: -30000)
    static let step: CGFloat = CGFloat(WidgetRenderStageLayout.step)
    static var margin: CGFloat = CGFloat(WidgetRenderStageLayout.defaultMargin)

    let window: NSWindow
    let container: NSView
    let content: NSView
    private var layout: WidgetRenderStageLayout

    var size: CGSize {
        return CGSize(width: layout.width, height: layout.height)
    }

    var canvas: CGSize {
        return CGSize(width: layout.canvasWidth, height: layout.canvasHeight)
    }

    var scale: CGFloat {
        return CGFloat(layout.scale)
    }

    var top: CGFloat {
        return CGFloat(layout.top)
    }

    static func canvasHeight(for height: CGFloat) -> CGFloat {
        return CGFloat(WidgetRenderStageLayout.canvasHeight(for: Double(height)))
    }

    init(content: NSView, size: CGSize, scale: CGFloat) {
        self.content = content
        self.layout = WidgetRenderStageLayout(width: Double(size.width), height: Double(size.height), scale: Double(scale), windowThreshold: WidgetRenderXPCInterface.windowThreshold, margin: Double(WidgetRenderStage.margin))
        let frame = NSRect(origin: WidgetRenderStage.origin, size: NSSize(width: layout.canvasWidth, height: layout.canvasHeight))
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
        _ = applyLayout(regrow: true)
    }

    var root: CALayer? {
        return container.layer
    }

    var pixelSize: (width: Int, height: Int) {
        return layout.pixelSize
    }

    var windowed: Bool {
        return layout.isWindowed(threshold: WidgetRenderXPCInterface.windowThreshold)
    }

    func resize(_ size: CGSize, scale: CGFloat) -> Bool {
        let previousTop = layout.top
        let previousSize = self.size
        let regrow = layout.resize(width: Double(size.width), height: Double(size.height), scale: Double(scale), windowThreshold: WidgetRenderXPCInterface.windowThreshold, margin: Double(WidgetRenderStage.margin))
        guard regrow || layout.top != previousTop || self.size != previousSize else {
            return false
        }
        return applyLayout(regrow: regrow)
    }

    func setViewport(top: CGFloat, height: CGFloat) -> Bool {
        let previousTop = layout.top
        let regrow = layout.setViewport(top: Double(top), height: Double(height), windowThreshold: WidgetRenderXPCInterface.windowThreshold, margin: Double(WidgetRenderStage.margin))
        guard regrow || layout.top != previousTop else {
            return false
        }
        return applyLayout(regrow: regrow)
    }

    private func applyLayout(regrow: Bool) -> Bool {
        let currentSize = size
        let currentCanvas = canvas
        if regrow {
            window.setContentSize(NSSize(width: currentCanvas.width, height: currentCanvas.height))
            window.setFrameOrigin(WidgetRenderStage.origin)
            container.frame = NSRect(origin: .zero, size: window.contentLayoutRect.size)
            applyTransform()
        }
        let placed = NSRect(x: 0, y: currentCanvas.height + top - currentSize.height, width: currentSize.width, height: currentSize.height)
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
