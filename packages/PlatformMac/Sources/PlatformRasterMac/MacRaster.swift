import BoundedMemory
import CoreVideo
@_exported import CoreGraphics
import CoreText
import Foundation
import IOSurface
import ImageIO

public struct MacRasterLayout {
    public static let rgba = MacRasterLayout(bits: 8, info: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
    public static let bgra = MacRasterLayout(bits: 8, info: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)

    public let bits: Int
    public let info: UInt32

    public init(bits: Int, info: UInt32) { (self.bits, self.info) = (bits, info) }
}

public enum MacRaster {
    public typealias Image = CGImage
    public typealias Color = CGColor
    public typealias ColorSpace = CGColorSpace

    public static let readableImageTypes = CGImageSourceCopyTypeIdentifiers() as? [String] ?? []

    public static func sRGBColor(components: [CGFloat]) -> Color? {
        CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: components)
    }

    public static func image(pixels: Data, width: Int, height: Int, bytesPerRow: Int, space: ColorSpace, _ layout: MacRasterLayout = .bgra) -> Image? {
        guard width > 0, height > 0, bytesPerRow >= width * (layout.bits / 2), bytesPerRow <= pixels.count / height,
              let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: layout.bits, bitsPerPixel: layout.bits * 4, bytesPerRow: bytesPerRow, space: space, bitmapInfo: CGBitmapInfo(rawValue: layout.info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    public static func restrictImageFormats(to types: [String]) -> Bool {
        guard #available(macOS 14.2, *) else { return false }
        return CGImageSourceSetAllowableTypes(types as CFArray) == noErr
    }

    public struct Source {
        private let source: CGImageSource
        public init?(data: Data, incremental: Bool) {
            let options = [kCGImageSourceShouldCache: false] as CFDictionary
            if incremental {
                source = CGImageSourceCreateIncremental(options)
                CGImageSourceUpdateData(source, data as CFData, false)
            } else {
                guard let image = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
                source = image
            }
        }

        public var type: String? { CGImageSourceGetType(source) as String? }
        public var count: Int { CGImageSourceGetCount(source) }
        public var complete: Bool { CGImageSourceGetStatus(source) == .statusComplete }

        public func frame(at index: Int) -> (width: Int, height: Int, orientation: Int, depth: Int, properties: [String: Any])? {
            guard let raw = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any],
                  let width = raw[kCGImagePropertyPixelWidth as String] as? Int,
                  let height = raw[kCGImagePropertyPixelHeight as String] as? Int else { return nil }
            return (width, height, raw[kCGImagePropertyOrientation as String] as? Int ?? 1, raw[kCGImagePropertyDepth as String] as? Int ?? 16, raw)
        }

        public func image(at index: Int, thumbnail: Int?, transform: Bool, subsample: Int, cache: Bool) -> CGImage? {
            guard let thumbnail else { return CGImageSourceCreateImageAtIndex(source, index, [kCGImageSourceShouldCache: cache] as CFDictionary) }
            var settings: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: transform, kCGImageSourceThumbnailMaxPixelSize: thumbnail, kCGImageSourceShouldCache: cache]
            if subsample > 1 { settings[kCGImageSourceSubsampleFactor] = subsample }
            return CGImageSourceCreateThumbnailAtIndex(source, index, settings as CFDictionary)
        }
        public func evict(_ index: Int) { CGImageSourceRemoveCacheAtIndex(source, index) }
    }

