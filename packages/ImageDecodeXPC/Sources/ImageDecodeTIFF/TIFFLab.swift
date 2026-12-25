struct TIFFLab {
    let levels: Int

    @inline(__always)
    func color(_ lightness: Int, _ a: Int, _ b: Int) -> SIMD3<UInt8> {
        let step = Float(levels / 256), y = (Float(lightness) * 100 / Float(levels - 1) + 16) / 116
        let x = y + (Float(a) / step - 128) / 500, z = y - (Float(b) / step - 128) / 200
        let light = TIFFProfile.light(0.9642 * Self.straight(x), Self.straight(y), 0.8249 * Self.straight(z)) * 16384
        let place = SIMD3<Int32>(light.clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 16384)) + 0.5)
        let encoded = TIFFProfile.encoded
        return SIMD3(encoded[Int(place.x)], encoded[Int(place.y)], encoded[Int(place.z)])
    }

    private static func straight(_ value: Float) -> Float { value > 6 / 29 ? value * value * value : (value - 4 / 29) * 108 / 841 }
}
