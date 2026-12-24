import Foundation

extension CGRect {
    static let missing = NSMakeRect(.infinity, .infinity, 0, 0)
    static let unbounded: CGRect = {
        let side = CGFloat.greatestFiniteMagnitude
        return NSMakeRect(-side / 2, -side / 2, side, side)
    }()

    var isMissing: Bool { origin.x == .infinity || origin.y == .infinity }
    var isUnbounded: Bool { NSEqualRects(self, .unbounded) }
    public var normalized: CGRect {
        if isMissing { return .missing }
        return NSMakeRect(origin.x + min(0, size.width), origin.y + min(0, size.height), abs(size.width), abs(size.height))
    }

    public func covers(_ point: CGPoint) -> Bool {
        point.x >= origin.x && point.y >= origin.y && point.x < NSMaxX(self) && point.y < NSMaxY(self)
    }

    func combined(with other: CGRect) -> CGRect {
        if isMissing { return other }
        if other.isMissing { return self }
        let a = normalized, b = other.normalized
        let x = min(a.origin.x, b.origin.x), y = min(a.origin.y, b.origin.y)
        return NSMakeRect(x, y, max(NSMaxX(a), NSMaxX(b)) - x, max(NSMaxY(a), NSMaxY(b)) - y)
    }

    func clipped(to other: CGRect) -> CGRect {
        if isMissing || other.isMissing { return .missing }
        let a = normalized, b = other.normalized
        let x = max(a.origin.x, b.origin.x), y = max(a.origin.y, b.origin.y)
        let w = min(NSMaxX(a), NSMaxX(b)) - x, h = min(NSMaxY(a), NSMaxY(b)) - y
        return w < 0 || h < 0 ? .missing : NSMakeRect(x, y, w, h)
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
