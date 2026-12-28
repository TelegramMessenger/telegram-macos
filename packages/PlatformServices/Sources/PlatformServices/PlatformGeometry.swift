import Foundation

extension CGRect {
    static let missing = NSMakeRect(.infinity, .infinity, 0, 0)
    var isMissing: Bool { origin.x == .infinity || origin.y == .infinity }
    public var normalized: CGRect {
        if isMissing { return .missing }
        return NSMakeRect(origin.x + min(0, size.width), origin.y + min(0, size.height), abs(size.width), abs(size.height))
    }

    public func covers(_ point: CGPoint) -> Bool {
        point.x >= origin.x && point.y >= origin.y && point.x < NSMaxX(self) && point.y < NSMaxY(self)
    }
}

extension Optional where Wrapped == CGRect {
    public func matches(_ other: CGRect?) -> Bool {
        switch (self, other) {
        case (nil, nil): return true
        case let (a?, b?): return NSEqualRects(a, b)
        default: return false
        }
    }
}

extension Optional where Wrapped == CGPoint {
    public func matches(_ other: CGPoint?) -> Bool {
        switch (self, other) {
        case (nil, nil): return true
        case let (a?, b?): return NSEqualPoints(a, b)
        default: return false
        }
    }
}
