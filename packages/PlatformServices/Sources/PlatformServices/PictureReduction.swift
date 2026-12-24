import Foundation

final class PictureTiles {
    struct Key: Hashable {
        let owner: Int
        let column: Int
        let row: Int
    }

    static let limit = 1024
    private var tiles: [Key: [SIMD4<Float>]] = [:]
    private var order: [Key] = []
    private var next = 0
    private var owners = 0
    var failed = false

    func owner() -> Int {
        owners += 1
        return owners
    }

    func tile(_ key: Key, make: () -> [SIMD4<Float>]?) -> [SIMD4<Float>]? {
        if let tile = tiles[key] { return tile }
        guard !failed, let tile = make() else {
            failed = true
            return nil
        }
        if order.count < Self.limit {
            order.append(key)
        } else {
            tiles[order[next]] = nil
            order[next] = key
            next = (next + 1) % Self.limit
        }
        tiles[key] = tile
        return tile
    }
}

struct PictureReductionAxis {
    static let longest = 65_536.0
    let scale: CGFloat
    let offset: CGFloat
    let lower: CGFloat
    let upper: CGFloat
    let filters: Bool
    let cells: ClosedRange<Int>
    private let count: Int
    private let shift: CGFloat
    private let last: CGFloat

    init?(lower: CGFloat, upper: CGFloat, scale: CGFloat, offset: CGFloat, filters: Bool) {
        let low = floor(lower * scale + offset), high = ceil(upper * scale + offset) - 1
        guard scale > 0, upper > lower, [lower, upper, low, high].allSatisfy({ abs($0) <= 0x1p40 }) else { return nil }
        (self.scale, self.offset, self.lower, self.upper, self.filters) = (scale, offset, lower, upper, filters)
        count = max(1, Int(ceil(upper - lower - 1e-6)))
        cells = Int(low) ... max(Int(low), Int(high))
        shift = offset - 0.5 - CGFloat(cells.lowerBound)
        last = CGFloat(cells.count - 1)
    }

    private var reach: CGFloat { 3 / scale }

    private func position(_ cell: Int) -> CGFloat { (CGFloat(cell) + 0.5 - offset) / scale }

    private func limited(_ index: Int) -> Int { min(count - 1, max(0, index)) }

    func place(_ index: Int) -> CGFloat {
        let margin = min(1e-3, (upper - lower) / 4)
        return min(upper - margin, max(lower + margin, filters ? lower + CGFloat(index) + 0.5 : position(index)))
    }

    func cell(at value: CGFloat) -> (Int, Float) {
        let u = min(last, max(0, value * scale + shift)), cell = Int(u + 1e-6), part = u - CGFloat(cell)
        return (cells.lowerBound + cell, part < 1e-6 ? 0 : Float(part))
    }

    func span(_ cells: ClosedRange<Int>) -> (samples: Double, taps: Double) {
        guard filters else { return (Double(cells.count), Double(cells.count)) }
        let samples = min(Double(position(cells.upperBound) - position(cells.lowerBound) + 2 * reach + 2), Double(count))
        return (samples, Double(2 * reach + 1) * Double(cells.count))
    }

    func weights(_ cell: Int) -> (first: Int, values: [Float]) {
        guard filters else { return (cell, [1]) }
        let center = position(cell) - lower, start = Int(ceil(center - reach - 0.5)), end = Int(floor(center + reach - 0.5))
        let first = limited(start)
        var values = [Double](repeating: 0, count: limited(end) - first + 1)
        for index in start ... end {
            let x = Double((CGFloat(index) + 0.5 - center) * scale) * .pi
            values[limited(index) - first] += abs(x) < 1e-9 ? 1 : 3 * sin(x) * sin(x / 3) / (x * x)
        }
        let sum = values.reduce(0, +)
        return (first, values.map { Float($0 / sum) })
    }
}

