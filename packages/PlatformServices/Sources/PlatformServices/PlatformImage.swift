import Foundation

public struct PlatformPixels: Equatable {
    static let byteLimit = 64 * 1024 * 1024

    public let premultipliedRGBA: Data
    public let colorSpace: PlatformColorSpace

    public init(premultipliedRGBA: Data, colorSpace: PlatformColorSpace = .sRGB) {
        (self.premultipliedRGBA, self.colorSpace) = (premultipliedRGBA, colorSpace)
    }
}

private extension PlatformPixels {
    func averaged(from source: (width: Int, height: Int), to target: (width: Int, height: Int)) -> PlatformPixels {
        let srcW = source.width, srcH = source.height, dstW = target.width, dstH = target.height
        var xStart = [Int](repeating: 0, count: dstW)
        var xEnd = [Int](repeating: 0, count: dstW)
        for x in 0..<dstW {
            let start = x * srcW / dstW
            xStart[x] = start
            xEnd[x] = max(start + 1, (x + 1) * srcW / dstW)
        }
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            var result = Data(count: dstW * dstH * 4)
            do {
                var dst = result.mutableSpan
                Self.averageSpan(premultipliedRGBA.span, srcW: srcW, srcH: srcH, dstW: dstW, dstH: dstH, xStart: xStart.span, xEnd: xEnd.span, into: &dst)
            }
            return PlatformPixels(premultipliedRGBA: result, colorSpace: colorSpace)
        }
        #endif
        let bytes = [UInt8](premultipliedRGBA)
        var result = [UInt8](repeating: 0, count: dstW * dstH * 4)
        Self.averageArray(bytes, srcW: srcW, srcH: srcH, dstW: dstW, dstH: dstH, xStart: xStart, xEnd: xEnd, into: &result)
        return PlatformPixels(premultipliedRGBA: Data(result), colorSpace: colorSpace)
    }

    private static func reciprocal(_ area: Int) -> UInt64 {
        area > 1 && area <= 4096 ? ((UInt64(1) << 36) + UInt64(area - 1)) / UInt64(area) : 0
    }

    #if compiler(>=6.4) && _endian(little)
    @available(macOS 26.0, *)
    private static func averageSpan(
        _ src: Span<UInt8>, srcW: Int, srcH: Int, dstW: Int, dstH: Int,
        xStart: Span<Int>, xEnd: Span<Int>, into dst: inout MutableSpan<UInt8>
    ) {
        var raw = dst.mutableBytes
        let baseCol = max(1, srcW / dstW)
        for y in 0..<dstH {
            let r0 = y * srcH / dstH
            let r1 = max(r0 + 1, (y + 1) * srcH / dstH)
            let rowCount = r1 - r0
            let dRow = y * dstW * 4
            if rowCount == 1, srcW <= dstW {
                let sRow = r0 * srcW * 4
                for x in 0..<dstW {
                    let s = sRow + xStart[x] * 4
                    let p = UInt32(src[s]) | (UInt32(src[s + 1]) << 8) | (UInt32(src[s + 2]) << 16) | (UInt32(src[s + 3]) << 24)
                    raw.storeBytes(of: p, toByteOffset: dRow + x * 4, as: UInt32.self)
                }
                continue
            }
            let area0 = rowCount * baseCol
            let area1 = rowCount * (baseCol + 1)
            let m0 = reciprocal(area0)
            let m1 = reciprocal(area1)
            for x in 0..<dstW {
                let c0 = xStart[x], c1 = xEnd[x]
                var sr = 0, sg = 0, sb = 0, sa = 0
                for row in r0..<r1 {
                    var p = (row * srcW + c0) * 4
                    let end = (row * srcW + c1) * 4
                    while p < end {
                        sr &+= Int(src[p])
                        sg &+= Int(src[p + 1])
                        sb &+= Int(src[p + 2])
                        sa &+= Int(src[p + 3])
                        p += 4
                    }
                }
                let area = rowCount * (c1 - c0)
                let packed: UInt32
                if area == 1 {
                    packed = UInt32(sr) | (UInt32(sg) << 8) | (UInt32(sb) << 16) | (UInt32(sa) << 24)
                } else if area == area0, m0 != 0 {
                    packed = UInt32((UInt64(sr) &* m0) >> 36)
                        | (UInt32((UInt64(sg) &* m0) >> 36) << 8)
                        | (UInt32((UInt64(sb) &* m0) >> 36) << 16)
                        | (UInt32((UInt64(sa) &* m0) >> 36) << 24)
                } else if area == area1, m1 != 0 {
                    packed = UInt32((UInt64(sr) &* m1) >> 36)
                        | (UInt32((UInt64(sg) &* m1) >> 36) << 8)
                        | (UInt32((UInt64(sb) &* m1) >> 36) << 16)
                        | (UInt32((UInt64(sa) &* m1) >> 36) << 24)
                } else {
                    packed = UInt32(sr / area) | (UInt32(sg / area) << 8) | (UInt32(sb / area) << 16) | (UInt32(sa / area) << 24)
                }
                raw.storeBytes(of: packed, toByteOffset: dRow + x * 4, as: UInt32.self)
            }
        }
    }
    #endif

    private static func averageArray(
        _ src: [UInt8], srcW: Int, srcH: Int, dstW: Int, dstH: Int,
        xStart: [Int], xEnd: [Int], into dst: inout [UInt8]
    ) {
        let baseCol = max(1, srcW / dstW)
        for y in 0..<dstH {
            let r0 = y * srcH / dstH
            let r1 = max(r0 + 1, (y + 1) * srcH / dstH)
            let rowCount = r1 - r0
            let dRow = y * dstW * 4
            let area0 = rowCount * baseCol
            let area1 = rowCount * (baseCol + 1)
            let m0 = reciprocal(area0)
            let m1 = reciprocal(area1)
            for x in 0..<dstW {
                let c0 = xStart[x], c1 = xEnd[x]
                var sr = 0, sg = 0, sb = 0, sa = 0
                for row in r0..<r1 {
                    var p = (row * srcW + c0) * 4
                    let end = (row * srcW + c1) * 4
                    while p < end {
                        sr &+= Int(src[p])
                        sg &+= Int(src[p + 1])
                        sb &+= Int(src[p + 2])
                        sa &+= Int(src[p + 3])
                        p += 4
                    }
                }
                let area = rowCount * (c1 - c0)
                let d = dRow + x * 4
                if area == 1 {
                    dst[d] = UInt8(sr); dst[d + 1] = UInt8(sg); dst[d + 2] = UInt8(sb); dst[d + 3] = UInt8(sa)
                } else if area == area0, m0 != 0 {
                    dst[d] = UInt8((UInt64(sr) &* m0) >> 36)
                    dst[d + 1] = UInt8((UInt64(sg) &* m0) >> 36)
                    dst[d + 2] = UInt8((UInt64(sb) &* m0) >> 36)
                    dst[d + 3] = UInt8((UInt64(sa) &* m0) >> 36)
                } else if area == area1, m1 != 0 {
                    dst[d] = UInt8((UInt64(sr) &* m1) >> 36)
                    dst[d + 1] = UInt8((UInt64(sg) &* m1) >> 36)
                    dst[d + 2] = UInt8((UInt64(sb) &* m1) >> 36)
                    dst[d + 3] = UInt8((UInt64(sa) &* m1) >> 36)
                } else {
                    dst[d] = UInt8(sr / area); dst[d + 1] = UInt8(sg / area); dst[d + 2] = UInt8(sb / area); dst[d + 3] = UInt8(sa / area)
                }
            }
        }
    }
}

