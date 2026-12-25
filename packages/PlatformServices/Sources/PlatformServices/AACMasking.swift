import Foundation

struct AACMasking {
    private static let fullScale = 100.0
    private static let ratio: Float = 0.137
    private static let favorOfLoudBands: Float = 0.4

    let widths: [Int]
    let bands: Int
    private let quiet: [Float]
    private let above: [Float]
    private let below: [Float]

    init(rate: Int, widths: [Int], bandwidth: Double) {
        let lines = widths.reduce(0, +), ends = widths.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1) }
        let frequency = { (line: Double) in line * Double(rate) / Double(2 * lines) }
        let barks = zip(ends, ends.dropFirst()).map { Self.bark(frequency(Double($0 + $1) / 2)) }
        let power = Double(2 * lines * lines) * pow(2, 29) * pow(10, -Self.fullScale / 10)
        self.widths = widths
        bands = ends.dropLast().filter { frequency(Double($0)) < bandwidth }.count
        quiet = zip(ends, ends.dropFirst()).map { start, end in
            Float(power * pow(10, (start ..< end).map { Self.quietLevel(frequency(Double($0) + 0.5)) }.reduce(.infinity, min) / 10))
        }
        above = [0] + zip(barks, barks.dropFirst()).map { Float(pow(10, -1.5 * ($1 - $0))) }
        below = zip(barks, barks.dropFirst()).map { Float(pow(10, -3 * ($1 - $0))) } + [0]
    }

    func appendThresholds(for energies: [Float], range: Range<Int>, windows: Int, into output: inout [Float], scratch: inout [Float]) {
        let count = range.count
        scratch.removeAll(keepingCapacity: true)
        if scratch.capacity < count { scratch.reserveCapacity(count) }
        let start = range.lowerBound
        for band in 0 ..< count {
            scratch.append(energies[start + band] * Self.ratio)
        }
        if count > 1 {
            for band in 1 ..< count {
                scratch[band] = max(scratch[band], scratch[band - 1] * above[band])
            }
            var band = count - 2
            while band >= 0 {
                scratch[band] = max(scratch[band], scratch[band + 1] * below[band])
                band -= 1
            }
        }
        let windowScale = Float(windows)
        for band in 0 ..< count {
            let threshold = max(scratch[band], quiet[band] * windowScale)
            output.append(threshold * pow(threshold / Float(widths[band] * windows), -Self.favorOfLoudBands))
        }
    }

    private static func bark(_ frequency: Double) -> Double {
        13 * atan(0.00076 * frequency) + 3.5 * atan(pow(frequency / 7500, 2))
    }

    private static func quietLevel(_ frequency: Double) -> Double {
        let kilohertz = max(0.02, frequency / 1000)
        return 3.64 * pow(kilohertz, -0.8) - 6.5 * exp(-0.6 * pow(kilohertz - 3.3, 2)) + 0.001 * pow(kilohertz, 4)
    }
}
