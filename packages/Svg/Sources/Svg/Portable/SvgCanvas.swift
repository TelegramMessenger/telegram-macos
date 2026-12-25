import Foundation

public struct SvgImage {
    public let width: Int, height: Int, bytesPerRow: Int
    public let pixels: [UInt8]

    public init?(width: Int, height: Int, bytesPerRow: Int, pixels: [UInt8]) {
        guard (1 ... 65536).contains(width), (1 ... 65536).contains(height), (width * 4 ... 1 << 24).contains(bytesPerRow), pixels.count >= bytesPerRow * height else { return nil }
        (self.width, self.height, self.bytesPerRow, self.pixels) = (width, height, bytesPerRow, pixels)
    }
}

public struct SvgColor {
    let red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha) }
}

final class SvgCanvas {
    private static let tolerance = 0.04, workOfAPoint = 16, pixelsPerWork = 16

    private let width: Int, height: Int
    private var pixels: [UInt8], area = SvgArea()
    private var layers: [SvgSheet] = [], spare: [SvgSheet] = [], room = 1 << 27
    private var place: SvgPlace
    private var fillInk = SIMD4<Float>(0, 0, 0, 1), strokeInk = SIMD4<Float>(0, 0, 0, 1)
    private var line = SvgOutline(width: 1, miterLimit: 10, cap: 0, join: 0)
    private var subpaths: [SvgSubpath] = []
    private(set) var mostWork: Int, work = 0
    private var aside: (mostWork: Int, work: Int), isAside = false
    var hasRoomAside: Bool { isAside ? work <= mostWork / 3 * 2 : aside.work <= aside.mostWork / 3 * 2 }

    init?(size: CGSize, scale: CGFloat, mostWork: Int = 1 << 24) {
        let width = (size.width * scale).rounded(.up), height = (size.height * scale).rounded(.up)
        guard width.isFinite, height.isFinite, width >= 1, height >= 1, width <= 16384, height <= 16384, width * height <= 16_777_216 else { return nil }
        (self.width, self.height, self.mostWork, aside) = (Int(width), Int(height), mostWork, (mostWork / 4 * 3, 0))
        pixels = [UInt8](repeating: 0, count: self.width * self.height * 4)
        place = SvgPlace(x: 0, y: Double(height), across: Double(scale), down: -Double(scale))
    }

    func translate(_ x: CGFloat, _ y: CGFloat) { place = SvgPlace(x: place.x + Double(x) * place.across, y: place.y + Double(y) * place.down, across: place.across, down: place.down) }
    func scale(_ x: CGFloat, _ y: CGFloat) { place = SvgPlace(x: place.x, y: place.y, across: place.across * Double(x), down: place.down * Double(y)) }

    func clear(_ rect: CGRect) {}

    func fill(_ rect: CGRect, _ color: SvgColor) {
        setInk(color, alpha: color.alpha, isStroke: false)
        beginPath()
        move(to: rect.origin)
        line(to: CGPoint(x: rect.maxX, y: rect.minY))
        line(to: CGPoint(x: rect.maxX, y: rect.maxY))
        line(to: CGPoint(x: rect.minX, y: rect.maxY))
        fillPath(isEvenOdd: false)
    }

    func setInk(white: CGFloat, alpha: CGFloat, isStroke: Bool) { setInk(SvgColor(red: white, green: white, blue: white, alpha: alpha), alpha: alpha, isStroke: isStroke) }

    func setInk(_ color: SvgColor?, alpha: CGFloat, isStroke: Bool) {
        let color = color ?? SvgColor(red: 0, green: 0, blue: 0, alpha: 1), alpha = Float(max(0, min(1, alpha)))
        let ink = SIMD4(Float(color.blue) * alpha, Float(color.green) * alpha, Float(color.red) * alpha, alpha)
        if isStroke { strokeInk = ink } else { fillInk = ink }
    }

    func setLine(width: CGFloat, miterLimit: CGFloat, cap: Int32, join: Int32) { line = SvgOutline(width: Double(width), miterLimit: Double(miterLimit), cap: cap, join: join) }

    func beginPath() { subpaths.removeAll(keepingCapacity: true) }

    func move(to point: CGPoint) {
        guard allows(points: 1) else { return }
        subpaths.append(SvgSubpath(point.placed(place)))
    }

