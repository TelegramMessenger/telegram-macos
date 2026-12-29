import TelegramRust
package struct LottieChroma {
    package let saturation: Double
    @usableFromInline package let samples: [UInt16]

    package static func byteTable(saturation: Double) -> [UInt8] {
        (0 ..< 256).map { value in
            UInt8(max(0, min(255, (128 + (Double(value) - 128) * saturation).rounded())))
        }
    }

    package init(saturation: Double) {
        self.saturation = max(0, saturation)
        var counts = [UInt8](repeating: 0, count: 4096)
        if telegram_lottie_chroma_ranges(saturation.bitPattern, [], 0, &counts, counts.count) == TELEGRAM_RUST_DONE {
            samples = (0 ..< 1024).flatMap { (i: Int) -> Repeated<UInt16> in let n = Int(counts[i*4]) | Int(counts[i*4+1]) << 8 | Int(counts[i*4+2]) << 16 | Int(counts[i*4+3]) << 24; return repeatElement(UInt16(i*64), count: n) }
        } else { let scale = max(0, saturation); samples = (0 ... Int(UInt16.max)).map { UInt16(max(0, min(65535, (32768 + (Double($0) - 32768) * scale).rounded()))) & 0xFFC0 } }
    }

    @inlinable package func wide(_ sample: UInt16) -> UInt16 {
        samples[Int(sample)]
    }
}
