import Foundation
import PlatformServices

public struct LinuxRect: Equatable {
    public let left: Int
    public let top: Int
    public let right: Int
    public let bottom: Int

    public init(left: Int, top: Int, right: Int, bottom: Int) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    public var width: Int { max(0, right - left) }
    public var height: Int { max(0, bottom - top) }
    public var isEmpty: Bool { width == 0 || height == 0 }

    func intersection(_ other: LinuxRect) -> LinuxRect {
        LinuxRect(left: max(left, other.left), top: max(top, other.top), right: min(right, other.right), bottom: min(bottom, other.bottom))
    }

    func contains(x: Int, y: Int) -> Bool {
        x >= left && x < right && y >= top && y < bottom
    }
}

public struct LinuxMonitor: Equatable {
    public let name: String
    public let bounds: LinuxRect
    public let workArea: LinuxRect
    public let scale: CGFloat
    public let framesPerSecond: Int
    public let isPrimary: Bool

    public init(name: String, bounds: LinuxRect, workArea: LinuxRect, scale: CGFloat, refreshRate: Double, isPrimary: Bool) {
        let visible = workArea.intersection(bounds)
        self.name = name
        self.bounds = bounds
        self.workArea = visible.isEmpty ? bounds : visible
        self.scale = scale.isFinite && scale > 0 ? scale : 1
        self.framesPerSecond = refreshRate > 1 && refreshRate.isFinite ? Int(min(refreshRate, 1000).rounded()) : 60
        self.isPrimary = isPrimary
    }
}

/// Maps Linux monitors, in physical pixels with y down, to screens in logical pixels with y up from the bottom of the primary screen.
public struct LinuxDisplayLayout: Equatable {
    public let screens: [PlatformScreen]
    private let monitors: [LinuxMonitor]

    public init(_ monitors: [LinuxMonitor]) {
        let monitors = Self.ordered(monitors.filter { !$0.bounds.isEmpty })
        let origins = Self.origins(monitors)
        let ids = Self.displayIDs(monitors)
        let height = monitors.first.map { CGFloat($0.bounds.height) / $0.scale } ?? 0
        self.monitors = monitors
        screens = monitors.indices.map { index in
            let monitor = monitors[index]
            func frame(_ rect: LinuxRect) -> CGRect { Self.frame(rect, on: monitor, origin: origins[index], primaryHeight: height) }
            return PlatformScreen(displayID: ids[index], frame: frame(monitor.bounds), visibleFrame: frame(monitor.workArea),
                                  backingScaleFactor: monitor.scale, maximumFramesPerSecond: monitor.framesPerSecond)
        }
    }

    /// Compares physical pixels, because logical areas on screens with different scales are not comparable.
    public func screen(for window: LinuxRect) -> PlatformScreen? {
        index(for: window).map { screens[$0] }
    }

    /// The logical frame of a window, measured from the screen it overlaps most.
    public func frame(of window: LinuxRect) -> CGRect? {
        index(for: window).map { index in
            let monitor = monitors[index]
            let screen = screens[index].frame
            let x = screen.minX + CGFloat(window.left - monitor.bounds.left) / monitor.scale
            let y = screen.maxY - CGFloat(window.bottom - monitor.bounds.top) / monitor.scale
            return CGRect(x: x, y: y, width: CGFloat(window.width) / monitor.scale, height: CGFloat(window.height) / monitor.scale)
        }
    }

    private func index(for window: LinuxRect) -> Int? {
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

    private static func ordered(_ monitors: [LinuxMonitor]) -> [LinuxMonitor] {
        let sorted = monitors.sorted { ($0.bounds.left, $0.bounds.top, $0.name) < ($1.bounds.left, $1.bounds.top, $1.name) }
        guard let primary = sorted.firstIndex(where: \.isPrimary) ?? sorted.firstIndex(where: { $0.bounds.contains(x: 0, y: 0) }) else { return sorted }
        return [sorted[primary]] + sorted[..<primary] + sorted[(primary + 1)...]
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

    private static func frame(_ rect: LinuxRect, on monitor: LinuxMonitor, origin: CGPoint, primaryHeight: CGFloat) -> CGRect {
        let y = origin.y + CGFloat(rect.bottom - monitor.bounds.top) / monitor.scale
        return CGRect(x: origin.x + CGFloat(rect.left - monitor.bounds.left) / monitor.scale, y: primaryHeight - y,
                      width: CGFloat(rect.width) / monitor.scale, height: CGFloat(rect.height) / monitor.scale)
    }

    /// Top-left corners in logical pixels with y down. Each monitor keeps touching the neighbor it was reached from.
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
                guard let offset = offset(of: monitors[child], from: monitors[parent]) else { continue }
                let position = CGPoint(x: origin.x + offset.x, y: origin.y + offset.y)
                let contact = monitors[parent].bounds.intersection(monitors[child].bounds)
                if contact.width == 0 && contact.height == 0 {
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
            let bounds = monitors[index].bounds
            return origins[index] ?? CGPoint(x: CGFloat(bounds.left - primary.bounds.left) / primary.scale,
                                             y: CGFloat(bounds.top - primary.bounds.top) / primary.scale)
        }
    }

    private static func offset(of child: LinuxMonitor, from parent: LinuxMonitor) -> CGPoint? {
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

public protocol LinuxDisplaySource: AnyObject {
    var monitors: [LinuxMonitor] { get }
    func observeMonitors(_ handler: @escaping () -> Void) -> PlatformObservation
}

public final class LinuxScreens: PlatformScreens {
    private let source: LinuxDisplaySource
    private var sourceObservation: PlatformObservation?
    private let lock = NSLock()
    private var layout: LinuxDisplayLayout
    private var handlers: [UInt64: () -> Void] = [:]
    private var nextHandlerID: UInt64 = 1

    public init(source: LinuxDisplaySource) {
        self.source = source
        self.layout = LinuxDisplayLayout(source.monitors)
        sourceObservation = source.observeMonitors { [weak self] in
            self?.reload()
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

    public func observeParameters(_ handler: @escaping () -> Void) -> PlatformObservation {
        lock.lock()
        let id = nextHandlerID
        nextHandlerID &+= 1
        if nextHandlerID == 0 { nextHandlerID = 1 }
        handlers[id] = handler
        lock.unlock()
        return PlatformBlockObservation { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            self.handlers[id] = nil
            self.lock.unlock()
        }
    }

    private func reload() {
        let callbacks: [() -> Void]
        lock.lock()
        let updated = LinuxDisplayLayout(source.monitors)
        if updated.screens == layout.screens {
            lock.unlock()
            return
        }
        layout = updated
        callbacks = Array(handlers.values)
        lock.unlock()
        for callback in callbacks {
            callback()
        }
    }
}
