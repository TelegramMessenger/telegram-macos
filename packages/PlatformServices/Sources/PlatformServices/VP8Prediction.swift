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

    @inline(__always) private static func blend(_ a: Int32, _ b: Int32, _ c: Int32) -> Int32 { (a &+ 2 &* b &+ c &+ 2) >> 2 }
    @inline(__always) private static func blend(_ a: Int32, _ b: Int32) -> Int32 { (a &+ b &+ 1) >> 1 }

    func predictions(at index: Int) -> [VP8Block] {
        typealias Row = VP8Block.Row
        let start = Self.starts[index]
        let (a, b, c, d) = (pixels[start], pixels[start + 1], pixels[start + 2], pixels[start + 3])
        let (e, f, g, h) = (pixels[start + 4], pixels[start + 5], pixels[start + 6], pixels[start + 7])
        let (x, i, j, k, l) = (pixels[start - 1], pixels[start - 2], pixels[start - 3], pixels[start - 4], pixels[start - 5])
        let above = Row(a, b, c, d), before = Row(i, j, k, l)
        let (xab, abc, bcd, cde) = (Self.blend(x, a, b), Self.blend(a, b, c), Self.blend(b, c, d), Self.blend(c, d, e))
        let vertical = Row(xab, abc, bcd, cde)
        let (xij, ijk, jkl, kll) = (Self.blend(x, i, j), Self.blend(i, j, k), Self.blend(j, k, l), Self.blend(k, l, l))
        let axi = Self.blend(a, x, i)
        let (xa, ab, bc, cd) = (Self.blend(x, a), Self.blend(a, b), Self.blend(b, c), Self.blend(c, d))
        let (def, efg, fgh, ghh) = (Self.blend(d, e, f), Self.blend(e, f, g), Self.blend(f, g, h), Self.blend(g, h, h))
        let de = Self.blend(d, e)
        let (xi, ij, jk, kl) = (Self.blend(x, i), Self.blend(i, j), Self.blend(j, k), Self.blend(k, l))
        return [
            VP8Block(repeating: (a + b + c + d + i + j + k + l + 4) >> 3),
            VP8Edges.gradient(above, before, x),
            VP8Block(vertical, vertical, vertical, vertical),
            VP8Block(Row(repeating: xij), Row(repeating: ijk), Row(repeating: jkl), Row(repeating: kll)),
            VP8Block(Row(axi, xab, abc, bcd), Row(xij, axi, xab, abc), Row(ijk, xij, axi, xab), Row(jkl, ijk, xij, axi)),
            VP8Block(Row(xa, ab, bc, cd), Row(axi, xab, abc, bcd), Row(xij, xa, ab, bc), Row(ijk, axi, xab, abc)),
            VP8Block(Row(abc, bcd, cde, def), Row(bcd, cde, def, efg), Row(cde, def, efg, fgh), Row(def, efg, fgh, ghh)),
            VP8Block(Row(ab, bc, cd, de), Row(abc, bcd, cde, def), Row(bc, cd, de, efg), Row(bcd, cde, def, fgh)),
            VP8Block(Row(xi, axi, xab, abc), Row(ij, xij, xi, axi), Row(jk, ijk, ij, xij), Row(kl, jkl, jk, ijk)),
            VP8Block(Row(ij, ijk, jk, jkl), Row(jk, jkl, kl, kll), Row(kl, kll, l, l), Row(repeating: l)),
        ]
    }
}
