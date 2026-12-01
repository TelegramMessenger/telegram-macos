import Foundation
import MessageUtils
import Postbox
import TelegramCore

public struct LocalVoiceTranscript: Codable, Equatable {
    public struct TimedWord: Codable, Equatable {
        private let location: Int64
        private let length: Int64
        public let start: Double
        public let end: Double

        public var range: NSRange {
            return NSRange(location: Int(location), length: Int(length))
        }

        public init(range: NSRange, start: Double, end: Double) {
            self.location = Int64(range.location)
            self.length = Int64(range.length)
            self.start = start
            self.end = end
        }
    }

    public static func derivedDataKey(resourceId: String) -> String {
        return "org.telegram.macos.localVoiceTranscript." + resourceId
    }

    public let resourceId: String
    public let text: String
    public let words: [TimedWord]

    public init(resourceId: String, text: String, words: [TimedWord]) {
        self.resourceId = resourceId
        self.text = text
        self.words = words
    }

    public static func voiceFile(in message: Message) -> TelegramMediaFile? {
        guard message.autoclearTimeout == nil, !message.flags.isSending,
              let file = message.media.first as? TelegramMediaFile, file.isVoice, !file.isInstantVideo else {
            return nil
        }
        return file
    }

    private static func storedEntry(in message: Message, resourceId: String) -> CodableEntry? {
        return message.derivedDataAttribute?.data[derivedDataKey(resourceId: resourceId)]
    }

    public static func hasStored(in message: Message, resourceId: String) -> Bool {
        return storedEntry(in: message, resourceId: resourceId) != nil
    }

    public static func stored(in message: Message, resourceId: String) -> LocalVoiceTranscript? {
        guard let transcript = storedEntry(in: message, resourceId: resourceId)?.get(LocalVoiceTranscript.self),
              transcript.resourceId == resourceId, !transcript.text.isEmpty else {
            return nil
        }
        return transcript
    }
}

public enum LocalVoiceTranscriptionState: Equatable {
    case loading(String)
    case running(LocalVoiceTranscript)
    case revealed(LocalVoiceTranscript)
    case collapsed(LocalVoiceTranscript)
    case failed(String)

    public var resourceId: String {
        switch self {
        case let .loading(id), let .failed(id):
            return id
        case let .running(transcript), let .revealed(transcript), let .collapsed(transcript):
            return transcript.resourceId
        }
    }

}