    func line(to point: CGPoint) {
        guard !subpaths.isEmpty else { return move(to: point) }
        guard allows(points: 1) else { return }
        subpaths[subpaths.count - 1].add(point.placed(place))
    }

    func closePath() { if !subpaths.isEmpty { subpaths[subpaths.count - 1].isClosed = true } }

    func curve(_ first: CGPoint, _ second: CGPoint, to end: CGPoint) {
        if subpaths.isEmpty { move(to: first) }
        guard let start = subpaths.last?.points.last else { return }
        let bend = SvgBend(start, first.placed(place), second.placed(place), end.placed(place), tolerance: Self.tolerance)
        guard allows(points: bend.parts) else { return }
        subpaths[subpaths.count - 1].add(bend)
    }

    func fillPath(isEvenOdd: Bool) {
        paint(subpaths.map(\.points), isEvenOdd: isEvenOdd, .solid(fillInk))
        subpaths.removeAll(keepingCapacity: true)
    }

    func strokePath() {
        let line = SvgOutline(width: line.width * abs(place.across), miterLimit: line.miterLimit, cap: line.cap, join: line.join)
        guard let pieces = pieces(of: subpaths, line, tolerance: Self.tolerance) else { return }
        paint(pieces, isEvenOdd: false, .solid(strokeInk))
        subpaths.removeAll(keepingCapacity: true)
    }

    func pieces(of paths: [SvgSubpath], _ line: SvgOutline, tolerance: Double) -> [[SvgPoint]]? {
        var pieces: [[SvgPoint]] = []
        for path in paths {
            let count = line.outline(path, tolerance: tolerance, room: (mostWork - work) / Self.workOfAPoint, into: &pieces)
            guard allows(points: count) else { return nil }
        }
        return pieces
    }

    func image() -> SvgImage? { work > mostWork ? nil : SvgImage(width: width, height: height, bytesPerRow: width * 4, pixels: pixels) }

    func paint(_ polygons: [[SvgPoint]], isEvenOdd: Bool, _ shade: SvgShade, inside mask: SvgSheet? = nil) {
        guard shade.isVisible, work <= mostWork else { return }
        var coverage = SvgCoverage(polygons, width: width, height: height, isEvenOdd: isEvenOdd)
        guard allows(coverage.rows) else { return }
        let ink = shade.ink, veil = mask?.values
        let solid = ink.flatMap { ink in ink.w < 1 ? nil : (0 ..< 4).map { UInt8(max(0, min(255, (ink[$0] * 255).rounded()))) } }
        var pixels = self.pixels
        self.pixels = []
        coverage.forEachRow { row, columns, values in
            guard allows(1 + columns.count * (ink == nil ? 4 : 1) / Self.pixelsPerWork) else { return }
            area.add(columns, row)
            for column in columns where values[column] > 0 {
                let place = row * width + column, cover = min(1, values[column]) * (veil.map { Float($0[place]) / 255 } ?? 1)
                if cover >= 1, let solid {
                    for channel in 0 ..< 4 { pixels[place * 4 + channel] = solid[channel] }
                } else if cover > 0 {
                    Self.blend((ink ?? shade.color(column, row)) * cover, &pixels, at: place * 4)
                }
            }
        }
        self.pixels = pixels
    }

    func begin() {
        guard let sheet = sheet(4) else { return }
        exchange(sheet)
        layers.append(sheet)
    }

    func end(opacity: Float, inside mask: SvgSheet?) {
        guard work <= mostWork, let sheet = layers.popLast() else { return }
        exchange(sheet)
        defer { release(sheet) }
        guard allows(1 + sheet.area.count * 2 / Self.pixelsPerWork) else { return }
        let veil = mask?.values
        for row in sheet.area.rows {
            area.add(sheet.area.columns, row)
            let base = row * width
            if let veil {
                for place in base + sheet.area.left ..< base + sheet.area.right where sheet.values[place * 4 + 3] > 0 {
                    let cover = opacity * (Float(veil[place]) / 255)
                    if cover > 0 { Self.blend(sheet.color(place) * cover, &pixels, at: place * 4) }
                }
            } else if opacity > 0 {
                for place in base + sheet.area.left ..< base + sheet.area.right where sheet.values[place * 4 + 3] > 0 {
                    Self.blend(sheet.color(place) * opacity, &pixels, at: place * 4)
                }
            }
        }
    }