    public static func image(width: Int, height: Int, space: CGColorSpace, _ layout: MacRasterLayout = .rgba, bytesPerRow: Int = 0, draw: (CGContext) -> Void) -> CGImage? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: layout.bits, bytesPerRow: bytesPerRow, space: space, bitmapInfo: layout.info) else { return nil }
        draw(context)
        return context.makeImage()
    }

    public static func draw(_ text: String, font: String, size: CGFloat, at position: CGPoint, in context: CGContext) {
        let attributes = [kCTFontAttributeName: CTFontCreateWithName(font as CFString, size, nil), kCTForegroundColorAttributeName: CGColor(gray: 0, alpha: 1)] as CFDictionary
        guard let string = CFAttributedStringCreate(nil, text as CFString, attributes) else { return }
        context.textPosition = position
        CTLineDraw(CTLineCreateWithAttributedString(string), context)
    }

    public static func surfaceID(_ surface: IOSurfaceRef) -> UInt32 { IOSurfaceGetID(surface) }

    public static func image(surface: SurfaceBytes.Buffer, space: CGColorSpace = CGColorSpaceCreateDeviceRGB()) -> CGImage? {
        guard let provider = SurfaceBytes.dataProvider(surface, count: surface.bytesPerRow * surface.height) else { return nil }
        return image(provider: provider, width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow, bgra: surface.pixelFormat == 0x42475241, space: space)
    }

    public static func image(pixels: NSData, offset: Int = 0, width: Int, height: Int, bytesPerRow: Int, bgra: Bool = false, space: CGColorSpace = CGColorSpaceCreateDeviceRGB()) -> CGImage? {
        guard width > 0, height > 0, bytesPerRow >= width * 4, offset >= 0, offset <= pixels.length,
              bytesPerRow <= (pixels.length - offset) / height else { return nil }
        let data = Data(referencing: pixels)
        guard let provider = CGDataProvider(data: data[offset ..< offset + bytesPerRow * height] as CFData) else { return nil }
        return image(provider: provider, width: width, height: height, bytesPerRow: bytesPerRow, bgra: bgra, space: space)
    }

    private static func image(provider: CGDataProvider, width: Int, height: Int, bytesPerRow: Int, bgra: Bool, space: CGColorSpace) -> CGImage? {
        let info = bgra ? CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: space, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

public extension SurfaceBytes {
    static func alignedRow(bytes: Int) -> Int {
        IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, bytes)
    }

    static func make(width: Int, height: Int, bytesPerElement: Int, bytesPerRow: Int, pixelFormat: UInt32) -> Buffer? {
        IOSurface(properties: [.width: width, .height: height, .bytesPerElement: bytesPerElement, .bytesPerRow: bytesPerRow, .pixelFormat: pixelFormat])
    }

    @discardableResult
    static func write(source: NSData, offset: Int, to surface: Buffer, at targetOffset: Int, count: Int) -> Bool {
        guard offset >= 0, targetOffset >= 0, count >= 0, offset <= source.length, count <= source.length - offset,
              contains(surface, offset: targetOffset, count: count) else { return false }
        return BMSurfaceWrite(surface as IOSurfaceRef, targetOffset, source as CFData, offset, count)
    }

    @discardableResult
    static func writeRows(source: NSData, offset: Int, sourceRow: Int, activeRow: Int, height: Int, to surface: Buffer, at targetOffset: Int, targetRow: Int) -> Bool {
        guard offset >= 0, targetOffset >= 0, activeRow > 0, height > 0, sourceRow >= activeRow, targetRow >= activeRow,
              offset <= source.length, sourceRow <= (source.length - offset) / height,
              targetOffset <= surface.allocationSize, targetRow <= (surface.allocationSize - targetOffset) / height else { return false }
        return BMSurfaceWriteRows(surface as IOSurfaceRef, targetOffset, targetRow, source as CFData, offset, sourceRow, activeRow, height)
    }

    static func pixelBuffer(_ surface: Buffer, attributes: [String: Any]? = nil) -> CVPixelBuffer? {
        BMPixelBufferCreateWithSurface(surface, attributes as CFDictionary?)
    }

    @available(macOS 10.15, *)
    static func recognitionPixelBuffer(_ surface: Buffer) -> CVPixelBuffer? {
        guard surface.pixelFormat == kCVPixelFormatType_32RGBA || surface.pixelFormat == kCVPixelFormatType_32BGRA,
              let buffer = pixelBuffer(surface),
              CVPixelBufferGetWidth(buffer) == surface.width, CVPixelBufferGetHeight(buffer) == surface.height,
              CVPixelBufferGetBytesPerRow(buffer) == surface.bytesPerRow, CVPixelBufferGetPixelFormatType(buffer) == surface.pixelFormat else { return nil }
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, CGColorSpaceCreateDeviceRGB(), .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferAlphaChannelModeKey, kCVImageBufferAlphaChannelMode_PremultipliedAlpha, .shouldPropagate)
        return buffer
    }
}

