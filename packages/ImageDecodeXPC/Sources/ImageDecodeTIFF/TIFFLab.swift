struct TIFFLab {
    enum Encoding {
        case photoshop
        case cie
        case icc
        case iccV4
    }

    private let white: Int
    private let signBit: Int
    private let step: Float

    init(levels: Int, encoding: Encoding = .photoshop) {
        white = encoding == .icc && levels == 65536 ? 65280 : levels - 1
        signBit = encoding == .cie ? levels / 2 : 0
        step = encoding == .iccV4 && levels == 65536 ? 257 : Float(levels / 256)
    }

    @inline(__always)
    func color(_ lightness: Int, _ a: Int, _ b: Int) -> SIMD3<UInt8> {
        let y = (Float(min(lightness, white)) * 100 / Float(white) + 16) / 116
        let x = y + (Float(a ^ signBit) / step - 128) / 500, z = y - (Float(b ^ signBit) / step - 128) / 200
        return Self.encode(TIFFProfile.light(0.9642 * Self.straight(x), Self.straight(y), 0.8249 * Self.straight(z)))
    }

    @inline(__always)
    static func encode(_ light: SIMD3<Float>) -> SIMD3<UInt8> {
        let place = SIMD3<Int32>((light * 16384).clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 16384)) + 0.5)
        let encoded = TIFFProfile.encoded
        return SIMD3(encoded[Int(place.x)], encoded[Int(place.y)], encoded[Int(place.z)])
    }

    private static func straight(_ value: Float) -> Float { value > 6 / 29 ? value * value * value : (value - 4 / 29) * 108 / 841 }
}
