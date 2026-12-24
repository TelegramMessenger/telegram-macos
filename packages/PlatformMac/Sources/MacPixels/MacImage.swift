import BoundedMemory
import CoreGraphics
import Foundation
import ImageIO
import IOSurface
import PlatformRasterMac
import PlatformServices

private final class MacImage: PlatformImageStorage {
    let image: CGImage
    var identity: AnyObject { image }

    init(_ image: CGImage) { self.image = image }

    var hasFloatingPointComponents: Bool { image.bitmapInfo.contains(.floatComponents) }

    func eightBitChannels() -> PlatformImage? {
        guard image.bitsPerComponent > 8, !hasFloatingPointComponents else { return nil }
        let space = (image.colorSpace?.model == .rgb ? image.colorSpace : nil) ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage().map { PlatformImage($0) }
    }

    func blackOverlay(opacity: CGFloat, asMask: Bool) -> PlatformImage? {
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: image.bitsPerComponent, bytesPerRow: 0, space: space, bitmapInfo: image.bitmapInfo.rawValue) else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.clear(bounds)
        if asMask {
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
            context.fill(bounds)
            context.clip(to: bounds, mask: image)
            context.clear(bounds)
        } else {
            context.draw(image, in: bounds)
        }
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: opacity)
        context.fill(bounds)
        return context.makeImage().map { PlatformImage($0) }
    }

    func pixels() -> PlatformPixels? { pixels(width: image.width, height: image.height, colorSpace: nil) }

    func pixels(width: Int, height: Int, colorSpace: PlatformColorSpace?) -> PlatformPixels? {
        let native = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        let spaces = colorSpace.map { [$0.cgColorSpace] } ?? [native, CGColorSpace(name: CGColorSpace.sRGB)]
        return spaces.lazy.compactMap { $0 }.compactMap { self.pixels(width: width, height: height, space: $0) }.first
    }

    private func pixels(width: Int, height: Int, space: CGColorSpace) -> PlatformPixels? {
        guard let portable = PlatformColorSpace(space) else { return nil }
        return image.bytes(in: space, size: (width, height), limit: .max).map { PlatformPixels(premultipliedRGBA: $0, colorSpace: portable) }
    }
}