    func endAsMask(isAlpha: Bool, inside mask: SvgSheet?) -> SvgSheet? {
        guard work <= mostWork, let sheet = layers.popLast() else { return nil }
        exchange(sheet)
        defer { release(sheet) }
        guard allows(1 + sheet.area.count * 2 / Self.pixelsPerWork), let result = self.sheet(1) else { return nil }
        result.area = sheet.area
        let veil = mask?.values
        for row in sheet.area.rows {
            let base = row * width
            for place in base + sheet.area.left ..< base + sheet.area.right where sheet.values[place * 4 + 3] > 0 {
                let color = sheet.color(place), light = isAlpha ? color.w : color.z * 0.2125 + color.y * 0.7154 + color.x * 0.0721
                result.values[place] = UInt8(max(0, min(255, (light * (veil.map { Float($0[place]) } ?? 255)).rounded())))
            }
        }
        return result
    }

    func release(_ sheet: SvgSheet) {
        for row in sheet.area.rows { for index in (row * width + sheet.area.left) * sheet.depth ..< (row * width + sheet.area.right) * sheet.depth { sheet.values[index] = 0 } }
        sheet.area = SvgArea()
        spare.append(sheet)
    }

    func refuse() { work = mostWork + 1 }

    @discardableResult
    func aside<Result>(_ draw: () -> Result?) -> Result? {
        guard !isAside else { return draw() }
        guard work <= mostWork, aside.work <= aside.mostWork else { return nil }
        let depth = layers.count
        func turn() { (mostWork, work, aside, isAside) = (aside.mostWork, aside.work, (mostWork, work), !isAside) }
        turn()
        let result = draw()
        while layers.count > depth, let sheet = layers.popLast() {
            exchange(sheet)
            release(sheet)
        }
        turn()
        return result
    }

    func isNear(_ corners: [SvgPoint]) -> Bool {
        corners.contains { $0.x >= 0 } && corners.contains { $0.y >= 0 } && corners.contains { $0.x <= Double(width) } && corners.contains { $0.y <= Double(height) }
    }

    private func exchange(_ sheet: SvgSheet) {
        swap(&pixels, &sheet.values)
        swap(&area, &sheet.area)
    }

    private func sheet(_ depth: Int) -> SvgSheet? {
        guard allows(Self.pixelsPerWork) else { return nil }
        if let index = spare.lastIndex(where: { $0.depth == depth }) { return spare.remove(at: index) }
        let count = width * height * depth
        if count > room {
            room += spare.reduce(0) { $0 + $1.values.count }
            spare = []
        }
        guard count <= room, allows(count / 1024) else {
            refuse()
            return nil
        }
        room -= count
        return SvgSheet(count, depth: depth)
    }

    func allows(_ more: Int) -> Bool {
        if work <= mostWork { work += more }
        return work <= mostWork
    }

    func allows(points: Int) -> Bool { allows(points * Self.workOfAPoint) }

    @inline(__always)
    private static func blend(_ ink: SIMD4<Float>, _ pixels: inout [UInt8], at index: Int) {
        let rest = 1 - ink.w, scaled = ink * 255
        pixels[index] = UInt8(max(0, min(255, (scaled.x + Float(pixels[index]) * rest).rounded())))
        pixels[index &+ 1] = UInt8(max(0, min(255, (scaled.y + Float(pixels[index &+ 1]) * rest).rounded())))
        pixels[index &+ 2] = UInt8(max(0, min(255, (scaled.z + Float(pixels[index &+ 2]) * rest).rounded())))
        pixels[index &+ 3] = UInt8(max(0, min(255, (scaled.w + Float(pixels[index &+ 3]) * rest).rounded())))
    }

