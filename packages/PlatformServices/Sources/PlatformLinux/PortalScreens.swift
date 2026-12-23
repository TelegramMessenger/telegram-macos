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
        let origins = LinuxDisplayLayout.origins(active)
        let primaryHeight = (active.first?.geometry.height ?? 0) / (active.first?.scale ?? 1)
        self.screens = active.indices.map { index in
            let monitor = active[index]
            let frame = LinuxDisplayLayout.convert(monitor.geometry, on: monitor, origin: origins[index], primaryHeight: primaryHeight)
            let visible = LinuxDisplayLayout.convert(monitor.workArea, on: monitor, origin: origins[index], primaryHeight: primaryHeight)
            return PlatformScreen(
                displayID: ids[index],
                frame: frame,
                visibleFrame: visible,
                backingScaleFactor: CGFloat(monitor.scale),
                maximumFramesPerSecond: monitor.framesPerSecond
            )
        }
    }

    private static func convert(_ rect: LinuxRect, on monitor: LinuxMonitor, origin: CGPoint, primaryHeight: CGFloat) -> CGRect {
        let scale = monitor.scale
        let x = origin.x + CGFloat(rect.x - monitor.geometry.x) / scale
        let logicalBottom = origin.y + CGFloat(rect.y + rect.height - monitor.geometry.y) / scale
        return CGRect(x: x, y: primaryHeight - logicalBottom, width: CGFloat(rect.width) / scale, height: CGFloat(rect.height) / scale)
    }

    private static func origins(_ monitors: [LinuxMonitor]) -> [CGPoint] {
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
                let contactX = max(monitors[parent].geometry.x, monitors[child].geometry.x)
                let contactY = max(monitors[parent].geometry.y, monitors[child].geometry.y)
                let contactRight = min(monitors[parent].geometry.x + monitors[parent].geometry.width, monitors[child].geometry.x + monitors[child].geometry.width)
                let contactBottom = min(monitors[parent].geometry.y + monitors[parent].geometry.height, monitors[child].geometry.y + monitors[child].geometry.height)
                if contactRight - contactX == 0 && contactBottom - contactY == 0 {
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
            origins[index] ?? CGPoint(
                x: CGFloat(monitors[index].geometry.x - primary.geometry.x) / primary.scale,
                y: CGFloat(monitors[index].geometry.y - primary.geometry.y) / primary.scale
            )
        }
    }

    private static func edgeOffset(of child: LinuxMonitor, from parent: LinuxMonitor) -> CGPoint? {
        let a = parent.geometry
        let b = child.geometry
        let aRight = a.x + a.width
        let aBottom = a.y + a.height
        let bRight = b.x + b.width
        let bBottom = b.y + b.height
        func along(_ distance: Double) -> CGFloat {
            CGFloat(distance) / (distance < 0 ? child.scale : parent.scale)
        }
        if a.y <= bBottom, b.y <= aBottom {
            if b.x == aRight { return CGPoint(x: CGFloat(a.width) / parent.scale, y: along(b.y - a.y)) }
            if bRight == a.x { return CGPoint(x: -CGFloat(b.width) / child.scale, y: along(b.y - a.y)) }
        }
        if a.x <= bRight, b.x <= aRight {
            if b.y == aBottom { return CGPoint(x: along(b.x - a.x), y: CGFloat(a.height) / parent.scale) }
            if bBottom == a.y { return CGPoint(x: along(b.x - a.x), y: -CGFloat(b.height) / child.scale) }
        }
        return nil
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
        self.layout = LinuxDisplayLayout([])
        self.sourceObservation = source.observeDisplayChanges { [weak self] in
            self?.refresh()
        }
        refresh()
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
        let observerIDs: [UInt64]
        lock.lock()
        guard updated != layout else {
            lock.unlock()
            return
        }
        layout = updated
        observerIDs = observers.keys.sorted()
        lock.unlock()
        for id in observerIDs {
            let handler = lock.withLock { observers[id] }
            handler?()
        }
    }

    private func removeObserver(id: UInt64) {
        _ = lock.withLock { observers.removeValue(forKey: id) }
    }
}