private extension PlatformPixelLayout {
    var bitmapInfo: CGBitmapInfo {
        switch format {
        case .rgba8: return CGBitmapInfo(rawValue: (isOpaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)
        case .bgra8: return CGBitmapInfo(rawValue: (isOpaque ? CGImageAlphaInfo.noneSkipFirst : .premultipliedFirst).rawValue).union(.byteOrder32Little)
        case .rgba16: return CGBitmapInfo(rawValue: (isOpaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue).union(.byteOrder16Little)
        case .rgba16Float: return CGBitmapInfo(rawValue: (isOpaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue).union([.byteOrder16Little, .floatComponents])
        }
    }

    func image(_ provider: CGDataProvider?) -> CGImage? {
        guard let provider, let space = MacColorSpaces.native(colorSpace), space.model == .rgb else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: format.bytesPerPixel * 2, bitsPerPixel: format.bytesPerPixel * 8, bytesPerRow: bytesPerRow,
                       space: space, bitmapInfo: bitmapInfo, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

public struct MacRawSurfaceSource {
    public let bits: Int
    public let pixelBits: Int
    public let info: UInt32
    public let bytesPerRow: Int
    public let colorIndex: Int?
    public let profileFingerprint: Data
    public let pixels: NSData
}

public extension PlatformImage {
    init(_ image: CGImage, scale: CGFloat = 1) {
        self.init(width: image.width, height: image.height, scale: scale, storage: MacImage(image))
    }

    init?(surface: IOSurface, layout: PlatformPixelLayout) {
        guard layout.offset == 0, let count = layout.byteCount, let image = layout.image(SurfaceBytes.dataProvider(surface, count: count, useCount: true)) else { return nil }
        self.init(image)
    }

    init?(surface: SurfaceBytes.Buffer, colorSpace: PlatformColorSpace = .deviceRGB) {
        guard let space = MacColorSpaces.native(colorSpace), let image = MacRaster.image(surface: surface, space: space) else { return nil }
        self.init(image)
    }

    init?(pixels: NSData, offset: Int = 0, width: Int, height: Int, bytesPerRow: Int, bgra: Bool = false, colorSpace: PlatformColorSpace = .deviceRGB) {
        guard let space = MacColorSpaces.native(colorSpace), let image = MacRaster.image(pixels: pixels, offset: offset, width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra, space: space) else { return nil }
        self.init(image)
    }

    var cgImage: CGImage? {
        if let native = storage as? MacImage { return native.image }
        guard let buffer = storage as? PlatformPixelBuffer, buffer.layout.width == width, buffer.layout.height == height else { return pixels.flatMap { PlatformImage(width: width, height: height, pixels: $0)?.cgImage } }
        return buffer.native { buffer in
            buffer.layout.byteCount.flatMap { buffer.layout.image(HeapBytes.dataProvider(buffer.data, offset: buffer.layout.offset, count: $0)) }
        }
    }

    var isBGRA: Bool {
        guard let image = cgImage else { return false }
        return image.bitmapInfo.intersection(.byteOrderMask) == .byteOrder32Little && (image.alphaInfo == .premultipliedFirst || image.alphaInfo == .noneSkipFirst)
    }

    var colorSpace: PlatformColorSpace? { cgImage?.colorSpace.flatMap(PlatformColorSpace.init) }

    func deviceRGBA(limit: Int) -> Data? {
        cgImage?.bytes(in: CGColorSpaceCreateDeviceRGB(), limit: limit)
    }

    func visitStrips(of rows: Int, _ visit: (CFData) -> Bool) -> Bool {
        cgImage?.visitStrips(of: rows, in: CGColorSpaceCreateDeviceRGB(), visit) ?? false
    }

    func draw(in surface: IOSurface, colorSpace: PlatformColorSpace) -> Bool {
        guard let image = cgImage, let space = colorSpace.cgColorSpace else { return false }
        return SurfaceBytes.draw(image, in: surface, space: space, surface.pixelFormat == 0x42475241 ? .bgra : .rgba)
    }

    func appendRows(rowBytes row: Int, to data: inout Data) -> Bool {
        guard let image = cgImage else { return false }
        let stride = image.bytesPerRow, height = image.height
        guard row > 0, height > 0, stride >= row, let source = image.dataProvider?.data, stride <= CFDataGetLength(source) / height,
              let rows = HeapBytes.rows(of: source, sourceRow: stride, rowBytes: row, rows: height, prefix: data) else { return false }
        data = rows
        return true
    }

    func srgbBGRABytes(prefix: Data, limit: Int) -> Data? {
        guard let image = cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        if image.colorSpace == space, image.bitmapInfo.rawValue == MacRasterLayout.bgra.info, image.bitsPerComponent == 8, image.bitsPerPixel == 32 {
            var data = prefix
            if appendRows(rowBytes: image.width * 4, to: &data) { return data }
        }
        return image.bytes(in: space, .bgra, prefix: prefix, limit: limit)
    }

    func convertedToSRGBBGRA() -> PlatformImage? {
        guard let image = cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return MacRaster.image(width: image.width, height: image.height, space: space, .bgra, bytesPerRow: image.width * 4) { context in
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }.map { PlatformImage($0) }
    }

    func rawSurfaceSource(colorSpaces: [PlatformColorSpace]) -> MacRawSurfaceSource? {
        guard let image = cgImage, image.decode == nil, !image.isMask, image.height > 0,
              image.bytesPerRow >= image.width * image.bitsPerPixel / 8,
              let space = image.colorSpace else { return nil }
        let colorIndex: Int?
        let fingerprint: Data
        if let index = PlatformColorSpace(space).flatMap(colorSpaces.firstIndex(of:)) {
            colorIndex = index
            fingerprint = Data()
        } else if let display = MacDisplayProfile.current(matching: space), display.native == space {
            colorIndex = nil
            fingerprint = display.fingerprint
        } else {
            return nil
        }
        guard let source = image.dataProvider?.data, image.bytesPerRow <= CFDataGetLength(source) / image.height else { return nil }
        return MacRawSurfaceSource(bits: image.bitsPerComponent, pixelBits: image.bitsPerPixel, info: image.bitmapInfo.rawValue, bytesPerRow: image.bytesPerRow, colorIndex: colorIndex, profileFingerprint: fingerprint, pixels: source as NSData)
    }

    var png: Data? {
        let data = NSMutableData()
        guard let image = cgImage, let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

public extension PlatformColorSpace {
    var isDrawable: Bool {
        guard let space = cgColorSpace, space.model == .rgb, space.numberOfComponents == 3, !CGColorSpaceUsesExtendedRange(space) else { return false }
        return CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) != nil
    }
}
