import Foundation

public enum ImageDecodeFormat: Int {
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

public enum ImageDecodeLimits {
    public static let maximumPluginImageBytes = 512 * 1024
    public static let maximumPluginImageSide = 1024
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
    public static let maximumPropertyNodes = 4096
    public static let maximumPropertyDepth = 6
    public static let timeout: TimeInterval = 6
    public static let workerCount = min(8, max(2, ProcessInfo.processInfo.processorCount / 2))

    public static func validSource(width: Int, height: Int) -> Bool {
        return width > 0 && height > 0 && width <= 65536 && height <= 65536 && width * height <= maximumSourcePixels
    }

    public static func validOutput(width: Int, height: Int, bytesPerPixel: Int = 4) -> Bool {
        return (bytesPerPixel == 4 || bytesPerPixel == 8) && width > 0 && height > 0 && width <= maximumSide && height <= maximumSide && width * height <= maximumOutputBytes / bytesPerPixel
    }

    public static func validFrameCount(_ count: Int) -> Bool {
        return count > 0 && count <= maximumFrames
    }

    public static func validFrame(_ index: Int, count: Int) -> Bool {
        return validFrameCount(count) && index >= 0 && index < count
    }

    public static func needsThumbnail(width: Int, height: Int, requested: Int, thumbnail: Bool) -> Bool {
        thumbnail || max(width, height) > requested || !validOutput(width: width, height: height)
    }

    public static func scaledSize(width: Int, height: Int, maximum: Int) -> (width: Int, height: Int) {
        let ratio = min(1, Double(maximum) / Double(max(width, height)))
        return (max(1, Int(Double(width) * ratio)), max(1, Int(Double(height) * ratio)))
    }

    public static func validPixels(width: Int, height: Int, bytesPerPixel: Int = 4, rowBytes: Int, byteCount: Int, maximumPixelSize: Int = maximumSide) -> Bool {
        guard validOutput(width: width, height: height, bytesPerPixel: bytesPerPixel), width <= maximumPixelSize, height <= maximumPixelSize else { return false }
        let packedBytes = width * bytesPerPixel
        guard rowBytes >= packedBytes, rowBytes <= packedBytes + 4096, rowBytes % bytesPerPixel == 0 else { return false }
        let (expected, overflow) = rowBytes.multipliedReportingOverflow(by: height)
        return !overflow && byteCount <= maximumOutputBytes && byteCount == expected
    }
}

extension ImageDecodeLimits {
    public static func validReplyPayload(byteCount: Int, hasSurface: Bool) -> Bool {
        (0 ... maximumOutputBytes).contains(byteCount) && (!hasSurface || byteCount == 0)
    }

    public static func validSurface(width: Int, height: Int, pixelFormat: UInt32, bytesPerElement: Int,
                                    planeCount: Int, rowBytes: Int, allocationSize: Int) -> Bool {
        guard validOutput(width: width, height: height), pixelFormat == 0x42475241, bytesPerElement == 4, planeCount == 0,
              rowBytes >= width * 4, rowBytes <= width * 4 + 4096, rowBytes % 4 == 0 else { return false }
        return allocationSize >= rowBytes * height && allocationSize <= maximumOutputBytes
    }
}
