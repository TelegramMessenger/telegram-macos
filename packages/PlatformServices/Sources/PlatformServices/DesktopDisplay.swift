import Foundation

public struct DesktopDisplay {
    public let name: String
    public let bounds: CGRect
    public let workArea: CGRect
    public let scale: CGFloat
    public let framesPerSecond: Int
    public let isPrimary: Bool
    public let holdsOrigin: Bool

    public init(name: String, bounds: CGRect, workArea: CGRect, scale: CGFloat, framesPerSecond: Int, isPrimary: Bool, holdsOrigin: Bool) {
        self.name = name
        self.bounds = bounds
        self.workArea = workArea
        self.scale = scale
        self.framesPerSecond = framesPerSecond
        self.isPrimary = isPrimary
        self.holdsOrigin = holdsOrigin
    }

    public static func ordered<Monitor>(_ monitors: [Monitor], by display: (Monitor) -> DesktopDisplay) -> [Monitor] {
        let sorted = monitors.map { (monitor: $0, display: display($0)) }.sorted {
            ($0.display.bounds.minX, $0.display.bounds.minY, $0.display.name) < ($1.display.bounds.minX, $1.display.bounds.minY, $1.display.name)
        }
        guard let primary = sorted.firstIndex(where: \.display.isPrimary) ?? sorted.firstIndex(where: \.display.holdsOrigin) else { return sorted.map(\.monitor) }
        return ([sorted[primary]] + sorted[..<primary] + sorted[(primary + 1)...]).map(\.monitor)
    }

    public static func screens(_ displays: [DesktopDisplay]) -> [PlatformScreen] {
        let origins = self.origins(displays)
        let ids = displayIDs(displays)
        let primaryHeight = displays.first.map { $0.bounds.height / $0.scale } ?? 0
        return displays.indices.map { index in
            let display = displays[index]
            func frame(_ rect: CGRect) -> CGRect {
                CGRect(x: origins[index].x + (rect.minX - display.bounds.minX) / display.scale,
                       y: primaryHeight - (origins[index].y + (rect.maxY - display.bounds.minY) / display.scale),
                       width: rect.width / display.scale, height: rect.height / display.scale)
            }
            return PlatformScreen(displayID: ids[index], frame: frame(display.bounds), visibleFrame: frame(display.workArea),
                                  backingScaleFactor: display.scale, maximumFramesPerSecond: display.framesPerSecond)
        }
    }

    private static func displayIDs(_ displays: [DesktopDisplay]) -> [UInt32] {
        var ids = [UInt32](repeating: 0, count: displays.count)
        var used: Set<UInt32> = []
        for index in displays.indices.sorted(by: { displays[$0].name < displays[$1].name }) {
            var id = displays[index].name.lowercased().utf8.reduce(2_166_136_261 as UInt32) { ($0 ^ UInt32($1)) &* 16_777_619 }
            while !used.insert(id).inserted { id &+= 1 }
            ids[index] = id
        }
        return ids
    }

    private static func origins(_ displays: [DesktopDisplay]) -> [CGPoint] {
        guard let primary = displays.first else { return [] }
        var origins: [CGPoint?] = Array(repeating: nil, count: displays.count)
        origins[0] = .zero
        var reached = [0]
        var deferredCorners: [(index: Int, origin: CGPoint)] = []
        var next = 0
        while next < reached.count {
            let parent = displays[reached[next]]
            let origin = origins[reached[next]] ?? .zero
            next += 1
            for child in displays.indices where origins[child] == nil {
                guard let offset = displays[child].offset(from: parent) else { continue }
                let position = CGPoint(x: origin.x + offset.x, y: origin.y + offset.y)
                let (a, b) = (parent.bounds, displays[child].bounds)
                if min(a.maxX, b.maxX) == max(a.minX, b.minX) && min(a.maxY, b.maxY) == max(a.minY, b.minY) {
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
        return displays.indices.map { index in
            let bounds = displays[index].bounds
            return origins[index] ?? CGPoint(x: (bounds.minX - primary.bounds.minX) / primary.scale, y: (bounds.minY - primary.bounds.minY) / primary.scale)
        }
    }

    private func offset(from parent: DesktopDisplay) -> CGPoint? {
        let (a, b) = (parent.bounds, bounds)
        func along(_ distance: CGFloat) -> CGFloat { distance / (distance < 0 ? scale : parent.scale) }
        if a.minY <= b.maxY, b.minY <= a.maxY {
            if b.minX == a.maxX { return CGPoint(x: a.width / parent.scale, y: along(b.minY - a.minY)) }
            if b.maxX == a.minX { return CGPoint(x: -b.width / scale, y: along(b.minY - a.minY)) }
        }
        if a.minX <= b.maxX, b.minX <= a.maxX {
            if b.minY == a.maxY { return CGPoint(x: along(b.minX - a.minX), y: a.height / parent.scale) }
            if b.maxY == a.minY { return CGPoint(x: along(b.minX - a.minX), y: -b.height / scale) }
        }
        return nil
    }
}
