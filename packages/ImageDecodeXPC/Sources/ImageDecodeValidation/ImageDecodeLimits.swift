import Foundation

public enum ImageDecodeFormat: Int, CaseIterable {
    case automatic
    case webP
    case svg
    case svgNano
    case svgPrepared
    case svgSlots
    case pluginPNG
    case pluginJPEG
    case stickerThumbnail

    public var pluginImageType: String? {
        switch self {
        case .pluginPNG: return "public.png"
        case .pluginJPEG: return "public.jpeg"
        default: return nil
        }
    }

    public func permitsPluginImageData(_ data: Data) -> Bool {
        guard data.count <= ImageDecodeLimits.maximumPluginImageBytes else { return false }
        switch self {
        case .pluginPNG: return data.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])
        case .pluginJPEG: return data.starts(with: [0xff, 0xd8, 0xff])
        default: return false
        }
    }
}

public enum ImageDecodeNamedColorSpace: Int, CaseIterable {
    case sRGB = 1
    case displayP3
    case adobeRGB1998
    case itur2020
    case extendedLinearSRGB

    public var bitsPerComponent: Int { self == .sRGB ? 8 : 16 }
    public var bytesPerPixel: Int { self == .sRGB ? 4 : 8 }
}

public enum ImageDecodeLimits {
    public static let maximumPluginImageBytes = 512 * 1024
    public static let maximumPluginImageSide = 1024
    public static let bundleName = "ImageDecodeService.xpc"
    public static let maximumInputBytes = 64 * 1024 * 1024
    public static let maximumOutputBytes = 64 * 1024 * 1024
    public static let maximumColorSpaceBytes = 1024 * 1024
    public static let maximumSide = 8192
    public static let maximumSourcePixels = 100_000_000
    public static let maximumFrames = 4096
    public static let maximumQueued = 128
    public static let maximumPending = 16
    public static let maximumPendingBytes = 128 * 1024 * 1024
    public static let maximumMainThreadLookupBytes = 256 * 1024
    public static let timeout: TimeInterval = 6
    public static let watchdog: TimeInterval = 5

    public static func validSource(width: Int, height: Int) -> Bool {
        guard width > 0, height > 0, width <= 65536, height <= 65536 else { return false }
        let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
        return !overflow && pixels <= maximumSourcePixels
    }

    public static func validOutput(width: Int, height: Int, bytesPerPixel: Int = 4) -> Bool {
        guard bytesPerPixel == 4 || bytesPerPixel == 8,
              width > 0, height > 0, width <= maximumSide, height <= maximumSide else { return false }
        let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
        return !overflow && pixels <= maximumOutputBytes / bytesPerPixel
    }

    public static func validFrameCount(_ count: Int) -> Bool {
        return count > 0 && count <= maximumFrames
    }

    public static func validFrame(_ index: Int, count: Int) -> Bool {
        return validFrameCount(count) && index >= 0 && index < count
    }

    public static func validPixels(width: Int, height: Int, bytesPerPixel: Int = 4, rowBytes: Int, byteCount: Int, maximumPixelSize: Int = maximumSide) -> Bool {
        guard validOutput(width: width, height: height, bytesPerPixel: bytesPerPixel),
              maximumPixelSize > 0, maximumPixelSize <= maximumSide,
              width <= maximumPixelSize, height <= maximumPixelSize else { return false }
        let (packedBytes, packedOverflow) = width.multipliedReportingOverflow(by: bytesPerPixel)
        let (maximumRowBytes, rowLimitOverflow) = packedBytes.addingReportingOverflow(4096)
        guard !packedOverflow, !rowLimitOverflow,
              rowBytes >= packedBytes, rowBytes <= maximumRowBytes, rowBytes % bytesPerPixel == 0 else { return false }
        let (expected, totalOverflow) = rowBytes.multipliedReportingOverflow(by: height)
        return !totalOverflow && byteCount <= maximumOutputBytes && byteCount == expected
    }

    public static func validSurfaceGeometry(width: Int, height: Int, bytesPerPixel: Int = 4, rowBytes: Int, allocationSize: Int, planeCount: Int = 0, pixelFormat: UInt32 = 0x42475241, maximumPixelSize: Int = maximumSide) -> Bool {
        guard bytesPerPixel == 4, pixelFormat == 0x42475241, planeCount == 0,
              validOutput(width: width, height: height, bytesPerPixel: bytesPerPixel),
              maximumPixelSize > 0, maximumPixelSize <= maximumSide,
              width <= maximumPixelSize, height <= maximumPixelSize else { return false }
        let (packedBytes, packedOverflow) = width.multipliedReportingOverflow(by: bytesPerPixel)
        let (maximumRowBytes, rowLimitOverflow) = packedBytes.addingReportingOverflow(4096)
        guard !packedOverflow, !rowLimitOverflow,
              rowBytes >= packedBytes, rowBytes <= maximumRowBytes, rowBytes % bytesPerPixel == 0 else { return false }
        let (required, totalOverflow) = rowBytes.multipliedReportingOverflow(by: height)
        return !totalOverflow && allocationSize >= required && allocationSize <= maximumOutputBytes
    }
}
