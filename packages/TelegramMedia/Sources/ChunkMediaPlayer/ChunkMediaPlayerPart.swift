import TelegramCore

public final class ChunkMediaPlayerPart {
    public enum Id: Hashable {
        case tempFile(path: String)
    }

    public final class TempFile {
        public let file: EngineTempBoxFile
        public let ignoreAudioEditList: Bool

        public init(file: EngineTempBoxFile, ignoreAudioEditList: Bool = false) { (self.file, self.ignoreAudioEditList) = (file, ignoreAudioEditList) }
    }

    public let startTime: Double
    public let endTime: Double
    public let content: TempFile
    public let codecName: String?
    public let offsetTime: Double
    public var id: Id { .tempFile(path: content.file.path) }

    public init(startTime: Double, endTime: Double, content: TempFile, codecName: String?, offsetTime: Double) {
        (self.startTime, self.endTime) = (startTime, endTime)
        (self.content, self.codecName, self.offsetTime) = (content, codecName, offsetTime)
    }
}

public final class ChunkMediaPlayerPartsState {
    public enum Content {
        case parts([ChunkMediaPlayerPart])
    }

    public let duration: Double?
    public let content: Content
    public let startNotBefore: Double?

    public init(duration: Double?, content: Content, startNotBefore: Double? = nil) {
        (self.duration, self.content, self.startNotBefore) = (duration, content, startNotBefore)
    }
}
