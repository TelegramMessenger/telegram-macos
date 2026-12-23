import Foundation
import PlatformServices

/// Maps Windows monitors, in physical pixels with y down, to screens in logical pixels with y up from the bottom of the primary screen.
public struct WindowsDisplayLayout: Equatable {
    public let screens: [PlatformScreen]
    private let monitors: [WindowsMonitor]

    public init(_ monitors: [WindowsMonitor]) {
        self.monitors = DesktopDisplay.ordered(monitors.filter { !$0.bounds.isEmpty }, by: \.display)
        screens = DesktopDisplay.screens(self.monitors.map(\.display))
    }

    /// Compares physical pixels, because logical areas on screens with different scales are not comparable.
    public func screen(for window: WindowsRect) -> PlatformScreen? {
        index(for: window).map { screens[$0] }
    }

    /// The logical frame of a window, measured from the screen it overlaps most.
    public func frame(of window: WindowsRect) -> CGRect? {
        index(for: window).map { index in
            let monitor = monitors[index]
            let screen = screens[index].frame
            let x = screen.minX + CGFloat(window.left - monitor.bounds.left) / monitor.scale
            let y = screen.maxY - CGFloat(window.bottom - monitor.bounds.top) / monitor.scale
            return CGRect(x: x, y: y, width: CGFloat(window.width) / monitor.scale, height: CGFloat(window.height) / monitor.scale)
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
}

private extension WindowsMonitor {
    var display: DesktopDisplay {
        DesktopDisplay(name: devicePath, bounds: bounds.frame, workArea: workArea.frame, scale: scale, framesPerSecond: framesPerSecond,
                       isPrimary: isPrimary, holdsOrigin: bounds.contains(x: 0, y: 0))
    }
}

private extension WindowsRect {
    var frame: CGRect { CGRect(x: left, y: top, width: width, height: height) }
}
