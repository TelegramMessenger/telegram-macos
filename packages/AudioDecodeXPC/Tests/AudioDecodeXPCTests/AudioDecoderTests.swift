import AVFoundation
import AudioDecodeCore
import AudioDecodeServer
import LoomAudioPayload
import XCTest

enum Fixtures {
    static let directory: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("audio-decode-tests-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func make(_ name: String, settings: [String: Any], seconds: Double, rate: Double, channels: Int) throws -> Data {
        let url = directory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: url)
        let format = channels > 2
            ? AVAudioFormat(standardFormatWithSampleRate: rate, channelLayout: AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_MPEG_5_1_A)!)
            : AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels))!
        let frames = AVAudioFrameCount(seconds * rate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for c in 0..<channels {
            let out = buffer.floatChannelData![c]
            for i in 0..<Int(frames) { out[i] = Float(sin(Double(i) * 2 * .pi * (330 + Double(c) * 110) / rate)) * 0.4 }
        }
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
        }
        return try Data(contentsOf: url)
    }

    static func pcm(rate: Double = 44100, channels: Int = 1, bits: Int = 16, float: Bool = false) -> [String: Any] {
        var s: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
         AVLinearPCMBitDepthKey: bits, AVLinearPCMIsFloatKey: float, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        if channels > 2 {
            var layout = AudioChannelLayout()
            layout.mChannelLayoutTag = kAudioChannelLayoutTag_MPEG_5_1_A
            s[AVChannelLayoutKey] = Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size)
        }
        return s
    }

    static func aac(rate: Double = 44100, channels: Int = 2) -> [String: Any] {
        [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: 96000]
    }

    static func alac(rate: Double = 48000, channels: Int = 2) -> [String: Any] {
        [AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels, AVEncoderBitDepthHintKey: 16]
    }

    static let wav = try! make("a.wav", settings: pcm(), seconds: 0.5, rate: 44100, channels: 1)
    static let caf = try! make("b.caf", settings: pcm(rate: 48000, channels: 2, bits: 32, float: true), seconds: 0.4, rate: 48000, channels: 2)
    static let m4a = try! make("c.m4a", settings: aac(), seconds: 0.6, rate: 44100, channels: 2)
    static let alac = try! make("d.caf", settings: alac(), seconds: 0.3, rate: 48000, channels: 2)
    static let surround = try! make("e.wav", settings: pcm(rate: 96000, channels: 6, bits: 24), seconds: 0.2, rate: 96000, channels: 6)

    static func wavHeader(format: UInt16 = 1, channels: UInt16 = 1, rate: UInt32 = 8000, bits: UInt16 = 16, dataBytes: UInt32) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let align = channels * max(1, bits / 8)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 &+ dataBytes); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(format); u16(channels); u32(rate); u32(rate &* UInt32(align)); u16(align); u16(bits)
        d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        return d
    }
}

final class AudioDecoderTests: XCTestCase {
    func testDecodesRealFilesIntoBoundedPayloads() throws {
        let cases: [(Data, String, Int, Int, Double)] = [
            (Fixtures.wav, "wav", 44100, 1, 0.5),
            (Fixtures.caf, "caf", 48000, 2, 0.4),
            (Fixtures.m4a, "m4a", 44100, 2, 0.6),
            (Fixtures.alac, "caf", 48000, 2, 0.3),
            (Fixtures.surround, "wav", 48000, 2, 0.2),
        ]
        for (data, ext, rate, channels, seconds) in cases {
            let p = try AudioDecoder.decode(data, fileExtension: ext)
            XCTAssertEqual(p.sampleRate, rate, ext)
            XCTAssertEqual(p.channels, channels, ext)
            XCTAssertEqual(p.duration, seconds, accuracy: 0.06, ext)
            XCTAssertNoThrow(try p.validate(limits: .plugin))
            XCTAssertGreaterThan(p.samples.map(abs).max() ?? 0, 0.2, ext)
            XCTAssertEqual(try LoomAudioPayload.decode(p.encoded(), limits: .plugin), p)
        }
    }

    func testDecodesAdtsWhenTheSystemCanWriteIt() throws {
        guard let adts = try? Fixtures.make("f.aac", settings: Fixtures.aac(channels: 1), seconds: 0.5, rate: 44100, channels: 1),
              LoomAudioContainer.sniff(adts) == .aac else { throw XCTSkip("AVAudioFile does not write ADTS here") }
        let p = try AudioDecoder.decode(adts, fileExtension: "aac")
        XCTAssertEqual(p.channels, 1)
        XCTAssertEqual(p.duration, 0.5, accuracy: 0.08)
    }

