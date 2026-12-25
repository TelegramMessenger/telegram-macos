struct TIFFPainter {
    enum Colors {
        case table([SIMD3<UInt8>])
        case rgb
        case cmyk(TIFFCMYK?)
        case profile(TIFFProfile)
        case lab(TIFFLab)
    }

    enum Blend {
        case opaque
        case associated
        case unassociated
        case overWhite
    }

    let colors: Colors
    let blend: Blend
    let samples: Int
    let channels: Int
    let scale: [UInt8]

    func paint(_ values: [UInt16], count: Int, into row: inout [UInt8], at start: Int) {
        paint(values, from: 0, count: count, into: &row, at: start)
    }

    func paint(_ bytes: [UInt8], from place: Int, bits: Int, count: Int, into row: inout [UInt8], at start: Int) {
        switch colors {
        case .rgb where blend == .opaque:
            var input = place
            for output in stride(from: start, to: start + count * 4, by: 4) {
                (row[output], row[output + 1], row[output + 2], row[output + 3]) = (bytes[input + 2], bytes[input + 1], bytes[input], 255)
                input += samples
            }
        case let .table(table) where bits < 8:
            let mask = UInt8(1 << bits - 1)
            var place = place, shift = 8 - bits
            for output in stride(from: start, to: start + count * 4, by: 4) {
                Self.put(table[Int(bytes[place] >> UInt8(truncatingIfNeeded: shift) & mask)], into: &row, at: output)
                if shift == 0 { (place, shift) = (place + 1, 8 - bits) } else { shift -= bits }
            }
        case let .table(table) where blend == .opaque:
            var input = place
            for output in stride(from: start, to: start + count * 4, by: 4) {
                Self.put(table[Int(bytes[input])], into: &row, at: output)
                input += samples
            }
        default: paint(bytes, from: place, count: count, into: &row, at: start)
        }
    }

    @inline(__always)
    private static func put(_ pixel: SIMD3<UInt8>, into row: inout [UInt8], at output: Int) {
        (row[output], row[output + 1], row[output + 2], row[output + 3]) = (pixel.z, pixel.y, pixel.x, 255)
    }

    @inline(__always)
    private func paint<Value: FixedWidthInteger & UnsignedInteger>(_ values: [Value], from place: Int, count: Int, into row: inout [UInt8], at start: Int) {
        switch colors {
        case let .table(table):
            fill(values, place, count, &row, start) { table[Int(values[$0])] }
        case .rgb:
            fill(values, place, count, &row, start) { SIMD3(scale[Int(values[$0])], scale[Int(values[$0 + 1])], scale[Int(values[$0 + 2])]) }
        case let .cmyk(profile?):
            profiled(values, place, count, &row, start, color: profile.color)
        case .cmyk(nil):
            fill(values, place, count, &row, start) {
                let light = 255 - Int(scale[Int(values[$0 + 3])])
                return SIMD3(Self.product(255 - Int(scale[Int(values[$0])]), light), Self.product(255 - Int(scale[Int(values[$0 + 1])]), light), Self.product(255 - Int(scale[Int(values[$0 + 2])]), light))
            }
        case let .lab(lab):
            fill(values, place, count, &row, start) { lab.color(Int(values[$0]), Int(values[$0 + 1]), Int(values[$0 + 2])) }
        case let .profile(profile):
            profiled(values, place, count, &row, start) { r, g, b, _ in profile.color(r, g, b) }
        }
    }

    @inline(__always)
    private func profiled<Value: FixedWidthInteger & UnsignedInteger>(_ values: [Value], _ place: Int, _ count: Int, _ row: inout [UInt8], _ start: Int, color: (Int, Int, Int, Int) -> SIMD3<UInt8>) {
        fill(values, place, count, &row, start) { i in
            guard blend == .associated else {
                return color(Int(values[i]), Int(values[i + 1]), Int(values[i + 2]), channels == 4 ? Int(values[i + 3]) : 0)
            }
            let alpha = Int(values[i + channels]), top = scale.count - 1
            guard alpha > 0 else { return .zero }
            func straight(_ channel: Int) -> Int { min(top, (Int(values[i + channel]) * top + alpha / 2) / alpha) }
            let pixel = color(straight(0), straight(1), straight(2), channels == 4 ? straight(3) : 0), light = Int(scale[alpha])
            return SIMD3(Self.product(Int(pixel.x), light), Self.product(Int(pixel.y), light), Self.product(Int(pixel.z), light))
        }
    }

    @inline(__always)
    private func fill<Value: FixedWidthInteger & UnsignedInteger>(_ values: [Value], _ place: Int, _ count: Int, _ row: inout [UInt8], _ start: Int, color: (Int) -> SIMD3<UInt8>) {
        var output = start, input = place
        for _ in 0 ..< count {
            var pixel = color(input), alpha: UInt8 = 255
            if blend != .opaque {
                alpha = scale[Int(values[input + channels])]
                switch blend {
                case .unassociated: pixel = SIMD3(Self.product(Int(pixel.x), Int(alpha)), Self.product(Int(pixel.y), Int(alpha)), Self.product(Int(pixel.z), Int(alpha)))
                case .overWhite: pixel = pixel &- pointwiseMin(pixel, SIMD3(repeating: 255 - alpha))
                default: pixel = SIMD3(min(pixel.x, alpha), min(pixel.y, alpha), min(pixel.z, alpha))
                }
            }
            (row[output], row[output + 1], row[output + 2], row[output + 3]) = (pixel.z, pixel.y, pixel.x, alpha)
            output += 4
            input += samples
        }
    }

    @inline(__always)
    private static func product(_ value: Int, _ scale: Int) -> UInt8 { UInt8(truncatingIfNeeded: (value * scale + 127) / 255) }
}
