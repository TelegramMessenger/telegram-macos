import Foundation

public enum Line: UInt8, Hashable, Codable {
    case top
    case mid
    case bottom
}

public struct Anchor: Hashable, Codable {
    public var key: RowKey
    public var pointPx: Px
    public var line: Line
    public var distancePx: Px

    public init(key: RowKey, pointPx: Px, line: Line, distancePx: Px) {
        self.key = key
        self.pointPx = pointPx
        self.line = line
        self.distancePx = distancePx
    }
}

public struct ScreenAnchor: Hashable, Codable {
    public var key: RowKey
    public var index: Int
    public var pointPx: Px
    public var screenYPx: Px

    public init(key: RowKey, index: Int, pointPx: Px, screenYPx: Px) {
        self.key = key
        self.index = index
        self.pointPx = pointPx
        self.screenYPx = screenYPx
    }

    public var rowTopScreenYPx: Px { screenYPx - pointPx }
}

public struct PresentedPoint: Hashable, Codable {
    public var key: RowKey
    public var pointPx: Px
    public var screenYPx: Px

    public init(key: RowKey, pointPx: Px, screenYPx: Px) {
        self.key = key
        self.pointPx = pointPx
        self.screenYPx = screenYPx
    }
}

public struct SavedAnchor: Hashable, Codable {
    public var key: RowKey
    public var order: HistoryOrder
    public var distanceBelowTopPx: Px

    public init(key: RowKey, order: HistoryOrder, distanceBelowTopPx: Px) {
        self.key = key
        self.order = order
        self.distanceBelowTopPx = distanceBelowTopPx
    }
}
