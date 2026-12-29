import Foundation

public struct DesktopMapCamera: Equatable {
    public static let deepest = 19.0
    static let tileSide = 256.0

    public private(set) var x: Double
    public private(set) var y: Double
    public private(set) var zoom: Double

    public init(x: Double = 0.5, y: Double = 0.5, zoom: Double = 0) {
        (self.x, self.y, self.zoom) = (x, y, zoom)
    }

    public init(_ center: PlatformCoordinate, span: Double, in size: CGSize) {
        (x, y) = Self.world(center)
        zoom = Self.spanZoom(latitude: center.latitude, centerY: y, span: span, width: Double(size.width), height: Double(size.height))
        self = kept(in: size)
    }

    static func spanZoom(latitude: Double, centerY: Double, span: Double, width: Double, height: Double) -> Double {
        let north = world(latitude: latitude + span / 2), south = world(latitude: latitude - span / 2)
        let vertical = max(1e-9, 2 * max(centerY - north, south - centerY)), horizontal = max(1e-9, span / 360)
        return log2(max(1, min(width / horizontal, height / vertical)) / tileSide)
    }

    public var center: PlatformCoordinate? { Self.coordinate(x: x, y: y) }
    var side: Double { Self.tileSide * exp2(zoom) }

    static func world(latitude: Double) -> Double {
        let degrees = max(-85.05112878, min(85.05112878, latitude))
        return (1 - asinh(tan(degrees * .pi / 180)) / .pi) / 2
    }

    static func world(_ coordinate: PlatformCoordinate) -> (Double, Double) { ((coordinate.longitude + 180) / 360, world(latitude: coordinate.latitude)) }

    static func coordinate(x: Double, y: Double) -> PlatformCoordinate? {
        PlatformCoordinate(latitude: atan(sinh(.pi * (1 - 2 * min(1, max(0, y))))) * 180 / .pi, longitude: (x - floor(x)) * 360 - 180)
    }

    public func coordinate(at point: CGPoint, in size: CGSize) -> PlatformCoordinate? {
        Self.coordinate(x: x + (Double(point.x) - Double(size.width) / 2) / side, y: y + (Double(point.y) - Double(size.height) / 2) / side)
    }

    public func point(of coordinate: PlatformCoordinate, in size: CGSize) -> CGPoint {
        let (toX, toY) = Self.world(coordinate)
        return CGPoint(x: Double(size.width) / 2 + Self.nearest(toX - x) * side, y: Double(size.height) / 2 + (toY - y) * side)
    }

    static func nearest(_ distance: Double) -> Double { distance - distance.rounded() }

    public func moved(by offset: CGPoint, in size: CGSize) -> DesktopMapCamera {
        DesktopMapCamera(x: x - Double(offset.x) / side, y: y - Double(offset.y) / side, zoom: zoom).kept(in: size)
    }

    public func zoomed(by change: Double, around point: CGPoint, in size: CGSize) -> DesktopMapCamera {
        let next = DesktopMapCamera(zoom: Self.limited(zoom + change, in: size)), (dx, dy) = (Double(point.x) - Double(size.width) / 2, Double(point.y) - Double(size.height) / 2)
        return DesktopMapCamera(x: x + dx / side - dx / next.side, y: y + dy / side - dy / next.side, zoom: next.zoom).kept(in: size)
    }

    public func kept(in size: CGSize) -> DesktopMapCamera {
        var result = DesktopMapCamera(x: x - floor(x), y: y, zoom: Self.limited(zoom, in: size))
        let half = min(0.5, Double(size.height) / result.side / 2)
        result.y = min(1 - half, max(half, y))
        return result
    }

    private static func limited(_ zoom: Double, in size: CGSize) -> Double {
        let widest = log2(max(tileSide, Double(max(size.width, size.height))) / tileSide)
        return zoom.isFinite ? min(max(deepest, widest), max(widest, zoom)) : widest
    }

    func between(_ target: DesktopMapCamera, _ progress: Double) -> DesktopMapCamera {
        let level = zoom + (target.zoom - zoom) * progress
        let (from, to, now) = (exp2(-zoom), exp2(-target.zoom), exp2(-level))
        let share = abs(to - from) < 1e-12 * max(from, to) ? progress : (now - from) / (to - from)
        return DesktopMapCamera(x: x + Self.nearest(target.x - x) * share, y: y + (target.y - y) * share, zoom: level)
    }

    func tiles(in size: CGSize) -> [(tile: DesktopMapTile, frame: CGRect)] {
        guard size.width > 0, size.height > 0 else { return [] }
        let level = Int(min(Self.deepest, max(0, zoom.rounded()))), count = 1 << level, length = side / Double(count)
        let (left, top) = (x * side - Double(size.width) / 2, y * side - Double(size.height) / 2)
        let right = (left + Double(size.width)).nextDown, bottom = (top + Double(size.height)).nextDown
        let first = Int(floor(left / length)), last = Int(floor(right / length))
        let topRow = max(0, Int(floor(top / length))), bottomRow = min(count - 1, Int(floor(bottom / length)))
        guard first <= last, topRow <= bottomRow else { return [] }
        let middleX = x * Double(count) - 0.5, middleY = y * Double(count) - 0.5
        var found: [(tile: DesktopMapTile, frame: CGRect, distance: Double)] = []
        for row in topRow ... bottomRow {
            for column in first ... last {
                let wrapped = (column % count + count) % count
                let tile = DesktopMapTile(zoom: level, x: wrapped, y: row)
                let origin = CGPoint(x: Double(column) * length - left, y: Double(row) * length - top)
                let frame = CGRect(origin: origin, size: CGSize(width: length, height: length))
                let dx = Double(column) - middleX, dy = Double(row) - middleY
                found.append((tile: tile, frame: frame, distance: dx * dx + dy * dy))
            }
        }
        return found.sorted { $0.distance < $1.distance }.map { ($0.tile, $0.frame) }
    }
}
