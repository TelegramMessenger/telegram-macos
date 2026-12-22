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
        let active = LinuxDisplayLayout.ordered(monitors.filter { !$0.geometry.isEmpty })
        let ids = LinuxDisplayLayout.displayIDs(active)
        let primaryX = active.first?.geometry.x ?? 0
        let primaryBottom = active.first.map { $0.geometry.y + $0.geometry.height } ?? 0
        self.screens = active.indices.map { index in
            let monitor = active[index]
            let frame = LinuxDisplayLayout.flip(monitor.geometry, primaryX: primaryX, primaryBottom: primaryBottom)
            let visible = LinuxDisplayLayout.flip(monitor.workArea, primaryX: primaryX, primaryBottom: primaryBottom)
            return PlatformScreen(
                displayID: ids[index],
                frame: frame,
                visibleFrame: visible,
                backingScaleFactor: CGFloat(monitor.scale),
                maximumFramesPerSecond: monitor.framesPerSecond
            )
        }
    }

    private static func flip(_ rect: LinuxRect, primaryX: Double, primaryBottom: Double) -> CGRect {
        CGRect(
            x: rect.x - primaryX,
            y: primaryBottom - (rect.y + rect.height),
            width: rect.width,
            height: rect.height
        )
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

    private static func displayIDs(_ monitors: [LinuxMonitor]) -> [UInt32] {
        var ids = [UInt32](repeating: 0, count: monitors.count)
        var used: Set<UInt32> = []
        for index in monitors.indices.sorted(by: { monitors[$0].name < monitors[$1].name }) {
            var id = monitors[index].name.lowercased().utf8.reduce(2_166_136_261 as UInt32) { ($0 ^ UInt32($1)) &* 16_777_619 }
            while !used.insert(id).inserted { id &+= 1 }
            ids[index] = id
        }
        return ids
    }
}

public protocol LinuxDisplaySource: AnyObject {
    func currentMonitors() -> [LinuxMonitor]
    func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation
}

public final class LinuxScreens: PlatformScreens {
    private let source: LinuxDisplaySource
    private let lock = NSLock()
    private var layout: LinuxDisplayLayout
    private var observers: [UInt64: () -> Void] = [:]
    private var nextObserverID: UInt64 = 1
    private var sourceObservation: PlatformObservation?

    public init(source: LinuxDisplaySource) {
        self.source = source
        self.layout = LinuxDisplayLayout(source.currentMonitors())
        self.sourceObservation = source.observeDisplayChanges { [weak self] in
            self?.refresh()
        }
    }

    deinit {
        sourceObservation?.cancel()
    }

    public var main: PlatformScreen? {
        lock.lock()
        defer { lock.unlock() }
        return layout.screens.first
    }

    public var all: [PlatformScreen] {
        lock.lock()
        defer { lock.unlock() }
        return layout.screens
    }

    public func currentLayout() -> LinuxDisplayLayout {
        lock.lock()
        defer { lock.unlock() }
        return layout
    }

    public func observeParameters(_ handler: @escaping () -> Void) -> PlatformObservation {
        let id: UInt64
        lock.lock()
        id = nextObserverID
        nextObserverID &+= 1
        if nextObserverID == 0 { nextObserverID = 1 }
        observers[id] = handler
        lock.unlock()
        return PlatformBlockObservation { [weak self] in
            self?.removeObserver(id: id)
        }
    }

    public func refresh() {
        let updated = LinuxDisplayLayout(source.currentMonitors())
        let handlers: [() -> Void]
        lock.lock()
        guard updated != layout else {
            lock.unlock()
            return
        }
        layout = updated
        handlers = Array(observers.values)
        lock.unlock()
        for handler in handlers {
            handler()
        }
    }

    private func removeObserver(id: UInt64) {
        lock.lock()
        observers.removeValue(forKey: id)
        lock.unlock()
    }
}
