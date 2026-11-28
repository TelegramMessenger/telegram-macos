import Cocoa
import Postbox

public protocol PeerDropTarget: NSView {
    var dropTargetPeer: Peer? { get }
    var dropTargetRect: NSRect { get }
    var dropTargetCornerRadius: CGFloat { get }
}

public extension PeerDropTarget {
    var dropTargetRect: NSRect {
        return bounds
    }

    var dropTargetCornerRadius: CGFloat {
        return 10
    }
}
