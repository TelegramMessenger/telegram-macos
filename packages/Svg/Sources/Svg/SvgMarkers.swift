import Foundation

struct SvgMarkerLook {
    private static let names = ["marker-start", "marker-mid", "marker-end"]
    private(set) var ids: [SvgText?] = []
    var isEmpty: Bool { ids.allSatisfy { $0 == nil } }

    mutating func read(_ name: String, _ value: SvgText) {
        guard name == "marker" || Self.names.contains(name) else { return }
        if ids.isEmpty { ids = [nil, nil, nil] }
        for index in 0 ..< 3 where name == "marker" || name == Self.names[index] { ids[index] = value.reference }
    }
}

private struct SvgCorners {
    typealias Corner = (place: SIMD2<Float>, before: SIMD2<Float>, after: SIMD2<Float>)

    let path: SvgPath
    let count: Int
    private let closing: SIMD2<Float>

    init(_ path: SvgPath) {
        self.path = path
        let joints = path.joints.isEmpty ? path.points.count / 6 : path.joints.count
        count = 1 + joints + (path.isClosed ? 1 : 0)
        closing = SIMD2(path.points[0], path.points[1]) - SIMD2(path.points[path.points.count - 2], path.points[path.points.count - 1])
    }

    private func point(_ index: Int) -> SIMD2<Float> { SIMD2(path.points[index * 2], path.points[index * 2 + 1]) }

    private func way(from index: Int, step: Int) -> SIMD2<Float> {
        let last = path.points.count / 2 - 1
        var place = index
        while place + step >= 0, place + step <= last, abs(place + step - index) <= 64 {
            place += step
            let way = point(place) - point(index)
            if way != .zero { return step > 0 ? way : -way }
        }
        return .zero
    }

    func corner(_ number: Int) -> Corner {
        let last = path.points.count / 2 - 1, isEdge = path.isClosed && (number == 0 || number == count - 1)
        let index = isEdge ? 0 : number == 0 ? 0 : path.joints.isEmpty ? number * 3 : Int(path.joints[number - 1])
        var before = index > 0 ? way(from: index, step: -1) : .zero, after = index < last ? way(from: index, step: 1) : .zero
        if path.isClosed, isEdge { before = closing == .zero ? way(from: last, step: -1) : closing }
        if path.isClosed, index == last { after = closing == .zero ? way(from: 0, step: 1) : closing }
        if before == .zero { before = after }
        if after == .zero { after = before }
        return (point(index), before, after)
    }

    static func angle(_ corner: Corner) -> Float {
        func angle(_ way: SIMD2<Float>) -> Float { way == .zero ? 0 : atan2(way.y, way.x) * 180 / svgPi + (way.y < 0 ? 360 : 0) }
        let before = angle(corner.before), after = angle(corner.after)
        return (abs(before - after) > 180 ? before + 360 + after : before + after) / 2
    }
}

#if !os(macOS)
extension SvgPainter {
    private static let workOfAMarker = 1 << 9
    private static let turns: [(String, Float)] = [("grad", 0.9), ("rad", 180 / svgPi), ("turn", 360)]

    func paintMarkers(_ spot: Spot, _ paths: [SvgPath]) {
        guard hasRoom, let shape = spot.path.last, tree.elements[shape].isNamed("path", "line", "polyline", "polygon") else { return }
        let look = spot.look, all = paths.reversed().map(SvgCorners.init), count = all.reduce(0) { $0 + $1.count }
        for (slot, numbers) in [0 ..< min(1, count), 1 ..< max(1, count - 1), max(0, count - 1) ..< count].enumerated() {
            guard let target = tree.element(look.markers.ids[slot], named: "marker"), !spot.path.contains(target), spot.path.count < Self.depth - 2 else { continue }
            var user = Spot(look: inherited(target), matrix: spot.matrix, view: spot.view, opacity: spot.opacity, isMasked: spot.isMasked, mask: spot.mask, path: spot.path)
            user.user = [(spot, paths)]
            let element = tree.elements[target], orient = element["orient"] ?? [], isAutomatic = orient.starts(Array("auto".utf8), at: orient.startIndex)
            let isReversed = slot == 0 && orient.isWord("auto-start-reverse")
            let turn = Float(orient.number) * (Self.turns.first { orient.suffix($0.0.utf8.count).isWord($0.0) }?.1 ?? 1)
            let scale = element["markerUnits"]?.isWord("userspaceonuse") == true ? 1 : look.width
            var first = 0
            for corners in all {
                defer { first += corners.count }
                for number in numbers.clamped(to: first ..< first + corners.count) {
                    guard hasRoom, canvas.allows(Self.workOfAMarker) else { return }
                    let corner = corners.corner(number - first)
                    let angle = isAutomatic ? SvgCorners.angle(corner) + (isReversed ? 180 : 0) : turn
                    user.matrix = spot.matrix
                    user.matrix.prepend(AffineTransform(SvgMatrix(a: scale, b: 0, c: 0, d: scale, x: 0, y: 0).followed(by: .rotation(angle)).followed(by: .moved(corner.place.x, corner.place.y))))
                    paint(target, user)
                }
            }
        }
    }

    func placeMarker(_ element: SvgTree.Element, _ spot: inout Spot) -> Bool {
        func length(_ name: String, _ standard: Float, of whole: Float) -> Float {
            guard let value = element[name], value.startsNumber(at: value.startIndex) else { return standard }
            return value.pixels(fontSize: spot.look.fontSize, from: 0, of: whole)
        }
        let room = SIMD2(length("markerWidth", 3, of: spot.view.x), length("markerHeight", 3, of: spot.view.y))
        guard room.x > 0, room.y > 0 else { return false }
        let frame = SvgFrame(element["viewBox"]), matrix = frame?.matrix(into: room, element["preserveAspectRatio"]) ?? .identity
        let origin = frame?.origin ?? .zero, size = frame?.size ?? room
        func anchor(_ name: String, _ axis: Int, _ words: [String]) -> Float {
            if let place = words.firstIndex(where: { element[name]?.isWord($0) == true }) { return origin[axis] + size[axis] * Float(place) / 2 }
            return length(name, 0, of: size[axis])
        }
        let (x, y) = matrix.point(anchor("refX", 0, ["left", "center", "right"]), anchor("refY", 1, ["top", "center", "bottom"]))
        spot.matrix.prepend(AffineTransform(.moved(-x, -y)))
        if !spot.look.own.overflows { spot.window = window(room, spot.matrix) }
        spot.matrix.prepend(AffineTransform(matrix))
        spot.view = size
        return true
    }
}
#endif
