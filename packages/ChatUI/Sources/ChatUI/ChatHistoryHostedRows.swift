import Cocoa
import HostedRows
import TGUIKit

class ChatHistoryStickItem: HostedRowItem {
    private let _stableId = Int64(arc4random())
    override var stableId: AnyHashable {
        return _stableId
    }

    override func isEqual(_ object: Any?) -> Bool {
        return self === object as? ChatHistoryStickItem
    }

    override var height: CGFloat {
        return 30.0
    }

    required override init(_ initialSize: NSSize) {
        super.init(initialSize)
    }

    override func viewClass() -> AnyClass {
        return ChatHistoryStickView.self
    }

    override var canBeAnchor: Bool {
        return false
    }
}

class ChatHistoryStickView: HostedRowView {
    var header: Bool = false {
        didSet {
            if header != oldValue {
                needsDisplay = true
            }
        }
    }

    func updateIsVisible(_ visible: Bool, animated: Bool) {
    }

    private var isAccessibilityDuplicate: Bool {
        if !header, item?.owner != nil {
            return false
        }
        return !(superview is NSTableView) && item?.accessibilityHasContent == true
    }

    override func isAccessibilityElement() -> Bool {
        return isAccessibilityDuplicate ? false : super.isAccessibilityElement()
    }

    override func accessibilityChildren() -> [Any]? {
        return isAccessibilityDuplicate ? [] : super.accessibilityChildren()
    }

    override var backdorColor: NSColor {
        return .clear
    }
}

public protocol ChatHistoryGroupResolver: AnyObject {
    func findGroupStableId(for stableId: AnyHashable) -> AnyHashable?
}

final class ChatHistoryTransition {
    let inserted: [(Int, HostedRowItem)]
    let updated: [(Int, HostedRowItem)]
    let deleted: [Int]
    let animateVisibleOnly: Bool
    let state: TableScrollState
    let animated: Bool
    let grouping: Bool
    let isPartOfTransition: Bool

    init(deleted: [Int], inserted: [(Int, HostedRowItem)], updated: [(Int, HostedRowItem)], animated: Bool = false, state: TableScrollState = .none(nil), grouping: Bool = true, animateVisibleOnly: Bool = false, isPartOfTransition: Bool = false) {
        self.deleted = deleted
        self.inserted = inserted
        self.updated = updated
        self.animated = animated
        self.state = state
        self.grouping = grouping
        self.animateVisibleOnly = animateVisibleOnly
        self.isPartOfTransition = isPartOfTransition
    }

    var isEmpty: Bool {
        return inserted.isEmpty && updated.isEmpty && deleted.isEmpty
    }

    var description: String {
        return "inserted: \(inserted.count), updated:\(updated.count), deleted:\(deleted.count), state: \(state), animated: \(animated)"
    }
}

final class ChatRevealItemController: ViewController {
    let item: HostedRowItem
    init(item: HostedRowItem) {
        self.item = item
        super.init()
    }
}
