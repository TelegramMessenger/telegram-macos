import Foundation

public struct SvgRasterImage {
    public let width: Int, height: Int, bytesPerRow: Int
    public let pixels: [UInt8]

    public init?(width: Int, height: Int, bytesPerRow: Int, pixels: [UInt8]) {
        guard (1 ... 65536).contains(width), (1 ... 65536).contains(height), (width * 4 ... 1 << 24).contains(bytesPerRow), pixels.count >= bytesPerRow * height else { return nil }
        (self.width, self.height, self.bytesPerRow, self.pixels) = (width, height, bytesPerRow, pixels)
    }
}

public struct SvgRasterColor {
    let red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha) }
}

final class SvgRasterCanvas {
    private static let tolerance = 0.04, workOfAPoint = 16, pixelsPerWork = SvgStore.pixelsPerWork

    private let width: Int, height: Int, room: SvgPoint
    private var pixels: [UInt8], area = SvgArea()
    private var layers: [SvgSheet] = [], spare: [SvgSheet] = [], hold: SvgHold?
    private var place: SvgPlace
    private var fillInk = SIMD4<Float>(0, 0, 0, 1), strokeInk = SIMD4<Float>(0, 0, 0, 1)
    private var line = SvgOutline(width: 1, miterLimit: 10, cap: 0, join: 0)
    private var subpaths: [SvgSubpath] = []
    let store: SvgStore

    init?(size: CGSize, scale: CGFloat, mostWork: Int = 1 << 24, mostBytes: Int = 1 << 28) {
        let width = (size.width * scale).rounded(.up), height = (size.height * scale).rounded(.up)
        guard width.isFinite, height.isFinite, width >= 1, height >= 1, width <= 16384, height <= 16384, width * height <= 16_777_216 else { return nil }
        (self.width, self.height, store) = (Int(width), Int(height), SvgStore(mostWork: mostWork, mostBytes: mostBytes))
        room = SvgPoint(Double(size.width * scale), Double(size.height * scale))
        pixels = [UInt8](repeating: 0, count: self.width * self.height * 4)
        place = SvgPlace(x: 0, y: Double(height), across: Double(scale), down: -Double(scale))
    }

    init?(width: Int, height: Int, store: SvgStore) {
        guard width > 0, height > 0, store.allows(pixels: width * height), let hold = store.hold(width * height * 4) else { return nil }
        (self.width, self.height, self.store, self.hold) = (width, height, store, hold)
        room = SvgPoint(Double(width), Double(height))
        pixels = [UInt8](repeating: 0, count: width * height * 4)
        place = SvgPlace(x: 0, y: 0, across: 1, down: 1)
    }

    var work: Int { store.work }
    var hasRoomAside: Bool { store.hasRoomAside }

    func translate(_ x: CGFloat, _ y: CGFloat) { place = SvgPlace(x: place.x + Double(x) * place.across, y: place.y + Double(y) * place.down, across: place.across, down: place.down) }
    func scale(_ x: CGFloat, _ y: CGFloat) { place = SvgPlace(x: place.x, y: place.y, across: place.across * Double(x), down: place.down * Double(y)) }

    func clear(_ rect: CGRect) {}

    func fill(_ rect: CGRect, _ color: SvgRasterColor) {
        setInk(color, alpha: color.alpha, isStroke: false)
        beginPath()
        move(to: rect.origin)
        line(to: CGPoint(x: rect.maxX, y: rect.minY))
        line(to: CGPoint(x: rect.maxX, y: rect.maxY))
        line(to: CGPoint(x: rect.minX, y: rect.maxY))
        fillPath(isEvenOdd: false)
    }

    func setInk(white: CGFloat, alpha: CGFloat, isStroke: Bool) { setInk(SvgRasterColor(red: white, green: white, blue: white, alpha: alpha), alpha: alpha, isStroke: isStroke) }

    func setInk(_ color: SvgRasterColor?, alpha: CGFloat, isStroke: Bool) {
        let color = color ?? SvgRasterColor(red: 0, green: 0, blue: 0, alpha: 1), alpha = Float(max(0, min(1, alpha)))
        let ink = SIMD4(Float(color.blue) * alpha, Float(color.green) * alpha, Float(color.red) * alpha, alpha)
        if isStroke { strokeInk = ink } else { fillInk = ink }
    }

    func setLine(width: CGFloat, miterLimit: CGFloat, cap: Int32, join: Int32) { line = SvgOutline(width: Double(width), miterLimit: Double(miterLimit), cap: cap, join: join) }

