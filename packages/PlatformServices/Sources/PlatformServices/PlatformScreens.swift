import Foundation

public struct PlatformEdgeInsets: Equatable {
    public var top: CGFloat
    public var left: CGFloat
    public var bottom: CGFloat
    public var right: CGFloat

    public init(top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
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
    public let colorProfile: Data?

    public init(displayID: UInt32?, frame: CGRect, visibleFrame: CGRect, backingScaleFactor: CGFloat, safeAreaInsets: PlatformEdgeInsets = .zero,
                maximumFramesPerSecond: Int = 60, maximumPotentialExtendedDynamicRangeColorComponentValue: CGFloat = 1, colorProfile: Data? = nil) {
        self.displayID = displayID
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.backingScaleFactor = backingScaleFactor
        self.safeAreaInsets = safeAreaInsets
        self.maximumFramesPerSecond = maximumFramesPerSecond
        self.maximumPotentialExtendedDynamicRangeColorComponentValue = maximumPotentialExtendedDynamicRangeColorComponentValue
        self.colorProfile = colorProfile
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.displayID == rhs.displayID && NSEqualRects(lhs.frame, rhs.frame) && NSEqualRects(lhs.visibleFrame, rhs.visibleFrame)
            && lhs.backingScaleFactor == rhs.backingScaleFactor && lhs.safeAreaInsets == rhs.safeAreaInsets
            && lhs.maximumFramesPerSecond == rhs.maximumFramesPerSecond
            && lhs.maximumPotentialExtendedDynamicRangeColorComponentValue == rhs.maximumPotentialExtendedDynamicRangeColorComponentValue
            && lhs.colorProfile == rhs.colorProfile
    }

    public var hasNotch: Bool {
        return safeAreaInsets.top > 0
    }
}

public protocol PlatformScreens: AnyObject {
    var main: PlatformScreen? { get }
    var all: [PlatformScreen] { get }
    func observeParameters(_ handler: @escaping () -> Void) -> PlatformObservation
}

public extension PlatformScreens {
    var primary: PlatformScreen? {
        return all.first
    }

    func screen(containing point: CGPoint) -> PlatformScreen? {
        return all.first(where: { platformContains($0.frame, point) })
    }

    func screen(for frame: CGRect) -> PlatformScreen? {
        guard !NSIsEmptyRect(frame) else {
            return screen(containing: frame.origin)
        }
        var best: PlatformScreen?
        var bestArea: CGFloat = 0
        for screen in all {
            let overlap = NSIntersectionRect(screen.frame, frame)
            let area = overlap.size.width * overlap.size.height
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

func platformContains(_ frame: CGRect, _ point: CGPoint) -> Bool {
    point.x >= NSMinX(frame) && point.x < NSMaxX(frame) && point.y >= NSMinY(frame) && point.y < NSMaxY(frame)
}
