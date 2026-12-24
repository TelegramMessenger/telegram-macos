import AppKit
import PlatformMac
import PlatformServices
import LoomCore
import LoomUI

public final class HostDropTarget: LoomHostDropTarget {
    public private(set) var dropTypes = [PlatformPasteboardType]().map(\.nativeType)
    private let handler: PlatformDropHandler

    public init(_ handler: PlatformDropHandler) {
        self.handler = handler
        dropTypes = handler.dropTypes.map(\.nativeType)
    }

    private func drop(_ info: NSDraggingInfo) -> PlatformDrop {
        PlatformDrop(source: (info.draggingSource as? DragSession)?.owner ?? info.draggingSource as AnyObject?, sequence: info.draggingSequenceNumber,
                     location: info.draggingLocation, allowsCopy: info.draggingSourceOperationMask.contains(.copy), pasteboard: info.platformPasteboard)
    }

    public func update(_ sender: NSDraggingInfo) -> NSDragOperation { handler.accepts(drop(sender)) ? .copy : [] }
    public func perform(_ sender: NSDraggingInfo) -> Bool { handler.receive(drop(sender)) }
    public func exit() { handler.exit() }
}

public final class DragSession: NSObject, NSDraggingSource {
    public enum Content {
        case file(String)
        case token(String, PlatformPasteboardType)
    }

    fileprivate weak var owner: AnyObject?
    private let leavesApp: Bool
    private let moved: (CGPoint) -> Void
    private let ended: (CGPoint, CGRect?) -> Void

    public init(owner: AnyObject, leavesApp: Bool, moved: @escaping (CGPoint) -> Void = { _ in }, ended: @escaping (CGPoint, CGRect?) -> Void) {
        (self.owner, self.leavesApp, self.moved, self.ended) = (owner, leavesApp, moved, ended)
    }

    public func begin(_ content: Content, from view: LoomView, event: PlatformInputEvent, frame: CGRect, image: CGImage, size: CGSize) {
        guard let event = event as? NSEvent else { return }
        let item: NSDraggingItem
        switch content {
        case let .file(path): item = NSDraggingItem(pasteboardWriter: NSURL(fileURLWithPath: path))
        case let .token(string, type): item = type.draggingItem(string: string)
        }
        item.setDraggingFrame(frame, contents: NSImage(cgImage: image, size: size))
        view.beginDraggingSession(with: [item], event: event, source: self).animatesToStartingPositionsOnCancelOrFail = leavesApp
    }

    public func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        (context == .outsideApplication) == leavesApp ? .copy : []
    }

    public func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { !leavesApp }

    public func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) { moved(session.draggingLocation) }

    public func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        var frame: CGRect?
        session.enumeratePasteboardFrames { frame = $0 }
        ended(session.draggingLocation, frame)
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

open class PointerPlugin: LoomViewPlugin {
    public init() {}

    open func pressed(_ view: LoomView, at point: CGPoint, event: PlatformInputEvent) -> Bool { false }
    open func scrolled(_ view: LoomView) {}
    open func mouseDragged(_ view: LoomView, at point: CGPoint) -> Bool { false }
    open func mouseUp(_ view: LoomView, at point: CGPoint) -> Bool { false }
    open func mouseMoved(_ view: LoomView, at point: CGPoint?) {}
    open func didRender(_ view: LoomView) {}
    open func didScroll(_ view: LoomView, _ scroll: Element) {}
    open func windowChanged(_ view: LoomView) {}
    open func detach(_ view: LoomView) {}
    open var blocksScrollFastPath: Bool { false }
    public func transform(for element: Element) -> CATransform3D? { nil }
    public func mouseDown(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool { (event as? PlatformInputEvent).map { pressed(view, at: point, event: $0) } == true }
    public func scrollWheel(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool {
        scrolled(view)
        return false
    }
}
