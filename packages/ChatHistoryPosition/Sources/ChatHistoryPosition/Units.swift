import Foundation

public typealias Px = Int64

public struct PixelScale: Hashable, Codable {
    public let factor: Int64

    public init(factor: Int64) {
        self.factor = min(max(factor, PixelScale.factorRange.lowerBound), PixelScale.factorRange.upperBound)
    }

    public init(backingScale: Double) {
        let rounded = backingScale.isFinite ? backingScale.rounded() : 1
        let bounded = min(max(rounded, Double(PixelScale.factorRange.lowerBound)), Double(PixelScale.factorRange.upperBound))
        self.init(factor: Int64(bounded))
    }

    private enum CodingKeys: String, CodingKey {
        case factor
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decoded = try container.decode(Int64.self, forKey: .factor)
        guard PixelScale.factorRange.contains(decoded) else {
            throw DecodingError.dataCorruptedError(forKey: .factor, in: container, debugDescription: "pixel scale factor \(decoded) is outside \(PixelScale.factorRange)")
        }
        factor = decoded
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

    public func rescale(_ px: Px, to other: PixelScale) -> Px {
        let numerator = px * other.factor
        return (numerator + (numerator >= 0 ? factor / 2 : -(factor / 2))) / factor
    }

    public var epsilonPx: Px { factor / 2 }

    public static let factorRange: ClosedRange<Int64> = 1...64
    public static let limitPx: Px = 1 << 53
    public static let one = PixelScale(factor: 1)
    public static let two = PixelScale(factor: 2)
}

public struct PositionTime: Hashable, Comparable, Codable {
    public var seconds: Double

    public init(seconds: Double) {
        self.seconds = seconds
    }

    public static func < (a: PositionTime, b: PositionTime) -> Bool {
        a.seconds < b.seconds
    }

    public func adding(_ interval: Double) -> PositionTime {
        PositionTime(seconds: seconds + interval)
    }

    public func interval(since other: PositionTime) -> Double {
        seconds - other.seconds
    }
}

public struct Lines: Hashable, Codable {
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

    public var midPx: Px { floorDivide(topPx + bottomPx, 2) }
    public var readablePx: Px { bottomPx - topPx }
    public var pinLinePx: Px { bottomPx - restGapPx }
    public var epsilonPx: Px { scale.epsilonPx }

    public func y(_ line: Line) -> Px {
        switch line {
        case .top: return topPx
        case .mid: return midPx
        case .bottom: return bottomPx
        }
    }

    public func visiblePx(screenTop: Px, screenBottom: Px) -> Px {
        max(0, min(screenBottom, bottomPx) - max(screenTop, topPx))
    }

    public func isVisible(screenTop: Px, screenBottom: Px) -> Bool {
        visiblePx(screenTop: screenTop, screenBottom: screenBottom) > 0
    }

    public func isFullyVisible(screenTop: Px, screenBottom: Px) -> Bool {
        screenTop >= topPx && screenBottom <= bottomPx
    }
}

@inline(__always)
func floorDivide(_ a: Px, _ b: Px) -> Px {
    let q = a / b
    return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q
}
