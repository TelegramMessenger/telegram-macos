public typealias Px = Int64

public struct PixelScale: Hashable {
    public let factor: Int64

    public init(factor: Int64) {
        self.factor = min(max(factor, PixelScale.factorRange.lowerBound), PixelScale.factorRange.upperBound)
    }

    public init(backingScale: Double) {
        let rounded = backingScale.isFinite ? backingScale.rounded() : 1
        let bounded = min(max(rounded, Double(PixelScale.factorRange.lowerBound)), Double(PixelScale.factorRange.upperBound))
        self.init(factor: Int64(bounded))
    }

    public func px(_ points: Double) -> Px {
        guard points.isFinite else { return 0 }
        let scaled = (points * Double(factor)).rounded(.toNearestOrAwayFromZero)
        let limit = Double(PixelScale.limitPx)
        return Px(min(max(scaled, -limit), limit))
    }

    public func heightPx(_ points: Double) -> Px {
        guard points.isFinite else { return factor }
        let scaled = (points * Double(factor)).rounded(.up)
        return Px(min(max(scaled, 0), Double(RowSpec.maxHeightPx)))
    }

    public func points(_ px: Px) -> Double {
        Double(px) / Double(factor)
    }

    public var epsilonPx: Px { factor / 2 }

    public static let factorRange: ClosedRange<Int64> = 1...64
    public static let limitPx: Px = 1 << 53
    public static let two = PixelScale(factor: 2)
}

public struct PositionTime: Hashable, Codable {
    public var seconds: Double

    public init(seconds: Double) {
        self.seconds = seconds
    }
}

public struct Lines: Hashable {
    public var viewportPx: Px
    public var topPx: Px
    public var bottomPx: Px
    public var restGapPx: Px
    public var topClearancePx: Px
    public var scale: PixelScale

    public init(viewportPx: Px, topPx: Px, bottomPx: Px, restGapPx: Px = 0, topClearancePx: Px = 0, scale: PixelScale) {
        self.viewportPx = viewportPx
        self.topPx = topPx
        self.bottomPx = bottomPx
        self.restGapPx = restGapPx
        self.topClearancePx = topClearancePx
        self.scale = scale
    }

    public var epsilonPx: Px { scale.epsilonPx }
}
