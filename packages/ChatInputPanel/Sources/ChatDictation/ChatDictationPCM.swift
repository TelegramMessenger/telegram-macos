import Foundation

package enum ChatDictationPCM {
    package static func samples(of data: Data) -> [Int16] {
        let bytes = [UInt8](data)
        let count = bytes.count / MemoryLayout<Int16>.size
        var samples = [Int16](repeating: 0, count: count)
        for index in 0 ..< count { samples[index] = Int16(bitPattern: UInt16(bytes[2 * index]) | UInt16(bytes[2 * index + 1]) << 8) }
        return samples
    }

    package static func level(of samples: [Float]) -> CGFloat {
        let energy = samples.reduce(0) { $0 + $1 * $1 }
        guard energy > 0 else { return 0 }
        let decibels = 10 * log10(energy / Float(samples.count))
        let floor: Float = -50
        return CGFloat(max(0, min(1, (decibels - floor) / -floor)))
    }
}

package struct ChatDictationPCMDecimator {
    private var sum: Int32 = 0
    package private(set) var remaining: Int = 0

    package init() {}

    package mutating func append<Samples: Sequence>(_ samples: Samples, emit: (Float) -> Void) where Samples.Element == Int16 {
        for sample in samples {
            sum += Int32(sample)
            remaining += 1
            if remaining == 3 {
                emit(Float(sum) / (3 * 32768))
                sum = 0
                remaining = 0
            }
        }
    }
}
