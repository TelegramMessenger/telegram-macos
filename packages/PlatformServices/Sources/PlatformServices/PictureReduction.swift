import Foundation
import TelegramRust

final class PictureTiles {
    struct Key: Hashable {
        let owner: Int
        let column: Int
        let row: Int
    }

    static let limit = 128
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
    let scale: CGFloat
    let lower: CGFloat
    let upper: CGFloat
    let filters: Bool
    let cells: ClosedRange<Int>
    let handle: PictureHandle
    private let shift: CGFloat
    private let last: CGFloat

    init?(lower: CGFloat, upper: CGFloat, scale: CGFloat, offset: CGFloat, filters: Bool) {
        let input = [Double(lower), Double(upper), Double(scale), Double(offset)]
        guard let handle = PictureHandle(telegram_picture_axis_open(filters ? 1 : 0, input, input.count * 8)),
              let meta = telegram_picture_axis_meta(handle.id, [], 0).bytes, meta.count == 16 else { return nil }
        let low = Int(Int64(bitPattern: pictureU64(meta, at: 0)))
        let high = Int(Int64(bitPattern: pictureU64(meta, at: 8)))
        (self.scale, self.lower, self.upper, self.filters, self.handle) = (scale, lower, upper, filters, handle)
        cells = low ... high
        shift = offset - 0.5 - CGFloat(low)
        last = CGFloat(cells.count - 1)
    }

    func cell(at value: CGFloat) -> (Int, Float) {
        let u = min(last, max(0, value * scale + shift)), cell = Int(u + 1e-6), part = u - CGFloat(cell)
        return (cells.lowerBound + cell, part < 1e-6 ? 0 : Float(part))
    }
}

final class PictureReduction {
    private static let stride = 68
    static let scale: Float = 255
    let x: PictureReductionAxis
    let y: PictureReductionAxis
    private let handle: PictureHandle?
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
        (self.x, self.y, self.tiles, self.reserve, self.source, owner) = (x, y, tiles, reserve, source, tiles.owner())
        self.readRow = x.filters && y.filters ? readRow : nil
        let input: [Int64] = [Int64(bitPattern: x.handle.id), Int64(bitPattern: y.handle.id), Int64(cost)]
        handle = PictureHandle(telegram_picture_reduction_open(linear ? 1 : 0, input, input.count * 8))
    }

    static func reduceRGBA(_ pixels: [UInt8], from source: (width: Int, height: Int), to target: (width: Int, height: Int)) -> [UInt8]? {
        guard let sw = UInt32(exactly: source.width), let tw = UInt32(exactly: target.width),
              source.height > 0, target.height > 0 else { return nil }
        var output = [UInt8](repeating: 0, count: target.width * target.height * 4)
        let widths = UInt64(sw) | UInt64(tw) << 32
        guard telegram_picture_reduce_rgba(widths, pixels, pixels.count, &output, output.count) == TELEGRAM_RUST_DONE else { return nil }
        return output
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

    private func build(_ column: Int, _ row: Int) -> [SIMD4<Float>]? {
        guard let handle else { return nil }
        let needPlaces = readRow == nil
        let ask: [Int64] = [Int64(column), Int64(row), needPlaces ? 1 : 0]
        guard let plan = telegram_picture_reduction_plan(handle.id, ask, ask.count * 8).bytes, plan.count >= 40 else { return nil }
        let work = Int(Int64(bitPattern: pictureU64(plan, at: 0)))
        let first = Int(Int64(bitPattern: pictureU64(plan, at: 8)))
        let end = Int(Int64(bitPattern: pictureU64(plan, at: 16)))
        let bottom = Int(Int64(bitPattern: pictureU64(plan, at: 24)))
        let top = Int(Int64(bitPattern: pictureU64(plan, at: 32)))
        guard reserve(work) else { return nil }
        let lineLen = end - first, rowsCount = top - bottom
        var input = [SIMD4<Float>](repeating: .zero, count: 2 + rowsCount * lineLen)
        input[0] = pictureInts(column, row)
        input[1] = pictureInts(readRow != nil ? 1 : 0, 0)
        if let readRow {
            var line = [SIMD4<Float>](repeating: .zero, count: lineLen)
            for r in 0 ..< rowsCount {
                readRow(first, bottom + r, &line)
                guard !tiles.failed else { return nil }
                let base = 2 + r * lineLen
                for i in 0 ..< lineLen { input[base + i] = line[i] }
            }
        } else {
            guard plan.count == 40 + (lineLen + rowsCount) * 8 else { return nil }
            let centers = (0 ..< lineLen).map { CGFloat(Double(bitPattern: pictureU64(plan, at: 40 + $0 * 8))) }
            let ys = (0 ..< rowsCount).map { CGFloat(Double(bitPattern: pictureU64(plan, at: 40 + (lineLen + $0) * 8))) }
            for r in 0 ..< rowsCount {
                let py = ys[r], base = 2 + r * lineLen
                for i in 0 ..< lineLen { input[base + i] = source(centers[i], py) }
                guard !tiles.failed else { return nil }
            }
        }
        var output = [SIMD4<Float>](repeating: .zero, count: Self.stride * 65)
        guard telegram_picture_reduction_tile(handle.id, input, input.count * 16, &output, output.count * 16) == TELEGRAM_RUST_DONE else { return nil }
        return output
    }
}
