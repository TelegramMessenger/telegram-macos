import InputDataUI
import Foundation
import SwiftSignalKit

open class ChatListRow {
    public let initialSize: NSSize
    public var oldWidth: CGFloat = 0
    private let _stableId: AnyHashable
    private let rowHeight: CGFloat

    public init(_ initialSize: NSSize, stableId: AnyHashable = 0, height: CGFloat = 60) {
        self.rowHeight = height
        self.initialSize = initialSize
        self._stableId = stableId
    }

    open var stableId: AnyHashable {
        return _stableId
    }

    open var height: CGFloat {
        return rowHeight
    }

    open var width: CGFloat {
        return oldWidth == 0 ? initialSize.width : oldWidth
    }

    open func makeSize(_ width: CGFloat = CGFloat.greatestFiniteMagnitude) {
        self.oldWidth = width
    }

    open func menuItems() -> Signal<[ContextMenuItem], NoError> {
        return .single([])
    }
}
