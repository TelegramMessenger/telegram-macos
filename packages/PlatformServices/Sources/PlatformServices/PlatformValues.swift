import Foundation

public enum PlatformClock {
    #if os(Windows)
    public static var now: TimeInterval { TimeInterval(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 }
    #else
    public static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    #endif
}

public enum PlatformCurve: String { case linear, easeIn, easeOut, easeInOut, spring }

public struct PlatformCorners: OptionSet, Hashable {
    public let rawValue: UInt

    public init(rawValue: UInt) { self.rawValue = rawValue }

    public static let topLeft = PlatformCorners(rawValue: 1)
    public static let topRight = PlatformCorners(rawValue: 1 << 1)
    public static let bottomLeft = PlatformCorners(rawValue: 1 << 2)
    public static let bottomRight = PlatformCorners(rawValue: 1 << 3)
    public static let top: PlatformCorners = [.topLeft, .topRight]
    public static let bottom: PlatformCorners = [.bottomLeft, .bottomRight]
    public static let all: PlatformCorners = [.top, .bottom]
}
