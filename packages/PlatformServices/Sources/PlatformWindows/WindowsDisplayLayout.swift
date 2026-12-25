import Foundation
import PlatformServices

extension WindowsRect {
    var windowBounds: PlatformWindowBounds {
        PlatformWindowBounds(left: Double(left), top: Double(top), right: Double(right), bottom: Double(bottom))
    }
}

extension WindowsMonitor: PlatformMonitor {
    package var identifier: String { devicePath }
    package var windowBounds: PlatformWindowBounds { bounds.windowBounds }
}

/// Maps Windows monitors, in physical pixels with y down, to screens in logical pixels with y up from the bottom of the primary screen.
public struct WindowsDisplayLayout: Equatable {
    public let screens: [PlatformScreen]
    private let monitors: [WindowsMonitor]

    public init(_ monitors: [WindowsMonitor]) {
        let monitors = WindowsMonitor.ordered(monitors, by: \.self)
        let origins = Self.separated(Self.origins(monitors), monitors)
        let ids = WindowsMonitor.displayIDs(monitors)
        let height = monitors.first.map { CGFloat($0.bounds.height) / $0.scale } ?? 0
        self.monitors = monitors
        screens = monitors.indices.map { index in
            let monitor = monitors[index]
            func frame(_ rect: WindowsRect) -> CGRect { Self.frame(rect, on: monitor, origin: origins[index], topY: height) }
            return PlatformScreen(displayID: ids[index], frame: frame(monitor.bounds), visibleFrame: frame(monitor.workArea),
                                  backingScaleFactor: monitor.scale, maximumFramesPerSecond: monitor.framesPerSecond,
                                  maximumPotentialExtendedDynamicRangeColorComponentValue: monitor.color.headroom, colorSpace: monitor.color.space)
        }
    }

    /// Compares physical pixels, because logical areas on screens with different scales are not comparable.
    public func screen(for window: WindowsRect) -> PlatformScreen? {
        index(for: window).map { screens[$0] }
    }

    /// The logical frame of a window, measured from the screen it overlaps most.
    public func frame(of window: WindowsRect) -> CGRect? {
        index(for: window).map { index in
            let screen = screens[index].frame
            return Self.frame(window, on: monitors[index], origin: NSMakePoint(NSMinX(screen), 0), topY: NSMaxY(screen))
        }
    }

    public func location(x: Int, y: Int) -> CGPoint? {
        let pixels = monitors.map { $0.bounds.nearestPixel(x: x, y: y) }
        let nearest = pixels.min { hypot(Double($0.x - x), Double($0.y - y)) < hypot(Double($1.x - x), Double($1.y - y)) }
        return nearest.flatMap { frame(of: WindowsRect(left: $0.x, top: $0.y, right: $0.x, bottom: $0.y))?.origin }
    }

    private func index(for window: WindowsRect) -> Int? {
        PlatformWindowBounds.screenIndex(for: window.windowBounds, in: monitors.map(\.windowBounds))
    }

    private static func frame(_ rect: WindowsRect, on monitor: WindowsMonitor, origin: CGPoint, topY: CGFloat) -> CGRect {
        PlatformScreen.logicalFrame(left: CGFloat(rect.left - monitor.bounds.left), bottom: CGFloat(rect.bottom - monitor.bounds.top),
                                    width: CGFloat(rect.width), height: CGFloat(rect.height), topY: topY, origin: origin, scale: monitor.scale)
    }

