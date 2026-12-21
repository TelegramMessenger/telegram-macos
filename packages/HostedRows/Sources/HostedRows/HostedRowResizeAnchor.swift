import CoreGraphics

public struct HostedRowResizeAnchor: Equatable {
    public let from: CGFloat
    public let to: CGFloat

    public init(from: CGFloat, to: CGFloat) {
        self.from = from
        self.to = to
    }

    public static let top = HostedRowResizeAnchor(from: 0, to: 0)
    public static let duration: Double = 0.2

    public static func bottom(oldHeight: CGFloat, newHeight: CGFloat) -> HostedRowResizeAnchor {
        return HostedRowResizeAnchor(from: oldHeight, to: newHeight)
    }
}
