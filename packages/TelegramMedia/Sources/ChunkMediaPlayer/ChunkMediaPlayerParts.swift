import Postbox

public final class ChunkMediaPlayerPart {
    public final class TempFile {
        public let file: TempBoxFile
        public let ignoreAudioEditList: Bool

        public init(file: TempBoxFile, ignoreAudioEditList: Bool = false) {
            self.file = file
            self.ignoreAudioEditList = ignoreAudioEditList
        }
    }

    public let startTime: Double
    public let endTime: Double
    public let content: TempFile
    public let clippedStartTime: Double?
    public let codecName: String?
    public let offsetTime: Double

    public var id: String { content.file.path }

    public init(startTime: Double, clippedStartTime: Double? = nil, endTime: Double, content: TempFile, codecName: String?, offsetTime: Double) {
        self.startTime = startTime
        self.clippedStartTime = clippedStartTime
        self.endTime = endTime
        self.content = content
        self.codecName = codecName
        self.offsetTime = offsetTime
    }
}

public final class ChunkMediaPlayerPartsState {
    public let duration: Double?
    public let parts: [ChunkMediaPlayerPart]
    public let startNotBefore: Double?
    public let minimumPlayableDuration: Double

    public init(duration: Double?, parts: [ChunkMediaPlayerPart], startNotBefore: Double? = nil, minimumPlayableDuration: Double = 1.0) {
        self.duration = duration
        self.parts = parts
        self.startNotBefore = startNotBefore
        self.minimumPlayableDuration = minimumPlayableDuration
    }
}

enum MediaDataReaderReadSampleBufferResult {
    case frame(AnyObject)
    case waitingForMoreData
    case endOfStream
    case error
}
