import Foundation
import LoomAudioPayload

struct AudioContainerFacts {
    var sampleRate: Int?
    var channels: Int?
    var seconds: Double?
    var isKnownCodec = true

    static func read(_ data: Data, as container: LoomAudioContainer) -> AudioContainerFacts? {
        let bytes = [UInt8](data)
        switch container {
        case .wav: return nil
        case .aac: return stream(bytes)
        case .m4a: return movie(bytes)
        case .caf: return core(bytes)
        }
    }

    func check(limits: LoomAudioLimits) throws {
        guard isKnownCodec else { throw AudioDecodeFailure.unsupported }
        if let sampleRate, !AudioDecodePolicy.inputRates.contains(Double(sampleRate)) { throw AudioDecodeFailure.malformed }
        if let channels, !(1...Int(AudioDecodePolicy.maxInputChannels)).contains(channels) { throw AudioDecodeFailure.malformed }
        if let sampleRate, sampleRate > limits.maxSampleRate { throw AudioDecodeFailure.unsupported }
        if let channels, channels > limits.maxChannels { throw AudioDecodeFailure.unsupported }
        if let seconds, seconds > limits.maxSeconds + 1 { throw AudioDecodeFailure.tooLong }
    }

    private static let streamRates = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]

    private static func stream(_ bytes: [UInt8]) -> AudioContainerFacts? {
        var offset = 0, count = 0, facts = AudioContainerFacts()
        while bytes.count - offset >= 7, bytes[offset] == 0xff, bytes[offset + 1] & 0xf0 == 0xf0 {
            let index = Int(bytes[offset + 2] >> 2) & 15
            let length = Int(bytes[offset + 3] & 3) << 11 | Int(bytes[offset + 4]) << 3 | Int(bytes[offset + 5] >> 5)
            guard index < streamRates.count, length >= 7 else { break }
            if count == 0 {
                let layout = Int(bytes[offset + 2] & 1) << 2 | Int(bytes[offset + 3] >> 6)
                facts.sampleRate = streamRates[index]
                facts.channels = layout == 7 ? 8 : (layout == 0 ? nil : layout)
            }
            count += 1
            offset += length
        }
        guard let rate = facts.sampleRate else { return nil }
        facts.seconds = Double(count) * 1024 / Double(rate)
        return facts
    }

    private static func movie(_ bytes: [UInt8]) -> AudioContainerFacts? {
        let boxes = Boxes(bytes: bytes)
        guard let movie = boxes.find(0..<bytes.count, ["moov"]) else { return nil }
        for track in boxes.children(movie) where track.name == Boxes.name("trak") {
            guard let media = boxes.find(track.body, ["mdia"]), let handler = boxes.find(media, ["hdlr"]),
                  boxes.number(handler.lowerBound + 8, 4) == Boxes.name("soun"),
                  let table = boxes.find(media, ["minf", "stbl"]), let entries = boxes.find(table, ["stsd"]) else { continue }
            var facts = AudioContainerFacts()
            let entry = entries.lowerBound + 8
            let codec = boxes.number(entry + 4, 4)
            facts.isKnownCodec = codec == nil || codec == Boxes.name("mp4a") || codec == Boxes.name("alac")
            if let version = boxes.number(entry + 16, 2), version < 2 {
                facts.channels = boxes.number(entry + 24, 2)
                facts.sampleRate = boxes.number(entry + 32, 2).flatMap { $0 > 0 ? $0 : nil }
            }
            if let clock = boxes.find(media, ["mdhd"]), let version = boxes.number(clock.lowerBound, 1),
               let scale = boxes.number(clock.lowerBound + (version == 1 ? 20 : 12), 4), scale > 0,
               let times = boxes.find(table, ["stts"]), let count = boxes.number(times.lowerBound + 4, 4) {
                var ticks = 0.0
                for index in 0..<max(0, min(count, (times.count - 8) / 8)) {
                    ticks += Double(boxes.number(times.lowerBound + 8 + index * 8, 4) ?? 0) * Double(boxes.number(times.lowerBound + 12 + index * 8, 4) ?? 0)
                }
                facts.seconds = ticks / Double(scale)
            }
            return facts
        }
        return nil
    }

    private static func core(_ bytes: [UInt8]) -> AudioContainerFacts? {
        let boxes = Boxes(bytes: bytes)
        var offset = 8, description: Int?, table: Int?, audioBytes: Int?
        while bytes.count - offset >= 12, let name = boxes.number(offset, 4), let size = boxes.number(offset + 4, 8) {
            let body = offset + 12, length = size < 0 ? bytes.count - body : size
            guard length <= bytes.count - body else { break }
            switch name {
            case Boxes.name("desc"): description = length >= 32 ? body : nil
            case Boxes.name("pakt"): table = length >= 24 ? body : nil
            case Boxes.name("data"): audioBytes = length - 4
            default: break
            }
            offset = body + length
        }
        guard let description, let word = boxes.number(description, 8), let format = boxes.number(description + 8, 4),
              let packetBytes = boxes.number(description + 16, 4), let packetFrames = boxes.number(description + 20, 4),
              let channels = boxes.number(description + 24, 4) else { return nil }
        let exact = Double(bitPattern: UInt64(truncatingIfNeeded: word))
        var facts = AudioContainerFacts(channels: channels)
        facts.isKnownCodec = [Boxes.name("lpcm"), Boxes.name("aac "), Boxes.name("alac")].contains(format)
        guard let rate = Int(exactly: exact) else { return facts }
        facts.sampleRate = rate
        guard rate > 0 else { return facts }
        var frames: Double?
        if format == Boxes.name("lpcm"), packetBytes > 0, let audioBytes, audioBytes >= 0 {
            frames = Double(audioBytes / packetBytes) * Double(max(1, packetFrames))
        } else if let table, let packets = boxes.number(table, 8), let valid = boxes.number(table + 8, 8) {
            frames = valid > 0 ? Double(valid) : (packets >= 0 ? Double(packets) * Double(packetFrames) : nil)
        }
        facts.seconds = frames.map { $0 / Double(rate) }
        return facts
    }

    private struct Boxes {
        let bytes: [UInt8]

        static func name(_ text: String) -> Int { text.utf8.reduce(0) { $0 << 8 | Int($1) } }

        func number(_ offset: Int, _ count: Int) -> Int? {
            guard offset >= 0, count > 0, offset <= bytes.count - count else { return nil }
            return bytes[offset..<offset + count].reduce(0) { $0 << 8 | Int($1) }
        }

        func children(_ range: Range<Int>) -> [(name: Int, body: Range<Int>)] {
            var found: [(name: Int, body: Range<Int>)] = [], offset = range.lowerBound
            while range.upperBound - offset >= 8, let size = number(offset, 4), let name = number(offset + 4, 4) {
                var length = size, header = 8
                if size == 1, let large = number(offset + 8, 8) {
                    length = large
                    header = 16
                } else if size == 0 {
                    length = range.upperBound - offset
                }
                guard length >= header, length <= range.upperBound - offset else { break }
                found.append((name, (offset + header)..<(offset + length)))
                offset += length
            }
            return found
        }

        func find(_ range: Range<Int>, _ path: [String]) -> Range<Int>? {
            var current = range
            for name in path {
                guard let box = children(current).first(where: { $0.name == Self.name(name) }) else { return nil }
                current = box.body
            }
            return current
        }
    }
}
