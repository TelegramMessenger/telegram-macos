import TelegramRust

package struct BoxBlurPlan {
    package let boxSize: Int
    package let iterations: Int
    package var isIdentity: Bool { boxSize == 1 || iterations == 0 }

    package init?(radius: Double, iterations: Int) {
        let input: [Int64] = [0, Int64(bitPattern: radius.bitPattern), Int64(iterations)]
        var size: UInt64 = 0
        guard telegram_image_blur_plan(0, input, input.count * 8, &size, 8) == TELEGRAM_RUST_DONE else { return nil }
        (self.boxSize, self.iterations) = (Int(size), iterations)
    }

    package func apply(to pixels: consuming [UInt8], width: Int, height: Int, rowBytes: Int) -> [UInt8]? {
        guard width > 0, height > 0, width <= rowBytes / 4, height <= pixels.count / rowBytes else { return nil }
        if isIdentity { return pixels }
        let spec: [Int64] = [Int64(width), Int64(height), Int64(rowBytes), Int64(boxSize), Int64(iterations)]
        guard let job = telegram_image_blur_open(1, spec, spec.count * 8).object else { return nil }
        defer { _ = loom_bridge_free(job) }
        var output = [UInt8](repeating: 0, count: pixels.count)
        guard telegram_image_blur_apply(job, pixels, pixels.count, &output, output.count) == TELEGRAM_RUST_DONE else { return nil }
        return output
    }
}
