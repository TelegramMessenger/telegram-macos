import BoundedMemory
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
    public static let readableImageTypes = CGImageSourceCopyTypeIdentifiers() as? [String] ?? []

    public static func restrictImageFormats(to types: [String]) -> Bool {
        guard #available(macOS 14.2, *) else { return false }
        return CGImageSourceSetAllowableTypes(types as CFArray) == noErr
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
