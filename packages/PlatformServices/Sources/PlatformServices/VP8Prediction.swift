struct VP8Edges {
    typealias Row = VP8Block.Row

    var top: [Row]
    var left: [Row]
    var corner: Int32
    let hasTop: Bool
    let hasLeft: Bool

    var average: Int32 {
        func sum(_ rows: [Row]) -> Int32 { rows.reduce(0) { $0 + $1.x + $1.y + $1.z + $1.w } }
        let count = Int32(top.count * 4)
        switch (hasTop, hasLeft) {
        case (true, true): return (sum(top) + sum(left) + count) / (2 * count)
        case (true, false): return (2 * sum(top) + count) / (2 * count)
        case (false, true): return (2 * sum(left) + count) / (2 * count)
        case (false, false): return 128
        }
    }

    @inline(__always) func prediction(_ mode: Int, average: Int32, column: Int, row: Int) -> VP8Block {
        let above = top[column], before = left[row]
        switch mode {
        case 0: return VP8Block(repeating: average)
        case 1 where hasTop && hasLeft: return Self.gradient(above, before, corner)
        case 1 where hasTop: return VP8Block(above, above, above, above)
        case 1 where !hasLeft: return VP8Block(repeating: 129)
        case 2: return VP8Block(above, above, above, above)
        default: return VP8Block(Row(repeating: before.x), Row(repeating: before.y), Row(repeating: before.z), Row(repeating: before.w))
        }
    }

    @inline(__always) static func gradient(_ above: Row, _ before: Row, _ corner: Int32) -> VP8Block {
        let slope = above &- corner
        return VP8Block(VP8Block.clamped(slope &+ before.x), VP8Block.clamped(slope &+ before.y),
                        VP8Block.clamped(slope &+ before.z), VP8Block.clamped(slope &+ before.w))
    }
}

struct VP8SmallEdges {
    private static let starts = [17, 21, 25, 29, 13, 17, 21, 25, 9, 13, 17, 21, 5, 9, 13, 17]

    private var pixels: [Int32]

    init(_ edges: VP8Edges, beyond: VP8Block.Row) {
        pixels = [Int32](repeating: 0, count: 37)
        for index in 0 ..< 16 {
            pixels[15 - index] = edges.left[index / 4][index % 4]
            pixels[17 + index] = edges.top[index / 4][index % 4]
        }
        pixels[16] = edges.corner
        for index in 0 ..< 4 { pixels[33 + index] = beyond[index] }
    }

    mutating func advance(past block: VP8Block, at index: Int) {
        let start = Self.starts[index]
        for column in 0 ..< 4 { pixels[start - 4 + column] = block.fourth[column] }
        if index & 3 == 3 {
            for column in 0 ..< 4 { pixels[start + column] = pixels[start + column + 4] }
        } else {
            (pixels[start], pixels[start + 1], pixels[start + 2]) = (block.third.w, block.second.w, block.first.w)
        }
    }

    @inline(__always) func predictions(at index: Int) -> VP8SmallPredictions { VP8SmallPredictions(pixels, Self.starts[index]) }
}

struct VP8SmallPredictions {
    private typealias Row = VP8Block.Row

    private let above: Row
    private let beyond: Row
    private let before: Row
    private let corner: Int32

    @inline(__always) init(_ pixels: [Int32], _ start: Int) {
        above = Row(pixels[start], pixels[start + 1], pixels[start + 2], pixels[start + 3])
        beyond = Row(pixels[start + 4], pixels[start + 5], pixels[start + 6], pixels[start + 7])
        before = Row(pixels[start - 2], pixels[start - 3], pixels[start - 4], pixels[start - 5])
        corner = pixels[start - 1]
    }

    @inline(__always) private static func blend(_ a: Row, _ b: Row, _ c: Row) -> Row { (a &+ b &+ b &+ c &+ 2) &>> 2 }
    @inline(__always) private static func blend(_ a: Row, _ b: Row) -> Row { (a &+ b &+ 1) &>> 1 }

    @inline(__always) subscript(mode: Int) -> VP8Block {
        let (a, b, d, e, h) = (above.x, above.y, above.w, beyond.x, beyond.w), (x, i, j, l) = (corner, before.x, before.y, before.w)
        let next = Row(b, above.z, d, e), previous = Row(x, a, b, above.z)
        let lower = Row(j, before.z, l, l), upper = Row(x, i, j, before.z)
        switch mode {
        case 0: return VP8Block(repeating: ((above &+ before).wrappedSum() &+ 4) >> 3)
        case 1: return VP8Edges.gradient(above, before, x)
        case 2:
            let row = Self.blend(previous, above, next)
            return VP8Block(row, row, row, row)
        case 3:
            let row = Self.blend(upper, before, lower)
            return VP8Block(Row(repeating: row.x), Row(repeating: row.y), Row(repeating: row.z), Row(repeating: row.w))
        case 4, 5, 8:
            let top = Self.blend(previous, above, next), side = Self.blend(upper, before, lower), edge = (a &+ x &+ x &+ i &+ 2) >> 2
            if mode == 4 {
                return VP8Block(Row(edge, top.x, top.y, top.z), Row(side.x, edge, top.x, top.y), Row(side.y, side.x, edge, top.x), Row(side.z, side.y, side.x, edge))
            }
            if mode == 5 {
                let half = Self.blend(previous, above)
                return VP8Block(half, Row(edge, top.x, top.y, top.z), Row(side.x, half.x, half.y, half.z), Row(side.y, edge, top.x, top.y))
            }
            let half = Self.blend(upper, before)
            return VP8Block(Row(half.x, edge, top.x, top.y), Row(half.y, side.x, half.x, edge), Row(half.z, side.y, half.y, side.x), Row(half.w, side.z, half.z, side.y))
        case 6, 7:
            let near = Self.blend(above, next, Row(above.z, d, e, beyond.y))
            let far = Self.blend(Row(d, e, beyond.y, beyond.z), beyond, Row(beyond.y, beyond.z, h, h))
            if mode == 6 {
                return VP8Block(Row(near.x, near.y, near.z, far.x), Row(near.y, near.z, far.x, far.y), Row(near.z, far.x, far.y, far.z), far)
            }
            let half = Self.blend(above, next)
            return VP8Block(half, Row(near.x, near.y, near.z, far.x), Row(half.y, half.z, half.w, far.y), Row(near.y, near.z, far.x, far.z))
        default:
            let side = Self.blend(before, lower, Row(before.z, l, l, l)), half = Self.blend(before, lower)
            return VP8Block(Row(half.x, side.x, half.y, side.y), Row(half.y, side.y, half.z, side.z), Row(half.z, side.z, l, l), Row(repeating: l))
        }
    }
}