public protocol PlatformImageStorage: AnyObject {
    var identity: AnyObject { get }
    var hasFloatingPointComponents: Bool { get }
    func eightBitChannels() -> PlatformImage?
    func blackOverlay(opacity: CGFloat, asMask: Bool) -> PlatformImage?
    func pixels() -> PlatformPixels?
    func pixels(width: Int, height: Int, colorSpace: PlatformColorSpace?) -> PlatformPixels?
}

public extension PlatformImageStorage {
    var identity: AnyObject { self }
    var hasFloatingPointComponents: Bool { false }
    func eightBitChannels() -> PlatformImage? { nil }
    func blackOverlay(opacity: CGFloat, asMask: Bool) -> PlatformImage? { nil }
    func pixels(width: Int, height: Int, colorSpace: PlatformColorSpace?) -> PlatformPixels? { nil }
}

public struct PlatformImage: Equatable {
    public let width: Int
    public let height: Int
    public let scale: CGFloat
    public let storage: PlatformImageStorage

    public init(width: Int, height: Int, scale: CGFloat = 1, storage: PlatformImageStorage) {
        (self.width, self.height, self.scale, self.storage) = (width, height, scale, storage)
    }

    init?(memory source: AnyObject) {
        guard let buffer = source as? PlatformPixelBuffer else { return nil }
        self = buffer.image
    }

    public static let empty = PlatformImage(width: 1, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data(count: 4)))!

    public init?(width: Int, height: Int, scale: CGFloat = 1, pixels: PlatformPixels) {
        let layout = PlatformPixelLayout(width: width, height: height, bytesPerRow: width.multipliedReportingOverflow(by: 4).partialValue, format: .rgba8, colorSpace: pixels.colorSpace)
        guard layout.byteCount == pixels.premultipliedRGBA.count else { return nil }
        self.init(data: pixels.premultipliedRGBA, layout: layout, scale: scale)
    }

    public init?(data: Data, layout: PlatformPixelLayout, scale: CGFloat = 1) {
        guard scale > 0, let buffer = PlatformPixelBuffer(data: data, layout: layout, scale: scale) else { return nil }
        self = buffer.image
    }

    public static func == (lhs: PlatformImage, rhs: PlatformImage) -> Bool {
        lhs.storage.identity === rhs.storage.identity && lhs.width == rhs.width && lhs.height == rhs.height && lhs.scale == rhs.scale
    }
    public var pixels: PlatformPixels? { storage.pixels() }
    public func pixels(width: Int, height: Int, colorSpace: PlatformColorSpace? = nil) -> PlatformPixels? {
        guard width > 0, height > 0 else { return nil }
        if let native = storage.pixels(width: width, height: height, colorSpace: colorSpace) { return native }
        guard self.width > 0, self.height > 0, let source = pixels,
              self.width <= source.premultipliedRGBA.count / 4 / self.height,
              self.width * self.height * 4 == source.premultipliedRGBA.count,
              width <= PlatformPixels.byteLimit / 4 / height,
              let matched = source.converted(to: colorSpace ?? source.colorSpace) else { return nil }
        if width == self.width, height == self.height { return matched }
        return matched.averaged(from: (self.width, self.height), to: (width, height))
    }
    public func resized(width: Int, height: Int) -> PlatformImage? {
        pixels(width: width, height: height).flatMap { PlatformImage(width: width, height: height, pixels: $0) }
    }
    public var size: CGSize { CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale) }
}
