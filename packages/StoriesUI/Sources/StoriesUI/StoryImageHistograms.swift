import CoreGraphics
import Foundation

enum StoryImageHistograms {
    static func bins(of image: CGImage) -> [[Int]]? {
        let side = 64
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let drawn = context.makeImage(), drawn.bytesPerRow == side * 4, let pixels = drawn.dataProvider?.data as Data?, pixels.count >= side * side * 4 else { return nil }
        let data = [UInt8](pixels.prefix(side * side * 4))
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
