import Foundation
import HostedRows
import LoomUI

open class ChatHistoryStickItem: HostedRowItem {
    private let _stableId = Int64(arc4random())
    open override var stableId: AnyHashable {
        return _stableId
    }

    open override func isEqual(_ object: Any?) -> Bool {
        return self === object as? ChatHistoryStickItem
    }

    open override var height: CGFloat {
        return 30.0
    }

    public required override init(_ initialSize: NSSize) {
        super.init(initialSize)
    }

    open override func viewClass() -> AnyClass {
        return LoomView.self
    }

    open override var canBeAnchor: Bool {
        return false
    }
}

public protocol ChatHistoryGroupResolver: AnyObject {
    func findGroupStableId(for stableId: AnyHashable) -> AnyHashable?
}

public final class ChatHistoryTransition {
    public let inserted: [(Int, HostedRowItem)]
    public let updated: [(Int, HostedRowItem)]
    public let deleted: [Int]
    public let animateVisibleOnly: Bool
    public let state: TableScrollState
    public let animated: Bool
    public let isPartOfTransition: Bool

    public init(deleted: [Int], inserted: [(Int, HostedRowItem)], updated: [(Int, HostedRowItem)], animated: Bool = false, state: TableScrollState = .none(liveUpdate: false), animateVisibleOnly: Bool = false, isPartOfTransition: Bool = false) {
        self.deleted = deleted
        self.inserted = inserted
        self.updated = updated
        self.animated = animated
        self.state = state
        self.animateVisibleOnly = animateVisibleOnly
        self.isPartOfTransition = isPartOfTransition
    }

    public var isEmpty: Bool {
        return inserted.isEmpty && updated.isEmpty && deleted.isEmpty
    }
}
