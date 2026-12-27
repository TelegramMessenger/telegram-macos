import TelegramRust

struct SubjectSticker {
    let width: Int
    let height: Int
    let inset: Int
    var canvasWidth: Int { width + 2 * inset }
    var canvasHeight: Int { height + 2 * inset }

    init(width: Int, height: Int, side: Int = 512, outline: Bool = false) {
        let input: [Int64] = [Int64(width), Int64(height), Int64(side)]
        var output = [Int64](repeating: 0, count: 3)
        _ = telegram_speech_sticker_layout(outline ? 1 : 0, input, 24, &output, 24)
        (self.width, self.height, self.inset) = (Int(output[0]), Int(output[1]), Int(output[2]))
    }

    static func outline(_ pixels: inout [UInt8], width: Int, height: Int, bytesPerRow: Int) {
        guard width > 0, height > 0, bytesPerRow >= 4, width <= bytesPerRow / 4, height <= pixels.count / bytesPerRow else { return }
        var input = [UInt8]()
        input.reserveCapacity(24 + pixels.count)
        for value in [UInt64(width), UInt64(height), UInt64(bytesPerRow)] {
            for shift in stride(from: 0, to: 64, by: 8) { input.append(UInt8(truncatingIfNeeded: value >> shift)) }
        }
        input.append(contentsOf: pixels)
        _ = telegram_speech_sticker_outline(0, input, input.count, &pixels, pixels.count)
    }
}
