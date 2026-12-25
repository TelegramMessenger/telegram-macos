import Foundation

public typealias PathPoint = SIMD2<Double>

public struct PathLine {
    public private(set) var points: [PathPoint]
    public private(set) var isInsideCurve = [false]
    public var isClosed = false

    public init(_ start: PathPoint) { points = [start] }

    public mutating func add(_ point: PathPoint, isInsideCurve: Bool = false) {
        points.append(point)
        self.isInsideCurve.append(isInsideCurve)
    }

    public mutating func add(_ bend: PathBend) {
        for part in 1 ..< bend.parts {
            let t = Double(part) / Double(bend.parts), u = 1 - t
            add(bend.start * (u * u * u) + bend.first * (3 * u * u * t) + bend.second * (3 * u * t * t) + bend.end * (t * t * t), isInsideCurve: true)
        }
        add(bend.end)
    }
}

public struct PathBend {
    let start: PathPoint, first: PathPoint, second: PathPoint, end: PathPoint
    public let parts: Int

    public init(_ start: PathPoint, _ first: PathPoint, _ second: PathPoint, _ end: PathPoint, tolerance: Double) {
        (self.start, self.first, self.second, self.end) = (start, first, second, end)
        let depth = max(length(start - 2 * first + second), length(first - 2 * second + end))
        parts = depth.isFinite ? Int(max(1, min(400, (0.75 * depth / tolerance).squareRoot().rounded(.up)))) : 1
    }
}

private func length(_ v: PathPoint) -> Double { (v.x * v.x + v.y * v.y).squareRoot() }

public struct PathStroke {
    public let width: Double, miterLimit: Double
    public let cap: Int32, join: Int32

    public init(width: Double, miterLimit: Double, cap: Int32, join: Int32) { (self.width, self.miterLimit, self.cap, self.join) = (width, miterLimit, cap, join) }

    public func outline(_ path: PathLine, tolerance: Double, room: Int, into pieces: inout [[PathPoint]]) -> Int {
        let half = width / 2
        guard half > 0, half.isFinite, path.points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return 0 }
        var points: [PathPoint] = [], isSmooth: [Bool] = [], used = 0
        for (index, point) in path.points.enumerated() where points.last.map({ length(point - $0) > 1e-9 }) ?? true {
            points.append(point)
            isSmooth.append(path.isInsideCurve[index])
        }
        if path.isClosed, points.count > 1, length(points[0] - points[points.count - 1]) <= 1e-9 { points.removeLast() }
        let steps = Int(max(8, min(256, (Double.pi / acos(max(0, 1 - tolerance / half))).rounded(.up)))), count = path.isClosed ? points.count : points.count - 1
        func add(_ piece: [PathPoint]) {
            pieces.append(Self.area(piece) < 0 ? piece.reversed() : piece)
            used += piece.count
        }
        func way(_ index: Int) -> PathPoint {
            let step = points[(index + 1) % points.count] - points[index]
            return step / length(step)
        }
        guard points.count > 1 else {
            if cap == 1 { add(arc(points[0], PathPoint(half, 0), 2 * Double.pi, steps)) }
            if cap == 2 { add([points[0] + PathPoint(-half, -half), points[0] + PathPoint(half, -half), points[0] + PathPoint(half, half), points[0] + PathPoint(-half, half)]) }
            return used
        }
        var before = path.isClosed ? way(count - 1) : .zero
        for index in 0 ..< count where used <= room {
            let after = way(index), side = PathPoint(-after.y, after.x) * half
            var from = points[index], to = points[(index + 1) % points.count]
            if path.isClosed || index > 0 { corner(at: from, before, after, half, steps, isSmooth: isSmooth[index]).map(add) }
            if !path.isClosed, cap == 2 {
                if index == 0 { from -= after * half }
                if index == count - 1 { to += after * half }
            }
            add([from + side, to + side, to - side, from - side])
            before = after
        }
        if !path.isClosed, cap == 1 { for point in [points[0], points[count]] { add(arc(point, PathPoint(half, 0), 2 * Double.pi, steps)) } }
        return used
    }

    public static func area(_ polygon: [PathPoint]) -> Double {
        polygon.indices.reduce(0) { sum, index in
            let next = polygon[(index + 1) % polygon.count]
            return sum + polygon[index].x * next.y - next.x * polygon[index].y
        }
    }

    private func arc(_ center: PathPoint, _ start: PathPoint, _ turn: Double, _ steps: Int) -> [PathPoint] {
        let count = max(1, Int((abs(turn) * Double(steps) / (2 * Double.pi)).rounded(.up)))
        return (0 ... count).map { step in
            let angle = turn * Double(step) / Double(count), sine = sin(angle), cosine = cos(angle)
            return center + PathPoint(start.x * cosine - start.y * sine, start.x * sine + start.y * cosine)
        }
    }

    private func corner(at point: PathPoint, _ before: PathPoint, _ after: PathPoint, _ half: Double, _ steps: Int, isSmooth: Bool) -> [PathPoint]? {
        let cross = before.x * after.y - before.y * after.x, along = before.x * after.x + before.y * after.y, side = cross > 0 ? -half : half
        if abs(cross) < 1e-12, along > 0 { return nil }
        let first = PathPoint(-before.y, before.x) * side, second = PathPoint(-after.y, after.x) * side, middle = first + second
        if isSmooth || join == 1 { return [point] + arc(point, first, (cross > 0 ? 1 : -1) * acos(max(-1, min(1, along))), steps) }
        guard join == 0, along > -1 + 1e-12, (2 / (1 + along)).squareRoot() <= miterLimit else { return [point, point + first, point + second] }
        return [point, point + first, point + middle * (2 * half * half / (middle.x * middle.x + middle.y * middle.y)), point + second]
    }
}

