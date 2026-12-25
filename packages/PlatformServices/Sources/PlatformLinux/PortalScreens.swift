import Foundation
import PlatformServices

public struct LinuxRect: Equatable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x.isFinite ? x : 0
        self.y = y.isFinite ? y : 0
        self.width = width.isFinite ? max(0, width) : 0
        self.height = height.isFinite ? max(0, height) : 0
    }

    public var isEmpty: Bool {
        width <= 0 || height <= 0
    }

    var windowBounds: PlatformWindowBounds {
        PlatformWindowBounds(left: x, top: y, right: x + width, bottom: y + height)
    }
}

public struct LinuxMonitor: Equatable {
    public let name: String
    public let geometry: LinuxRect
    public let workArea: LinuxRect
    public let scale: Double
    public let framesPerSecond: Int
    public let isPrimary: Bool
    public let color: DesktopDisplayColor

    public init(
        name: String,
        geometry: LinuxRect,
        workArea: LinuxRect? = nil,
        scale: Double = 1,
        refreshRate: Double = 60,
        isPrimary: Bool = false,
        color: DesktopDisplayColor = .unknown
    ) {
        self.name = name
        self.geometry = geometry
        if let workArea = workArea, !workArea.isEmpty {
            let left = max(geometry.x, workArea.x)
            let top = max(geometry.y, workArea.y)
            let right = min(geometry.x + geometry.width, workArea.x + workArea.width)
            let bottom = min(geometry.y + geometry.height, workArea.y + workArea.height)
            let clipped = LinuxRect(x: left, y: top, width: right - left, height: bottom - top)
            self.workArea = clipped.isEmpty ? geometry : clipped
        } else {
            self.workArea = geometry
        }
        self.scale = scale.isFinite && scale > 0 ? scale : 1
        self.framesPerSecond = refreshRate.isFinite && refreshRate > 1 ? Int(min(refreshRate, 1000).rounded()) : 60
        self.isPrimary = isPrimary
        self.color = color
    }
}

extension LinuxMonitor: PlatformMonitor {
    package var identifier: String { name }
    package var windowBounds: PlatformWindowBounds { geometry.windowBounds }
}

public struct LinuxDisplayLayout: Equatable {
    public let screens: [PlatformScreen]
    private let monitors: [LinuxMonitor]

    public init(_ monitors: [LinuxMonitor]) {
        let monitors = LinuxMonitor.ordered(monitors, by: \.self)
        self.monitors = monitors
        screens = zip(monitors, LinuxMonitor.displayIDs(monitors)).map { monitor, id in
            PlatformScreen(displayID: id, frame: Self.frame(monitor.geometry, primary: monitors[0]), visibleFrame: Self.frame(monitor.workArea, primary: monitors[0]),
                           backingScaleFactor: monitor.scale, maximumFramesPerSecond: monitor.framesPerSecond,
                           maximumPotentialExtendedDynamicRangeColorComponentValue: monitor.color.headroom, colorSpace: monitor.color.space)
        }
    }

    public func screen(for window: LinuxRect) -> PlatformScreen? {
        index(for: window).map { screens[$0] }
    }

    public func frame(of window: LinuxRect) -> CGRect? {
        index(for: window).map { _ in Self.frame(window, primary: monitors[0]) }
    }

    private func index(for window: LinuxRect) -> Int? {
        PlatformWindowBounds.screenIndex(for: window.windowBounds, in: monitors.map(\.windowBounds))
    }

    private static func frame(_ rect: LinuxRect, primary: LinuxMonitor) -> CGRect {
        NSMakeRect(rect.x - primary.geometry.x, primary.geometry.y + primary.geometry.height - rect.y - rect.height, rect.width, rect.height)
    }
}

public protocol LinuxDisplaySource: AnyObject {
    func currentMonitors() -> [LinuxMonitor]
    func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation
}

public typealias LinuxScreens = PlatformScreensStore<LinuxDisplayLayout>

public extension PlatformScreensStore where Layout == LinuxDisplayLayout {
    convenience init(source: LinuxDisplaySource, windows: LinuxWindowSource? = nil) {
        self.init(
            initial: LinuxDisplayLayout([]),
            readLayout: { LinuxDisplayLayout(source.currentMonitors()) },
            readScreens: { $0.screens },
            readWindow: { number, layout in windows?.info(number: number, in: layout) },
            observeChanges: source.observeDisplayChanges
        )
    }

    func screen(for window: LinuxRect) -> PlatformScreen? {
        currentLayout().screen(for: window)
    }

    func frame(of window: LinuxRect) -> CGRect? {
        currentLayout().frame(of: window)
    }
}
