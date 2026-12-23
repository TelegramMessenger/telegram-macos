public struct HostedRowResizeAnchor: Equatable {
    public let from: Double
    public let to: Double

    public init(from: Double, to: Double) {
        self.from = from
        self.to = to
    }

    public static let top = HostedRowResizeAnchor(from: 0, to: 0)
    public static let duration: Double = 0.2

    public static func bottom(oldHeight: Double, newHeight: Double) -> HostedRowResizeAnchor {
        return HostedRowResizeAnchor(from: oldHeight, to: newHeight)
    }
}
