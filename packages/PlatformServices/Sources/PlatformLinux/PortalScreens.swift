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
        self.init(monitors, logicalBounds: false)
    }

    fileprivate init(_ monitors: [LinuxMonitor], logicalBounds: Bool) {
        let active = Self.ordered(monitors.filter { !$0.geometry.isEmpty })
        guard let primary = active.first else { screens = []; return }
        let ids = DesktopDisplayGeometry.displayIDs(active.map(\.name))
        let origins = logicalBounds ? nil : DesktopDisplayGeometry.origins(active.map { (CGRect(x: $0.geometry.x, y: $0.geometry.y, width: $0.geometry.width, height: $0.geometry.height), CGFloat($0.scale)) })
        screens = active.indices.map { index in
            let monitor = active[index]
            func frame(_ rect: LinuxRect) -> CGRect {
                guard let origins else {
                    return CGRect(x: rect.x - primary.geometry.x, y: primary.geometry.y + primary.geometry.height - rect.y - rect.height,
                                  width: rect.width, height: rect.height)
                }
                let x = origins[index].x + (rect.x - monitor.geometry.x) / monitor.scale
                let bottom = origins[index].y + (rect.y + rect.height - monitor.geometry.y) / monitor.scale
                return CGRect(x: x, y: primary.geometry.height / primary.scale - bottom,
                              width: rect.width / monitor.scale, height: rect.height / monitor.scale)
            }
            return PlatformScreen(displayID: ids[index], frame: frame(monitor.geometry), visibleFrame: frame(monitor.workArea),
                                  backingScaleFactor: monitor.scale, maximumFramesPerSecond: monitor.framesPerSecond)
        }
    }

    private static func ordered(_ monitors: [LinuxMonitor]) -> [LinuxMonitor] {
        let sorted = monitors.sorted {
            ($0.geometry.x, $0.geometry.y, $0.name) < ($1.geometry.x, $1.geometry.y, $1.name)
        }
        if let primary = sorted.firstIndex(where: { $0.isPrimary }) ?? sorted.firstIndex(where: { $0.geometry.x == 0 && $0.geometry.y == 0 }) {
            return [sorted[primary]] + sorted[..<primary] + sorted[(primary + 1)...]
        }
        return sorted
    }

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
            readLayout: { LinuxDisplayLayout(source.currentMonitors(), logicalBounds: true) },
            readScreens: { $0.screens },
            observeChanges: source.observeDisplayChanges
        )
    }
}
