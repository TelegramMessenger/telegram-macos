import Foundation
import PlatformServices

/// Maps Windows monitors, in physical pixels with y down, to screens in logical pixels with y up from the bottom of the primary screen.
public struct WindowsDisplayLayout: Equatable {
    public let screens: [PlatformScreen]
    private let monitors: [WindowsMonitor]

    public init(_ monitors: [WindowsMonitor]) {
        let monitors = Self.ordered(monitors.filter { !$0.bounds.isEmpty })
        let origins = DesktopDisplayGeometry.origins(monitors.map { (CGRect(x: $0.bounds.left, y: $0.bounds.top, width: $0.bounds.width, height: $0.bounds.height), $0.scale) })
        let ids = DesktopDisplayGeometry.displayIDs(monitors.map(\.devicePath))
        let height = monitors.first.map { CGFloat($0.bounds.height) / $0.scale } ?? 0
        self.monitors = monitors
        screens = monitors.indices.map { index in
            let monitor = monitors[index]
            func frame(_ rect: WindowsRect) -> CGRect { Self.frame(rect, on: monitor, origin: origins[index], topY: height) }
            return PlatformScreen(displayID: ids[index], frame: frame(monitor.bounds), visibleFrame: frame(monitor.workArea),
                                  backingScaleFactor: monitor.scale, maximumFramesPerSecond: monitor.framesPerSecond)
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
            return Self.frame(window, on: monitors[index], origin: CGPoint(x: screen.minX, y: 0), topY: screen.maxY)
        }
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

    private static func ordered(_ monitors: [WindowsMonitor]) -> [WindowsMonitor] {
        let sorted = monitors.sorted { ($0.bounds.left, $0.bounds.top, $0.devicePath) < ($1.bounds.left, $1.bounds.top, $1.devicePath) }
        guard let primary = sorted.firstIndex(where: \.isPrimary) ?? sorted.firstIndex(where: { $0.bounds.contains(x: 0, y: 0) }) else { return sorted }
        return [sorted[primary]] + sorted[..<primary] + sorted[(primary + 1)...]
    }

    private static func frame(_ rect: WindowsRect, on monitor: WindowsMonitor, origin: CGPoint, topY: CGFloat) -> CGRect {
        PlatformScreen.logicalFrame(left: CGFloat(rect.left - monitor.bounds.left), bottom: CGFloat(rect.bottom - monitor.bounds.top),
                                    width: CGFloat(rect.width), height: CGFloat(rect.height), topY: topY, origin: origin, scale: monitor.scale)
    }

}
