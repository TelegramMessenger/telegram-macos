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

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.displayID == rhs.displayID && NSEqualRects(lhs.frame.normalized, rhs.frame.normalized)
            && NSEqualRects(lhs.visibleFrame.normalized, rhs.visibleFrame.normalized)
            && lhs.backingScaleFactor == rhs.backingScaleFactor && lhs.safeAreaInsets == rhs.safeAreaInsets
            && lhs.maximumFramesPerSecond == rhs.maximumFramesPerSecond && lhs.colorSpace == rhs.colorSpace
            && lhs.maximumPotentialExtendedDynamicRangeColorComponentValue == rhs.maximumPotentialExtendedDynamicRangeColorComponentValue
    }

    public static func logicalFrame(left: CGFloat, bottom: CGFloat, width: CGFloat, height: CGFloat, topY: CGFloat,
                                    origin: CGPoint = CGPoint(), scale: CGFloat = 1) -> CGRect {
        NSMakeRect(origin.x + left / scale, topY - (origin.y + bottom / scale), width / scale, height / scale)
    }
}

package protocol PlatformMonitor {
    var identifier: String { get }
    var windowBounds: PlatformWindowBounds { get }
    var isPrimary: Bool { get }
}

package extension PlatformMonitor {
    static func clampedRefreshRate(_ refreshRate: Double) -> Int {
        refreshRate.isFinite && refreshRate > 1 ? Int(min(refreshRate, 1000).rounded()) : 60
    }

    static func ordered<Display>(_ displays: [Display], by monitor: (Display) -> Self) -> [Display] {
        let sorted = displays.filter { !monitor($0).windowBounds.isEmpty }.sorted {
            let (a, b) = (monitor($0), monitor($1))
            return (a.windowBounds.left, a.windowBounds.top, a.identifier) < (b.windowBounds.left, b.windowBounds.top, b.identifier)
        }
        guard let primary = sorted.firstIndex(where: { monitor($0).isPrimary }) ?? sorted.firstIndex(where: { monitor($0).windowBounds.contains(x: 0, y: 0) }) else { return sorted }
        return [sorted[primary]] + sorted[..<primary] + sorted[(primary + 1)...]
    }

    static func displayIDs(_ monitors: [Self]) -> [UInt32] {
        var ids = [UInt32](repeating: 0, count: monitors.count)
        var used: Set<UInt32> = []
        for index in monitors.indices.sorted(by: { monitors[$0].identifier < monitors[$1].identifier }) {
            var id = monitors[index].identifier.lowercased().utf8.reduce(2_166_136_261 as UInt32) { ($0 ^ UInt32($1)) &* 16_777_619 }
            while !used.insert(id).inserted { id &+= 1 }
            ids[index] = id
        }
        return ids
    }
}

public protocol PlatformScreens: AnyObject {
    var main: PlatformScreen? { get }
    var all: [PlatformScreen] { get }
    func observeParameters(_ handler: @escaping () -> Void) -> PlatformObservation
    var captureAvailable: Bool { get }
    func requestCaptureAccess() -> Bool
    var showsCaptureIndicator: Bool { get }
}

public extension PlatformScreens {
    var captureAvailable: Bool { Platform.current.screenSharing != nil }
    func requestCaptureAccess() -> Bool { captureAvailable }
    var showsCaptureIndicator: Bool { false }
    var primary: PlatformScreen? { all.first }

    func screen(containing point: CGPoint) -> PlatformScreen? {
        all.first { $0.frame.normalized.covers(point) }
    }

    func screen(for frame: CGRect) -> PlatformScreen? {
        let bounds = frame.normalized
        guard !NSIsEmptyRect(bounds) else {
            return screen(containing: frame.origin)
        }
        var best: PlatformScreen?
        var bestArea: CGFloat = 0
        for screen in all {
            let overlap = NSIntersectionRect(screen.frame.normalized, bounds)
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
