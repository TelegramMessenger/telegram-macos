import Foundation
import TelegramRust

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
        var input = SIMD2<Int64>(Int64(width), Int64(height))
        var valid: UInt8 = 0
        return telegram_image_wire_decode_reply(3, &input, 16, &valid, 1) == TELEGRAM_RUST_DONE && valid != 0
    }

    public static func validOutput(width: Int, height: Int, bytesPerPixel: Int = 4) -> Bool {
        var dimensions = SIMD4<Int64>(Int64(width), Int64(height), Int64(bytesPerPixel), 0)
        var valid: UInt8 = 0
        return telegram_image_wire_decode_reply(3, &dimensions, 24, &valid, 1) == TELEGRAM_RUST_DONE && valid != 0
    }

    public static func validFrameCount(_ count: Int) -> Bool {
        validFrame(0, count: count)
    }

    public static func validFrame(_ index: Int, count: Int) -> Bool {
        var frame = SIMD2<Int64>(Int64(index), Int64(count))
        var valid: UInt8 = 0
        return telegram_image_wire_decode_reply(4, &frame, 16, &valid, 1) == TELEGRAM_RUST_DONE && valid != 0
    }

    public static func needsThumbnail(width: Int, height: Int, requested: Int, thumbnail: Bool) -> Bool {
        var request = SIMD4<Int64>(Int64(width), Int64(height), Int64(requested), thumbnail ? 1 : 0)
        var needed: UInt8 = 0
        return telegram_image_wire_decode_reply(3, &request, 32, &needed, 1) != TELEGRAM_RUST_DONE || needed != 0
    }

    public static func scaledSize(width: Int, height: Int, maximum: Int) -> (width: Int, height: Int) {
        var request = SIMD4<Int64>(Int64(width), Int64(height), Int64(maximum), 0)
        var size = SIMD2<Int64>()
        guard telegram_image_wire_decode_reply(3, &request, 24, &size, 16) == TELEGRAM_RUST_DONE else { return (0, 0) }
        return (Int(size.x), Int(size.y))
    }

    public static func validPixels(width: Int, height: Int, bytesPerPixel: Int = 4, rowBytes: Int, byteCount: Int, maximumPixelSize: Int = maximumSide) -> Bool {
        var layout = SIMD8<Int64>(Int64(width), Int64(height), Int64(bytesPerPixel), Int64(rowBytes), Int64(byteCount), Int64(maximumPixelSize), 0, 0)
        var valid: UInt8 = 0
        return telegram_image_wire_decode_reply(3, &layout, 48, &valid, 1) == TELEGRAM_RUST_DONE && valid != 0
    }

    public static func validSurface(width: Int, height: Int, pixelFormat: UInt32, bytesPerElement: Int,
                                    planeCount: Int, rowBytes: Int, allocationSize: Int) -> Bool {
        var layout = SIMD8<Int64>(Int64(width), Int64(height), Int64(pixelFormat), Int64(bytesPerElement), Int64(planeCount), Int64(rowBytes), Int64(allocationSize), 0)
        var valid: UInt8 = 0
        return telegram_image_wire_decode_reply(3, &layout, 56, &valid, 1) == TELEGRAM_RUST_DONE && valid != 0
    }
}