    func stamp(_ image: SvgImage, in slot: CGRect, angle: CGFloat, isPattern: Bool) {
        let fit = min(slot.size.width / CGFloat(image.width), slot.size.height / CGFloat(image.height)), size = (x: Double(CGFloat(image.width) * fit), y: Double(CGFloat(image.height) * fit))
        guard size.x > 0, size.y > 0, size.x.isFinite, size.y.isFinite else { return }
        let start = slot.origin.placed(place), end = CGPoint(x: slot.maxX, y: slot.maxY).placed(place)
        let left = min(start.x, end.x), right = max(start.x, end.x), top = min(start.y, end.y), bottom = max(start.y, end.y)
        guard left < Double(width), right > 0, top < Double(height), bottom > 0 else { return }
        let sampler = SvgSampler(image, step: 1 / (abs(place.across) * Double(fit))), middle = (x: Double(slot.midX), y: Double(slot.midY)), sine = sin(Double(angle)), cosine = cos(Double(angle))
        let rows = Int(max(0, top)) ..< Int(min(Double(height), bottom).rounded(.up)), columns = Int(max(0, left)) ..< Int(min(Double(width), right).rounded(.up))
        guard allows(1 + rows.count * columns.count * sampler.samples * sampler.samples / Self.pixelsPerWork) else { return }
        for row in rows {
            let high = min(bottom, Double(row + 1)) - max(top, Double(row))
            for column in columns {
                let cover = high * (min(right, Double(column + 1)) - max(left, Double(column)))
                let x = (Double(column) + 0.5 - place.x) / place.across - middle.x, y = (Double(row) + 0.5 - place.y) / place.down - middle.y
                let u = (cosine * x + sine * y) / size.x + 0.5, v = (cosine * y - sine * x) / size.y + 0.5
                var color = sampler.color(u, v) * Float(cover)
                if isPattern { color = SIMD4(0, 0, 0, color.w) }
                if color.w > 0 { Self.blend(color, &pixels, at: (row * width + column) * 4) }
            }
        }
    }
}

struct SvgArea {
    private(set) var left = Int.max, right = 0, top = Int.max, bottom = 0
    var rows: Range<Int> { min(top, bottom) ..< bottom }
    var columns: Range<Int> { min(left, right) ..< right }
    var count: Int { rows.count * columns.count }

    mutating func add(_ columns: Range<Int>, _ row: Int) {
        (left, right) = (min(left, columns.lowerBound), max(right, columns.upperBound))
        (top, bottom) = (min(top, row), max(bottom, row + 1))
    }
}

final class SvgSheet {
    let depth: Int
    fileprivate(set) var values: [UInt8], area = SvgArea()

    init(_ count: Int, depth: Int) { (self.depth, values) = (depth, [UInt8](repeating: 0, count: count)) }

    fileprivate func color(_ place: Int) -> SIMD4<Float> {
        let start = place * 4
        return SIMD4(Float(values[start]), Float(values[start + 1]), Float(values[start + 2]), Float(values[start + 3])) / 255
    }
}

struct SvgPlace {
    let x: Double, y: Double, across: Double, down: Double
}

typealias SvgPoint = SIMD2<Double>

private extension CGPoint {
    func placed(_ place: SvgPlace) -> SvgPoint { SvgPoint(place.x + Double(x) * place.across, place.y + Double(y) * place.down) }
}

struct SvgSubpath {
    private(set) var points: [SvgPoint]
    private(set) var isInsideCurve = [false]
    var isClosed = false

    init(_ start: SvgPoint) { points = [start] }

    mutating func add(_ point: SvgPoint, isInsideCurve: Bool = false) {
        points.append(point)
        self.isInsideCurve.append(isInsideCurve)
    }

    mutating func add(_ bend: SvgBend) {
        if bend.parts > 1 {
            points.reserveCapacity(points.count + bend.parts)
            isInsideCurve.reserveCapacity(isInsideCurve.count + bend.parts)
            let c1 = 3 * bend.first, c2 = 3 * bend.second, count = Double(bend.parts)
            for part in 1 ..< bend.parts {
                let t = Double(part) / count, u = 1 - t
                points.append(bend.start * (u * u * u) + c1 * (u * u * t) + c2 * (u * t * t) + bend.end * (t * t * t))
                isInsideCurve.append(true)
            }
        }
        add(bend.end)
    }
}

struct SvgBend {
    let start: SvgPoint, first: SvgPoint, second: SvgPoint, end: SvgPoint
    let parts: Int

    init(_ start: SvgPoint, _ first: SvgPoint, _ second: SvgPoint, _ end: SvgPoint, tolerance: Double) {
        (self.start, self.first, self.second, self.end) = (start, first, second, end)
        let d1 = start - 2 * first + second, d2 = first - 2 * second + end
        let sq = max(d1.x * d1.x + d1.y * d1.y, d2.x * d2.x + d2.y * d2.y)
        let depth = sq.squareRoot()
        parts = depth.isFinite ? Int(max(1, min(400, (0.75 * depth / tolerance).squareRoot().rounded(.up)))) : 1
    }
}

private func length(_ v: SvgPoint) -> Double { (v.x * v.x + v.y * v.y).squareRoot() }

