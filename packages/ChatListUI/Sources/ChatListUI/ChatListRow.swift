import Cocoa
import SwiftSignalKit
import TGUIKit

open class ChatListRow {
    public let initialSize: NSSize
    public var oldWidth: CGFloat = 0
    private let _stableId: AnyHashable

    public init(_ initialSize: NSSize) {
        self.initialSize = initialSize
        self._stableId = 0
    }

    public init(_ initialSize: NSSize, stableId: AnyHashable) {
        self.initialSize = initialSize
        self._stableId = stableId
    }

    open var stableId: AnyHashable {
        return _stableId
    }

    open var height: CGFloat {
        return 60
    }

    open var width: CGFloat {
        return oldWidth == 0 ? initialSize.width : oldWidth
    }

    @discardableResult open func makeSize(_ width: CGFloat = CGFloat.greatestFiniteMagnitude, oldWidth: CGFloat = 0) -> Bool {
        self.oldWidth = width
        return true
    }

    open func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        return .single([])
    }

    open var accessibilityLabel: String? {
        return nil
    }

    open var accessibilityValue: String? {
        return nil
    }
}
