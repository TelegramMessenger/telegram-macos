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

public struct LinuxDisplayLayout: Equatable {
    public let screens: [PlatformScreen]
    private let monitors: [LinuxMonitor]
    private let logicalBounds: Bool

    public init(_ monitors: [LinuxMonitor]) {
        self.init(monitors, logicalBounds: false)
    }

    fileprivate init(_ monitors: [LinuxMonitor], logicalBounds: Bool) {
        let active = Self.ordered(monitors.filter { !$0.geometry.isEmpty }, by: \.self)
        self.monitors = active
        self.logicalBounds = logicalBounds
        guard let primary = active.first else { screens = []; return }
        let ids = Self.displayIDs(active)
        let origins = logicalBounds ? nil : Self.origins(active)
        screens = active.indices.map { index in
            let monitor = active[index]
            func frame(_ rect: LinuxRect) -> CGRect {
                guard let origins else {
                    return NSMakeRect(rect.x - primary.geometry.x, primary.geometry.y + primary.geometry.height - rect.y - rect.height,
                                      rect.width, rect.height)
                }
                return PlatformScreen.logicalFrame(left: rect.x - monitor.geometry.x, bottom: rect.y + rect.height - monitor.geometry.y,
                                                   width: rect.width, height: rect.height, topY: primary.geometry.height / primary.scale,
                                                   origin: origins[index], scale: monitor.scale)
            }
            return PlatformScreen(displayID: ids[index], frame: frame(monitor.geometry), visibleFrame: frame(monitor.workArea),
                                  backingScaleFactor: monitor.scale, maximumFramesPerSecond: monitor.framesPerSecond,
                                  maximumPotentialExtendedDynamicRangeColorComponentValue: monitor.color.headroom, colorSpace: monitor.color.space)
        }
    }

    public func screen(for window: LinuxRect) -> PlatformScreen? {
        index(for: window).map { screens[$0] }
    }

    public func frame(of window: LinuxRect) -> CGRect? {
        guard let primary = monitors.first, let index = index(for: window) else { return nil }
        if logicalBounds {
            let floor = primary.geometry.y + primary.geometry.height
            return NSMakeRect(window.x - primary.geometry.x, floor - window.y - window.height, window.width, window.height)
        }
        let monitor = monitors[index]
        let screen = screens[index].frame
        return PlatformScreen.logicalFrame(left: window.x - monitor.geometry.x, bottom: window.y + window.height - monitor.geometry.y,
                                           width: window.width, height: window.height, topY: NSMaxY(screen),
                                           origin: NSMakePoint(NSMinX(screen), 0), scale: monitor.scale)
    }

    private func index(for window: LinuxRect) -> Int? {
        PlatformWindowBounds.screenIndex(for: window.windowBounds, in: monitors.map(\.geometry.windowBounds))
    }

    private static func origins(_ monitors: [LinuxMonitor]) -> [CGPoint] {
        guard let primary = monitors.first else { return [] }
        var origins: [CGPoint?] = Array(repeating: nil, count: monitors.count)
        origins[0] = CGPoint()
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

    static func ordered<Display>(_ displays: [Display], by monitor: (Display) -> LinuxMonitor) -> [Display] {
        let sorted = displays.sorted {
            let (a, b) = (monitor($0), monitor($1))
            return (a.geometry.x, a.geometry.y, a.name) < (b.geometry.x, b.geometry.y, b.name)
        }
        if let primary = sorted.firstIndex(where: { monitor($0).isPrimary }) ?? sorted.firstIndex(where: { monitor($0).geometry.x == 0 && monitor($0).geometry.y == 0 }) {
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

public protocol LinuxWindowStacking: AnyObject {
    func windowNumber(at screenPoint: CGPoint, below number: Int, in layout: LinuxDisplayLayout) -> Int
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
            readLayout: { LinuxDisplayLayout(source.currentMonitors(), logicalBounds: true) },
            readScreens: { $0.screens },
            readWindow: { number, layout in windows?.info(number: number, in: layout) },
            readWindowNumber: { point, number, layout in (windows as? LinuxWindowStacking)?.windowNumber(at: point, below: number, in: layout) ?? 0 },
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
