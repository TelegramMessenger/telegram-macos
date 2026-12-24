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
        let lower = max(start, other.start)
        let upper = min(end, other.end)
        return upper > lower ? PlatformMediaRange(start: lower, duration: upper - lower) : PlatformMediaRange(start: lower, duration: 0)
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
    public let title: String?
    public let locationStrings: [String]

    public var videoEnd: Double { videoStart + videoDuration }
    public var audioEnd: Double { audioStart + audioDuration }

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
        lhs.audioStart == rhs.audioStart && lhs.audioDuration == rhs.audioDuration &&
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
    var videoDuration: Double { get }
    var audioDuration: Double? { get }
    var nominalFrameRate: Double { get }
    var renderSize: CGSize { get }
    var hasAudio: Bool { get }
    var audioTrackIDs: [Int32] { get }
    func withAudioVolumes(muted: Bool, trackVolumes: [Int32: Float]) -> PlatformVideoComposition
}

public protocol PlatformVideoCompositionBuilder: AnyObject {
    func insertVideo(from url: URL, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?, preserveTransform: Bool) -> PlatformMediaTrackInfo?
    func insertVideo(from composition: PlatformVideoComposition, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?, preserveTransform: Bool) -> PlatformMediaTrackInfo?
    func insertAudio(from url: URL, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?, preferAAC: Bool) -> Int32?
    func insertAudio(from composition: PlatformVideoComposition, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?, preferAAC: Bool) -> Int32?
    func insertAllAudio(from url: URL, range: PlatformMediaRange?, at destination: Double) -> [Int32]
    func insertAllAudio(from composition: PlatformVideoComposition, range: PlatformMediaRange?, at destination: Double) -> [Int32]
    func applyPictureFilter(renderSize: CGSize?, frameDuration: (value: Int64, timescale: Int32)?, renderer: PlatformPictureRenderer?, _ render: @escaping (PlatformPicture, Double) -> PlatformPicture)
    func applyCustomCompositor(renderSize: CGSize, frameDuration: (value: Int64, timescale: Int32), instructions: [(range: PlatformMediaRange, trackIDs: [Int32], render: (Double, (Int32) -> PlatformPicture?) -> PlatformPicture?)])
    func setAudioVolumes(muted: Bool, trackVolumes: [Int32: Float])
    func build() -> PlatformVideoComposition
}

public extension PlatformVideoCompositionBuilder {
    func insertVideo(from url: URL, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?) -> PlatformMediaTrackInfo? {
        insertVideo(from: url, range: range, at: destination, intoTrack: trackID, preserveTransform: false)
    }

    func insertVideo(from composition: PlatformVideoComposition, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?) -> PlatformMediaTrackInfo? {
        insertVideo(from: composition, range: range, at: destination, intoTrack: trackID, preserveTransform: false)
    }

    func insertAudio(from url: URL, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?) -> Int32? {
        insertAudio(from: url, range: range, at: destination, intoTrack: trackID, preferAAC: false)
    }

    func insertAudio(from composition: PlatformVideoComposition, range: PlatformMediaRange?, at destination: Double, intoTrack trackID: Int32?) -> Int32? {
        insertAudio(from: composition, range: range, at: destination, intoTrack: trackID, preferAAC: false)
    }

    func applyPictureFilter(renderer: PlatformPictureRenderer? = nil, _ render: @escaping (PlatformPicture, Double) -> PlatformPicture) {
        applyPictureFilter(renderSize: nil, frameDuration: nil, renderer: renderer, render)
    }
}

public struct PlatformVideoReencodeConfiguration: Sendable, Equatable {
    public let outputSize: CGSize
    public let videoBitrate: Int
    public let audioChannels: Int
    public let audioBitrate: Int
    public let includeAudio: Bool
    public let optimizeForNetwork: Bool

    public init(outputSize: CGSize, videoBitrate: Int, audioChannels: Int, audioBitrate: Int, includeAudio: Bool, optimizeForNetwork: Bool = true) {
        self.outputSize = outputSize
        self.videoBitrate = videoBitrate
        self.audioChannels = audioChannels
        self.audioBitrate = audioBitrate
        self.includeAudio = includeAudio
        self.optimizeForNetwork = optimizeForNetwork
    }

    public static func == (lhs: PlatformVideoReencodeConfiguration, rhs: PlatformVideoReencodeConfiguration) -> Bool {
        lhs.outputSize.width == rhs.outputSize.width && lhs.outputSize.height == rhs.outputSize.height &&
        lhs.videoBitrate == rhs.videoBitrate && lhs.audioChannels == rhs.audioChannels &&
        lhs.audioBitrate == rhs.audioBitrate && lhs.includeAudio == rhs.includeAudio &&
        lhs.optimizeForNetwork == rhs.optimizeForNetwork
    }
}

public protocol PlatformMediaSampleReader: AnyObject {
    var hasAudio: Bool { get }
    var nominalFrameRate: Double { get }
    var isReading: Bool { get }
    var didFailOrCancel: Bool { get }
    func startReading() -> Bool
    func nextVideoSample() -> AnyObject?
    func nextAudioSample() -> AnyObject?
    func cancelReading()
}

public enum PlatformMovieResult { case finished, failed, cancelled }

public struct PlatformMovieFrame {
    public let image: PlatformImage
    public let seconds: Double

    public init(image: PlatformImage, seconds: Double) { (self.image, self.seconds) = (image, seconds) }
}

public protocol PlatformMediaEditing: AnyObject {
    func inspect(url: URL) -> PlatformMediaInfo?
    func frame(of source: PlatformMediaSource, at seconds: Double, maximumSize: CGSize, tolerance: Double) -> PlatformImage?
    func readMonoPCM16(url: URL, sampleRate: Int, handler: (_ bytes: [UInt8], _ timestampSeconds: Double) -> Void)
    func writeStillVideo(image: PlatformImage, size: CGSize, duration: Double, fps: Int32, to url: URL, completion: @escaping (Bool) -> Void) -> PlatformCancellable
    func writeMovie(frames count: Int, size: CGSize, to url: URL, isCancelled: () -> Bool, frame: (Int) -> PlatformMovieFrame?) -> PlatformMovieResult
    func makeCompositionBuilder() -> PlatformVideoCompositionBuilder
    func makePictureComposition(of source: PlatformMediaSource, renderSize: CGSize?, frameDuration: (value: Int64, timescale: Int32)?, renderer: PlatformPictureRenderer?, _ render: @escaping (PlatformPicture, Double) -> PlatformPicture) -> PlatformVideoComposition
    func export(_ source: PlatformMediaSource, to url: URL, fileType: PlatformMediaExportFileType, timeRange: PlatformMediaRange?, optimizeForNetwork: Bool, completion: @escaping (Bool) -> Void) -> PlatformCancellable
    func exportPassthrough(_ source: PlatformMediaSource, toDirectory directory: URL, filenamePrefix: String, optimizeForNetwork: Bool, completion: @escaping (URL?) -> Void) -> PlatformCancellable
    func reencode(_ source: PlatformMediaSource, to url: URL, configuration: PlatformVideoReencodeConfiguration, completion: @escaping (Bool) -> Void) -> PlatformCancellable
    func makeSampleReader(for source: PlatformMediaSource, audioChannels: Int?) -> PlatformMediaSampleReader?
    func generateThumbnails(of source: PlatformMediaSource, size: CGSize, times: [Double], reply: @escaping (_ index: Int, _ time: Double, _ image: PlatformImage?) -> Void) -> PlatformCancellable
}
