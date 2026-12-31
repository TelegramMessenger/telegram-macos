import Foundation
import LoomWireBytes
import TelegramRust

struct SoundBytes: Equatable {
    let sampleRate: Int, channels: Int, frames: Int, samples: [Float]
    var duration: Double { Double(frames) / Double(sampleRate) }

    init?(_ payload: Data) {
        var verdict: UInt8 = 1
        _ = telegram_sound_check(0, [UInt8](payload), payload.count, &verdict, 1)
        guard verdict == 0 else { return nil }
        let words = LoomWireBytes.words32(payload, in: 4..<16)
        (sampleRate, channels, frames) = (Int(words[1]), Int(words[0] >> 16), Int(words[2]))
        samples = LoomWireBytes.words32(payload, in: 16..<payload.count).map(Float.init(bitPattern:))
    }

    static func payload(rate: UInt32, _ samples: [Float]) -> Data {
        var data = Data()
        LoomWireBytes.appendWords([0x3141_4754, 0x1_0001, rate, UInt32(samples.count)], to: &data)
        for sample in samples { LoomWireBytes.append(sample.bitPattern, to: &data) }
        return data
    }
}

enum Fixtures {
    #if !os(macOS)
    static let wav = wavHeader(rate: 44100, dataBytes: 44100) + Data((0..<44100).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    #endif

    static func wavHeader(format: UInt16 = 1, channels: UInt16 = 1, rate: UInt32 = 8000, bits: UInt16 = 16, dataBytes: UInt32) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { d.append(Data(bytes: [v.littleEndian], count: 4)) }
        func u16(_ v: UInt16) { d.append(Data(bytes: [v.littleEndian], count: 2)) }
        let align = channels * max(1, bits / 8)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 &+ dataBytes); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(format); u16(channels); u32(rate); u32(rate &* UInt32(align)); u16(align); u16(bits)
        d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        return d
    }
}
