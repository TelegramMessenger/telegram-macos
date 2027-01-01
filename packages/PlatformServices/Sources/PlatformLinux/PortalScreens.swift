import Foundation
import PlatformServices

public struct LinuxRect: MonitorRect {
    public let x: Double, y: Double, width: Double, height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x.isFinite ? x : 0
        self.y = y.isFinite ? y : 0
        self.width = width.isFinite ? max(0, width) : 0
        self.height = height.isFinite ? max(0, height) : 0
    }

    public var isEmpty: Bool {
        width <= 0 || height <= 0
    }

    package var windowBounds: PlatformWindowBounds {
        PlatformWindowBounds(left: x, top: y, right: x + width, bottom: y + height)
    }

    package func intersection(_ other: LinuxRect) -> LinuxRect {
        let clipped = windowBounds.intersection(other.windowBounds)
        return LinuxRect(x: clipped.left, y: clipped.top, width: clipped.width, height: clipped.height)
    }
}

public typealias LinuxMonitor = PlatformMonitor<LinuxRect>

extension PlatformMonitor where Rect == LinuxRect {
    public var name: String { identifier }
    public var geometry: LinuxRect { bounds }

    public init(
        name: String,
        geometry: LinuxRect,
        workArea: LinuxRect? = nil,
        scale: Double = 1,
        refreshRate: Double = 60,
        isPrimary: Bool = false,
        color: DesktopDisplayColor = .unknown
    ) {
        self.init(identifier: name, bounds: geometry, workArea: workArea, scale: scale, refreshRate: refreshRate, isPrimary: isPrimary, color: color)
    }
}

public struct LinuxDisplayLayout: DesktopDisplayLayout {
    public let screens: [PlatformScreen]
    private let monitors: [LinuxMonitor]

    public init(_ monitors: [LinuxMonitor]) {
        let monitors = LinuxMonitor.ordered(monitors, by: \.self)
        self.monitors = monitors
        screens = LinuxMonitor.screens(monitors) { _, rect in Self.frame(rect, primary: monitors[0]) }
    }

    public func screen(for window: LinuxRect) -> PlatformScreen? {
        PlatformWindowBounds.screenIndex(for: window.windowBounds, in: monitors, bounds: \.windowBounds).map { screens[$0] }
    }

    public func frame(of window: LinuxRect) -> CGRect? {
        PlatformWindowBounds.screenIndex(for: window.windowBounds, in: monitors, bounds: \.windowBounds).map { _ in Self.frame(window, primary: monitors[0]) }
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
    convenience init(source: LinuxDisplaySource) {
        self.init(initial: LinuxDisplayLayout([]), readLayout: { LinuxDisplayLayout(source.currentMonitors()) },
                  readWindow: nil, observeChanges: source.observeDisplayChanges)
    }
}

public protocol PortalScreenCastBus: AnyObject {
    func availableSourceTypes(reply: @escaping (_ types: UInt32?) -> Void)
}
