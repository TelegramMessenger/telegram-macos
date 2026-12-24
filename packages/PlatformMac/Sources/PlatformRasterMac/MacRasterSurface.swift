import BoundedMemory
import CoreGraphics
import Foundation
import IOSurface

public typealias MacRasterImage = CGImage
public typealias MacRasterColorSpace = CGColorSpace
public typealias MacRasterSurface = IOSurface

public extension MacRaster {
    static let sRGBColorSpace: MacRasterColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    static let deviceRGBColorSpace: MacRasterColorSpace = CGColorSpaceCreateDeviceRGB()

    static let standardColorSpaces: [MacRasterColorSpace] = {
        var names: [CFString] = [CGColorSpace.sRGB, CGColorSpace.linearSRGB, CGColorSpace.extendedSRGB, CGColorSpace.extendedLinearSRGB, CGColorSpace.displayP3]
        if #available(macOS 10.14.3, *) {
            names.append(CGColorSpace.extendedLinearDisplayP3)
        }
        return [deviceRGBColorSpace] + names.compactMap { CGColorSpace(name: $0) }
    }()

    static func mainDisplayColorSpace() -> MacRasterColorSpace {
        CGDisplayCopyColorSpace(CGMainDisplayID())
    }

    static func colorSpace(named name: String) -> MacRasterColorSpace? {
        CGColorSpace(name: name as CFString)
    }

    static func colorSpace(iccData data: Data) -> MacRasterColorSpace? {
        CGColorSpace(iccData: data as CFData)
    }

    static func isDrawableRGB(_ space: MacRasterColorSpace) -> Bool {
        guard space.model == .rgb, space.numberOfComponents == 3, !CGColorSpaceUsesExtendedRange(space) else { return false }
        return HeapBytes.render(width: 1, height: 1, bytesPerRow: 4, space: space, bitmapInfo: MacRasterLayout.rgba.info, limit: 4) { _ in true } != nil
    }

    static func alignedSurfaceRow(bytes: Int) -> Int {
        IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, bytes)
    }

    static func makeSurface(width: Int, height: Int, bytesPerElement: Int, bytesPerRow: Int, pixelFormat: UInt32) -> MacRasterSurface? {
        IOSurface(properties: [.width: width, .height: height, .bytesPerElement: bytesPerElement, .bytesPerRow: bytesPerRow, .pixelFormat: pixelFormat])
    }

    static func makeImage(width: Int, height: Int, bitsPerComponent: Int = 8, bitsPerPixel: Int = 32, bytesPerRow: Int, space: MacRasterColorSpace, bitmapInfo: UInt32, provider: CGDataProvider, shouldInterpolate: Bool = true, intent: CGColorRenderingIntent = .defaultIntent) -> MacRasterImage? {
        CGImage(width: width, height: height, bitsPerComponent: bitsPerComponent, bitsPerPixel: bitsPerPixel, bytesPerRow: bytesPerRow, space: space, bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo), provider: provider, decode: nil, shouldInterpolate: shouldInterpolate, intent: intent)
    }

    static func writeSurface(_ surface: MacRasterSurface, offset: Int, data: NSData, sourceOffset: Int, count: Int) -> Bool {
        BMSurfaceWrite(surface as IOSurfaceRef, offset, data as CFData, sourceOffset, count)
    }

    static func writeSurfaceRows(_ surface: MacRasterSurface, offset: Int, targetRow: Int, data: NSData, sourceOffset: Int, sourceRow: Int, activeRow: Int, height: Int) -> Bool {
        BMSurfaceWriteRows(surface as IOSurfaceRef, offset, targetRow, data as CFData, sourceOffset, sourceRow, activeRow, height)
    }
}