final class PictureReduction {
    private typealias Weights = (first: Int, values: [Float])
    private struct Group {
        var starts: SIMD4<Int>
        var taps: [SIMD4<Float>]
    }
    private static let side = 64
    private static let stride = 68
    private static let batch = 32
    static let scale: Float = 255
    private var columnWeights: [Int: [Weights]] = [:]
    private var rowWeights: [Int: [Weights]] = [:]
    let x: PictureReductionAxis
    let y: PictureReductionAxis
    private let linear: Bool
    private let cost: Int
    private let tiles: PictureTiles
    private let owner: Int
    private let reserve: (Int) -> Bool
    private let source: (CGFloat, CGFloat) -> SIMD4<Float>
    private let readRow: ((Int, Int, inout [SIMD4<Float>]) -> Void)?
    private var pixels: [SIMD4<Float>] = []
    private var column = 0
    private var row = 0
    private var lastY = CGFloat.nan
    private var bottom = 0
    private var dy: Float = 0

    init(x: PictureReductionAxis, y: PictureReductionAxis, linear: Bool, cost: Int, tiles: PictureTiles,
         reserve: @escaping (Int) -> Bool, source: @escaping (CGFloat, CGFloat) -> SIMD4<Float>, readRow: ((Int, Int, inout [SIMD4<Float>]) -> Void)?) {
        (self.x, self.y, self.linear, self.cost) = (x, y, linear, cost)
        (self.tiles, self.reserve, self.source, owner) = (tiles, reserve, source, tiles.owner())
        self.readRow = x.filters && y.filters ? readRow : nil
    }

    func sample(_ px: CGFloat, _ py: CGFloat) -> SIMD4<Float> {
        guard px >= x.lower, px < x.upper, py >= y.lower, py < y.upper else { return .zero }
        if py != lastY { (lastY, (bottom, dy)) = (py, y.cell(at: py)) }
        let (left, dx) = x.cell(at: px)
        let column = left >> 6, row = bottom >> 6
        if self.column != column || self.row != row || pixels.isEmpty {
            let key = PictureTiles.Key(owner: owner, column: column, row: row)
            guard let tile = tiles.tile(key, make: { build(column, row) }) else { return .zero }
            (self.column, self.row, pixels) = (column, row, tile)
        }
        let stride = Self.stride, at = (bottom & 63) * stride + (left & 63)
        let a = pixels[at]
        if dx == 0, dy == 0 { return a }
        let low = a + (pixels[at + 1] - a) * dx, high = pixels[at + stride] + (pixels[at + stride + 1] - pixels[at + stride]) * dx
        return low + (high - low) * dy
    }

    private func weights(_ axis: PictureReductionAxis, _ cells: ClosedRange<Int>, _ known: inout [Int: [Weights]]) -> [Weights] {
        if let weights = known[cells.lowerBound] { return weights }
        let weights = cells.map(axis.weights)
        if known.count < 256, weights.allSatisfy({ $0.values.count <= 64 }) { known[cells.lowerBound] = weights }
        return weights
    }

