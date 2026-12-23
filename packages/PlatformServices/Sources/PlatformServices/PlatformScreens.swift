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

public enum DesktopDisplayGeometry {
    public static func displayIDs(_ names: [String]) -> [UInt32] {
        var ids = [UInt32](repeating: 0, count: names.count)
        var used: Set<UInt32> = []
        for index in names.indices.sorted(by: { names[$0] < names[$1] }) {
            var id = names[index].lowercased().utf8.reduce(2_166_136_261 as UInt32) { ($0 ^ UInt32($1)) &* 16_777_619 }
            while !used.insert(id).inserted { id &+= 1 }
            ids[index] = id
        }
        return ids
    }

    public static func origins(_ monitors: [(bounds: CGRect, scale: CGFloat)]) -> [CGPoint] {
        guard let primary = monitors.first else { return [] }
        var origins: [CGPoint?] = Array(repeating: nil, count: monitors.count)
        origins[0] = .zero
        var reached = [0]
        var deferredCorners: [(index: Int, origin: CGPoint)] = []
        var next = 0
        while next < reached.count {
            let parent = reached[next]
            next += 1
            guard let origin = origins[parent] else { continue }
            for child in monitors.indices where origins[child] == nil {
                guard let offset = edgeOffset(of: monitors[child], from: monitors[parent]) else { continue }
                let position = CGPoint(x: origin.x + offset.x, y: origin.y + offset.y)
                let (a, b) = (monitors[parent].bounds, monitors[child].bounds)
                if min(a.maxX, b.maxX) == max(a.minX, b.minX), min(a.maxY, b.maxY) == max(a.minY, b.minY) {
                    deferredCorners.append((child, position))
                    continue
                }
                origins[child] = position
                reached.append(child)
            }
            if next == reached.count, let corner = deferredCorners.first(where: { origins[$0.index] == nil }) {
                origins[corner.index] = corner.origin
                reached.append(corner.index)
            }
        }
        return monitors.indices.map { index in
            let bounds = monitors[index].bounds
            return origins[index] ?? CGPoint(x: (bounds.minX - primary.bounds.minX) / primary.scale,
                                             y: (bounds.minY - primary.bounds.minY) / primary.scale)
        }
    }

    private static func edgeOffset(of child: (bounds: CGRect, scale: CGFloat), from parent: (bounds: CGRect, scale: CGFloat)) -> CGPoint? {
        let (a, b) = (parent.bounds, child.bounds)
        func along(_ distance: CGFloat) -> CGFloat { distance / (distance < 0 ? child.scale : parent.scale) }
        if a.minY <= b.maxY, b.minY <= a.maxY {
            if b.minX == a.maxX { return CGPoint(x: a.width / parent.scale, y: along(b.minY - a.minY)) }
            if b.maxX == a.minX { return CGPoint(x: -b.width / child.scale, y: along(b.minY - a.minY)) }
        }
        if a.minX <= b.maxX, b.minX <= a.maxX {
            if b.minY == a.maxY { return CGPoint(x: along(b.minX - a.minX), y: a.height / parent.scale) }
            if b.maxY == a.minY { return CGPoint(x: along(b.minX - a.minX), y: -b.height / child.scale) }
        }
        return nil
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
