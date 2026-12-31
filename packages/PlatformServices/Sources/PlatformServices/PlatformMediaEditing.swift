import Foundation

public typealias PlatformCancellable = PlatformObservation

public struct PlatformMediaRange: Equatable {
    public var start: Double
    public var duration: Double

    public init(start: Double, duration: Double) {
        self.start = start
        self.duration = duration
    }

    public init(start: Double, end: Double) {
        self.start = start
        self.duration = max(0, end - start)
    }

    public var end: Double { start + duration }

    public func intersection(_ other: PlatformMediaRange) -> PlatformMediaRange {
        PlatformMediaRange(start: max(start, other.start), end: min(end, other.end))
    }
}

public struct PlatformMediaInfo: Equatable {
    public let duration: Double
    public let videoStart: Double
    public let videoDuration: Double
    public let orientedSize: CGSize
    public let hasVideo: Bool
    public let hasAudio: Bool
    public let audioStart: Double
    public let audioDuration: Double
    var unreadableSounds: [PlatformMediaRange] = []
    public let title: String?
    public let locationStrings: [String]

    public var videoEnd: Double { videoStart + videoDuration }
    public var audioEnd: Double { audioStart + audioDuration }

    public func hasAudio(from start: Double, to end: Double) -> Bool {
        let clip = MediaSpan(MediaTicks(edit: max(0, start)), min(MediaTicks(seconds: duration), MediaTicks(edit: end)))
        if !unreadableSounds.isEmpty { return unreadableSounds.contains { clip.clipped(to: MediaSpan(track: $0)).duration > .zero } }
        guard hasAudio, audioDuration > 0 else { return hasAudio }
        let first = MediaTicks(seconds: audioStart)
        return clip.clipped(to: MediaSpan(first, first + MediaTicks(seconds: audioDuration))).duration > .zero
    }

    public init(duration: Double, videoStart: Double = 0, videoDuration: Double = 0, orientedSize: CGSize = CGSize(width: 0, height: 0),
                hasVideo: Bool = false, hasAudio: Bool = false, audioStart: Double = 0, audioDuration: Double = 0,
                title: String? = nil, locationStrings: [String] = []) {
        self.duration = duration
        self.videoStart = videoStart
        self.videoDuration = videoDuration
        self.orientedSize = orientedSize
        self.hasVideo = hasVideo
        self.hasAudio = hasAudio
        self.audioStart = audioStart
        self.audioDuration = audioDuration
        self.title = title
        self.locationStrings = locationStrings
    }

    public static func == (lhs: PlatformMediaInfo, rhs: PlatformMediaInfo) -> Bool {
        lhs.duration == rhs.duration && lhs.videoStart == rhs.videoStart && lhs.videoDuration == rhs.videoDuration &&
        lhs.orientedSize.width == rhs.orientedSize.width && lhs.orientedSize.height == rhs.orientedSize.height &&
        lhs.hasVideo == rhs.hasVideo && lhs.hasAudio == rhs.hasAudio &&
        lhs.audioStart == rhs.audioStart && lhs.audioDuration == rhs.audioDuration && lhs.unreadableSounds == rhs.unreadableSounds &&
        lhs.title == rhs.title && lhs.locationStrings == rhs.locationStrings
    }
}

public struct PlatformMediaTrackInfo: Equatable {
    public let trackID: Int32
    public let preferredTransform: AffineTransform
    public let naturalSize: CGSize
    public let timeRange: PlatformMediaRange

    public init(trackID: Int32, preferredTransform: AffineTransform, naturalSize: CGSize, timeRange: PlatformMediaRange) {
        self.trackID = trackID
        self.preferredTransform = preferredTransform
        self.naturalSize = naturalSize
        self.timeRange = timeRange
    }

    public static func == (lhs: PlatformMediaTrackInfo, rhs: PlatformMediaTrackInfo) -> Bool {
        lhs.trackID == rhs.trackID && lhs.preferredTransform == rhs.preferredTransform &&
        lhs.naturalSize.width == rhs.naturalSize.width && lhs.naturalSize.height == rhs.naturalSize.height &&
        lhs.timeRange == rhs.timeRange
    }
}

public enum PlatformMediaExportFileType {
    case mp4
    case mov
}

public enum PlatformMediaSource {
    case url(URL)
    case composition(PlatformVideoComposition)
}

public protocol PlatformVideoComposition: AnyObject {
    var duration: Double { get }
    var renderSize: CGSize { get }
    var hasAudio: Bool { get }
    func withAudioVolumes(muted: Bool, trackVolumes: [Int32: Float]) -> PlatformVideoComposition
}

public protocol PlatformVideoCompositionBuilder: AnyObject {
    func insertVideo(from source: PlatformMediaSource, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?, preserveTransform: Bool) -> PlatformMediaTrackInfo?
    func insertAudio(from source: PlatformMediaSource, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?) -> Int32?
    func insertAllAudio(from source: PlatformMediaSource, range: PlatformMediaRange?, at destination: Double) -> [Int32]
    func applyPictureFilter(renderSize: CGSize?, frameDuration: (value: Int64, timescale: Int32)?, renderer: PlatformPictureRenderer?, _ render: @escaping (PlatformPicture, Double) -> PlatformPicture)
    func applyCustomCompositor(renderSize: CGSize, frameDuration: (value: Int64, timescale: Int32), instructions: [(range: PlatformMediaRange, trackIDs: [Int32], render: (Double, (Int32) -> PlatformPicture?) -> PlatformPicture?)])
    func build() -> PlatformVideoComposition
}

