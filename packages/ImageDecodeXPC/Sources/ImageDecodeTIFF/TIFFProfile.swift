import Foundation

public struct TIFFProfile {
    public let channels: Int
    private let reds: [SIMD3<Float>]
    private let greens: [SIMD3<Float>]
    private let blues: [SIMD3<Float>]
    private let table: TIFFColorTable?
    private let hasTable: Bool
    private let encoded = Self.encoded
    static let encoded = (0 ... 16384).map { index -> UInt8 in
        let value = Double(index) / 16384
        return UInt8((255 * (value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055)).rounded())
    }

    public static let displayP3 = TIFFProfile(curve: (0 ... 255).map { level -> Float in
        let value = Float(level) / 255
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }, colors: [SIMD3(0.515121, 0.241196, -0.001053), SIMD3(0.291977, 0.692245, 0.041885), SIMD3(0.157104, 0.066574, 0.784073)])

    private init(curve: [Float], colors: [SIMD3<Float>]) {
        let lights = colors.map { color in Self.lights(curve, color) }
        (channels, reds, greens, blues, table, hasTable) = (3, lights[0], lights[1], lights[2], nil, false)
    }

    private static func lights(_ curve: [Float], _ color: SIMD3<Float>) -> [SIMD3<Float>] {
        let light = Self.light(color.x, color.y, color.z)
        return curve.map { light * $0 }
    }

    public init?(_ bytes: ArraySlice<UInt8>, levels: Int, keepsStandard: Bool = false) {
        guard (2 ... 65536).contains(levels) else { return nil }
        let reader = Reader(Array(bytes))
        guard reader.text(36) == "acsp",
              let space = reader.text(16), space == "GRAY" || space == "RGB ",
              let pcs = reader.text(20), pcs == "XYZ " || pcs == "Lab ",
              let size = reader.integer(0, 4), size >= 132, size <= bytes.count,
              let count = reader.integer(128, 4), count <= 256, 132 + count * 12 <= size,
              let intent = reader.integer(64, 4), intent <= 3 else { return nil }
        let inputChannels = space == "GRAY" ? 1 : 3
        if let tag = TIFFColorTable.selectTag(reader, count: count, intent: intent) {
            if let parsed = TIFFColorTable(reader: reader, size: size, count: count, pcs: pcs, intent: intent, inputChannels: inputChannels, levels: levels, tag: tag) {
                (channels, reds, greens, blues, table, hasTable) = (inputChannels, [], [], [], parsed, true)
                if inputChannels == 3, !keepsStandard, isStandard(levels: levels) { return nil }
                return
            }
            guard TIFFColorTable.hasUnsupportedType(reader, tag: tag, size: size, count: count) else { return nil }
        }
        guard pcs == "XYZ " else { return nil }
        let minOffset = 132 + count * 12
        var tags: [String: (start: Int, length: Int)] = [:]
        for entry in 0 ..< count {
            let entryOffset = 132 + entry * 12
            guard let name = reader.text(entryOffset),
                  let start = reader.integer(entryOffset + 4, 4),
                  let length = reader.integer(entryOffset + 8, 4) else { return nil }
            tags[name] = (start, length)
        }
        func readCurve(_ name: String) -> [Float]? {
            guard let tag = tags[name], tag.start >= minOffset, tag.length >= 12, tag.start <= size - tag.length else { return nil }
            return reader.curveTable(tag.start, before: tag.start + tag.length, levels: levels)?.values
        }
        func readColor(_ name: String) -> SIMD3<Float>? {
            guard let tag = tags[name], tag.start >= minOffset, tag.length >= 20, tag.start <= size - tag.length else { return nil }
            return reader.color(tag.start)
        }
        switch space {
        case "GRAY":
            guard let curve = readCurve("kTRC") else { return nil }
            (channels, reds, greens, blues, table, hasTable) = (1, curve.map { SIMD3(repeating: $0) }, [], [], nil, false)
        case "RGB ":
            let curves = ["rTRC", "gTRC", "bTRC"].compactMap(readCurve)
            let colors = ["rXYZ", "gXYZ", "bXYZ"].compactMap(readColor)
            guard curves.count == 3, colors.count == 3 else { return nil }
            let lights = zip(curves, colors).map { Self.lights($0, $1) }
            (channels, reds, greens, blues, table, hasTable) = (3, lights[0], lights[1], lights[2], nil, false)
            if !keepsStandard, isStandard(levels: levels) { return nil }
        default: return nil
        }
    }

    private func isStandard(levels: Int) -> Bool {
        let highest = levels - 1, steps: [Int] = (0 ... 5).map { $0 * highest / 5 }
        return steps.allSatisfy { red in
            steps.allSatisfy { green in
                steps.allSatisfy { blue in
                    let color = self.color(red, green, blue), wanted: [Int] = [red, green, blue].map { $0 * 255 / highest }
                    return zip([Int(color.x), Int(color.y), Int(color.z)], wanted).allSatisfy { abs($0 - $1) <= 1 }
                }
            }
        }
    }

