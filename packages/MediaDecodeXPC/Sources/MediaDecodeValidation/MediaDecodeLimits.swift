import Foundation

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
        guard validDimensions(width: width, height: height), bytesPerSample == 1 || bytesPerSample == 2, planes.count == (alpha ? 3 : 2) else { return false }
        var ranges: [Range<Int>] = []
        for (index, plane) in planes.enumerated() {
            let chroma = index == 1
            guard plane.width == (chroma ? (width + 1) / 2 : width), plane.height == (chroma ? (height + 1) / 2 : height),
                  plane.bytesPerElement == (chroma ? bytesPerSample * 2 : bytesPerSample),
                  validPlane(width: plane.width, height: plane.height, bytesPerRow: plane.bytesPerRow, bytesPerElement: plane.bytesPerElement, offset: plane.offset, allocationSize: allocationSize) else { return false }
            let range = plane.offset ..< plane.offset + plane.bytesPerRow * plane.height
            guard ranges.allSatisfy({ !$0.overlaps(range) }) else { return false }
            ranges.append(range)
        }
        return true
    }
}
