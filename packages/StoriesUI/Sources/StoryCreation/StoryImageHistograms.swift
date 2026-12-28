import PlatformServices
import TelegramRust

package enum StoryImageHistograms {
    package static func bins(of image: PlatformImage) -> [[Int]]? {
        let side = 64
        guard let pixels = image.pixels(width: side, height: side) else { return nil }
        let data = [UInt8](pixels.premultipliedRGBA)
        var bins = [UInt16](repeating: 0, count: 4 * 48)
        guard telegram_story_histograms(0, data, data.count, &bins, 4 * 48 * 2) == TELEGRAM_RUST_DONE else { return nil }
        return (0 ..< 4).map { bins[$0 * 48 ..< ($0 + 1) * 48].map(Int.init) }
    }
}