struct SvgOutline {
    let width: Double, miterLimit: Double
    let cap: Int32, join: Int32

    func outline(_ path: SvgSubpath, tolerance: Double, room: Int, into pieces: inout [[SvgPoint]]) -> Int {
        let half = width / 2
        guard half > 0, half.isFinite, path.points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return 0 }
        var points: [SvgPoint] = [], isSmooth: [Bool] = [], used = 0
        points.reserveCapacity(path.points.count)
        isSmooth.reserveCapacity(path.points.count)
        for index in path.points.indices {
            let point = path.points[index]
            if let last = points.last {
                let d = point - last
                guard d.x * d.x + d.y * d.y > 1e-18 else { continue }
            }
            points.append(point)
            isSmooth.append(path.isInsideCurve[index])
        }
        if path.isClosed, points.count > 1 {
            let d = points[0] - points[points.count - 1]
            if d.x * d.x + d.y * d.y <= 1e-18 { points.removeLast() }
        }
        let steps = Int(max(8, min(256, (Double.pi / acos(max(0, 1 - tolerance / half))).rounded(.up)))), count = path.isClosed ? points.count : points.count - 1
        func add(_ piece: [SvgPoint]) {
            var polygon = piece
            if Self.area(polygon) < 0 { polygon.reverse() }
            pieces.append(polygon)
            used += polygon.count
        }
        func way(_ index: Int) -> SvgPoint {
            let step = points[(index + 1) % points.count] - points[index]
            return step / length(step)
        }
        guard points.count > 1 else {
            if cap == 1 { add(arc(points[0], SvgPoint(half, 0), 2 * Double.pi, steps)) }
            if cap == 2 { add([points[0] + SvgPoint(-half, -half), points[0] + SvgPoint(half, -half), points[0] + SvgPoint(half, half), points[0] + SvgPoint(-half, half)]) }
            return used
        }
        var before = path.isClosed ? way(count - 1) : .zero
        for index in 0 ..< count where used <= room {
            let after = way(index), side = SvgPoint(-after.y, after.x) * half
            var from = points[index], to = points[(index + 1) % points.count]
            if path.isClosed || index > 0 { corner(at: from, before, after, half, steps, isSmooth: isSmooth[index]).map(add) }
            if !path.isClosed, cap == 2 {
                if index == 0 { from -= after * half }
                if index == count - 1 { to += after * half }
            }
            pieces.append([from - side, to - side, to + side, from + side])
            used += 4
            before = after
        }
        if !path.isClosed, cap == 1 {
            add(arc(points[0], SvgPoint(half, 0), 2 * Double.pi, steps))
            add(arc(points[count], SvgPoint(half, 0), 2 * Double.pi, steps))
        }
        return used
    }

    private static func area(_ polygon: [SvgPoint]) -> Double {
        var sum = 0.0
        let count = polygon.count
        for index in 0 ..< count {
            let cur = polygon[index], next = polygon[index + 1 < count ? index + 1 : 0]
            sum += cur.x * next.y - next.x * cur.y
        }
        return sum
    }

    private func arc(_ center: SvgPoint, _ start: SvgPoint, _ turn: Double, _ steps: Int) -> [SvgPoint] {
        let count = max(1, Int((abs(turn) * Double(steps) / (2 * Double.pi)).rounded(.up)))
        return (0 ... count).map { step in
            let angle = turn * Double(step) / Double(count), sine = sin(angle), cosine = cos(angle)
            return center + SvgPoint(start.x * cosine - start.y * sine, start.x * sine + start.y * cosine)
        }
    }

    private func corner(at point: SvgPoint, _ before: SvgPoint, _ after: SvgPoint, _ half: Double, _ steps: Int, isSmooth: Bool) -> [SvgPoint]? {
        let cross = before.x * after.y - before.y * after.x, along = before.x * after.x + before.y * after.y, side = cross > 0 ? -half : half
        if abs(cross) < 1e-12, along > 0 { return nil }
        let first = SvgPoint(-before.y, before.x) * side, second = SvgPoint(-after.y, after.x) * side, middle = first + second
        if isSmooth || join == 1 { return [point] + arc(point, first, (cross > 0 ? 1 : -1) * acos(max(-1, min(1, along))), steps) }
        guard join == 0, along > -1 + 1e-12, (2 / (1 + along)).squareRoot() <= miterLimit else { return [point, point + first, point + second] }
        return [point, point + first, point + middle * (2 * half * half / (middle.x * middle.x + middle.y * middle.y)), point + second]
    }
}

