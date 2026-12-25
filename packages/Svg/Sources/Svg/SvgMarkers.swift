import Foundation

struct SvgMarkerLook {
    private(set) var ids: [SvgText?] = []
    var isEmpty: Bool { ids.allSatisfy { $0 == nil } }

    mutating func read(_ name: SvgText, _ value: SvgText) {
        guard name.starts("marker".utf8, at: name.startIndex) else { return }
        if name.count == 6 {
            let ref = value.reference
            ids = [ref, ref, ref]
        } else if name.count == 12, name.equals("marker-start") {
            if ids.isEmpty { ids = [nil, nil, nil] }
            ids[0] = value.reference
        } else if name.count == 10 {
            if name.equals("marker-mid") {
                if ids.isEmpty { ids = [nil, nil, nil] }
                ids[1] = value.reference
            } else if name.equals("marker-end") {
                if ids.isEmpty { ids = [nil, nil, nil] }
                ids[2] = value.reference
            }
        }
    }
}

struct SvgCorners {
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
