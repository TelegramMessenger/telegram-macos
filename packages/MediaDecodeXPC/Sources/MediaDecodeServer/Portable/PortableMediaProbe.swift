import Foundation
import MediaDecodeSession
import MediaDecodeValidation
import MediaDecodeXPC

enum MediaDecodeServerProbe {
    static func artwork(_ stream: MediaDecodeHelperStream) -> MediaDecodeAnswer {
        var picture = [UInt8](repeating: 0, count: Int(min(stream.size, Int64(MediaDecodeLimits.maximumArtworkBytes))))
        let count = Int(MDProbeArtwork(MDSessionContext(stream.token), stream.size, MediaDecodeHelperStream.read, &picture, picture.count))
        return count > 0 && count <= picture.count ? .init(MediaDecodeReply(.artwork, bytes: Data(picture.prefix(count)))) : .init(.rejected)
    }

    static func timing(_ stream: MediaDecodeHelperStream) -> MediaDecodeAnswer {
        var tracks = MDMediaTiming()
        return MediaDecodeAnswer(facts: MDProbeInputTiming(MDSessionContext(stream.token), stream.size, MediaDecodeHelperStream.read, &tracks) ? MediaDecodeTimingProbe.values(tracks) : nil)
    }

    static func metadata(_ stream: MediaDecodeHelperStream) -> MediaDecodeAnswer {
        let capacity = MediaDecodeLimits.maximumMetadataStringBytes + 1
        var facts = MDMediaFacts(), title = [CChar](repeating: 0, count: capacity), performer = title
        guard MDProbeInput(MDSessionContext(stream.token), stream.size, MediaDecodeHelperStream.read, &facts, &title, &performer, capacity) else { return .init(.rejected) }
        func text(_ bytes: [CChar]) -> String? {
            MediaDecodeMetadataProbe.boundedText(String(decoding: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
        }
        let audio = facts.timing.hasAudio ? (facts.timing.audioDuration, facts.timing.audioStart) : nil
        let video = facts.timing.hasVideo ? (Double(facts.width), Double(facts.height), facts.frameRate) : nil
        guard let words = MediaDecodeMetadataProbe.facts(duration: facts.duration, audio: audio, track: video) else { return .init(.rejected) }
        return .init(MediaDecodeReply(.facts, values: words, title: text(title), performer: text(performer)))
    }
}
