import Foundation
import MediaDecodeSession
import MediaDecodeValidation
import MediaDecodeXPC
import TelegramRust

public enum MediaDecodeTimingProbe {
    static func fragmentReads(size: Int64) -> [Int] {
        size > 64 << 10 ? [64 << 10, Int(size)] : [Int(size)]
    }

    static func question(size: Int64) -> [UInt8] {
        var question: [UInt8] = []
        question.append(littleEndian: 5 as UInt64)
        question.append(littleEndian: UInt64(size))
        return question
    }

    public static func values(ofFragment head: Data, size: Int64) -> [Int64]? {
        values(asking: question(size: size) + head)
    }

    static func values(asking question: [UInt8]) -> [Int64]? {
        telegram_hls(0, question, question.count).bytes.map { answer in
            var reader = TelegramRustReader(answer)
            return (0 ..< 7).compactMap { _ in reader.word() }
        }
    }

    static func values(_ timing: MDMediaTiming) -> [Int64]? {
        values(audio: timing.hasAudio ? (timing.audioStart, timing.audioDuration) : nil, video: timing.hasVideo ? (timing.videoStart, timing.videoDuration) : nil, codec: Int(timing.videoCodec))
    }

    private static func values(audio: (Double, Double)?, video: (Double, Double)?, codec: Int) -> [Int64]? {
        let words = [audio, video].flatMap { part -> [Int64] in [part == nil ? 0 : 1, MediaDecodeWire.word(part?.0 ?? 0), MediaDecodeWire.word(part?.1 ?? 0)] } + [Int64(codec)]
        return MediaDecodeTiming(values: words) == nil ? nil : words
    }
}