    /// Top-left corners in logical pixels with y down. Each monitor keeps touching the neighbor it was reached from.
    private static func origins(_ monitors: [WindowsMonitor]) -> [CGPoint] {
        guard let primary = monitors.first else { return [] }
        let main = primary.bounds
        func distance(_ index: Int) -> CGFloat {
            let rect = monitors[index].bounds
            return hypot(CGFloat(max(0, main.left - rect.right, rect.left - main.right)),
                         CGFloat(max(0, main.top - rect.bottom, rect.top - main.bottom)))
        }
        var origins = Array(repeating: CGPoint(), count: monitors.count)
        var pending = IndexSet(integersIn: 1..<monitors.count)
        var reached = [0]
        var deferredCorners: [(index: Int, origin: CGPoint)] = []
        var next = 0
        while next < monitors.count {
            if next == reached.count, let seed = pending.min(by: { distance($0) < distance($1) }) {
                let monitor = monitors[seed], rect = monitor.bounds
                func anchor(_ start: Int, _ end: Int, _ base: Int) -> CGFloat {
                    if end <= base { return CGFloat(end - base) / primary.scale - CGFloat(end - start) / monitor.scale }
                    return CGFloat(start - base) / primary.scale
                }
                origins[seed] = CGPoint(x: anchor(rect.left, rect.right, main.left), y: anchor(rect.top, rect.bottom, main.top))
                pending.remove(seed)
                reached.append(seed)
            }
            let parent = reached[next]
            next += 1
            let origin = origins[parent]
            for child in pending {
                guard let offset = offset(of: monitors[child], from: monitors[parent]) else { continue }
                let position = CGPoint(x: origin.x + offset.x, y: origin.y + offset.y)
                let contact = monitors[parent].bounds.intersection(monitors[child].bounds)
                if contact.width == 0 && contact.height == 0 {
                    deferredCorners.append((child, position))
                    continue
                }
                origins[child] = position
                pending.remove(child)
                reached.append(child)
            }
            if next == reached.count, let corner = deferredCorners.first(where: { pending.contains($0.index) }) {
                origins[corner.index] = corner.origin
                pending.remove(corner.index)
                reached.append(corner.index)
            }
        }
        return origins
    }

    /// Monitors of different scales can cover each other in logical pixels. The one further right or down gives way until none does. Less than 0.01 is rounding.
    private static func separated(_ origins: [CGPoint], _ monitors: [WindowsMonitor]) -> [CGPoint] {
        var frames = zip(origins, monitors).map { CGRect(origin: $0, size: CGSize(width: CGFloat($1.bounds.width) / $1.scale, height: CGFloat($1.bounds.height) / $1.scale)) }
        var isMoving = true
        while isMoving {
            isMoving = false
            for (a, first) in monitors.enumerated() {
                for (b, second) in monitors.enumerated() {
                    let right = NSMaxX(frames[a]) - NSMinX(frames[b]), down = NSMaxY(frames[a]) - NSMinY(frames[b])
                    let isRight = first.bounds.right <= second.bounds.left, isBelow = first.bounds.bottom <= second.bounds.top
                    guard isRight || isBelow, min(right, down, NSMaxX(frames[b]) - NSMinX(frames[a]), NSMaxY(frames[b]) - NSMinY(frames[a])) > 0.01 else { continue }
                    if isRight, !isBelow || right <= down { frames[b].origin.x = NSMaxX(frames[a]) } else { frames[b].origin.y = NSMaxY(frames[a]) }
                    isMoving = true
                }
            }
        }
        return frames.map { CGPoint(x: $0.origin.x - frames[0].origin.x, y: $0.origin.y - frames[0].origin.y) }
    }

    private static func offset(of child: WindowsMonitor, from parent: WindowsMonitor) -> CGPoint? {
        let (a, b) = (parent.bounds, child.bounds)
        func along(_ distance: Int) -> CGFloat { CGFloat(distance) / (distance < 0 ? child.scale : parent.scale) }
        if a.top <= b.bottom, b.top <= a.bottom {
            if b.left == a.right { return CGPoint(x: CGFloat(a.width) / parent.scale, y: along(b.top - a.top)) }
            if b.right == a.left { return CGPoint(x: -CGFloat(b.width) / child.scale, y: along(b.top - a.top)) }
        }
        if a.left <= b.right, b.left <= a.right {
            if b.top == a.bottom { return CGPoint(x: along(b.left - a.left), y: CGFloat(a.height) / parent.scale) }
            if b.bottom == a.top { return CGPoint(x: along(b.left - a.left), y: -CGFloat(b.height) / child.scale) }
        }
        return nil
    }
}
