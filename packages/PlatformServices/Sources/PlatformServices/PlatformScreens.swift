import Foundation
import CoreGraphics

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
    public let colorSpace: CGColorSpace?

    public init(displayID: UInt32?, frame: CGRect, visibleFrame: CGRect, backingScaleFactor: CGFloat, safeAreaInsets: PlatformEdgeInsets = .zero,
                maximumFramesPerSecond: Int = 60, maximumPotentialExtendedDynamicRangeColorComponentValue: CGFloat = 1, colorSpace: CGColorSpace? = nil) {
        self.displayID = displayID
        self.frame = frame
        self.visibleFrame = visibleFrame
        self.backingScaleFactor = backingScaleFactor
        self.safeAreaInsets = safeAreaInsets
        self.maximumFramesPerSecond = maximumFramesPerSecond
        self.maximumPotentialExtendedDynamicRangeColorComponentValue = maximumPotentialExtendedDynamicRangeColorComponentValue
        self.colorSpace = colorSpace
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
