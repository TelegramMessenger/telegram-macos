struct TIFFCMYK {
    private let input: [[Float]]
    private let middle: [[Float]]?
    private let matrix: [Float]?
    private let output: [[Float]]
    private let grid: [UInt16]
    private let sides: SIMD4<Int>
    private let strides: SIMD3<Int>
    private let lab: TIFFLab
    private let isXYZ: Bool

    init?(_ bytes: ArraySlice<UInt8>, levels: Int) {
        guard (2 ... 65536).contains(levels) else { return nil }
        let reader = TIFFProfile.Reader(Array(bytes))
        guard reader.text(36) == "acsp", reader.text(16) == "CMYK",
              let pcs = reader.text(20), pcs == "Lab " || pcs == "XYZ ",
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
              start >= 132 + count * 12, start % 4 == 0, length >= 32, start <= size - length,
              let type = reader.text(start), reader.integer(start + 8, 2) == 0x0403 else { return nil }
        let xyz = pcs == "XYZ "
        isXYZ = xyz
        if type == "mft1" || type == "mft2" {
            let wide = type == "mft2"
            let header = wide ? 52 : 48
            guard length >= header, let side = reader.integer(start + 10, 1), (2 ... 33).contains(side) else { return nil }
            let inputs = wide ? reader.integer(start + 48, 2) ?? 0 : 256
            let outputs = wide ? reader.integer(start + 50, 2) ?? 0 : 256
            let points = side * side * side * side * 3
            guard (2 ... 4096).contains(inputs), (2 ... 4096).contains(outputs),
                  header + (4 * inputs + points + 3 * outputs) * (wide ? 2 : 1) <= length else { return nil }
            let base = start + header, step = wide ? 2 : 1
            sides = SIMD4(repeating: side)
            strides = SIMD3(side * side * side * 3, side * side * 3, side * 3)
            lab = TIFFLab(levels: 65536, encoding: .icc)
            input = (0 ..< 4).map { channel in
                let raw = Self.readSamples(reader.bytes, at: base + channel * inputs * step, count: inputs, wide: wide)
                let curve = raw.map { Float($0) * Float(side - 1) / 65535 }
                return (0 ..< levels).map { Self.lookup(curve, Float($0) / Float(levels - 1)) }
            }
            middle = nil
            matrix = nil
            grid = Self.readSamples(reader.bytes, at: base + 4 * inputs * step, count: points, wide: wide)
            let outputScale: Float = wide || xyz ? 1 : 256.0 / 257
            output = (0 ..< 3).map { channel in
                let raw = Self.readSamples(reader.bytes, at: base + (4 * inputs + points + channel * outputs) * step, count: outputs, wide: wide)
                return raw.map { Float($0) * outputScale }
            }
            return
        }
        guard type == "mAB ",
              let bOffset = reader.integer(start + 12, 4),
              let matrixOffset = reader.integer(start + 16, 4),
              let mOffset = reader.integer(start + 20, 4),
              let clutOffset = reader.integer(start + 24, 4),
              let aOffset = reader.integer(start + 28, 4),
              bOffset != 0, aOffset != 0, clutOffset != 0,
              (mOffset != 0) == (matrixOffset != 0) else { return nil }
        for offset in [bOffset, matrixOffset, mOffset, clutOffset, aOffset] where offset != 0 {
            guard offset >= 32, offset % 4 == 0, offset < length else { return nil }
        }
        let tagEnd = start + length
        let clut = start + clutOffset
        guard clut <= tagEnd - 20 else { return nil }
        let dims = (0 ..< 4).map { Int(reader.bytes[clut + $0]) }
        guard dims.allSatisfy({ (2 ... 33).contains($0) }),
              let precision = reader.integer(clut + 16, 1), precision == 1 || precision == 2 else { return nil }
        var points = 3
        for dim in dims {
            let (next, overflow) = points.multipliedReportingOverflow(by: dim)
            guard !overflow else { return nil }
            points = next
        }
        let (gridBytes, overflow) = points.multipliedReportingOverflow(by: precision)
        guard !overflow, gridBytes <= tagEnd - (clut + 20) else { return nil }
        func readCurves(_ offset: Int, count: Int, levels: Int?, scale: (Int) -> Float) -> [[Float]]? {
            var cursor = start + offset
            var curves: [[Float]] = []
            curves.reserveCapacity(count)
            for index in 0 ..< count {
                guard let parsed = reader.curveTable(cursor, before: tagEnd, levels: levels) else { return nil }
                let factor = scale(index)
                curves.append(parsed.values.map { min(1, max(0, $0)) * factor })
                cursor = parsed.next
            }
            return curves
        }
        guard let aCurves = readCurves(aOffset, count: 4, levels: levels, scale: { Float(dims[$0] - 1) }),
              let bCurves = readCurves(bOffset, count: 3, levels: nil, scale: { _ in 65535 }) else { return nil }
        let mCurves: [[Float]]?
        let parsedMatrix: [Float]?
        if mOffset != 0 {
            let matrixStart = start + matrixOffset
            guard matrixStart <= tagEnd - 48 else { return nil }
            let coefficients = (0 ..< 12).compactMap { reader.fixed(matrixStart + $0 * 4).map(Float.init) }
            guard coefficients.count == 12,
                  let curves = readCurves(mOffset, count: 3, levels: nil, scale: { _ in 1 }) else { return nil }
            mCurves = curves
            parsedMatrix = coefficients
        } else {
            mCurves = nil
            parsedMatrix = nil
        }
        sides = SIMD4(dims[0], dims[1], dims[2], dims[3])
        strides = SIMD3(dims[1] * dims[2] * dims[3] * 3, dims[2] * dims[3] * 3, dims[3] * 3)
        lab = TIFFLab(levels: 65536, encoding: .iccV4)
        input = aCurves
        middle = mCurves
        matrix = parsedMatrix
        grid = Self.readSamples(reader.bytes, at: clut + 20, count: points, wide: precision == 2)
        output = bCurves
    }

    private static func readSamples(_ bytes: [UInt8], at start: Int, count: Int, wide: Bool) -> [UInt16] {
        (0 ..< count).map { index in
            let offset = start + (wide ? 2 * index : index)
            let high = UInt16(bytes[offset])
            return wide ? high << 8 | UInt16(bytes[offset + 1]) : high * 257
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
        let ci = min(sides.x - 2, Int(c)), mi = min(sides.y - 2, Int(m)), yi = min(sides.z - 2, Int(y)), ki = min(sides.w - 2, Int(k))
        let base = ci * strides.x + mi * strides.y + yi * strides.z + ki * 3
        var first = (m - Float(mi), strides.y), second = (y - Float(yi), strides.z), third = (k - Float(ki), 3)
        if first.0 < second.0 { swap(&first, &second) }
        if second.0 < third.0 { swap(&second, &third) }
        if first.0 < second.0 { swap(&first, &second) }
        func tetrahedron(_ start: Int) -> SIMD3<Float> {
            let p = point(start), q = point(start + first.1)
            let r = point(start + first.1 + second.1), s = point(start + first.1 + second.1 + third.1)
            return p + (q - p) * first.0 + (r - q) * second.0 + (s - r) * third.0
        }
        let lower = tetrahedron(base), upper = tetrahedron(base + strides.x)
        var value = (lower + (upper - lower) * (c - Float(ci))) / 65535
        if let middle {
            value = SIMD3(Self.lookup(middle[0], value.x), Self.lookup(middle[1], value.y), Self.lookup(middle[2], value.z))
        }
        if let matrix {
            value = SIMD3(
                matrix[0] * value.x + matrix[1] * value.y + matrix[2] * value.z + matrix[9],
                matrix[3] * value.x + matrix[4] * value.y + matrix[5] * value.z + matrix[10],
                matrix[6] * value.x + matrix[7] * value.y + matrix[8] * value.z + matrix[11]
            ).clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 1))
        }
        let out = SIMD3(Self.lookup(output[0], value.x), Self.lookup(output[1], value.y), Self.lookup(output[2], value.z))
        if isXYZ {
            return TIFFLab.encode(TIFFProfile.light(out.x / 32768, out.y / 32768, out.z / 32768))
        }
        return lab.color(Int(out.x + 0.5), Int(out.y + 0.5), Int(out.z + 0.5))
    }
}
