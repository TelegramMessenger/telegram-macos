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
        var alpha = [UInt8](repeating: 0, count: pixelCount)
        let base = premultipliedRGBA.startIndex
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            var dst = alpha.mutableSpan
            for index in 0 ..< pixelCount {
                dst[index] = premultipliedRGBA[base + index * 4 + 3]
            }
            (self.width, self.height, self.alpha) = (width, height, alpha)
            return
        }
        #endif
        for index in 0 ..< pixelCount {
            alpha[index] = premultipliedRGBA[base + index * 4 + 3]
        }
        (self.width, self.height, self.alpha) = (width, height, alpha)
    }

    public var whitePixels: UniqueGiftPixels {
        let bytesPerRow = UniqueGiftBackgroundRenderer.alignedRow(width)
        var bgra = [UInt8](repeating: 0, count: bytesPerRow * height)
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            let src = alpha.span
            var dst = bgra.mutableSpan
            var raw = dst.mutableBytes
            let splat: UInt32 = 0x0101_0101
            for y in 0 ..< height {
                let srcRow = y * width
                let rowOff = y * bytesPerRow
                var x = 0
                while x + 4 <= width {
                    let v = SIMD4<UInt32>(
                        UInt32(src[srcRow + x]) &* splat,
                        UInt32(src[srcRow + x + 1]) &* splat,
                        UInt32(src[srcRow + x + 2]) &* splat,
                        UInt32(src[srcRow + x + 3]) &* splat
                    )
                    raw.storeBytes(of: v, toByteOffset: rowOff + x * 4, as: SIMD4<UInt32>.self)
                    x += 4
                }
                while x < width {
                    raw.storeBytes(of: UInt32(src[srcRow + x]) &* splat, toByteOffset: rowOff + x * 4, as: UInt32.self)
                    x += 1
                }
            }
            return UniqueGiftPixels(width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra)
        }
        #endif
        for y in 0 ..< height {
            let srcRow = y * width
            var pos = y * bytesPerRow
            for x in 0 ..< width {
                let v = alpha[srcRow + x]
                bgra[pos] = v
                bgra[pos + 1] = v
                bgra[pos + 2] = v
                bgra[pos + 3] = v
                pos += 4
            }
        }
        return UniqueGiftPixels(width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra)
    }
}
