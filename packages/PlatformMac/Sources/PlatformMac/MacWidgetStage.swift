import AppKit
import PlatformServices

final class MacWidgetStage: PlatformWidgetStage {
    let content: PlatformHost
    var window: PlatformWindow { nativeWindow }
    var rootLayer: AnyObject? { container.layer }
    var contentFrame: CGRect { content.frame }

    private let nativeWindow: NSWindow
    private let container: MacSnapshotHost
    private let origin: CGPoint

    init?(content: PlatformHost, origin: CGPoint, canvasSize: CGSize, scale: CGFloat) {
        let frame = CGRect(origin: origin, size: canvasSize)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.animationBehavior = .none
        window.collectionBehavior = [.transient, .ignoresCycle, .stationary]
        guard let container = window.contentView else {
            return nil
        }
        container.wantsLayer = true
        container.layer?.masksToBounds = false
        window.setFrameOrigin(origin)
        window.orderFrontRegardless()
        container.attachSlot(content, below: nil)
        self.content = content
        self.origin = origin
        self.nativeWindow = window
        self.container = container
        applyCanvas(size: canvasSize, scale: scale)
    }

    func applyCanvas(size: CGSize, scale: CGFloat) {
        nativeWindow.setContentSize(size)
        nativeWindow.setFrameOrigin(origin)
        container.frame = CGRect(origin: .zero, size: nativeWindow.contentLayoutRect.size)
        Platform.current.compositor.batch(animated: false) {
            container.layer?.sublayerTransform = CATransform3DConcat(CATransform3DMakeScale(scale, -scale, 1), CATransform3DMakeTranslation(0, size.height * scale, 0))
        }
    }

    func setContentFrame(_ frame: CGRect) {
        content.frame = frame
    }

    func windowPoint(_ point: CGPoint) -> CGPoint {
        let local = content.isFlipped ? point : CGPoint(x: point.x, y: content.bounds.height - point.y)
        return content.point(local, toHost: nil)
    }

    func hit(_ point: CGPoint) -> PlatformHost? {
        return content.host(at: container.point(point, fromHost: nil)) ?? container.host(at: point)
    }

    func close() {
        content.removeFromSuperview()
        nativeWindow.orderOut(nil)
        nativeWindow.close()
    }
}