public struct PathCoverage {
    private struct Edge {
        let top: Double, bottom: Double, x: Double, slope: Double
        let winding: Int
        var middle = 0.0

        func crossing(_ y: Double) -> Double { x + (y - top) * slope }
    }

    private let width: Int, height: Int, lines: Int
    private var isEvenOdd = false
    private var edges: [Edge] = [], active: [Edge] = [], crossings: [(x: Double, winding: Int)] = []
    private var parts: [Float], spans: [Float]

    public init(width: Int, height: Int, lines: Int = 16) {
        (self.width, self.height, self.lines) = (width, height, lines)
        parts = [Float](repeating: 0, count: width + 2)
        spans = parts
    }

    public mutating func take(_ polygons: [[PathPoint]], isEvenOdd: Bool) -> Int {
        var rows = 0
        self.isEvenOdd = isEvenOdd
        edges.removeAll(keepingCapacity: true)
        for polygon in polygons where !polygon.isEmpty && polygon.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) {
            var from = polygon[polygon.count - 1]
            for to in polygon {
                defer { from = to }
                guard from.y != to.y else { continue }
                let (high, low, winding) = from.y < to.y ? (from, to, 1) : (to, from, -1)
                guard low.y > 0, high.y < Double(height) else { continue }
                edges.append(Edge(top: high.y, bottom: low.y, x: high.x, slope: (low.x - high.x) / (low.y - high.y), winding: winding))
                rows += Int(min(Double(height), low.y) - max(0, high.y)) + 1
            }
        }
        edges.sort { $0.top < $1.top }
        return rows
    }

    public mutating func forEachRow(_ visit: (_ row: Int, _ columns: Range<Int>, _ values: [Float]) -> Void) {
        guard let first = edges.first else { return }
        let lines = lines, width = width, height = height, isEvenOdd = isEvenOdd, share = 1 / Float(lines)
        var active = self.active, crossings = self.crossings, parts = self.parts, spans = self.spans, next = 0, row = Int(max(0, first.top)), isOrdered = false
        (self.active, self.crossings, self.parts, self.spans) = ([], [], [], [])
        active.removeAll(keepingCapacity: true)
        while row < height, next < edges.count || !active.isEmpty {
            active.removeAll { $0.bottom <= Double(row) }
            while next < edges.count, edges[next].top < Double(row + 1) {
                if edges[next].bottom > Double(row) {
                    active.append(edges[next])
                    isOrdered = false
                }
                next += 1
            }
            guard !active.isEmpty else {
                row = next < edges.count ? max(row + 1, Int(edges[next].top)) : height
                continue
            }
            if !isOrdered {
                for index in active.indices { active[index].middle = active[index].crossing(Double(row) + 0.5) }
                active.sort { $0.middle < $1.middle }
                isOrdered = true
            }
            var left = width, right = 0
            for line in 0 ..< lines {
                let y = Double(row) + (Double(line) + 0.5) / Double(lines)
                crossings.removeAll(keepingCapacity: true)
                var isSorted = true
                var last = -Double.infinity
                for index in active.indices where active[index].top <= y && y < active[index].bottom {
                    let x = active[index].crossing(y)
                    if x < last { isSorted = false }
                    last = x
                    crossings.append((x: x, winding: active[index].winding))
                }
                if !isSorted {
                    crossings.sort { $0.x < $1.x }
                    isOrdered = false
                }
                var winding = 0
                for index in 0 ..< max(0, crossings.count - 1) {
                    winding += crossings[index].winding
                    guard isEvenOdd ? index % 2 == 0 : winding != 0 else { continue }
                    let from = max(0, min(Double(width), crossings[index].x)), to = max(0, min(Double(width), crossings[index + 1].x))
                    guard to > from else { continue }
                    let start = Int(from), end = Int(to)
                    left = min(left, start)
                    right = max(right, min(width, end + 1))
                    if start == end {
                        parts[start] += Float(to - from)
                    } else {
                        parts[start] += Float(Double(start + 1) - from)
                        parts[end] += Float(to - Double(end))
                        spans[start + 1] += 1
                        spans[end] -= 1
                    }
                }
            }
            if left < right {
                var level: Float = 0
                for column in left ... right {
                    level += spans[column]
                    parts[column] = (parts[column] + level) * share
                    spans[column] = 0
                }
                visit(row, left ..< right, parts)
                for column in left ... right { parts[column] = 0 }
            }
            row += 1
        }
        (self.active, self.crossings, self.parts, self.spans) = (active, crossings, parts, spans)
    }
}
