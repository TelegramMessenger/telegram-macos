import Foundation
import MediaDecodeSession
import MediaDecodeValidation
import MediaDecodeXPC

extension PortableMediaStream {
    static func probe(_ token: UInt, _ size: Int64, _ read: MDInputRead, _ timing: Bool) -> MediaDecodePortableReply {
        let capacity = MediaDecodeLimits.maximumMetadataStringBytes + 1
        var title = [CChar](repeating: 0, count: capacity), performer = title
        var facts = MDMediaFacts()
        guard MDProbeInput(MDSessionContext(token), size, read, &facts, &title, &performer, capacity) else { return .init(.rejected) }
        let tracks = facts.timing
        if timing {
            let words: [Int64] = [
                tracks.hasAudio ? 1 : 0, MediaDecodeWire.word(tracks.audioStart), MediaDecodeWire.word(tracks.audioDuration),
                tracks.hasVideo ? 1 : 0, MediaDecodeWire.word(tracks.videoStart), MediaDecodeWire.word(tracks.videoDuration), Int64(tracks.videoCodec)
            ]
            guard MediaDecodeTiming(values: words) != nil else { return .init(.rejected) }
            return .init(MediaDecodeReply(.facts, values: words))
        }
        func text(_ bytes: [CChar]) -> String? {
            MediaDecodeMetadataProbe.boundedText(String(decoding: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
        }
        let audio = tracks.hasAudio ? (tracks.audioDuration, tracks.audioStart) : nil
        let video = tracks.hasVideo ? (Double(facts.width), Double(facts.height), facts.frameRate) : nil
        guard let words = MediaDecodeMetadataProbe.facts(duration: facts.duration, audio: audio, track: video) else { return .init(.rejected) }
        return .init(MediaDecodeReply(.facts, values: words, title: text(title), performer: text(performer)))
    }
}