    private func build(_ column: Int, _ row: Int) -> [SIMD4<Float>]? {
        func part(_ axis: PictureReductionAxis, _ start: Int) -> ClosedRange<Int> {
            max(axis.cells.lowerBound, start) ... min(axis.cells.upperBound, start + Self.side)
        }
        let across = part(x, column * Self.side), down = part(y, row * Self.side)
        let wide = x.span(across), high = y.span(down)
        let work = wide.samples * high.samples * Double(cost) + (wide.taps * high.samples + high.taps * Double(across.count)) / 8
        guard max(wide.samples, high.samples, wide.taps / 64, high.taps / 64) <= PictureReductionAxis.longest, work < 1e12, reserve(Int(work)) else { return nil }
        let columns = weights(x, across, &columnWeights), rows = weights(y, down, &rowWeights)
        guard let first = columns.map(\.first).min(), let end = columns.map({ $0.first + $0.values.count }).max(),
              let bottom = rows.map(\.first).min(), let top = rows.map({ $0.first + $0.values.count }).max() else { return nil }
        let stride = Self.stride, left = across.lowerBound - column * Self.side, under = down.lowerBound - row * Self.side
        let groups = Swift.stride(from: 0, to: columns.count, by: 4).map { Self.group(columns[$0 ..< min($0 + 4, columns.count)], first: first, width: end - first) }
        let centers = (first ..< end).map(x.place)
        let width = groups.count * 4, most = SIMD4<Float>(repeating: 65_504), least = -most
        var line = [SIMD4<Float>](repeating: .zero, count: end - first), reduced = [SIMD4<Float>](repeating: .zero, count: width * Self.batch)
        var output = [SIMD4<Float>](repeating: .zero, count: stride * (Self.side + 1))
        for index in bottom ..< top {
            if let readRow {
                readRow(first, index, &line)
            } else {
                let height = y.place(index)
                for i in line.indices { line[i] = source(centers[i], height) }
                if linear { for i in line.indices { line[i] = line[i].clamped(lowerBound: least, upperBound: most) } }
                for i in line.indices { line[i] *= Self.scale }
            }
            guard !tiles.failed else { return nil }
            let slot = (index - bottom) % Self.batch, start = index - slot
            Self.reduce(line, groups, into: &reduced, at: slot * width)
            guard slot == Self.batch - 1 || index == top - 1 else { continue }
            for (j, row) in rows.enumerated() {
                let from = max(row.first, start), to = min(row.first + row.values.count, index + 1)
                guard from < to else { continue }
                Self.combine(reduced, from: (from - start) * width, width: width, weights: row.values[from - row.first ..< to - row.first], to: &output, at: (under + j) * stride + left)
            }
        }
        for i in output.indices { output[i] = bounded(output[i] / Self.scale) }
        return output
    }

    private static func group(_ columns: ArraySlice<Weights>, first: Int, width: Int) -> Group {
        let count = columns.map(\.values.count).max() ?? 0
        var group = Group(starts: .zero, taps: [SIMD4<Float>](repeating: .zero, count: count))
        for (lane, column) in columns.enumerated() {
            let start = min(column.first - first, width - count), shift = column.first - first - start
            group.starts[lane] = start
            for (i, value) in column.values.enumerated() { group.taps[shift + i][lane] = value }
        }
        return group
    }

    private static func reduce(_ line: [SIMD4<Float>], _ groups: [Group], into reduced: inout [SIMD4<Float>], at: Int) {
        var at = at
        for group in groups {
            let sa = group.starts.x, sb = group.starts.y, sc = group.starts.z, sd = group.starts.w
            var a = SIMD4<Float>.zero, b = a, c = a, d = a
            for (k, weights) in group.taps.enumerated() {
                a += line[sa &+ k] * weights.x
                b += line[sb &+ k] * weights.y
                c += line[sc &+ k] * weights.z
                d += line[sd &+ k] * weights.w
            }
            (reduced[at], reduced[at + 1], reduced[at + 2], reduced[at + 3]) = (a, b, c, d)
            at += 4
        }
    }

    private static func combine(_ rows: [SIMD4<Float>], from: Int, width: Int, weights: ArraySlice<Float>, to output: inout [SIMD4<Float>], at: Int) {
        for i in Swift.stride(from: 0, to: width, by: 4) {
            var (a, b, c, d) = (output[at + i], output[at + i + 1], output[at + i + 2], output[at + i + 3]), k = from + i
            for weight in weights {
                a += rows[k] * weight
                b += rows[k &+ 1] * weight
                c += rows[k &+ 2] * weight
                d += rows[k &+ 3] * weight
                k &+= width
            }
            (output[at + i], output[at + i + 1], output[at + i + 2], output[at + i + 3]) = (a, b, c, d)
        }
    }

    private func bounded(_ pixel: SIMD4<Float>) -> SIMD4<Float> {
        guard pixel.w > 0 else { return .zero }
        let color = pixel.w > 1 ? pixel / pixel.w : pixel
        if linear { return color }
        let most = SIMD4(repeating: color.w), low = color.replacing(with: 0, where: color .< 0)
        return low.replacing(with: most, where: low .> most)
    }
}
