import Foundation
import HLSPlayback
import MediaDecodeSession
import MediaDecodeValidation
import MediaDecodeXPC

extension PortableMediaStream {
    static func fragmentTiming(_ data: Data) -> MediaDecodeAnswer? {
        guard let timing = HLSFragmentTiming.parse(data) else { return nil }
        let codec = timing.videoCodecName.flatMap { MediaDecodeTiming.codecNames.firstIndex(of: $0) } ?? 0
        let times: [Double] = [timing.audio?.start ?? 0, timing.audio?.duration ?? 0, timing.video?.start ?? 0, timing.video?.duration ?? 0]
        guard times.allSatisfy({ abs($0) <= Double(MediaDecodeLimits.maximumTimeSeconds) }) else { return .init(.rejected) }
        let words: [Int64] = [
            timing.audio == nil ? 0 : 1, MediaDecodeWire.word(times[0]), MediaDecodeWire.word(times[1]),
            timing.video == nil ? 0 : 1, MediaDecodeWire.word(times[2]), MediaDecodeWire.word(times[3]), timing.video == nil ? 0 : Int64(codec)
        ]
        guard MediaDecodeTiming(values: words) != nil else { return .init(.rejected) }
        return .init(MediaDecodeReply(.facts, values: words))
    }

    static func artwork(_ token: UInt, _ size: Int64, _ read: MDInputRead) -> MediaDecodeAnswer {
        var picture = [UInt8](repeating: 0, count: Int(min(size, Int64(MediaDecodeLimits.maximumArtworkBytes))))
        let count = Int(MDProbeArtwork(MDSessionContext(token), size, read, &picture, picture.count))
        return count > 0 && count <= picture.count ? .init(MediaDecodeReply(.artwork, bytes: Data(picture.prefix(count)))) : .init(.rejected)
    }

    static func probe(_ token: UInt, _ size: Int64, _ read: MDInputRead, _ timing: Bool) -> MediaDecodeAnswer {
        if timing {
            var tracks = MDMediaTiming()
            guard MDProbeInputTiming(MDSessionContext(token), size, read, &tracks) else { return .init(.rejected) }
            let words: [Int64] = [
                tracks.hasAudio ? 1 : 0, MediaDecodeWire.word(tracks.audioStart), MediaDecodeWire.word(tracks.audioDuration),
                tracks.hasVideo ? 1 : 0, MediaDecodeWire.word(tracks.videoStart), MediaDecodeWire.word(tracks.videoDuration), Int64(tracks.videoCodec)
            ]
            guard MediaDecodeTiming(values: words) != nil else { return .init(.rejected) }
            return .init(MediaDecodeReply(.facts, values: words))
        }
        let capacity = MediaDecodeLimits.maximumMetadataStringBytes + 1
        var facts = MDMediaFacts(), title = [CChar](repeating: 0, count: capacity), performer = title
        guard MDProbeInput(MDSessionContext(token), size, read, &facts, &title, &performer, capacity) else { return .init(.rejected) }
        func text(_ bytes: [CChar]) -> String? {
            MediaDecodeMetadataProbe.boundedText(String(decoding: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
        }
        let audio = facts.timing.hasAudio ? (facts.timing.audioDuration, facts.timing.audioStart) : nil
        let video = facts.timing.hasVideo ? (Double(facts.width), Double(facts.height), facts.frameRate) : nil
        guard let words = MediaDecodeMetadataProbe.facts(duration: facts.duration, audio: audio, track: video) else { return .init(.rejected) }
        return .init(MediaDecodeReply(.facts, values: words, title: text(title), performer: text(performer)))
    }
}