    @inline(__always)
    public func color(_ red: Int, _ green: Int, _ blue: Int) -> SIMD3<UInt8> {
        if hasTable { return tableColor(red, green, blue) }
        let mixed = (reds[red] + greens[green] + blues[blue]) * 16384
        return SIMD3(level(mixed.x), level(mixed.y), level(mixed.z))
    }

    @inline(__always)
    public func grayColor(_ level: Int) -> SIMD3<UInt8> {
        if hasTable { return tableColor(level, 0, 0) }
        return SIMD3(repeating: self.level(reds[level].x * 16384))
    }

    @inline(never)
    private func tableColor(_ first: Int, _ second: Int, _ third: Int) -> SIMD3<UInt8> { table?.color(first, second, third) ?? .zero }

    @inline(__always)
    private func level(_ light: Float) -> UInt8 { encoded[Int(min(16384, max(0, light)) + 0.5)] }

    static func light(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> {
        SIMD3(3.1338561 * x - 1.6168667 * y - 0.4906146 * z,
              -0.9787684 * x + 1.9161415 * y + 0.0334540 * z,
              0.0719453 * x - 0.2289914 * y + 1.4052427 * z)
    }

    struct Reader {
        let bytes: [UInt8]

        init(_ bytes: [UInt8]) { self.bytes = bytes }

        func integer(_ offset: Int, _ size: Int) -> Int? {
            guard offset >= 0, offset <= bytes.count - size else { return nil }
            return bytes[offset ..< offset + size].reduce(0) { $0 << 8 | Int($1) }
        }

        func text(_ offset: Int) -> String? {
            guard offset >= 0, offset <= bytes.count - 4 else { return nil }
            return String(decoding: bytes[offset ..< offset + 4], as: UTF8.self)
        }

        func fixed(_ offset: Int) -> Double? {
            integer(offset, 4).map { Double(Int32(truncatingIfNeeded: $0)) / 65536 }
        }

        func color(_ offset: Int) -> SIMD3<Float>? {
            guard text(offset) == "XYZ ", let x = fixed(offset + 8), let y = fixed(offset + 12), let z = fixed(offset + 16) else { return nil }
            return SIMD3(Float(x), Float(y), Float(z))
        }

        func curveTable(_ offset: Int, before end: Int, levels: Int?) -> (values: [Float], next: Int)? {
            guard offset >= 0, end <= bytes.count, offset <= end - 12, (levels ?? 2) >= 2, let kind = text(offset) else { return nil }
            let values: [Float]
            let size: Int
            if kind == "para" {
                guard let form = integer(offset + 8, 2), form < 5 else { return nil }
                let count = [1, 3, 4, 5, 7][form]
                size = 12 + count * 4
                guard size <= end - offset else { return nil }
                let params = (0 ..< count).compactMap { fixed(offset + 12 + $0 * 4) }
                guard params.count == count else { return nil }
                let gamma = params[0], a = form > 0 ? params[1] : 1, b = form > 0 ? params[2] : 0
                guard form == 0 || form > 2 || a != 0 else { return nil }
                let limit = form > 2 ? params[4] : form > 0 ? -b / a : 0, slope = form > 2 ? params[3] : 0
                let raised = form == 2 ? params[3] : form == 4 ? params[5] : 0, flat = form == 2 ? params[3] : form == 4 ? params[6] : 0
                let total = levels ?? 4096
                let inputs = (0 ..< total).lazy.map { Double($0) / Double(total - 1) }
                values = inputs.map { Float($0 >= limit ? pow(max(0, a * $0 + b), gamma) + raised : slope * $0 + flat) }.map { $0.isFinite ? $0 : 0 }
            } else {
                guard kind == "curv", let count = integer(offset + 8, 4), count <= 65536 else { return nil }
                size = 12 + count * 2
                guard size <= end - offset else { return nil }
                if count == 0 {
                    let total = levels ?? 2
                    values = (0 ..< total).map { Float(Double($0) / Double(total - 1)) }
                } else if count == 1 {
                    guard let gamma = integer(offset + 12, 2) else { return nil }
                    let total = levels ?? 4096
                    values = (0 ..< total).map { Float(pow(Double($0) / Double(total - 1), Double(gamma) / 256)) }
                } else {
                    let points = (0 ..< count).map { Double(integer(offset + 12 + $0 * 2, 2) ?? 0) / 65535 }
                    if let levels {
                        let inputs = (0 ..< levels).lazy.map { Double($0) / Double(levels - 1) }
                        values = inputs.map { input in
                            let place = input * Double(count - 1), index = min(count - 2, Int(place))
                            return Float(points[index] + (points[index + 1] - points[index]) * (place - Double(index)))
                        }
                    } else {
                        values = points.map(Float.init)
                    }
                }
            }
            return (values, offset + ((size + 3) & ~3))
        }
    }
}
