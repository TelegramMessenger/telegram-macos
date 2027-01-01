import AppKit
import PlatformMac
import PlatformServices
import LoomCore
import LoomUI

class DragSession: NSObject, NSDraggingSource {
    var leavesApp: Bool { true }
    private let moved: (CGPoint) -> Void
    private let ended: (CGPoint, CGRect?) -> Void

    init(moved: @escaping (CGPoint) -> Void = { _ in }, ended: @escaping (CGPoint, CGRect?) -> Void) {
        (self.moved, self.ended) = (moved, ended)
    }

    func begin(_ content: NSPasteboardWriting, from view: any LoomPageView, event: PlatformInputEvent, frame: CGRect, image: CGImage, size: CGSize) {
        guard let event = event as? NSEvent else { return }
        let item = NSDraggingItem(pasteboardWriter: content)
        item.setDraggingFrame(frame, contents: NSImage(cgImage: image, size: size))
        view.beginDraggingSession(with: [item], event: event, source: self).animatesToStartingPositionsOnCancelOrFail = leavesApp
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        (context == .outsideApplication) == leavesApp ? .copy : []
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { !leavesApp }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) { moved(session.draggingLocation) }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        var frame: CGRect?
        session.enumeratePasteboardFrames { frame = $0 }
        ended(session.draggingLocation, frame)
    }
}

final class AppDragSession: DragSession, LoomAppDragSource {
    let appDragToken: String
    override var leavesApp: Bool { false }

    init(_ token: String, moved: @escaping (CGPoint) -> Void, ended: @escaping (CGPoint, CGRect?) -> Void) {
        appDragToken = token
        super.init(moved: moved, ended: ended)
    }
}

public final class FloatingPreview {
    private let panel: NSPanel
    private let layer = SimpleLayer()

    public init(_ image: CGImage, frame: CGRect) {
        panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.contentView?.wantsLayer = true
        layer.contents = image
        layer.contentsGravity = .resize
        layer.frame = CGRect(origin: .zero, size: panel.frame.size)
        panel.contentView?.layer?.addSublayer(layer)
        panel.orderFront(nil)
    }

    public var pose: (frame: CGRect, alpha: CGFloat, transform: CATransform3D)? {
        layer.presentation().map { shown in
            let size = shown.bounds.size
            let origin = CGPoint(x: shown.position.x - size.width / 2 + panel.frame.minX, y: shown.position.y - size.height / 2 + panel.frame.minY)
            return (CGRect(origin: origin, size: size), CGFloat(shown.opacity), shown.transform)
        }
    }

    public func play(_ motion: Value, key: String, in frame: CGRect, to end: (frame: CGRect, alpha: CGFloat, transform: CATransform3D), completion: @escaping () -> Void) -> Bool {
        withoutLayerActions {
            layer.removeAllAnimations()
            panel.setFrame(frame, display: false)
            layer.bounds = CGRect(origin: .zero, size: end.frame.size)
            layer.position = CGPoint(x: end.frame.midX - frame.minX, y: end.frame.midY - frame.minY)
            layer.opacity = Float(end.alpha)
            layer.transform = end.transform
            return LoomHostedKeyframes.run(motion, on: layer, key: key, completion: completion)
        }
    }

    deinit {
        layer.removeAllAnimations()
        panel.close()
    }
}
