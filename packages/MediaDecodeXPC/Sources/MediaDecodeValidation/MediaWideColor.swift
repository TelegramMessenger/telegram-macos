import Foundation

struct MediaWideColor {
    private static let white = 203.0
    private static let standard = MediaWideColor(light: { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }, gain: { _ in 1 })
    private static let hybridLogGamma = MediaWideColor(light: { $0 <= 0.5 ? $0 * $0 / 3 : (exp(($0 - 0.55991073) / 0.17883277) + 0.28466892) / 12 }, gain: {
        let boost = 500 / white * pow($0, 1.2 * pow(1.111, log2(500 / 1000)) - 1)
        return boost * rollOff($0 * boost, peak: 500)
    })
    private static let perceptualQuantizer = MediaWideColor(peakShare: 1, light: { nits($0) / white }, gain: { rollOff($0, peak: 1000) })

    static func of(transfer: Int64) -> MediaWideColor { transfer == 3 ? perceptualQuantizer : transfer == 4 ? hybridLogGamma : standard }

    private static func nits(_ code: Double) -> Double {
        let power = pow(code, 1 / 78.84375)
        return 10000 * pow(max(0, power - 0.8359375) / (18.8515625 - 18.6875 * power), 1 / 0.1593017578125)
    }

    private static func rollOff(_ light: Double, peak: Double) -> Double { (1 + light * pow(white / peak, 2)) / (1 + light) }

    private static let encoded: [UInt8] = (0 ..< 1 << 17).map(encode)

    private static func encode(_ index: Int) -> UInt8 {
        let bits = UInt32(index) << 15 + 1 << 14, light = Double(Float(bitPattern: bits))
        guard light > 0 else { return 0 }
        let code = light <= 0.0031308 ? light * 12.92 : 1.055 * pow(light, 1 / 2.4) - 0.055
        return UInt8(min(255, code * 255 + 0.5))
    }

    private let reds: [SIMD4<Float>], greens: [SIMD4<Float>], blues: [SIMD4<Float>], peaks: [Float], gains: [Float]

    private init(peakShare: Double = 0, light: (Double) -> Double, gain: (Double) -> Double) {
        let lights = (0 ... 1023).map { light(Double($0) / 1023) }
        func column(_ red: Double, _ green: Double, _ blue: Double, _ luminance: Double) -> [SIMD4<Float>] {
            lights.map { SIMD4(Float(red * $0), Float(green * $0), Float(blue * $0), Float(luminance * (1 - peakShare) * $0)) }
        }
        reds = column(1.660491, -0.12455, -0.018151, 0.2627)
        greens = column(-0.587641, 1.1329, -0.100579, 0.678)
        blues = column(-0.07285, -0.008349, 1.11873, 0.0593)
        peaks = lights.map { Float($0 * peakShare) }
        gains = (0 ..< 1 << 16).map { Float(gain(Double(Float(bitPattern: UInt32(max(111 << 7, $0)) << 16 + 1 << 15)))) }
    }

    func bgra(_ buffer: MediaPlaneBuffer, rows: Range<Int>) -> [UInt8] {
        let (red, blue, weights, gain) = buffer.conversion
        let width = buffer.width, bytes = buffer.bytes, encoded = Self.encoded, green = 1 - weights.0 - weights.1
        func fixed(_ value: Double) -> Int { Int((value * 65536 * 1023 / 255).rounded()) }
        func index(_ value: Int) -> Int { min(1023, max(0, value >> 16)) }
        func byte(_ light: Float) -> UInt8 { encoded[Int(light.bitPattern >> 15)] }
        let skipped = width * rows.lowerBound, scale = fixed(gain.luma), offset = 32768 - fixed(gain.luma * gain.base), toRed = fixed(red * gain.chroma), toBlue = fixed(blue * gain.chroma)
        let redToGreen = fixed(red * weights.0 / green * gain.chroma), blueToGreen = fixed(blue * weights.1 / green * gain.chroma)
        var result = [UInt8](repeating: 255, count: width * rows.count * 4)
        for y in rows {
            let start = y * width
            var chroma = width * buffer.height + y / 2 * ((width + 1) / 2 * 2), shift = (red: 0, green: 0, blue: 0)
            for x in 0 ..< width {
                if x & 1 == 0 {
                    let cb = Int(bytes[chroma]) - 128, cr = Int(bytes[chroma + 1]) - 128
                    shift = (offset + cr * toRed, offset - cb * blueToGreen - cr * redToGreen, offset + cb * toBlue)
                    chroma += 2
                }
                let luma = Int(bytes[start &+ x]) &* scale, red = index(luma &+ shift.red), green = index(luma &+ shift.green), blue = index(luma &+ shift.blue)
                var light = reds[red] + greens[green] + blues[blue]
                let level = light.w + peaks[max(red, green, blue)]
                light *= gains[Int(level.bitPattern >> 16)]
                let target = (start &+ x &- skipped) &* 4
                result[target] = byte(light.z)
                result[target &+ 1] = byte(light.y)
                result[target &+ 2] = byte(light.x)
            }
        }
        return result
    }
}
