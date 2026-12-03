import Foundation

@main
struct AudioWaveformSecurityTests {
    static func main() {
        var state: UInt64 = 0x5afecafe
        func random() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
        func check(_ condition: Bool, _ message: String) {
            precondition(condition, message)
        }
        func referenceDecode(_ data: Data) -> Data {
            let bits = data.flatMap { byte in (0 ..< 8).map { (byte >> $0) & 1 } }
            var result = Data()
            for sample in 0 ..< bits.count / 5 {
                var value: UInt8 = 0
                for bit in 0 ..< 5 {
                    value |= bits[sample * 5 + bit] << bit
                }
                result.append(value)
                result.append(0)
            }
            return result
        }
        func referenceEncode(_ data: Data, peak: Int32) -> Data {
            var bits = [UInt8]()
            for offset in stride(from: 0, to: data.count - data.count % 2, by: 2) {
                let value = Int16(bitPattern: UInt16(data[data.startIndex + offset]) | UInt16(data[data.startIndex + offset + 1]) << 8)
                let amplitude = peak > 0 ? min(31, abs(Int32(value)) * 31 / peak) : 0
                bits.append(contentsOf: (0 ..< 5).map { UInt8((amplitude >> $0) & 1) })
            }
            var result = Data(repeating: 0, count: (bits.count + 7) / 8)
            for (index, bit) in bits.enumerated() {
                result[index / 8] |= bit << (index % 8)
            }
            return result
        }
        let started = Date()
        for iteration in 0 ..< 10000 {
            let count = iteration < 512 ? iteration : Int(random() % 512)
            let bytes = (0 ..< count + 3).map { _ in UInt8(truncatingIfNeeded: random() >> 32) }
            let input = Data(bytes).dropFirst(3)
            let decoded = AudioWaveform(bitstream: input, bitsPerSample: 5)
            check(decoded.samples == referenceDecode(input), "decode \(iteration)")
            check(decoded.peak == 31, "peak \(iteration)")
            check(decoded.makeBitstream() == referenceEncode(decoded.samples, peak: 31), "roundtrip \(iteration)")
            let peak = [Int32.min, -31, 0, 1, 31, 32768, Int32.max][iteration % 7]
            let waveform = AudioWaveform(samples: input, peak: peak)
            check(waveform.makeBitstream() == referenceEncode(input, peak: peak), "encode \(iteration)")
            let bucketCount = Int(random() % 256)
            let peaks = waveform.peaks(count: bucketCount)
            check(peaks.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 }, "finite peaks")
            check(peaks.count == (input.count >= 2 ? bucketCount : 0), "peak count")
            let lower = Double(Int(random() % 300) - 100) / 100
            let upper = Double(Int(random() % 300) - 100) / 100
            let trimmed = waveform.subwaveform(from: lower, to: upper)
            check(trimmed.samples.count <= input.count && trimmed.samples.count % 2 == 0, "trim bounds")
        }
        let sample = AudioWaveform(samples: Data([0, 128, 255, 127, 1]), peak: 31)
        for bits in [Int.min, -5, 0, 1, 4, 6, 16, 32, Int.max] {
            check(AudioWaveform(bitstream: Data([255]), bitsPerSample: bits).samples.isEmpty, "invalid bit width")
        }
        for count in [Int.min, -1, 0, 65537, Int.max] {
            check(sample.peaks(count: count).isEmpty, "invalid bucket count")
        }
        for nonfinite in [Double.nan, Double.infinity, -Double.infinity] {
            check(sample.subwaveform(from: nonfinite, to: 1).samples.isEmpty, "invalid trim start")
            check(sample.subwaveform(from: 0, to: nonfinite).samples.isEmpty, "invalid trim end")
        }
        let maximum = Data(repeating: 255, count: 1024 * 1024)
        check(AudioWaveform(bitstream: maximum, bitsPerSample: 5).samples.count == maximum.count * 8 / 5 * 2, "maximum size")
        check(AudioWaveform(bitstream: maximum + Data([0]), bitsPerSample: 5).samples.isEmpty, "oversize")
        let golden = AudioWaveform(bitstream: Data([0xe0, 0x83, 0x20, 0x00, 0xf8]), bitsPerSample: 5)
        check(golden.samples == referenceDecode(Data([0xe0, 0x83, 0x20, 0x00, 0xf8])), "golden")
        print("PASS: 10,000 deterministic fuzz cases, slice indexing, 5-bit equivalence, encoding, bounds and malformed parameters in \(String(format: "%.3f", Date().timeIntervalSince(started))) s")
    }
}
