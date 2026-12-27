import TelegramRust

package func boxBlurPass(_ pixels: [UInt8], width: Int, height: Int, rowBytes: Int, boxSize: Int) -> [UInt8]? {
    let spec: [Int64] = [Int64(width), Int64(height), Int64(rowBytes), Int64(boxSize), 1]
    guard let job = telegram_image_blur_open(1, spec, spec.count * 8).object else { return nil }
    defer { _ = loom_bridge_free(job) }
    var output = [UInt8](repeating: 0, count: pixels.count)
    guard telegram_image_blur_apply(job, pixels, pixels.count, &output, output.count) == TELEGRAM_RUST_DONE else { return nil }
    return output
}

let maxFastBoxSize = 1023

@inline(__always)
func reciprocal32(boxSize: Int) -> (recip: UInt32, shift: Int) {
    let divisor = UInt64(boxSize) &* UInt64(boxSize)
    let shift = boxSize <= 63 ? 32 : (boxSize <= 255 ? 40 : 48)
    let recip = ((UInt64(1) &<< UInt64(shift)) &+ divisor &- 1) / divisor
    return (UInt32(recip), shift)
}
