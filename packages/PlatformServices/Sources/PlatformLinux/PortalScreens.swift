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
}

public struct LinuxMonitor: Equatable {
    public let name: String
    public let geometry: LinuxRect
    public let workArea: LinuxRect
    public let scale: Double
    public let framesPerSecond: Int
    public let isPrimary: Bool

    public init(
        name: String,
        geometry: LinuxRect,
        workArea: LinuxRect? = nil,
        scale: Double = 1,
        refreshRate: Double = 60,
        isPrimary: Bool = false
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
    }
}

public struct LinuxDisplayLayout: Equatable {
    public let screens: [PlatformScreen]

    public init(_ monitors: [LinuxMonitor]) {
        let displays = monitors.filter { !$0.geometry.isEmpty }.map { monitor in
            DesktopDisplay(name: monitor.name, bounds: monitor.geometry.frame, workArea: monitor.workArea.frame, scale: CGFloat(monitor.scale),
                           framesPerSecond: monitor.framesPerSecond, isPrimary: monitor.isPrimary, holdsOrigin: monitor.geometry.frame.origin == .zero)
        }
        screens = DesktopDisplay.screens(DesktopDisplay.ordered(displays) { $0 })
    }
}

private extension LinuxRect {
    var frame: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

public protocol LinuxDisplaySource: AnyObject {
    func currentMonitors() -> [LinuxMonitor]
    func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation
}

public typealias LinuxScreens = PlatformScreensStore<LinuxDisplayLayout>

public extension PlatformScreensStore where Layout == LinuxDisplayLayout {
    convenience init(source: LinuxDisplaySource) {
        self.init(
            initial: LinuxDisplayLayout([]),
            readLayout: { LinuxDisplayLayout(source.currentMonitors()) },
            readScreens: { $0.screens },
            observeChanges: source.observeDisplayChanges
        )
    }
}
