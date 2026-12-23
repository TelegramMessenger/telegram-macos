import Foundation

public struct UniqueGiftGlyphMask: Equatable {
    public let width: Int
    public let height: Int
    public let alpha: [UInt8]

    public init?(width: Int, height: Int, alpha: [UInt8]) {
        guard width > 0, height > 0 else { return nil }
        let (pixelCount, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow, alpha.count == pixelCount else { return nil }
        (self.width, self.height, self.alpha) = (width, height, alpha)
    }

    public init?(width: Int, height: Int, premultipliedRGBA: Data) {
        guard width > 0, height > 0 else { return nil }
        let (pixelCount, pixelOverflow) = width.multipliedReportingOverflow(by: height)
        let (byteCount, byteOverflow) = pixelCount.multipliedReportingOverflow(by: 4)
        guard !pixelOverflow, !byteOverflow, premultipliedRGBA.count == byteCount else { return nil }
        let alpha = stride(from: 3, to: byteCount, by: 4).map { premultipliedRGBA[premultipliedRGBA.startIndex + $0] }
        (self.width, self.height, self.alpha) = (width, height, alpha)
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
