import Foundation
import PlatformServices

/// Maps Windows monitors, in physical pixels with y down, to screens in logical pixels with y up from the bottom of the primary screen.
public struct WindowsDisplayLayout: Equatable {
    public let screens: [PlatformScreen]
    private let monitors: [WindowsMonitor]

    public init(_ monitors: [WindowsMonitor]) {
        let monitors = Self.ordered(monitors.filter { !$0.bounds.isEmpty }, by: \.self)
        let origins = Self.origins(monitors)
        let ids = Self.displayIDs(monitors)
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
        guard !window.isEmpty else { return monitors.firstIndex { $0.bounds.contains(x: window.left, y: window.top) } }
        var best: Int?
        var bestArea = 0
        for (index, monitor) in monitors.enumerated() {
            let overlap = monitor.bounds.intersection(window)
            let area = overlap.width * overlap.height
            if area > bestArea {
                best = index
                bestArea = area
            }
        }
        return best
    }

    static func ordered<Display>(_ displays: [Display], by monitor: (Display) -> WindowsMonitor) -> [Display] {
        let sorted = displays.sorted {
            let (a, b) = (monitor($0), monitor($1))
            return (a.bounds.left, a.bounds.top, a.devicePath) < (b.bounds.left, b.bounds.top, b.devicePath)
        }
        guard let primary = sorted.firstIndex(where: { monitor($0).isPrimary }) ?? sorted.firstIndex(where: { monitor($0).bounds.contains(x: 0, y: 0) }) else { return sorted }
        return [sorted[primary]] + sorted[..<primary] + sorted[(primary + 1)...]
    }

    private static func displayIDs(_ monitors: [WindowsMonitor]) -> [UInt32] {
        var ids = [UInt32](repeating: 0, count: monitors.count)
        var used: Set<UInt32> = []
        for index in monitors.indices.sorted(by: { monitors[$0].devicePath < monitors[$1].devicePath }) {
            var id = monitors[index].devicePath.lowercased().utf8.reduce(2_166_136_261 as UInt32) { ($0 ^ UInt32($1)) &* 16_777_619 }
            while !used.insert(id).inserted { id &+= 1 }
            ids[index] = id
        }
        return ids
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
