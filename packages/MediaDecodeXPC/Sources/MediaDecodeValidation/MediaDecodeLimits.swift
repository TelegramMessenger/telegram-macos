import Foundation
import TelegramRust

public struct MediaDecodePlane {
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let bytesPerElement: Int
    public let offset: Int

    public init(width: Int, height: Int, bytesPerRow: Int, bytesPerElement: Int, offset: Int) {
        self.width = width; self.height = height; self.bytesPerRow = bytesPerRow
        self.bytesPerElement = bytesPerElement; self.offset = offset
    }
}

public enum MediaDecodeLimits {
    public static let maximumInputBytes: Int64 = 68_719_476_736
    public static let maximumPictureSide: Int32 = 2048
    public static let maximumStreams = 64
    public static let audioReservedStreams = 4

    public static func admits(audio: Bool, streams: Int, audioStreams: Int, maximum: Int = maximumStreams, reservedForAudio: Int = audioReservedStreams) -> Bool {
        streams < maximum && (audio || streams - audioStreams < maximum - reservedForAudio)
    }
    public static let maximumSide = 8192
    public static let maximumPixels = 4096 * 4096
    public static let maximumSurfaceBytes = 128 * 1024 * 1024
    public static let audioCapacity = 1024 * 1024
    public static let maximumMetadataStringBytes = 4096
    public static let maximumArtworkBytes = 24 * 1024 * 1024
    public static let maximumTimeSeconds = Int64(Int32.max)
    public static func acceptsTime(value: Int64, timescale: Int64) -> Bool {
        guard timescale > 0, timescale <= Int32.max else { return false }
        let bound = maximumTimeSeconds * timescale
        return value >= -bound && value <= bound
    }

    public static let watchdog: TimeInterval = 8
    public static let timeout: TimeInterval = 10

    public static func validDimensions(width: Int, height: Int) -> Bool {
        return width > 0 && height > 0 && width <= maximumSide && height <= maximumSide && width <= maximumPixels / height
    }

    public static func validPlane(width: Int, height: Int, bytesPerRow: Int, bytesPerElement: Int, offset: Int, allocationSize: Int) -> Bool {
        guard width > 0, width <= maximumSide, height > 0, height <= maximumSide,
              bytesPerElement > 0, bytesPerElement <= 4, bytesPerRow > 0,
              allocationSize > 0, allocationSize <= maximumSurfaceBytes, offset >= 0, offset < allocationSize else { return false }
        let minimumRow = width.multipliedReportingOverflow(by: bytesPerElement)
        let length = bytesPerRow.multipliedReportingOverflow(by: height)
        return !minimumRow.overflow && !length.overflow && bytesPerRow >= minimumRow.partialValue && length.partialValue <= allocationSize - offset
    }

    public static func validPlanes(_ planes: [MediaDecodePlane], width: Int, height: Int, alpha: Bool, bytesPerSample: Int, allocationSize: Int) -> Bool {
        let expected = alpha ? 3 : 2
        guard planes.count == expected else { return false }
        var args = SIMD32<Int64>()
        args[0] = Int64(width); args[1] = Int64(height); args[2] = alpha ? 1 : 0; args[3] = Int64(bytesPerSample); args[4] = Int64(allocationSize)
        for index in 0 ..< expected {
            let base = 5 + index * 5, p = planes[index]
            args[base] = Int64(p.width); args[base + 1] = Int64(p.height); args[base + 2] = Int64(p.bytesPerRow); args[base + 3] = Int64(p.bytesPerElement); args[base + 4] = Int64(p.offset)
        }
        var ok: UInt8 = 0
        return telegram_media_valid_planes(UInt64(expected), &args, (5 + expected * 5) * 8, &ok, 1) == TELEGRAM_RUST_DONE && ok != 0
    }
}
