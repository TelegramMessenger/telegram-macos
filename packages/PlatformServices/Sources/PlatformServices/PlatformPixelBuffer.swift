import Foundation

public enum PlatformPixelFormat: Hashable {
    case rgba8, bgra8, rgba16, rgba16Float

    public var bytesPerPixel: Int { self == .rgba8 || self == .bgra8 ? 4 : 8 }
}

public struct PlatformPixelLayout: Hashable {
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let offset: Int
    public let format: PlatformPixelFormat
    public let isOpaque: Bool
    public let colorSpace: PlatformColorSpace

    public init(width: Int, height: Int, bytesPerRow: Int, offset: Int = 0, format: PlatformPixelFormat, isOpaque: Bool = false, colorSpace: PlatformColorSpace = .sRGB) {
        (self.width, self.height, self.bytesPerRow, self.offset) = (width, height, bytesPerRow, offset)
        (self.format, self.isOpaque, self.colorSpace) = (format, isOpaque, colorSpace)
    }

    public var byteCount: Int? {
        guard width > 0, height > 0, offset >= 0, width <= Int.max / format.bytesPerPixel, bytesPerRow >= width * format.bytesPerPixel else { return nil }
        let size = bytesPerRow.multipliedReportingOverflow(by: height)
        return size.overflow ? nil : size.partialValue
    }
}

public final class PlatformPixelBuffer: PlatformImageStorage {
    public let data: Data
    public let layout: PlatformPixelLayout
    public let scale: CGFloat
    private let lock = NSLock()
    private var native: AnyObject?

    public init?(data: Data, layout: PlatformPixelLayout, scale: CGFloat = 1) {
        guard let count = layout.byteCount, layout.offset <= data.count, count <= data.count - layout.offset else { return nil }
        (self.data, self.layout, self.scale) = (data, layout, scale)
    }

    public var hasFloatingPointComponents: Bool { layout.format == .rgba16Float }
    public var image: PlatformImage { PlatformImage(width: layout.width, height: layout.height, scale: scale, storage: self) }

    public var bytes: Data {
        let start = data.startIndex + layout.offset
        return layout.offset == 0 && layout.byteCount == data.count ? data : data[start ..< start + layout.bytesPerRow * layout.height]
    }

    public func native<Image: AnyObject>(_ make: (PlatformPixelBuffer) -> Image?) -> Image? {
        lock.withLock {
            if native == nil { native = make(self) }
            return native as? Image
        }
    }

