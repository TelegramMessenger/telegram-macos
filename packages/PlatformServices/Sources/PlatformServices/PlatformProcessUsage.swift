public protocol PlatformProcessUsage: AnyObject {
    var cpuSeconds: Double? { get }
    var memoryBytes: Int? { get }
}

final class UnknownProcessUsage: PlatformProcessUsage {
    var cpuSeconds: Double? { nil }
    var memoryBytes: Int? { nil }
}
