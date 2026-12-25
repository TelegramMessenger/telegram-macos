import PlatformServices
import Foundation

package enum StoryImageHistograms {
    package static func bins(of image: PlatformImage) -> [[Int]]? {
        let side = 64
        guard let pixels = image.pixels(width: side, height: side) else { return nil }
        let data = [UInt8](pixels.premultipliedRGBA)
        var bins = Array(repeating: Array(repeating: 0, count: 48), count: 4)
        for index in stride(from: 0, to: data.count, by: 4) {
            let red = Int(data[index])
            let green = Int(data[index + 1])
            let blue = Int(data[index + 2])
            bins[0][(red * 21 + green * 72 + blue * 7) * 48 / 25600] += 1
            bins[1][red * 48 / 256] += 1
            bins[2][green * 48 / 256] += 1
            bins[3][blue * 48 / 256] += 1
        }
        return bins
    }
}
