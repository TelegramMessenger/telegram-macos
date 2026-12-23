import Foundation

public struct PlatformEdgeInsets: Equatable {
    public var top: CGFloat
    public var left: CGFloat
    public var bottom: CGFloat
    public var right: CGFloat

    public init(top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0) {
        (self.top, self.left, self.bottom, self.right) = (top, left, bottom, right)
    }

    public static let zero = PlatformEdgeInsets()
}

public struct PlatformScreen: Equatable {
    public let displayID: UInt32?
    public let frame: CGRect
    public let visibleFrame: CGRect
    public let backingScaleFactor: CGFloat
    public let safeAreaInsets: PlatformEdgeInsets
    public let maximumFramesPerSecond: Int
    public let maximumPotentialExtendedDynamicRangeColorComponentValue: CGFloat
    public let colorSpace: PlatformColorSpace?

    public init(displayID: UInt32?, frame: CGRect, visibleFrame: CGRect, backingScaleFactor: CGFloat, safeAreaInsets: PlatformEdgeInsets = .zero,
                maximumFramesPerSecond: Int = 60, maximumPotentialExtendedDynamicRangeColorComponentValue: CGFloat = 1, colorSpace: PlatformColorSpace? = nil) {
        (self.displayID, self.frame, self.visibleFrame) = (displayID, frame, visibleFrame)
        (self.backingScaleFactor, self.safeAreaInsets) = (backingScaleFactor, safeAreaInsets)
        (self.maximumFramesPerSecond, self.maximumPotentialExtendedDynamicRangeColorComponentValue) = (maximumFramesPerSecond, maximumPotentialExtendedDynamicRangeColorComponentValue)
        self.colorSpace = colorSpace
    }

    public static func logicalFrame(left: CGFloat, bottom: CGFloat, width: CGFloat, height: CGFloat, topY: CGFloat,
                                    origin: CGPoint = .zero, scale: CGFloat = 1) -> CGRect {
        CGRect(x: origin.x + left / scale, y: topY - (origin.y + bottom / scale), width: width / scale, height: height / scale)
    }
}

public protocol PlatformScreens: AnyObject {
    var main: PlatformScreen? { get }
    var all: [PlatformScreen] { get }
    func observeParameters(_ handler: @escaping () -> Void) -> PlatformObservation
    var captureAvailable: Bool { get }
    func requestCaptureAccess() -> Bool
}

public extension PlatformScreens {
    var captureAvailable: Bool { false }
    func requestCaptureAccess() -> Bool { false }
    var primary: PlatformScreen? { all.first }

    func screen(containing point: CGPoint) -> PlatformScreen? {
        return all.first(where: { $0.frame.contains(point) })
    }

    func screen(for frame: CGRect) -> PlatformScreen? {
        guard !frame.isEmpty else {
            return screen(containing: frame.origin)
        }
        var best: PlatformScreen?
        var bestArea: CGFloat = 0
        for screen in all {
            let overlap = screen.frame.intersection(frame)
            let area = overlap.isNull ? 0 : overlap.width * overlap.height
            if area > bestArea {
                best = screen
                bestArea = area
            }
        }
        return best
    }

    func screen(displayID: UInt32?) -> PlatformScreen? {
        guard let displayID else {
            return nil
        }
        return all.first(where: { $0.displayID == displayID })
    }
}
