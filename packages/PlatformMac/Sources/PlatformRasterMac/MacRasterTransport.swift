import CoreGraphics
import Foundation
import IOSurface

public typealias MacTransportImage = CGImage
public typealias MacTransportColorSpace = CGColorSpace
public typealias MacTransportSurface = IOSurface

public extension MacRaster {
    static let transportSRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    static let transportDisplayP3 = CGColorSpace(name: CGColorSpace.displayP3)!
    static let transportAdobeRGB1998 = CGColorSpace(name: CGColorSpace.adobeRGB1998)!
    static let transportITUR2020 = CGColorSpace(name: CGColorSpace.itur_2020)!
    static let transportExtendedLinearSRGB = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!

    static func transportColorSpace(iccData: Data) -> MacTransportColorSpace? {
        CGColorSpace(iccData: iccData as CFData)
    }

    static func transportAlignedRow(_ bytes: Int) -> Int {
        IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, bytes)
    }

    static func transportClearSurfaceValues(_ surface: MacTransportSurface) {
        IOSurfaceRemoveAllValues(surface)
    }

    static func transportImage(
        width: Int,
        height: Int,
        bitsPerComponent: Int,
        bitsPerPixel: Int,
        bytesPerRow: Int,
        space: MacTransportColorSpace,
        bitmapInfo: CGBitmapInfo,
        provider: CGDataProvider
    ) -> MacTransportImage? {
        CGImage(
            width: width,
            height: height,
            bitsPerComponent: bitsPerComponent,
            bitsPerPixel: bitsPerPixel,
            bytesPerRow: bytesPerRow,
            space: space,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}