    public func pixels() -> PlatformPixels? {
        guard layout.format != .rgba16Float else { return nil }
        let row = layout.width * 4
        if layout.format == .rgba8, !layout.isOpaque, layout.bytesPerRow == row { return PlatformPixels(premultipliedRGBA: bytes, colorSpace: layout.colorSpace) }
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            let slice = bytes
            var result = Data(count: row * layout.height)
            do {
                var dst = result.mutableSpan
                Self.unpackSpan(slice.span, into: &dst, layout: layout)
            }
            return PlatformPixels(premultipliedRGBA: result, colorSpace: layout.colorSpace)
        }
        #endif
        let source = [UInt8](bytes)
        var result = [UInt8](repeating: 0, count: row * layout.height)
        Self.unpackArray(source, into: &result, layout: layout)
        return PlatformPixels(premultipliedRGBA: Data(result), colorSpace: layout.colorSpace)
    }

    public func blackOverlay(opacity: CGFloat, asMask: Bool) -> PlatformImage? {
        guard opacity.isFinite, layout.width * 4 <= PlatformPixels.byteLimit / layout.height, let value = pixels() else { return nil }
        let alpha = Int((Float(min(1, max(0, opacity))) * 255).rounded())
        if alpha == 0 && !asMask { return image }
        func product(_ x: Int, _ y: Int) -> Int { (x * y + 127) / 255 }
        if asMask {
            let maskAlpha = (0..<256).map { coverage -> UInt8 in
                let fill = alpha == 255 ? coverage * coverage / 255 : product(coverage, product(coverage, alpha))
                return UInt8(255 - coverage + fill)
            }
            #if compiler(>=6.4) && _endian(little)
            if #available(macOS 26.0, *) {
                let mask32 = maskAlpha.map { UInt32($0) << 24 }
                let srcData = value.premultipliedRGBA
                var result = Data(count: srcData.count)
                do {
                    var dst = result.mutableSpan
                    Self.overlayMaskSpan(srcData.span, table: mask32.span, into: &dst)
                }
                return PlatformImage(width: layout.width, height: layout.height, scale: scale, pixels: PlatformPixels(premultipliedRGBA: result, colorSpace: value.colorSpace))
            }
            #endif
            let source = [UInt8](value.premultipliedRGBA)
            var result = [UInt8](repeating: 0, count: source.count)
            Self.overlayMaskArray(source, table: maskAlpha, into: &result)
            return PlatformImage(width: layout.width, height: layout.height, scale: scale, pixels: PlatformPixels(premultipliedRGBA: Data(result), colorSpace: value.colorSpace))
        }
        let inv = 255 - alpha
        let rgbTable = (0..<256).map { UInt8(product($0, inv)) }
        let alphaTable = (0..<256).map { UInt8(alpha + product($0, inv)) }
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            let alpha32 = alphaTable.map { UInt32($0) << 24 }
            let srcData = value.premultipliedRGBA
            var result = Data(count: srcData.count)
            do {
                var dst = result.mutableSpan
                Self.overlayTintSpan(srcData.span, rgb: rgbTable.span, alpha: alpha32.span, into: &dst)
            }
            return PlatformImage(width: layout.width, height: layout.height, scale: scale, pixels: PlatformPixels(premultipliedRGBA: result, colorSpace: value.colorSpace))
        }
        #endif
        let source = [UInt8](value.premultipliedRGBA)
        var result = [UInt8](repeating: 0, count: source.count)
        Self.overlayTintArray(source, rgb: rgbTable, alpha: alphaTable, into: &result)
        return PlatformImage(width: layout.width, height: layout.height, scale: scale, pixels: PlatformPixels(premultipliedRGBA: Data(result), colorSpace: value.colorSpace))
    }

    #if compiler(>=6.4) && _endian(little)
    @available(macOS 26.0, *)
    private static func unpackSpan(_ src: Span<UInt8>, into dst: inout MutableSpan<UInt8>, layout: PlatformPixelLayout) {
        let width = layout.width, height = layout.height, stride = layout.bytesPerRow, rowBytes = width * 4
        var raw = dst.mutableBytes
        switch (layout.format, layout.isOpaque) {
        case (.rgba8, false):
            for y in 0..<height {
                let sRow = y * stride, dRow = y * rowBytes
                var x = 0
                while x + 16 <= rowBytes {
                    let s = sRow + x
                    let p0 = UInt32(src[s]) | (UInt32(src[s + 1]) << 8) | (UInt32(src[s + 2]) << 16) | (UInt32(src[s + 3]) << 24)
                    let p1 = UInt32(src[s + 4]) | (UInt32(src[s + 5]) << 8) | (UInt32(src[s + 6]) << 16) | (UInt32(src[s + 7]) << 24)
                    let p2 = UInt32(src[s + 8]) | (UInt32(src[s + 9]) << 8) | (UInt32(src[s + 10]) << 16) | (UInt32(src[s + 11]) << 24)
                    let p3 = UInt32(src[s + 12]) | (UInt32(src[s + 13]) << 8) | (UInt32(src[s + 14]) << 16) | (UInt32(src[s + 15]) << 24)
                    raw.storeBytes(of: SIMD4(p0, p1, p2, p3), toByteOffset: dRow + x, as: SIMD4<UInt32>.self)
                    x += 16
                }
                while x < rowBytes {
                    let s = sRow + x
                    let p = UInt32(src[s]) | (UInt32(src[s + 1]) << 8) | (UInt32(src[s + 2]) << 16) | (UInt32(src[s + 3]) << 24)
                    raw.storeBytes(of: p, toByteOffset: dRow + x, as: UInt32.self)
                    x += 4
                }
            }
        case (.rgba8, true):
            for y in 0..<height {
                let sRow = y * stride, dRow = y * rowBytes
                var x = 0
                while x + 16 <= rowBytes {
                    let s = sRow + x
                    let p0 = UInt32(src[s]) | (UInt32(src[s + 1]) << 8) | (UInt32(src[s + 2]) << 16) | 0xff00_0000
                    let p1 = UInt32(src[s + 4]) | (UInt32(src[s + 5]) << 8) | (UInt32(src[s + 6]) << 16) | 0xff00_0000
                    let p2 = UInt32(src[s + 8]) | (UInt32(src[s + 9]) << 8) | (UInt32(src[s + 10]) << 16) | 0xff00_0000
                    let p3 = UInt32(src[s + 12]) | (UInt32(src[s + 13]) << 8) | (UInt32(src[s + 14]) << 16) | 0xff00_0000
                    raw.storeBytes(of: SIMD4(p0, p1, p2, p3), toByteOffset: dRow + x, as: SIMD4<UInt32>.self)
                    x += 16
                }
                while x < rowBytes {
                    let s = sRow + x
                    let p = UInt32(src[s]) | (UInt32(src[s + 1]) << 8) | (UInt32(src[s + 2]) << 16) | 0xff00_0000
                    raw.storeBytes(of: p, toByteOffset: dRow + x, as: UInt32.self)
                    x += 4
                }
            }
        case (.bgra8, false):
            for y in 0..<height {
                let sRow = y * stride, dRow = y * rowBytes
                var x = 0
                while x + 16 <= rowBytes {
                    let s = sRow + x
                    let p0 = UInt32(src[s + 2]) | (UInt32(src[s + 1]) << 8) | (UInt32(src[s]) << 16) | (UInt32(src[s + 3]) << 24)
                    let p1 = UInt32(src[s + 6]) | (UInt32(src[s + 5]) << 8) | (UInt32(src[s + 4]) << 16) | (UInt32(src[s + 7]) << 24)
                    let p2 = UInt32(src[s + 10]) | (UInt32(src[s + 9]) << 8) | (UInt32(src[s + 8]) << 16) | (UInt32(src[s + 11]) << 24)
                    let p3 = UInt32(src[s + 14]) | (UInt32(src[s + 13]) << 8) | (UInt32(src[s + 12]) << 16) | (UInt32(src[s + 15]) << 24)
                    raw.storeBytes(of: SIMD4(p0, p1, p2, p3), toByteOffset: dRow + x, as: SIMD4<UInt32>.self)
                    x += 16
                }
                while x < rowBytes {
                    let s = sRow + x
                    let p = UInt32(src[s + 2]) | (UInt32(src[s + 1]) << 8) | (UInt32(src[s]) << 16) | (UInt32(src[s + 3]) << 24)
                    raw.storeBytes(of: p, toByteOffset: dRow + x, as: UInt32.self)
                    x += 4
                }
            }
        case (.bgra8, true):
            for y in 0..<height {
                let sRow = y * stride, dRow = y * rowBytes
                var x = 0
                while x + 16 <= rowBytes {
                    let s = sRow + x
                    let p0 = UInt32(src[s + 2]) | (UInt32(src[s + 1]) << 8) | (UInt32(src[s]) << 16) | 0xff00_0000
                    let p1 = UInt32(src[s + 6]) | (UInt32(src[s + 5]) << 8) | (UInt32(src[s + 4]) << 16) | 0xff00_0000
                    let p2 = UInt32(src[s + 10]) | (UInt32(src[s + 9]) << 8) | (UInt32(src[s + 8]) << 16) | 0xff00_0000
                    let p3 = UInt32(src[s + 14]) | (UInt32(src[s + 13]) << 8) | (UInt32(src[s + 12]) << 16) | 0xff00_0000
                    raw.storeBytes(of: SIMD4(p0, p1, p2, p3), toByteOffset: dRow + x, as: SIMD4<UInt32>.self)
                    x += 16
                }
                while x < rowBytes {
                    let s = sRow + x
                    let p = UInt32(src[s + 2]) | (UInt32(src[s + 1]) << 8) | (UInt32(src[s]) << 16) | 0xff00_0000
                    raw.storeBytes(of: p, toByteOffset: dRow + x, as: UInt32.self)
                    x += 4
                }
            }
        case (.rgba16, false):
            for y in 0..<height {
                let sRow = y * stride, dRow = y * rowBytes
                var x = 0, s = sRow
                while x + 16 <= rowBytes {
                    let p0 = UInt32(src[s + 1]) | (UInt32(src[s + 3]) << 8) | (UInt32(src[s + 5]) << 16) | (UInt32(src[s + 7]) << 24)
                    let p1 = UInt32(src[s + 9]) | (UInt32(src[s + 11]) << 8) | (UInt32(src[s + 13]) << 16) | (UInt32(src[s + 15]) << 24)
                    let p2 = UInt32(src[s + 17]) | (UInt32(src[s + 19]) << 8) | (UInt32(src[s + 21]) << 16) | (UInt32(src[s + 23]) << 24)
                    let p3 = UInt32(src[s + 25]) | (UInt32(src[s + 27]) << 8) | (UInt32(src[s + 29]) << 16) | (UInt32(src[s + 31]) << 24)
                    raw.storeBytes(of: SIMD4(p0, p1, p2, p3), toByteOffset: dRow + x, as: SIMD4<UInt32>.self)
                    x += 16; s += 32
                }
                while x < rowBytes {
                    let p = UInt32(src[s + 1]) | (UInt32(src[s + 3]) << 8) | (UInt32(src[s + 5]) << 16) | (UInt32(src[s + 7]) << 24)
                    raw.storeBytes(of: p, toByteOffset: dRow + x, as: UInt32.self)
                    x += 4; s += 8
                }
            }
        case (.rgba16, true):
            for y in 0..<height {
                let sRow = y * stride, dRow = y * rowBytes
                var x = 0, s = sRow
                while x + 16 <= rowBytes {
                    let p0 = UInt32(src[s + 1]) | (UInt32(src[s + 3]) << 8) | (UInt32(src[s + 5]) << 16) | 0xff00_0000
                    let p1 = UInt32(src[s + 9]) | (UInt32(src[s + 11]) << 8) | (UInt32(src[s + 13]) << 16) | 0xff00_0000
                    let p2 = UInt32(src[s + 17]) | (UInt32(src[s + 19]) << 8) | (UInt32(src[s + 21]) << 16) | 0xff00_0000
                    let p3 = UInt32(src[s + 25]) | (UInt32(src[s + 27]) << 8) | (UInt32(src[s + 29]) << 16) | 0xff00_0000
                    raw.storeBytes(of: SIMD4(p0, p1, p2, p3), toByteOffset: dRow + x, as: SIMD4<UInt32>.self)
                    x += 16; s += 32
                }
                while x < rowBytes {
                    let p = UInt32(src[s + 1]) | (UInt32(src[s + 3]) << 8) | (UInt32(src[s + 5]) << 16) | 0xff00_0000
                    raw.storeBytes(of: p, toByteOffset: dRow + x, as: UInt32.self)
                    x += 4; s += 8
                }
            }
        case (.rgba16Float, _):
            break
        }
    }

    @available(macOS 26.0, *)
    private static func overlayMaskSpan(_ src: Span<UInt8>, table: Span<UInt32>, into dst: inout MutableSpan<UInt8>) {
        var raw = dst.mutableBytes
        let count = src.count
        var i = 0
        while i + 16 <= count {
            let p0 = table[Int(src[i + 3])]
            let p1 = table[Int(src[i + 7])]
            let p2 = table[Int(src[i + 11])]
            let p3 = table[Int(src[i + 15])]
            raw.storeBytes(of: SIMD4(p0, p1, p2, p3), toByteOffset: i, as: SIMD4<UInt32>.self)
            i += 16
        }
        while i < count {
            raw.storeBytes(of: table[Int(src[i + 3])], toByteOffset: i, as: UInt32.self)
            i += 4
        }
    }

    @available(macOS 26.0, *)
    private static func overlayTintSpan(_ src: Span<UInt8>, rgb: Span<UInt8>, alpha: Span<UInt32>, into dst: inout MutableSpan<UInt8>) {
        var raw = dst.mutableBytes
        let count = src.count
        var i = 0
        while i + 16 <= count {
            let p0 = UInt32(rgb[Int(src[i])]) | (UInt32(rgb[Int(src[i + 1])]) << 8) | (UInt32(rgb[Int(src[i + 2])]) << 16) | alpha[Int(src[i + 3])]
            let p1 = UInt32(rgb[Int(src[i + 4])]) | (UInt32(rgb[Int(src[i + 5])]) << 8) | (UInt32(rgb[Int(src[i + 6])]) << 16) | alpha[Int(src[i + 7])]
            let p2 = UInt32(rgb[Int(src[i + 8])]) | (UInt32(rgb[Int(src[i + 9])]) << 8) | (UInt32(rgb[Int(src[i + 10])]) << 16) | alpha[Int(src[i + 11])]
            let p3 = UInt32(rgb[Int(src[i + 12])]) | (UInt32(rgb[Int(src[i + 13])]) << 8) | (UInt32(rgb[Int(src[i + 14])]) << 16) | alpha[Int(src[i + 15])]
            raw.storeBytes(of: SIMD4(p0, p1, p2, p3), toByteOffset: i, as: SIMD4<UInt32>.self)
            i += 16
        }
        while i < count {
            let p = UInt32(rgb[Int(src[i])]) | (UInt32(rgb[Int(src[i + 1])]) << 8) | (UInt32(rgb[Int(src[i + 2])]) << 16) | alpha[Int(src[i + 3])]
            raw.storeBytes(of: p, toByteOffset: i, as: UInt32.self)
            i += 4
        }
    }
    #endif

    private static func unpackArray(_ src: [UInt8], into dst: inout [UInt8], layout: PlatformPixelLayout) {
        let width = layout.width, height = layout.height, stride = layout.bytesPerRow, rowBytes = width * 4
        switch (layout.format, layout.isOpaque) {
        case (.rgba8, false):
            for y in 0..<height {
                let sRow = y * stride, dRow = y * rowBytes
                for x in 0..<rowBytes { dst[dRow + x] = src[sRow + x] }
            }
        case (.rgba8, true):
            for y in 0..<height {
                let sRow = y * stride, dRow = y * rowBytes
                var x = 0
                while x < rowBytes {
                    dst[dRow + x] = src[sRow + x]
                    dst[dRow + x + 1] = src[sRow + x + 1]
                    dst[dRow + x + 2] = src[sRow + x + 2]
                    dst[dRow + x + 3] = 255
                    x += 4
                }
            }
        case (.bgra8, false):
            for y in 0..<height {
                let sRow = y * stride, dRow = y * rowBytes
                var x = 0
                while x < rowBytes {
                    dst[dRow + x] = src[sRow + x + 2]
                    dst[dRow + x + 1] = src[sRow + x + 1]
                    dst[dRow + x + 2] = src[sRow + x]
                    dst[dRow + x + 3] = src[sRow + x + 3]
                    x += 4
                }
            }
        case (.bgra8, true):
            for y in 0..<height {
                let sRow = y * stride, dRow = y * rowBytes
                var x = 0
                while x < rowBytes {
                    dst[dRow + x] = src[sRow + x + 2]
                    dst[dRow + x + 1] = src[sRow + x + 1]
                    dst[dRow + x + 2] = src[sRow + x]
                    dst[dRow + x + 3] = 255
                    x += 4
                }
            }
        case (.rgba16, false):
            for y in 0..<height {
                var s = y * stride, d = y * rowBytes
                let end = d + rowBytes
                while d < end {
                    dst[d] = src[s + 1]
                    dst[d + 1] = src[s + 3]
                    dst[d + 2] = src[s + 5]
                    dst[d + 3] = src[s + 7]
                    d += 4; s += 8
                }
            }
        case (.rgba16, true):
            for y in 0..<height {
                var s = y * stride, d = y * rowBytes
                let end = d + rowBytes
                while d < end {
                    dst[d] = src[s + 1]
                    dst[d + 1] = src[s + 3]
                    dst[d + 2] = src[s + 5]
                    dst[d + 3] = 255
                    d += 4; s += 8
                }
            }
        case (.rgba16Float, _):
            break
        }
    }

    private static func overlayMaskArray(_ src: [UInt8], table: [UInt8], into dst: inout [UInt8]) {
        var i = 0
        let count = src.count
        while i < count {
            dst[i + 3] = table[Int(src[i + 3])]
            i += 4
        }
    }

    private static func overlayTintArray(_ src: [UInt8], rgb: [UInt8], alpha: [UInt8], into dst: inout [UInt8]) {
        var i = 0
        let count = src.count
        while i < count {
            dst[i] = rgb[Int(src[i])]
            dst[i + 1] = rgb[Int(src[i + 1])]
            dst[i + 2] = rgb[Int(src[i + 2])]
            dst[i + 3] = alpha[Int(src[i + 3])]
            i += 4
        }
    }
}

public protocol PlatformVideoPixels: AnyObject {
    var width: Int { get }
    var height: Int { get }
    func bgra(width: Int, height: Int, bytesPerRow: Int, unpremultiply: Bool) -> Data?
}
