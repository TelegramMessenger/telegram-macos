import Foundation

public struct UniqueGiftGlyphMask: Equatable {
    public let width: Int
    public let height: Int
    public let alpha: [UInt8]

    public init?(width: Int, height: Int, alpha: [UInt8]) {
        guard width > 0, height > 0, alpha.count == width * height else { return nil }
        (self.width, self.height, self.alpha) = (width, height, alpha)
    }

    public init?(width: Int, height: Int, premultipliedRGBA: Data) {
        self.init(width: width, height: height, alpha: stride(from: 3, to: premultipliedRGBA.count, by: 4).map { premultipliedRGBA[premultipliedRGBA.startIndex + $0] })
    }

    public var whitePixels: UniqueGiftPixels {
        let bytesPerRow = UniqueGiftBackgroundRenderer.alignedRow(width)
        var bgra = [UInt8](repeating: 0, count: bytesPerRow * height)
        for (index, value) in alpha.enumerated() {
            let position = index / width * bytesPerRow + index % width * 4
            for channel in position ..< position + 4 { bgra[channel] = value }
        }
        return UniqueGiftPixels(width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra)
    }
}