struct SvgCoverage {
    private struct Edge {
        let top: Double, bottom: Double, x: Double, slope: Double
        let winding: Int

        func crossing(_ y: Double) -> Double { x + (y - top) * slope }
    }

    private static let lines = 16

    private let width: Int, height: Int
    private let isEvenOdd: Bool
    private var edges: [Edge] = []
    private(set) var rows = 0

    init(_ polygons: [[SvgPoint]], width: Int, height: Int, isEvenOdd: Bool) {
        (self.width, self.height, self.isEvenOdd) = (width, height, isEvenOdd)
        for polygon in polygons where polygon.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) {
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
    }

    mutating func forEachRow(_ visit: (_ row: Int, _ columns: Range<Int>, _ values: [Float]) -> Void) {
        guard let first = edges.first else { return }
        var active: [Edge] = [], next = 0, crossings: [(x: Double, winding: Int)] = []
        var parts = [Float](repeating: 0, count: width + 2), spans = parts, row = Int(max(0, first.top))
        while row < height, next < edges.count || !active.isEmpty {
            active.removeAll { $0.bottom <= Double(row) }
            while next < edges.count, edges[next].top < Double(row + 1) {
                if edges[next].bottom > Double(row) { active.append(edges[next]) }
                next += 1
            }
            guard !active.isEmpty else {
                row = next < edges.count ? max(row + 1, Int(edges[next].top)) : height
                continue
            }
            let middle = Double(row) + 0.5
            active.sort { $0.crossing(middle) < $1.crossing(middle) }
            var left = width, right = 0
            for line in 0 ..< Self.lines {
                let y = Double(row) + (Double(line) + 0.5) / Double(Self.lines)
                crossings.removeAll(keepingCapacity: true)
                var isSorted = true
                for edge in active where edge.top <= y && y < edge.bottom {
                    let x = edge.crossing(y)
                    if let last = crossings.last, x < last.x { isSorted = false }
                    crossings.append((x: x, winding: edge.winding))
                }
                if !isSorted { crossings.sort { $0.x < $1.x } }
                var winding = 0
                for index in crossings.indices.dropLast() {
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
                    parts[column] = (parts[column] + level) / Float(Self.lines)
                    spans[column] = 0
                }
                visit(row, left ..< right, parts)
                for column in left ... right { parts[column] = 0 }
            }
            row += 1
        }
    }
}

struct SvgSampler {
    private let image: SvgImage
    let samples: Int
    private let step: Double

    init(_ image: SvgImage, step: Double) {
        self.image = image
        self.step = step.isFinite ? step : 1
        samples = Int(max(1, min(16, self.step.rounded(.up))))
    }

    func color(_ u: Double, _ v: Double) -> SIMD4<Float> {
        var sum = SIMD4<Float>.zero
        for row in 0 ..< samples {
            for column in 0 ..< samples {
                let x = u * Double(image.width) + (Double(column) + 0.5 - Double(samples) / 2) * step / Double(samples), y = v * Double(image.height) + (Double(row) + 0.5 - Double(samples) / 2) * step / Double(samples)
                sum += smooth(x - 0.5, y - 0.5)
            }
        }
        return sum / Float(samples * samples)
    }

    private func smooth(_ x: Double, _ y: Double) -> SIMD4<Float> {
        guard x > -1, y > -1, x < Double(image.width), y < Double(image.height) else { return .zero }
        let left = x.rounded(.down), top = y.rounded(.down), fx = Float(x - left), fy = Float(y - top), column = Int(left), row = Int(top)
        let upper = pixel(column, row) * (1 - fx) + pixel(column + 1, row) * fx, lower = pixel(column, row + 1) * (1 - fx) + pixel(column + 1, row + 1) * fx
        return upper * (1 - fy) + lower * fy
    }

    private func pixel(_ x: Int, _ y: Int) -> SIMD4<Float> {
        guard x >= 0, y >= 0, x < image.width, y < image.height else { return .zero }
        let start = y * image.bytesPerRow + x * 4
        return SIMD4(Float(image.pixels[start]), Float(image.pixels[start + 1]), Float(image.pixels[start + 2]), Float(image.pixels[start + 3])) / 255
    }
}
