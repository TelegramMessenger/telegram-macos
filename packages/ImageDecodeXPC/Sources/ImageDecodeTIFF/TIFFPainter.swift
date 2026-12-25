struct TIFFPainter {
    enum Colors {
        case table([SIMD3<UInt8>])
        case rgb
        case cmyk
        case profile(TIFFProfile)
    }

    enum Blend {
        case opaque
        case associated
        case unassociated
    }

    let colors: Colors
    let blend: Blend
    let samples: Int
    let channels: Int
    let scale: [UInt8]

    func paint(_ values: [UInt16], count: Int, into row: inout [UInt8], at start: Int) {
        switch colors {
        case let .table(table):
            fill(values, count, &row, start) { table[Int(values[$0])] }
        case .rgb:
            fill(values, count, &row, start) { SIMD3(scale[Int(values[$0])], scale[Int(values[$0 + 1])], scale[Int(values[$0 + 2])]) }
        case .cmyk:
            fill(values, count, &row, start) {
                let light = 255 - Int(scale[Int(values[$0 + 3])])
                return SIMD3(Self.product(255 - Int(scale[Int(values[$0])]), light), Self.product(255 - Int(scale[Int(values[$0 + 1])]), light), Self.product(255 - Int(scale[Int(values[$0 + 2])]), light))
            }
        case let .profile(profile):
            if blend == .associated {
                fill(values, count, &row, start) {
                    let alpha = Int(values[$0 + 3])
                    guard alpha > 0 else { return .zero }
                    let top = scale.count - 1
                    let color = profile.color(min(top, (Int(values[$0]) * top + alpha / 2) / alpha), min(top, (Int(values[$0 + 1]) * top + alpha / 2) / alpha), min(top, (Int(values[$0 + 2]) * top + alpha / 2) / alpha)), light = Int(scale[alpha])
                    return SIMD3(Self.product(Int(color.x), light), Self.product(Int(color.y), light), Self.product(Int(color.z), light))
                }
            } else {
                fill(values, count, &row, start) { profile.color(Int(values[$0]), Int(values[$0 + 1]), Int(values[$0 + 2])) }
            }
        }
    }

    @inline(__always)
    private func fill(_ values: [UInt16], _ count: Int, _ row: inout [UInt8], _ start: Int, color: (Int) -> SIMD3<UInt8>) {
        var output = start, input = 0
        for _ in 0 ..< count {
            var pixel = color(input), alpha: UInt8 = 255
            if blend != .opaque {
                alpha = scale[Int(values[input + channels])]
                if blend == .unassociated {
                    pixel = SIMD3(Self.product(Int(pixel.x), Int(alpha)), Self.product(Int(pixel.y), Int(alpha)), Self.product(Int(pixel.z), Int(alpha)))
                } else {
                    pixel = SIMD3(min(pixel.x, alpha), min(pixel.y, alpha), min(pixel.z, alpha))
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