    func testRejectsMismatchedUnsupportedAndOversizedInput() {
        func expect(_ data: Data, _ ext: String, _ failure: AudioDecodeFailure, line: UInt = #line) {
            XCTAssertThrowsError(try AudioDecoder.decode(data, fileExtension: ext), line: line) { XCTAssertEqual($0 as? AudioDecodeFailure, failure, line: line) }
        }
        expect(Fixtures.wav, "mp3", .unsupported)
        expect(Fixtures.wav, "caf", .unsupported)
        expect(Fixtures.caf, "wav", .unsupported)
        expect(Fixtures.m4a, "aac", .unsupported)
        expect(Data(), "wav", .tooLarge)
        expect(Data(count: LoomAudioLimits.plugin.maxFileBytes + 1), "wav", .tooLarge)
        expect(Data([0xcf, 0xfa, 0xed, 0xfe]) + Fixtures.wav.dropFirst(4), "wav", .unsupported)
        expect(Data("#!/bin/sh\n".utf8) + Data(count: 64), "wav", .unsupported)
        expect(Fixtures.wavHeader(format: 7, bits: 8, dataBytes: 8000) + Data(repeating: 0x7f, count: 8000), "wav", .unsupported)
        var mp4 = Data([0, 0, 0, 0x18])
        mp4.append(Data("ftypM4A ".utf8))
        mp4.append(Data(repeating: 0x41, count: 200))
        XCTAssertThrowsError(try AudioDecoder.decode(mp4, fileExtension: "m4a"))
        var riff = Fixtures.wavHeader(dataBytes: 4000)
        riff.append(Data((0..<4000).map { UInt8(truncatingIfNeeded: $0 &* 31) }))
        XCTAssertNoThrow(try AudioDecoder.decode(riff, fileExtension: "wav"))
        var garbage = Fixtures.wav.prefix(12)
        garbage.append(Data(repeating: 0xee, count: 500))
        XCTAssertThrowsError(try AudioDecoder.decode(garbage, fileExtension: "wav"))
    }

    func testRejectsTooLongBeforeDecoding() {
        let seconds = 61
        let long = Fixtures.wavHeader(rate: 8000, dataBytes: UInt32(8000 * 2 * seconds)) + Data(count: 8000 * 2 * seconds)
        XCTAssertLessThan(long.count, LoomAudioLimits.plugin.maxFileBytes)
        XCTAssertThrowsError(try AudioDecoder.decode(long, fileExtension: "wav")) { XCTAssertEqual($0 as? AudioDecodeFailure, .tooLong) }
        var tight = LoomAudioLimits.plugin
        tight.maxSeconds = 0.1
        XCTAssertThrowsError(try AudioDecoder.decode(Fixtures.m4a, fileExtension: "m4a", limits: tight)) { XCTAssertEqual($0 as? AudioDecodeFailure, .tooLong) }
        let lying = Fixtures.wavHeader(rate: 8000, dataBytes: 0xffff_fff0) + Data(count: 16000)
        if let p = try? AudioDecoder.decode(lying, fileExtension: "wav") {
            XCTAssertLessThanOrEqual(p.duration, 1.01)
        }
    }

    func testMutatedFilesNeverCrashAndAcceptedOutputIsBounded() {
        let seeds: [(Data, String)] = [(Fixtures.wav, "wav"), (Fixtures.caf, "caf"), (Fixtures.m4a, "m4a"), (Fixtures.alac, "caf"), (Fixtures.surround, "wav")]
        var state: UInt64 = 0x9e37_79b9_7f4a_7c15
        func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
        var accepted = 0, rejected = 0
        let extremes: [UInt32] = [0, 1, 2, 3, 0x7fff_ffff, 0x8000_0000, 0xffff_ffff, 0xffff_fff0, 44100, 8, 0x10000]
        for i in 0..<1500 {
            let (seed, ext) = seeds[i % seeds.count]
            var data = seed
            let head = min(data.count, 512)
            switch next() % 6 {
            case 0:
                for _ in 0..<(1 + Int(next() % 6)) { data[Int(next() % UInt64(head))] ^= UInt8(truncatingIfNeeded: next() | 1) }
            case 1:
                for _ in 0..<(1 + Int(next() % 32)) { data[Int(next() % UInt64(data.count))] = UInt8(truncatingIfNeeded: next()) }
            case 2:
                data = data.prefix(12 + Int(next() % UInt64(data.count - 11)))
            case 3:
                let o = 12 + Int(next() % UInt64(head - 16)) / 4 * 4
                data.replaceSubrange(o..<(o + 4), with: withUnsafeBytes(of: extremes[Int(next() % UInt64(extremes.count))].littleEndian) { Data($0) })
            case 4:
                let o = 12 + Int(next() % UInt64(head - 16)) / 4 * 4
                data.replaceSubrange(o..<(o + 4), with: withUnsafeBytes(of: extremes[Int(next() % UInt64(extremes.count))].bigEndian) { Data($0) })
            default:
                let o = 12 + Int(next() % UInt64(data.count - 12))
                let n = min(data.count - o, 1 + Int(next() % 4096))
                data.replaceSubrange(o..<(o + n), with: Data((0..<n).map { _ in UInt8(truncatingIfNeeded: next()) }))
            }
            do {
                let p = try AudioDecoder.decode(data, fileExtension: ext)
                accepted += 1
                XCTAssertNoThrow(try p.validate(limits: .plugin))
                XCTAssertLessThanOrEqual(p.duration, LoomAudioLimits.plugin.maxSeconds)
            } catch {
                XCTAssertNotNil(error as? AudioDecodeFailure)
                rejected += 1
            }
        }
        XCTAssertGreaterThan(accepted, 0)
        XCTAssertGreaterThan(rejected, 0)
    }
}
