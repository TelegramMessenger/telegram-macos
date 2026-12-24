import Foundation

public struct PortableMediaTime: Hashable, Comparable {
    private enum Kind: UInt8 { case numeric, negativeInfinity, positiveInfinity, invalid }

    public static let zero = PortableMediaTime(value: 0, timescale: 1)
    public static let invalid = PortableMediaTime(.invalid)
    public static let positiveInfinity = PortableMediaTime(.positiveInfinity)
    private static let largestTimescale: Int32 = 1_000_000_000

    public let value: Int64
    public let timescale: Int32
    private let kind: Kind

    private init(_ kind: Kind, value: Int64 = 0, timescale: Int32 = 0) { (self.value, self.timescale, self.kind) = (value, timescale, kind) }

    public init(value: Int64, timescale: Int32) {
        guard timescale > 0 else {
            self.init(.invalid)
            return
        }
        self.init(.numeric, value: value, timescale: timescale)
    }

    public init(seconds: Double, preferredTimescale: Int32) {
        guard seconds.isFinite, preferredTimescale > 0 else {
            self.init(seconds == .infinity ? .positiveInfinity : seconds == -.infinity ? .negativeInfinity : .invalid)
            return
        }
        let scaled = (seconds * Double(preferredTimescale)).rounded(.towardZero)
        guard let value = Int64(exactly: scaled) else {
            self.init(seconds > 0 ? .positiveInfinity : .negativeInfinity)
            return
        }
        self.init(value: value, timescale: preferredTimescale)
    }

    public var isValid: Bool { kind != .invalid }
    public var isNumeric: Bool { kind == .numeric }

    public var seconds: Double {
        switch kind {
        case .numeric: return Double(value) / Double(timescale)
        case .positiveInfinity: return .infinity
        case .negativeInfinity: return -.infinity
        case .invalid: return .nan
        }
    }

    public func roundedUp(timescale target: Int32) -> Int64 {
        guard isNumeric, target > 0 else { return 0 }
        let own = Int64(timescale), whole = value / own, scaled = value % own * Int64(target)
        let (result, overflow) = whole.multipliedReportingOverflow(by: Int64(target))
        return overflow ? (value > 0 ? .max : .min) : result &+ scaled / own &+ (scaled % own > 0 ? 1 : 0)
    }

    public static func < (left: Self, right: Self) -> Bool {
        guard left.isNumeric, right.isNumeric else { return left.rank < right.rank }
        let first = left.value.multipliedFullWidth(by: Int64(right.timescale)), second = right.value.multipliedFullWidth(by: Int64(left.timescale))
        return (first.high, first.low) < (second.high, second.low)
    }

    public static func == (left: Self, right: Self) -> Bool { !(left < right) && !(right < left) }

    public func hash(into hasher: inout Hasher) { hasher.combine(seconds.isNaN ? .greatestFiniteMagnitude : seconds) }

    public static func + (left: Self, right: Self) -> Self { combine(left, right, right.value) }
    public static func - (left: Self, right: Self) -> Self { combine(left, right, -right.value) }
    public static func += (left: inout Self, right: Self) { left = left + right }

    private var rank: Int {
        switch kind {
        case .negativeInfinity: return 0
        case .numeric: return 1
        case .positiveInfinity: return 2
        case .invalid: return 3
        }
    }

    private static func combine(_ left: Self, _ right: Self, _ addend: Int64) -> Self {
        guard left.isNumeric, right.isNumeric else { return left.rank == 1 ? right : left }
        if left.timescale == right.timescale { return Self(value: left.value &+ addend, timescale: left.timescale) }
        let common = Int64(left.timescale) / divisor(Int64(left.timescale), Int64(right.timescale)) * Int64(right.timescale)
        guard let timescale = Int32(exactly: common) else {
            return Self(seconds: left.seconds + Double(addend) / Double(right.timescale), preferredTimescale: largestTimescale)
        }
        return Self(value: left.value &* (common / Int64(left.timescale)) &+ addend &* (common / Int64(right.timescale)), timescale: timescale)
    }

    private static func divisor(_ first: Int64, _ second: Int64) -> Int64 { second == 0 ? first : divisor(second, first % second) }
}

#if canImport(CoreMedia)
import CoreMedia

public typealias MediaTime = CMTime

public extension CMTime {
    func roundedUp(timescale: Int32) -> Int64 { convertScale(timescale, method: .roundTowardPositiveInfinity).value }
}
#else
public typealias MediaTime = PortableMediaTime
#endif
