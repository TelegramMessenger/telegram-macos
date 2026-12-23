import PlatformServices

public final class WindowsProcessUsage: PlatformProcessUsage {
    private static let unitsPerSecond = 10_000_000.0

    private let times: () -> (kernel: UInt64, user: UInt64)?
    private let privateBytes: () -> UInt64?

    public init(times: @escaping () -> (kernel: UInt64, user: UInt64)?, privateBytes: @escaping () -> UInt64?) {
        self.times = times
        self.privateBytes = privateBytes
    }

    public var cpuSeconds: Double? {
        times().map { (Double($0.kernel) + Double($0.user)) / Self.unitsPerSecond }
    }

    public var memoryBytes: Int? {
        privateBytes().flatMap(Int.init(exactly:))
    }
}
