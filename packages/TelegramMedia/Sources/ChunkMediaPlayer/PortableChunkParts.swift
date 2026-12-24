#if !canImport(AVFoundation)
import MediaDecodeXPC
import Postbox
import TelegramCore

public final class ChunkMediaPlayerPart {
    public enum Id: Hashable {
        case tempFile(path: String)
        case directStream
    }

    public final class TempFile {
        public let file: TempBoxFile
        public let ignoreAudioEditList: Bool

        public init(file: TempBoxFile, ignoreAudioEditList: Bool = false) { (self.file, self.ignoreAudioEditList) = (file, ignoreAudioEditList) }
    }

    public let startTime: Double
    public let endTime: Double
    public let content: TempFile
    public let clippedStartTime: Double?
    public let codecName: String?
    public let offsetTime: Double
    public var id: Id { .tempFile(path: content.file.path) }

    public init(startTime: Double, clippedStartTime: Double? = nil, endTime: Double, content: TempFile, codecName: String?, offsetTime: Double) {
        (self.startTime, self.clippedStartTime, self.endTime) = (startTime, clippedStartTime, endTime)
        (self.content, self.codecName, self.offsetTime) = (content, codecName, offsetTime)
    }
}

public final class ChunkMediaPlayerPartsState {
    public final class DirectReader {
        public struct Stream {
            public let mediaBox: MediaBox
            public let resource: MediaResource
            public let size: Int64
            public let index: Int
            public let seek: (streamIndex: Int, pts: Int64)
            public let maxReadablePts: (streamIndex: Int, pts: Int64, isEnded: Bool)?
            public let codecName: String?

            public init(mediaBox: MediaBox, resource: MediaResource, size: Int64, index: Int, seek: (streamIndex: Int, pts: Int64), maxReadablePts: (streamIndex: Int, pts: Int64, isEnded: Bool)?, codecName: String?) {
                (self.mediaBox, self.resource, self.size, self.index) = (mediaBox, resource, size, index)
                (self.seek, self.maxReadablePts, self.codecName) = (seek, maxReadablePts, codecName)
            }
        }

        public final class Impl {
            public let video: Stream?
            public let audio: Stream?

            public init(video: Stream?, audio: Stream?) { (self.video, self.audio) = (video, audio) }
        }

        public let id: Int
        public let seekPosition: Double
        public let availableUntilPosition: Double
        public let bufferedUntilEnd: Bool
        public let impl: Impl?

        public init(id: Int, seekPosition: Double, availableUntilPosition: Double, bufferedUntilEnd: Bool, impl: Impl?) {
            (self.id, self.seekPosition, self.availableUntilPosition) = (id, seekPosition, availableUntilPosition)
            (self.bufferedUntilEnd, self.impl) = (bufferedUntilEnd, impl)
        }
    }

    public enum Content {
        case parts([ChunkMediaPlayerPart])
        case directReader(DirectReader)
    }

    public let duration: Double?
    public let content: Content
    public let startNotBefore: Double?
    public let minimumPlayableDuration: Double

    public init(duration: Double?, content: Content, startNotBefore: Double? = nil, minimumPlayableDuration: Double = 1) {
        (self.duration, self.content, self.startNotBefore, self.minimumPlayableDuration) = (duration, content, startNotBefore, minimumPlayableDuration)
    }
}
#endif