public extension CGImage {
    func bytes(in space: CGColorSpace, _ layout: MacRasterLayout = .rgba, size: (width: Int, height: Int)? = nil, bytesPerRow: Int? = nil, prefix: Data? = nil, limit: Int) -> Data? {
        let (width, height) = size ?? (self.width, self.height)
        let packed = width.multipliedReportingOverflow(by: layout.bits / 2)
        guard !packed.overflow else { return nil }
        return HeapBytes.render(prefix: prefix, width: width, height: height, bitsPerComponent: layout.bits, bytesPerRow: bytesPerRow ?? packed.partialValue, space: space, bitmapInfo: layout.info, limit: limit) { context in
            context.setBlendMode(.copy)
            if size != nil { context.interpolationQuality = .high }
            context.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
    }

    func visitStrips(of rows: Int, in space: CGColorSpace, _ visit: (CFData) -> Bool) -> Bool {
        let row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4)
        guard let scratch = IOSurface(properties: [.width: width, .height: rows, .bytesPerElement: 4, .bytesPerRow: row, .pixelFormat: 0x52474241]), SurfaceBytes.zero(scratch),
              let context = SurfaceBytes.context(scratch, width: width, height: rows, bytesPerRow: row, space: space, bitmapInfo: MacRasterLayout.rgba.info) else { return false }
        context.setBlendMode(.copy)
        return stride(from: 0, to: height, by: rows).allSatisfy { top in
            context.draw(self, in: CGRect(x: 0, y: top + rows - height, width: width, height: height))
            return BMSurfaceCreateBytesNoCopy(scratch as IOSurfaceRef, 0, row * min(rows, height - top), false).map(visit) ?? false
        }
    }
}

public extension SurfaceBytes {
    static let bgraAllocationAlignment: Int? = IOSurface(properties: [.width: 16, .height: 1, .bytesPerElement: 4, .bytesPerRow: 64, .pixelFormat: 0x42475241]) == nil ? nil : NSPageSize()

    static func withBGRASurface<T>(width: Int, height: Int, bytesPerRow: Int, limit: Int, validate: (IOSurface) -> Bool, draw: (IOSurface) -> T) -> T? {
        guard width > 0, height > 0, width <= bytesPerRow / 4, bytesPerRow <= limit / height,
              let surface = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .bytesPerRow: bytesPerRow, .pixelFormat: 0x42475241]),
              surface.allocationSize <= limit, validate(surface), surface.lock(options: [], seed: nil) == kIOReturnSuccess else { return nil }
        defer { surface.unlock(options: [], seed: nil) }
        return draw(surface)
    }

    static func context(_ surface: IOSurface, offset: Int = 0, width: Int, height: Int, bitsPerComponent: Int = 8, bytesPerRow: Int, space: CGColorSpace, bitmapInfo: UInt32) -> CGContext? {
        guard offset >= 0, width > 0, height > 0, bitsPerComponent > 0, bytesPerRow > 0 else { return nil }
        return BMSurfaceCreateBitmapContext(surface as IOSurfaceRef, offset, width, height, bitsPerComponent, bytesPerRow, space, bitmapInfo)
    }

    static func draw(_ image: CGImage, in surface: IOSurface, space: CGColorSpace, _ layout: MacRasterLayout) -> Bool {
        let width = surface.width, height = surface.height, row = surface.bytesPerRow, active = width * 4, end = row * height
        guard active <= row, let context = context(surface, width: width, height: height, bytesPerRow: row, space: space, bitmapInfo: layout.info) else { return false }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard active == row || (0 ..< height).allSatisfy({ zero(surface, offset: $0 * row + active, count: row - active) }) else { return false }
        return surface.allocationSize == end || zero(surface, offset: end, count: surface.allocationSize - end)
    }
}

public extension HeapBytes {
    static func render(prefix: Data? = nil, width: Int, height: Int, bitsPerComponent: Int = 8, bytesPerRow: Int, space: CGColorSpace, bitmapInfo: UInt32, limit: Int, draw: (CGContext) -> Bool) -> Data? {
        guard width > 0, height > 0, bitsPerComponent > 0, bytesPerRow > 0, limit > 0 else { return nil }
        return BMBytesRender(prefix as CFData?, width, height, bitsPerComponent, bytesPerRow, space, bitmapInfo, limit, draw) as Data?
    }
}
