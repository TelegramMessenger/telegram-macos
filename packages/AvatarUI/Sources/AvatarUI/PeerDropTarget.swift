import Cocoa
import ObjectiveC
import Postbox

public struct PeerDropTarget {
    public enum Item {
        case peer(Peer)
        case message(Message, chat: Peer)
    }

    public let item: Item
    public let rect: NSRect
    public let cornerRadius: CGFloat

    public init(item: Item, rect: NSRect, cornerRadius: CGFloat = 10) {
        self.item = item
        self.rect = rect
        self.cornerRadius = cornerRadius
    }

    public static func resolve(in window: NSWindow, atWindowPoint point: NSPoint) -> PeerDropTarget? {
        guard let content = window.contentView, let frame = content.superview else {
            return nil
        }
        var current = content.hitTest(frame.convert(point, from: nil))
        while let view = current {
            if let resolve = view.peerDropTargets, let target = resolve(point) {
                return target
            }
            current = view.superview
        }
        return nil
    }
}

private final class PeerDropTargetResolver: NSObject {
    let resolve: (NSPoint) -> PeerDropTarget?

    init(_ resolve: @escaping (NSPoint) -> PeerDropTarget?) {
        self.resolve = resolve
    }
}

private var peerDropTargetsKey: UInt8 = 0

public extension NSView {
    var peerDropTargets: ((NSPoint) -> PeerDropTarget?)? {
        get {
            (objc_getAssociatedObject(self, &peerDropTargetsKey) as? PeerDropTargetResolver)?.resolve
        }
        set {
            objc_setAssociatedObject(self, &peerDropTargetsKey, newValue.map(PeerDropTargetResolver.init), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }
}