    func beginPath() { subpaths = [] }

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
        subpaths = []
    }

    func strokePath() {
        let line = SvgOutline(width: line.width * abs(place.across), miterLimit: line.miterLimit, cap: line.cap, join: line.join)
        guard let pieces = pieces(of: subpaths, line, tolerance: Self.tolerance) else { return }
        paint(pieces, isEvenOdd: false, .solid(strokeInk))
        subpaths = []
    }

    func pieces(of paths: [SvgSubpath], _ line: SvgOutline, tolerance: Double) -> [[SvgPoint]]? {
        var pieces: [[SvgPoint]] = []
        for path in paths {
            let count = line.outline(path, tolerance: tolerance, room: store.lines / Self.workOfAPoint, into: &pieces)
            guard allows(points: count) else { return nil }
        }
        return pieces
    }

    func film(at box: SvgBox) -> SvgFilm? {
        SvgFilm(SvgBox(area.columns, area.rows).moved(box.columns.lowerBound, box.rows.lowerBound), isLinear: false, store) { levels in
            var place = 0
            for row in area.rows {
                for start in stride(from: (row * width + area.columns.lowerBound) * 4, to: (row * width + area.columns.upperBound) * 4, by: 4) {
                    levels[place] = SIMD4(UInt16(pixels[start]), UInt16(pixels[start + 1]), UInt16(pixels[start + 2]), UInt16(pixels[start + 3])) &* 257
                    place += 1
                }
            }
        }
    }

    func texture() -> SvgTexture? { SvgTexture(width: width, height: height, store: store) { SIMD4(pixels[$0 * 4], pixels[$0 * 4 + 1], pixels[$0 * 4 + 2], pixels[$0 * 4 + 3]) } }

    func isCovered(by corners: [SvgPoint]) -> Bool {
        let own = SvgRect(low: .zero, high: room).corners, slack = 0.01
        let gaps = corners.indices.flatMap { index in
            let from = corners[index], side = corners[(index + 1) % corners.count] - from
            return own.map { (side.x * ($0.y - from.y) - side.y * ($0.x - from.x)) / length(side) }
        }
        return gaps.allSatisfy { $0 > -slack } || gaps.allSatisfy { $0 < slack }
    }

    func isNear(_ corners: [SvgPoint]) -> Bool {
        corners.contains { $0.x >= 0 } && corners.contains { $0.y >= 0 } && corners.contains { $0.x <= Double(width) } && corners.contains { $0.y <= Double(height) }
    }

    var corners: [SvgPoint] { SvgRect(low: .zero, high: SvgPoint(Double(width), Double(height))).corners }

    func image() -> SvgRasterImage? { store.isFull ? nil : SvgRasterImage(width: width, height: height, bytesPerRow: width * 4, pixels: pixels) }

    func paint(_ polygons: [[SvgPoint]], isEvenOdd: Bool, _ shade: SvgShade, inside mask: SvgSheet? = nil) {
        guard shade.isVisible, !store.isFull else { return }
        var coverage = SvgCoverage(polygons, width: width, height: height, isEvenOdd: isEvenOdd)
        guard store.allows(lines: coverage.rows) else { return }
        if case .texture = shade {
            let sides = SvgRect(around: Array(polygons.joined())), box = SvgBox(from: sides.low - 1, to: sides.high + 1).clamped(to: SvgBox(0 ..< width, 0 ..< height))
            guard box.rows.count * 2 + box.count * shade.cost / Self.pixelsPerWork < store.left else { return refuse() }
        }
        let ink = shade.ink, veil = mask?.values, cost = shade.cost
        let solid = ink.flatMap { ink in ink.w < 1 ? nil : (0 ..< 4).map { UInt8(max(0, min(255, (ink[$0] * 255).rounded()))) } }
        var pixels = self.pixels
        self.pixels = []
        coverage.forEachRow { row, columns, values in
            guard allows(1 + columns.count * cost / Self.pixelsPerWork) else { return }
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

    @discardableResult
    func attempt<Result>(_ draw: () -> Result?) -> Result? {
        let depth = layers.count, result = store.attempt(draw)
        if result == nil { closeLayers(above: depth) }
        return result
    }

    @discardableResult
    func aside<Result>(_ draw: () -> Result?) -> Result? {
        let depth = layers.count
        defer { closeLayers(above: depth) }
        return store.aside(draw)
    }

    private func closeLayers(above depth: Int) {
        while layers.count > depth, let sheet = layers.popLast() {
            exchange(sheet)
            release(sheet)
        }
    }

    func end(opacity: Float, inside mask: SvgSheet?, _ mode: SvgBlend = .normal, isExtra: Bool = false) {
        guard !store.isFull, let sheet = layers.popLast() else { return }
        exchange(sheet)
        defer { release(sheet) }
        let hasRoom = isExtra || mode != .normal ? store.attempt { allows(1 + sheet.area.count * 6 / Self.pixelsPerWork) } != nil : true, mode = hasRoom ? mode : .normal
        guard isExtra || allows(1 + sheet.area.count * 2 / Self.pixelsPerWork) else { return }
        for row in sheet.area.rows {
            area.add(sheet.area.columns, row)
            for place in row * width + sheet.area.left ..< row * width + sheet.area.right where sheet.values[place * 4 + 3] > 0 {
                let cover = opacity * (mask.map { Float($0.values[place]) / 255 } ?? 1)
                if cover > 0 { Self.blend(sheet.color(place) * cover, &pixels, at: place * 4, mode) }
            }
        }
    }

    func endAsMask(isAlpha: Bool, inside mask: SvgSheet?) -> SvgSheet? {
        guard !store.isFull, let sheet = layers.popLast() else { return nil }
        exchange(sheet)
        defer { release(sheet) }
        guard allows(1 + sheet.area.count * 2 / Self.pixelsPerWork), let result = self.sheet(1) else { return nil }
        result.area = sheet.area
        for row in sheet.area.rows {
            for place in row * width + sheet.area.left ..< row * width + sheet.area.right where sheet.values[place * 4 + 3] > 0 {
                let color = sheet.color(place), light = isAlpha ? color.w : color.z * 0.2125 + color.y * 0.7154 + color.x * 0.0721
                result.values[place] = UInt8(max(0, min(255, (light * (mask.map { Float($0.values[place]) } ?? 255)).rounded())))
            }
        }
        return result
    }

    func release(_ sheet: SvgSheet) {
        for row in sheet.area.rows { for index in (row * width + sheet.area.left) * sheet.depth ..< (row * width + sheet.area.right) * sheet.depth { sheet.values[index] = 0 } }
        sheet.area = SvgArea()
        spare.append(sheet)
    }

    func refuse() { store.refuse() }

    private func exchange(_ sheet: SvgSheet) {
        swap(&pixels, &sheet.values)
        swap(&area, &sheet.area)
    }

    private func sheet(_ depth: Int) -> SvgSheet? {
        guard allows(Self.pixelsPerWork) else { return nil }
        if let index = spare.lastIndex(where: { $0.depth == depth }) { return spare.remove(at: index) }
        let count = width * height * depth
        if !store.hasRoom(for: count) { spare = [] }
        guard let hold = store.hold(count), allows(count / 1024) else { return nil }
        return SvgSheet(count, depth: depth, hold)
    }

    func allows(_ more: Int) -> Bool { store.allows(more) }

    func allows(lines count: Int) -> Bool { store.allows(lines: count) }

    func allows(points: Int) -> Bool { allows(lines: points * Self.workOfAPoint) }

    private static func blend(_ ink: SIMD4<Float>, _ pixels: inout [UInt8], at index: Int, _ mode: SvgBlend = .normal) {
        if mode != .normal, pixels[index + 3] > 0 {
            let color = mode.mixed(ink, over: SIMD4(Float(pixels[index]), Float(pixels[index + 1]), Float(pixels[index + 2]), Float(pixels[index + 3])) / 255)
            for channel in 0 ..< 4 { pixels[index + channel] = UInt8(max(0, min(255, (color[channel] * 255).rounded()))) }
            return
        }
        let rest = 1 - ink.w
        for channel in 0 ..< 4 { pixels[index + channel] = UInt8(max(0, min(255, (ink[channel] * 255 + Float(pixels[index + channel]) * rest).rounded()))) }
    }

    func stamp(_ image: SvgRasterImage, in slot: CGRect, angle: CGFloat, isPattern: Bool) {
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
    private let hold: SvgHold

    init(_ count: Int, depth: Int, _ hold: SvgHold) { (self.depth, values, self.hold) = (depth, [UInt8](repeating: 0, count: count), hold) }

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
        for part in 1 ..< bend.parts {
            let t = Double(part) / Double(bend.parts), u = 1 - t
            add(bend.start * (u * u * u) + bend.first * (3 * u * u * t) + bend.second * (3 * u * t * t) + bend.end * (t * t * t), isInsideCurve: true)
        }
        add(bend.end)
    }
}

struct SvgBend {
    let start: SvgPoint, first: SvgPoint, second: SvgPoint, end: SvgPoint
    let parts: Int

    init(_ start: SvgPoint, _ first: SvgPoint, _ second: SvgPoint, _ end: SvgPoint, tolerance: Double) {
        (self.start, self.first, self.second, self.end) = (start, first, second, end)
        let depth = max(length(start - 2 * first + second), length(first - 2 * second + end))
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
        for (index, point) in path.points.enumerated() where points.last.map({ length(point - $0) > 1e-9 }) ?? true {
            points.append(point)
            isSmooth.append(path.isInsideCurve[index])
        }
        if path.isClosed, points.count > 1, length(points[0] - points[points.count - 1]) <= 1e-9 { points.removeLast() }
        let steps = Int(max(8, min(256, (Double.pi / acos(max(0, 1 - tolerance / half))).rounded(.up)))), count = path.isClosed ? points.count : points.count - 1
        func add(_ piece: [SvgPoint]) {
            pieces.append(Self.area(piece) < 0 ? piece.reversed() : piece)
            used += piece.count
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
            add([from + side, to + side, to - side, from - side])
            before = after
        }
        if !path.isClosed, cap == 1 { for point in [points[0], points[count]] { add(arc(point, SvgPoint(half, 0), 2 * Double.pi, steps)) } }
        return used
    }

    private static func area(_ polygon: [SvgPoint]) -> Double {
        polygon.indices.reduce(0) { sum, index in
            let next = polygon[(index + 1) % polygon.count]
            return sum + polygon[index].x * next.y - next.x * polygon[index].y
        }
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
    private let image: SvgRasterImage
    let samples: Int
    private let step: Double

    init(_ image: SvgRasterImage, step: Double) {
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
