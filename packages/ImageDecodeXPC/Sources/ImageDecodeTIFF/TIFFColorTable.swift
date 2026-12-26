final class TIFFColorTable {
    static let maxPoints = 3_557_763

    private let channels: Int
    private let maxLevel: Float
    private let input: [[Float]]?
    private let middle: [[Float]]?
    private let matrix: [Float]?
    private let output: [[Float]]
    private let grid: [UInt16]
    private let sides: SIMD4<Int>
    private let strides: SIMD3<Int>
    private let lab: TIFFLab
    private let isXYZ: Bool

    static func selectTag(_ reader: TIFFProfile.Reader, count: Int, intent: Int) -> Int? {
        let preferred = ["A2B0", "A2B1", "A2B2", "A2B1"][intent]
        var tag: Int?
        for entry in stride(from: 132, to: 132 + count * 12, by: 12) {
            let name = reader.text(entry)
            if name == preferred { return entry }
            if name == "A2B0" { tag = entry }
        }
        return tag
    }

    static func hasUnsupportedType(_ reader: TIFFProfile.Reader, tag: Int, size: Int, count: Int) -> Bool {
        guard let start = reader.integer(tag + 4, 4), let length = reader.integer(tag + 8, 4),
              start >= 132 + count * 12, start % 4 == 0, length >= 32, start <= size - length,
              let type = reader.text(start) else { return false }
        return type != "mft1" && type != "mft2" && type != "mAB "
    }

    init?(reader: TIFFProfile.Reader, size: Int, count: Int, pcs: String, intent: Int, inputChannels: Int, levels: Int, tag: Int) {
        guard (2 ... 65536).contains(levels), [1, 3, 4].contains(inputChannels),
              pcs == "Lab " || pcs == "XYZ ",
              let start = reader.integer(tag + 4, 4), let length = reader.integer(tag + 8, 4),
              start >= 132 + count * 12, start % 4 == 0, length >= 32, start <= size - length,
              let type = reader.text(start),
              reader.integer(start + 8, 2) == (inputChannels << 8 | 3) else { return nil }
        let maxSide = inputChannels == 1 ? 255 : inputChannels == 3 ? 65 : 33
        let xyz = pcs == "XYZ "
        channels = inputChannels
        maxLevel = Float(levels - 1)
        isXYZ = xyz
        if type == "mft1" || type == "mft2" {
            let wide = type == "mft2"
            let header = wide ? 52 : 48
            guard length >= header, let side = reader.integer(start + 10, 1), (2 ... maxSide).contains(side) else { return nil }
            let inputs = wide ? reader.integer(start + 48, 2) ?? 0 : 256
            let outputs = wide ? reader.integer(start + 50, 2) ?? 0 : 256
            guard (2 ... 4096).contains(inputs), (2 ... 4096).contains(outputs),
                  let points = Self.pointCount(Array(repeating: side, count: inputChannels)) else { return nil }
            let step = wide ? 2 : 1
            let inputSamples = inputChannels * inputs
            let (withGrid, ov1) = inputSamples.addingReportingOverflow(points)
            let (totalSamples, ov2) = withGrid.addingReportingOverflow(3 * outputs)
            let (payloadBytes, ov3) = totalSamples.multipliedReportingOverflow(by: step)
            guard !ov1, !ov2, !ov3, payloadBytes <= length - header else { return nil }
            let base = start + header
            sides = Self.makeSides(Array(repeating: side, count: inputChannels))
            strides = Self.makeStrides(Array(repeating: side, count: inputChannels))
            lab = TIFFLab(levels: 65536, encoding: .icc)
            input = (0 ..< inputChannels).map { channel in
                let raw = Self.readSamples(reader.bytes, at: base + channel * inputs * step, count: inputs, wide: wide)
                let curve = raw.map { Float($0) * Float(side - 1) / 65535 }
                return (0 ..< levels).map { Self.lookup(curve, Float($0) / Float(levels - 1)) }
            }
            middle = nil
            matrix = nil
            grid = Self.readSamples(reader.bytes, at: base + inputSamples * step, count: points, wide: wide)
            let outputScale: Float = wide || xyz ? 1 : 256.0 / 257
            output = (0 ..< 3).map { channel in
                let raw = Self.readSamples(reader.bytes, at: base + (inputSamples + points + channel * outputs) * step, count: outputs, wide: wide)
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
              bOffset != 0,
              (aOffset != 0) == (clutOffset != 0),
              (mOffset != 0) == (matrixOffset != 0),
              inputChannels == 3 || clutOffset != 0 else { return nil }
        for offset in [bOffset, matrixOffset, mOffset, clutOffset, aOffset] where offset != 0 {
            guard offset >= 32, offset % 4 == 0, offset < length else { return nil }
        }
        let tagEnd = start + length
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
        let aCurves: [[Float]]?
        let parsedGrid: [UInt16]
        let dims: [Int]
        if clutOffset != 0 {
            let clut = start + clutOffset
            guard clut <= tagEnd - 20 else { return nil }
            let gridDims = (0 ..< inputChannels).map { Int(reader.bytes[clut + $0]) }
            guard gridDims.allSatisfy({ (2 ... maxSide).contains($0) }),
                  let precision = reader.integer(clut + 16, 1), precision == 1 || precision == 2,
                  let points = Self.pointCount(gridDims) else { return nil }
            let (gridBytes, overflow) = points.multipliedReportingOverflow(by: precision)
            guard !overflow, gridBytes <= tagEnd - (clut + 20),
                  let curves = readCurves(aOffset, count: inputChannels, levels: levels, scale: { Float(gridDims[$0] - 1) }) else { return nil }
            aCurves = curves
            parsedGrid = Self.readSamples(reader.bytes, at: clut + 20, count: points, wide: precision == 2)
            dims = gridDims
        } else {
            aCurves = nil
            parsedGrid = []
            dims = []
        }
        guard let bCurves = readCurves(bOffset, count: 3, levels: nil, scale: { _ in 65535 }) else { return nil }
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
        sides = dims.isEmpty ? .zero : Self.makeSides(dims)
        strides = dims.isEmpty ? .zero : Self.makeStrides(dims)
        lab = TIFFLab(levels: 65536, encoding: .iccV4)
        input = aCurves
        middle = mCurves
        matrix = parsedMatrix
        grid = parsedGrid
        output = bCurves
    }

    private static func pointCount(_ dims: [Int]) -> Int? {
        var total = 3
        for dim in dims {
            let (next, overflow) = total.multipliedReportingOverflow(by: dim)
            guard !overflow, next <= maxPoints else { return nil }
            total = next
        }
        return total
    }

    private static func makeSides(_ dims: [Int]) -> SIMD4<Int> {
        SIMD4(dims[0], dims.count > 1 ? dims[1] : 0, dims.count > 2 ? dims[2] : 0, dims.count > 3 ? dims[3] : 0)
    }

    private static func makeStrides(_ dims: [Int]) -> SIMD3<Int> {
        switch dims.count {
        case 1: return SIMD3(3, 0, 0)
        case 3: return SIMD3(dims[1] * dims[2] * 3, dims[2] * 3, 3)
        default: return SIMD3(dims[1] * dims[2] * dims[3] * 3, dims[2] * dims[3] * 3, dims[3] * 3)
        }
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

    @inline(__always)
    private func point(_ index: Int) -> SIMD3<Float> {
        SIMD3(Float(grid[index]), Float(grid[index + 1]), Float(grid[index + 2]))
    }

    @inline(__always)
    private func tetrahedron(_ start: Int, _ a: (Float, Int), _ b: (Float, Int), _ c: (Float, Int)) -> SIMD3<Float> {
        var first = a, second = b, third = c
        if first.0 < second.0 { swap(&first, &second) }
        if second.0 < third.0 { swap(&second, &third) }
        if first.0 < second.0 { swap(&first, &second) }
        let p = point(start), q = point(start + first.1)
        let r = point(start + first.1 + second.1), s = point(start + first.1 + second.1 + third.1)
        return p + (q - p) * first.0 + (r - q) * second.0 + (s - r) * third.0
    }

    func color(_ c0: Int, _ c1: Int, _ c2: Int, _ c3: Int = 0) -> SIMD3<UInt8> {
        var value: SIMD3<Float>
        if let input {
            let x = input[0][c0]
            let xi = min(sides.x - 2, Int(x))
            if channels == 1 {
                let p = point(xi * 3), q = point((xi + 1) * 3)
                value = (p + (q - p) * (x - Float(xi))) / 65535
            } else if channels == 3 {
                let y = input[1][c1], z = input[2][c2]
                let yi = min(sides.y - 2, Int(y)), zi = min(sides.z - 2, Int(z))
                let base = xi * strides.x + yi * strides.y + zi * 3
                value = tetrahedron(base, (x - Float(xi), strides.x), (y - Float(yi), strides.y), (z - Float(zi), 3)) / 65535
            } else {
                let y = input[1][c1], z = input[2][c2], w = input[3][c3]
                let yi = min(sides.y - 2, Int(y)), zi = min(sides.z - 2, Int(z)), wi = min(sides.w - 2, Int(w))
                let base = xi * strides.x + yi * strides.y + zi * strides.z + wi * 3
                let f1 = (y - Float(yi), strides.y), f2 = (z - Float(zi), strides.z), f3 = (w - Float(wi), 3)
                let lower = tetrahedron(base, f1, f2, f3), upper = tetrahedron(base + strides.x, f1, f2, f3)
                value = (lower + (upper - lower) * (x - Float(xi))) / 65535
            }
        } else {
            value = SIMD3(Float(c0), Float(c1), Float(c2)) / maxLevel
        }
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
