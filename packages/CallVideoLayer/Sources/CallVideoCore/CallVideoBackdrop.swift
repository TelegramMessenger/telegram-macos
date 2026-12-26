import Foundation

public enum CallVideoBackdrop {
    public static let side = 128
    public static let opacity: Float = 0.2
    private static let taps = 4
    private static let offsets = [-5.227545617192816, -3.3147990233346842, -1.4174297935376852, 0.47225076494548685, 2.364576440741639, 4.268941421369995, 6]
    private static let weights = [0.015167713616041436, 0.10117053983645591, 0.2894431725427234, 0.3570581167968804, 0.19014435646109845, 0.0435647539906345, 0.0034513467561660305]
    private static let dimming = 0.65
    private static let brightness = 0.7
    private static let saturation = 1.3
    private static let overlay = 0.2

    public static func pixels(of picture: CallVideoBitmap) -> [UInt8] {
        let small = downscaled(picture.bytes, picture.width, picture.height)
        return toned(blurred(blurred(small, across: true), across: false))
    }

    public static func pixels(of source: CallVideoSource) -> [UInt8]? {
        let reduced = CallVideoPictureSizes.fitted(source.frame.resolution, covering: CGSize(width: Double(side), height: Double(side)))
        return source.upright(reduced).map(pixels(of:))
    }

    private struct Spot {
        let first, second: Int
        let near, far: Double

        init(_ place: Double, _ length: Int) {
            let start = (place - 0.5).rounded(.down)
            func clamped(_ value: Double) -> Int { min(length - 1, max(0, Int(value))) }
            (first, second, far) = (clamped(start), clamped(start + 1), place - 0.5 - start)
            near = 1 - far
        }
    }

    @inline(__always)
    private static func sample(_ pixels: [UInt8], _ width: Int, _ x: Spot, _ y: Spot, _ result: inout SIMD4<Double>, weight: Double) {
        func add(_ row: Int, _ column: Int, _ share: Double) {
            let at = (row * width + column) * 4
            result += SIMD4(Double(pixels[at]), Double(pixels[at + 1]), Double(pixels[at + 2]), 0) * (share * weight)
        }
        add(y.first, x.first, y.near * x.near)
        add(y.first, x.second, y.near * x.far)
        add(y.second, x.first, y.far * x.near)
        add(y.second, x.second, y.far * x.far)
    }

    @inline(__always)
    private static func byte(_ value: Double) -> UInt8 {
        guard value < 254.5 else { return 255 }
        let whole = Int32(max(0, value))
        return UInt8(truncatingIfNeeded: value - Double(whole) >= 0.5 ? whole + 1 : whole)
    }

    @inline(__always)
    private static func each(_ make: (Int, Int) -> SIMD4<Double>) -> [UInt8] {
        var result = [UInt8](repeating: 255, count: side * side * 4)
        for y in 0 ..< side {
            for x in 0 ..< side {
                let color = make(x, y), at = (y * side + x) * 4
                result[at] = byte(color.x)
                result[at + 1] = byte(color.y)
                result[at + 2] = byte(color.z)
            }
        }
        return result
    }

    private static func downscaled(_ pixels: [UInt8], _ width: Int, _ height: Int) -> [UInt8] {
        func spots(_ length: Int) -> [Spot] {
            (0 ..< side * taps).map { Spot((Double($0 / taps) + (Double($0 % taps) + 0.5) / Double(taps)) / Double(side) * Double(length), length) }
        }
        let columns = spots(width), rows = spots(height), weight = 1 / Double(taps * taps)
        return each { x, y in
            var sum = SIMD4<Double>.zero
            for row in y * taps ..< (y + 1) * taps {
                for column in x * taps ..< (x + 1) * taps { sample(pixels, width, columns[column], rows[row], &sum, weight: weight) }
            }
            return sum
        }
    }

    private static func blurred(_ pixels: [UInt8], across: Bool) -> [UInt8] {
        let still = (0 ..< side).map { Spot(Double($0), side) }, count = offsets.count, weights = weights.map { $0 * dimming }
        let moved = (0 ..< side * count).map { Spot(Double($0 / count) + offsets[$0 % count], side) }
        return each { x, y in
            var sum = SIMD4<Double>.zero
            for tap in 0 ..< count {
                sample(pixels, side, across ? moved[x * count + tap] : still[x], across ? still[y] : moved[y * count + tap], &sum, weight: weights[tap])
            }
            return sum
        }
    }

    private static func toned(_ pixels: [UInt8]) -> [UInt8] {
        each { x, y in
            let at = (y * side + x) * 4
            let color = (Double(pixels[at]) / 255, Double(pixels[at + 1]) / 255, Double(pixels[at + 2]) / 255)
            let high = max(color.0, color.1, color.2), low = min(color.0, color.1, color.2)
            let value = min(1, max(0, high * brightness))
            let chroma = high > 0 ? min(1, (high - low) / high * saturation) : 0
            func channel(_ component: Double) -> Double {
                let distance = high > low ? (high - component) / (high - low) : 0
                return min(1, value * (1 - chroma * distance) + overlay) * 255
            }
            return SIMD4(channel(color.0), channel(color.1), channel(color.2), 255)
        }
    }
}
