import LoomCore
import LoomUI
import TelegramRust

final class MatrixRain {
    private let id: UInt64

    init?(symbols: LoomPixelImage, noise: LoomPixelImage) {
        guard let letters = LoomBitmap.packedRows(symbols), let waves = LoomBitmap.packedRows(noise) else { return nil }
        var input: [UInt8] = []
        for side in [symbols.width, symbols.height, noise.width, noise.height] { input.append(word: UInt32(side)) }
        input += letters + waves
        guard let id = telegram_rain_open(0, input, input.count).object else { return nil }
        self.id = id
    }

    deinit { _ = loom_bridge_free(id) }

    func image(width: Int, height: Int, time: Float) -> LoomPixelImage? {
        guard 1 ... 4096 ~= width, 1 ... 4096 ~= height else { return nil }
        let input = [UInt32(width), UInt32(height), time.bitPattern]
        return LoomPixelImage.drawn(width: width, height: height) { telegram_rain_draw(id, input, input.count * 4, &$0, $1) }
    }
}

extension LoomPixelImage {
    static func drawn(width: Int, height: Int, by draw: (inout [UInt8], Int) -> UInt32) -> LoomPixelImage? {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard draw(&pixels, width * height * 4) == TELEGRAM_RUST_DONE else { return nil }
        return LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: pixels)
    }
}

extension [UInt8] {
    mutating func append(word: UInt32) {
        for shift in stride(from: 0, to: 32, by: 8) { append(UInt8(truncatingIfNeeded: word >> shift)) }
    }
}
