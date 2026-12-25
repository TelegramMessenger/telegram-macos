struct TIFFCMYK {
    private let input: [[Float]]
    private let output: [[Float]]
    private let grid: [UInt16]
    private let side: Int
    private let lab = TIFFLab(levels: 65536, encoding: .icc)

    init?(_ bytes: ArraySlice<UInt8>, levels: Int) {
        guard (2 ... 65536).contains(levels) else { return nil }
        let reader = TIFFProfile.Reader(Array(bytes))
        guard reader.text(36) == "acsp", reader.text(16) == "CMYK", reader.text(20) == "Lab ",
              let size = reader.integer(0, 4), size <= bytes.count,
              let count = reader.integer(128, 4), count <= 256, 132 + count * 12 <= size,
              let intent = reader.integer(64, 4), intent <= 3 else { return nil }
        let preferred = ["A2B0", "A2B1", "A2B2", "A2B1"][intent]
        var tag: Int?
        for entry in stride(from: 132, to: 132 + count * 12, by: 12) {
            let name = reader.text(entry)
            if name == preferred {
                tag = entry
                break
            }
            if name == "A2B0" { tag = entry }
        }
        guard let tag, let start = reader.integer(tag + 4, 4), let length = reader.integer(tag + 8, 4),
              start >= 132 + count * 12, start % 4 == 0, length >= 48, start <= size - length,
              let type = reader.text(start), type == "mft1" || type == "mft2",
              reader.integer(start + 8, 2) == 0x0403,
              let side = reader.integer(start + 10, 1), (2 ... 33).contains(side) else { return nil }
        let wide = type == "mft2"
        let header = wide ? 52 : 48
        guard length >= header else { return nil }
        let inputs = wide ? reader.integer(start + 48, 2) ?? 0 : 256
        let outputs = wide ? reader.integer(start + 50, 2) ?? 0 : 256
        let points = side * side * side * side * 3
        guard (2 ... 4096).contains(inputs), (2 ... 4096).contains(outputs),
              header + (4 * inputs + points + 3 * outputs) * (wide ? 2 : 1) <= length else { return nil }

        func sample(_ index: Int) -> UInt16 {
            let offset = start + header + (wide ? 2 * index : index)
            let high = UInt16(reader.bytes[offset])
            return wide ? high << 8 | UInt16(reader.bytes[offset + 1]) : high * 257
        }
        self.side = side
        input = (0 ..< 4).map { channel in
            let curve = (0 ..< inputs).map { Float(sample(channel * inputs + $0)) * Float(side - 1) / 65535 }
            return (0 ..< levels).map { Self.lookup(curve, Float($0) / Float(levels - 1)) }
        }
        grid = (0 ..< points).map { sample(4 * inputs + $0) }
        output = (0 ..< 3).map { channel in
            let base = 4 * inputs + points + channel * outputs
            return (0 ..< outputs).map { Float(sample(base + $0)) * (wide ? 1 : 256.0 / 257) }
        }
    }

    private static func lookup(_ curve: [Float], _ value: Float) -> Float {
        let place = max(0, min(1, value)) * Float(curve.count - 1)
        let index = min(curve.count - 2, Int(place))
        return curve[index] + (curve[index + 1] - curve[index]) * (place - Float(index))
    }

    private func point(_ index: Int) -> SIMD3<Float> {
        SIMD3(Float(grid[index]), Float(grid[index + 1]), Float(grid[index + 2]))
    }

    func color(_ cyan: Int, _ magenta: Int, _ yellow: Int, _ black: Int) -> SIMD3<UInt8> {
        let c = input[0][cyan], m = input[1][magenta], y = input[2][yellow], k = input[3][black]
        let ci = min(side - 2, Int(c)), mi = min(side - 2, Int(m)), yi = min(side - 2, Int(y)), ki = min(side - 2, Int(k))
        let base = (((ci * side + mi) * side + yi) * side + ki) * 3
        var first = (m - Float(mi), side * side * 3), second = (y - Float(yi), side * 3), third = (k - Float(ki), 3)
        if first.0 < second.0 { swap(&first, &second) }
        if second.0 < third.0 { swap(&second, &third) }
        if first.0 < second.0 { swap(&first, &second) }
        func tetrahedron(_ start: Int) -> SIMD3<Float> {
            let p = point(start), q = point(start + first.1)
            let r = point(start + first.1 + second.1), s = point(start + first.1 + second.1 + third.1)
            return p + (q - p) * first.0 + (r - q) * second.0 + (s - r) * third.0
        }
        let lower = tetrahedron(base), upper = tetrahedron(base + side * side * side * 3)
        let value = (lower + (upper - lower) * (c - Float(ci))) / 65535
        func component(_ i: Int) -> Int { Int(Self.lookup(output[i], value[i]) + 0.5) }
        return lab.color(component(0), component(1), component(2))
    }
}
