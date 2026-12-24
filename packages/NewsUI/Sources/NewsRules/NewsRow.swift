import Foundation

open class NewsRow {
    public let initialSize: NSSize
    public let stableId: AnyHashable
    public internal(set) var index: Int = -1
    public private(set) var measured: CGFloat = 0

    public init(_ initialSize: NSSize, stableId: AnyHashable) {
        self.initialSize = initialSize
        self.stableId = stableId
    }

    public var width: CGFloat {
        return measured == 0 ? initialSize.width : measured
    }

    public var isMeasured: Bool {
        return measured != 0
    }

    @discardableResult
    open func makeSize(_ width: CGFloat = .greatestFiniteMagnitude) -> Bool {
        measured = width
        return true
    }

    open var height: CGFloat {
        return 0
    }
}
