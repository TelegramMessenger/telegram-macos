#if !canImport(Darwin)
import CallVideoCore
import Foundation

enum CallVideoBackdrop {
    static let side = 128
    static let opacity: Float = 0.2
    private static let taps = 4
    private static let offsets = [-5.227545617192816, -3.3147990233346842, -1.4174297935376852, 0.47225076494548685, 2.364576440741639, 4.268941421369995, 6]
    private static let weights = [0.015167713616041436, 0.10117053983645591, 0.2894431725427234, 0.3570581167968804, 0.19014435646109845, 0.0435647539906345, 0.0034513467561660305]
    private static let dimming = 0.65
    private static let brightness = 0.7
    private static let saturation = 1.3
    private static let overlay = 0.2

    static func pixels(of picture: CallVideoBitmap) -> [UInt8] {
        let small = downscaled(picture.bytes, picture.width, picture.height)
        return toned(blurred(blurred(small, across: true), across: false))
    }

    private static func sample(_ pixels: [UInt8], _ width: Int, _ height: Int, _ x: Double, _ y: Double, _ result: inout (Double, Double, Double), weight: Double) {
        let left = (x - 0.5).rounded(.down), top = (y - 0.5).rounded(.down)
        let across = x - 0.5 - left, down = y - 0.5 - top
        func clamped(_ value: Double, _ length: Int) -> Int { min(length - 1, max(0, Int(value))) }
        for (row, rowWeight) in [(clamped(top, height), 1 - down), (clamped(top + 1, height), down)] {
            for (column, columnWeight) in [(clamped(left, width), 1 - across), (clamped(left + 1, width), across)] {
                let at = (row * width + column) * 4
                let share = rowWeight * columnWeight * weight
                result.0 += Double(pixels[at]) * share
                result.1 += Double(pixels[at + 1]) * share
                result.2 += Double(pixels[at + 2]) * share
            }
        }
    }

    private static func byte(_ value: Double) -> UInt8 { UInt8(min(255, max(0, value.rounded()))) }

    private static func each(_ make: (Int, Int) -> (Double, Double, Double)) -> [UInt8] {
        var result = [UInt8](repeating: 255, count: side * side * 4)
        for y in 0 ..< side {
            for x in 0 ..< side {
                let (red, green, blue) = make(x, y)
                let at = (y * side + x) * 4
                (result[at], result[at + 1], result[at + 2]) = (byte(red), byte(green), byte(blue))
            }
        }
        return result
    }

    private static func downscaled(_ pixels: [UInt8], _ width: Int, _ height: Int) -> [UInt8] {
        let weight = 1 / Double(taps * taps)
        return each { x, y in
            var sum = (0.0, 0.0, 0.0)
            for row in 0 ..< taps {
                for column in 0 ..< taps {
                    let across = (Double(x) + (Double(column) + 0.5) / Double(taps)) / Double(side)
                    let down = (Double(y) + (Double(row) + 0.5) / Double(taps)) / Double(side)
                    sample(pixels, width, height, across * Double(width), down * Double(height), &sum, weight: weight)
                }
            }
            return sum
        }
    }

    private static func blurred(_ pixels: [UInt8], across: Bool) -> [UInt8] {
        each { x, y in
            var sum = (0.0, 0.0, 0.0)
            for (offset, weight) in zip(offsets, weights) {
                sample(pixels, side, side, Double(x) + (across ? offset : 0), Double(y) + (across ? 0 : offset), &sum, weight: weight * dimming)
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
            return (channel(color.0), channel(color.1), channel(color.2))
        }
    }
}
#endif