public extension PlatformVideoCompositionBuilder {
    func insertVideo(from url: URL, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?, preserveTransform: Bool = false) -> PlatformMediaTrackInfo? {
        insertVideo(from: .url(url), range: range, at: destination, intoTrack: trackID, preserveTransform: preserveTransform)
    }

    func insertAudio(from url: URL, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?) -> Int32? {
        insertAudio(from: .url(url), range: range, at: destination, intoTrack: trackID)
    }

    func insertVideo(from composition: PlatformVideoComposition, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?, preserveTransform: Bool = false) -> PlatformMediaTrackInfo? {
        insertVideo(from: .composition(composition), range: range, at: destination, intoTrack: trackID, preserveTransform: preserveTransform)
    }

    func insertAudio(from composition: PlatformVideoComposition, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?) -> Int32? {
        insertAudio(from: .composition(composition), range: range, at: destination, intoTrack: trackID)
    }

    func insertAllAudio(from url: URL, range: PlatformMediaRange?, at destination: Double) -> [Int32] {
        insertAllAudio(from: .url(url), range: range, at: destination)
    }
}

public enum PlatformMovieResult { case finished, failed, cancelled }

public struct PlatformMovieFrame {
    public let image: PlatformImage
    public let seconds: Double

    public init(image: PlatformImage, seconds: Double) { (self.image, self.seconds) = (image, seconds) }
}

public protocol PlatformMediaEditing: AnyObject {
    func makeCompositionPlayer() -> PlatformMediaPlayer?
    func trimmedVideo(url: URL, start: Double, end: Double, includeAudio: Bool) -> PlatformVideoComposition?
    func trimmedVideo(url: URL, start: Double, end: Double, includeAudio: Bool, isCancelled: @escaping () -> Bool) -> PlatformVideoComposition?
    func makeSampleReader(for composition: PlatformVideoComposition, audioChannels: Int) -> PlatformMediaSampleReader?
    func passthroughSize(_ display: CGSize) -> CGSize
    func passthrough(_ composition: PlatformVideoComposition, to url: URL, completion: @escaping (URL?) -> Void) -> PlatformCancellable
    func transcode(_ composition: PlatformVideoComposition, to url: URL, videoBitRate: Int, audio: PlatformAACEncoderConfiguration, completion: @escaping (Bool) -> Void) -> PlatformCancellable
    func inspect(url: URL) -> PlatformMediaInfo?
    func inspect(url: URL, forTrimming: Bool) -> PlatformMediaInfo?
    func frame(of source: PlatformMediaSource, at seconds: Double, maximumSize: CGSize, tolerance: Double) -> PlatformImage?
    func frame(of source: PlatformMediaSource, at seconds: Double, maximumSize: CGSize, tolerance: Double, for export: PlatformVideoComposition?, isCancelled: @escaping () -> Bool) -> PlatformImage?
    func readMonoPCM16(url: URL, sampleRate: Int, handler: (_ bytes: [UInt8], _ timestampSeconds: Double) -> Void)
    func writeStillVideo(image: PlatformImage, size: CGSize, duration: Double, fps: Int32, to url: URL, completion: @escaping (Bool) -> Void) -> PlatformCancellable
    func writeMovie(frames count: Int, size: CGSize, to url: URL, isCancelled: @escaping () -> Bool, frame: (Int) -> PlatformMovieFrame?) -> PlatformMovieResult
    func makeCompositionBuilder() -> PlatformVideoCompositionBuilder
    func makePictureComposition(of source: PlatformMediaSource, renderSize: CGSize?, frameDuration: (value: Int64, timescale: Int32)?, renderer: PlatformPictureRenderer?, _ render: @escaping (PlatformPicture, Double) -> PlatformPicture) -> PlatformVideoComposition
    func export(_ source: PlatformMediaSource, to url: URL, fileType: PlatformMediaExportFileType, timeRange: PlatformMediaRange?, optimizeForNetwork: Bool, completion: @escaping (Bool) -> Void) -> PlatformCancellable
    func generateThumbnails(of source: PlatformMediaSource, size: CGSize, times: [Double], reply: @escaping (_ index: Int, _ time: Double, _ image: PlatformImage?) -> Void) -> PlatformCancellable
}

public extension PlatformMediaEditing {
    func passthroughSize(_ display: CGSize) -> CGSize { display }

    func inspect(url: URL, forTrimming _: Bool) -> PlatformMediaInfo? { inspect(url: url) }

    func trimmedVideo(url: URL, start: Double, end: Double, includeAudio: Bool, isCancelled: @escaping () -> Bool) -> PlatformVideoComposition? {
        isCancelled() ? nil : trimmedVideo(url: url, start: start, end: end, includeAudio: includeAudio)
    }

    func frame(of source: PlatformMediaSource, at seconds: Double, maximumSize: CGSize, tolerance: Double, for _: PlatformVideoComposition?, isCancelled: @escaping () -> Bool) -> PlatformImage? {
        isCancelled() ? nil : frame(of: source, at: seconds, maximumSize: maximumSize, tolerance: tolerance)
    }
}
