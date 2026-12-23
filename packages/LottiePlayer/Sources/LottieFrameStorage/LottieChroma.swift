package struct LottieChroma {
    package let saturation: Double
    @usableFromInline package let samples: [UInt16]

    package static func byteTable(saturation: Double) -> [UInt8] {
        (0 ..< 256).map { value in
            UInt8(max(0, min(255, (128 + (Double(value) - 128) * saturation).rounded())))
        }
    }

    package init(saturation: Double) {
        let scale = max(0, saturation)
        self.saturation = scale
        samples = (0 ... Int(UInt16.max)).map { sample in
            let centered = (Double(sample) - 32768) * scale
            return UInt16(max(0, min(65535, (32768 + centered).rounded()))) & 0xFFC0
        }
    }

    @inlinable package func wide(_ sample: UInt16) -> UInt16 {
        samples[Int(sample)]
    }
}
