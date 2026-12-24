import Foundation
import Postbox
import TelegramCore

public struct LocalVoiceTranscript: Codable, Equatable {
    public static let maximumDuration: TimeInterval = 1200

    public struct TimedWord: Codable, Equatable {
        private let location, length: Int64
        public let start, end: Double

        public var range: NSRange { NSRange(location: Int(location), length: Int(length)) }

        public init(range: NSRange, start: Double, end: Double) {
            (location, length) = (Int64(range.location), Int64(range.length))
            (self.start, self.end) = (start, end)
        }
    }

    public static func derivedDataKey(resourceId: String) -> String {
        "org.telegram.macos.localVoiceTranscript." + resourceId
    }

    public let resourceId: String
    public let text: String
    public let words: [TimedWord]

    public init(resourceId: String, text: String, words: [TimedWord]) {
        (self.resourceId, self.text, self.words) = (resourceId, text, words)
    }

    public static func voiceFile(in message: Message) -> TelegramMediaFile? {
        guard message.autoclearTimeout == nil, !message.flags.isSending,
              let file = message.media.first as? TelegramMediaFile, file.isVoice || file.isInstantVideo else { return nil }
        if message.id.peerId.namespace == Namespaces.Peer.SecretChat, (file.duration ?? 0) > maximumDuration { return nil }
        return file
    }

    public static func finishedCloud(in message: Message, resourceId: String) -> LocalVoiceTranscript? {
        guard let transcript = message.audioTranscription, !transcript.isPending, transcript.error == nil, !transcript.text.isEmpty else { return nil }
        return LocalVoiceTranscript(resourceId: resourceId, text: transcript.text, words: cloudWords(transcript))
    }

    public static func cloudWords(_ transcript: AudioTranscriptionMessageAttribute) -> [TimedWord] {
        let source = transcript.text as NSString
        var words: [TimedWord] = []
        var time = 0.0
        for (a, b) in zip(transcript.timestamps, transcript.timestamps.dropFirst()) {
            guard a.offset >= 0, b.offset >= a.offset, b.offset <= source.length else { return [] }
            let start = max(time, Double(a.milliseconds) / 1000)
            time = max(start, Double(b.milliseconds) / 1000)
            guard b.offset > a.offset, time > start else { continue }
            let span = NSRange(location: Int(a.offset), length: Int(b.offset - a.offset))
            let ranges = spokenWords(in: source, span)
            let total = ranges.reduce(0) { $0 + $1.length }
            var passed = 0
            for range in ranges {
                let from = start + (time - start) * Double(passed) / Double(total)
                passed += range.length
                words.append(.init(range: range, start: from, end: start + (time - start) * Double(passed) / Double(total)))
            }
        }
        return words
    }

    static func spokenWords(in source: NSString, _ span: NSRange) -> [NSRange] {
        var ranges: [NSRange] = []
        #if canImport(Darwin)
        source.enumerateSubstrings(in: span, options: [.byWords, .substringNotRequired]) { _, range, _, _ in ranges.append(range) }
        #else
        var location = span.location, last: Character?, link: Character?
        for character in source.substring(with: span) {
            let length = character.utf16.count
            defer { location += length }
            guard character.isLetter || character.isNumber else {
                link = last != nil && link == nil && "'\u{2019}._,".contains(character) ? character : nil
                if link == nil { last = nil }
                continue
            }
            let isIdeographic = character.unicodeScalars.contains { $0.properties.isIdeographic }
            let joins = !isIdeographic && last != nil && (link != "," || last?.isNumber == true && character.isNumber)
            if joins, let word = ranges.last { ranges[ranges.count - 1].length = location + length - word.location } else { ranges.append(NSRange(location: location, length: length)) }
            (last, link) = (isIdeographic ? nil : character, nil)
        }
        #endif
        return ranges
    }

    public static func canOpenOnDevice(in message: Message, resourceId: String, preferred: Bool, enabled: Bool) -> Bool {
        enabled || (preferred && message.id.peerId.namespace != Namespaces.Peer.SecretChat && stored(in: message, resourceId: resourceId) != nil)
    }

    public static func stored(in message: Message, resourceId: String) -> LocalVoiceTranscript? {
        guard let transcript = message.derivedDataAttribute?.data[derivedDataKey(resourceId: resourceId)]?.get(LocalVoiceTranscript.self),
              transcript.resourceId == resourceId, !transcript.text.isEmpty else { return nil }
        return transcript
    }
}

public enum LocalVoiceTranscriptionState: Equatable {
    case loading(String), failed(String)
    case running(LocalVoiceTranscript), preview(LocalVoiceTranscript), revealed(LocalVoiceTranscript), collapsed(LocalVoiceTranscript)

    public var resourceId: String {
        switch self {
        case let .loading(id), let .failed(id): return id
        case let .running(t), let .preview(t), let .revealed(t), let .collapsed(t): return t.resourceId
        }
    }
}
extension MessageEntryAdditionalData {
    public var showsTranscript: Bool {
        if case .collapsed? = localVoiceTranscription { return false }
        if localVoiceTranscription != nil { return true }
        if case .collapsed? = transribeState { return false }
        return transribeState != nil
    }
}
