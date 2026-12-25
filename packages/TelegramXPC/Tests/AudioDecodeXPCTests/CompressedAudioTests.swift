import AudioDecodeHelperCore
import Foundation
import LoomAudioPayload
import XCTest

final class CompressedAudioTests: XCTestCase {
    private struct Sound {
        let name: String
        let data: Data
        let fileExtension: String
        let sampleRate: Int
        let tones: [Double]
        let frames: ClosedRange<Int>
    }

    private let sounds = [
        Sound(name: "AAC in M4A", data: CompressedFiles.aacStereoM4A, fileExtension: "m4a", sampleRate: 44100, tones: [440, 660], frames: 13230...13312),
        Sound(name: "ALAC in M4A", data: CompressedFiles.alacMonoM4A, fileExtension: "m4a", sampleRate: 8000, tones: [440], frames: 1600...1600),
        Sound(name: "AAC stream", data: CompressedFiles.monoADTS, fileExtension: "aac", sampleRate: 48000, tones: [440], frames: 16384...16384),
        Sound(name: "PCM in CAF", data: CompressedFiles.pcmMonoCAF, fileExtension: "caf", sampleRate: 8000, tones: [440], frames: 1600...1600),
        Sound(name: "ALAC in CAF", data: CompressedFiles.alacStereoCAF, fileExtension: "caf", sampleRate: 11025, tones: [440, 660], frames: 2205...2205),
        Sound(name: "big-endian PCM in CAF", data: CompressedFiles.pcmBigEndianCAF, fileExtension: "caf", sampleRate: 8000, tones: [440], frames: 1600...1600),
        Sound(name: "float PCM in CAF", data: CompressedFiles.floatStereoCAF, fileExtension: "caf", sampleRate: 8000, tones: [440, 660], frames: 800...800),
    ]

    private func level(_ samples: ArraySlice<Float>, hertz: Double, rate: Int) -> Double {
        var real = 0.0, imaginary = 0.0
        for (index, value) in samples.enumerated() {
            let angle = 2 * Double.pi * hertz * Double(index) / Double(rate)
            real += Double(value) * cos(angle)
            imaginary += Double(value) * sin(angle)
        }
        return (real * real + imaginary * imaginary).squareRoot() / Double(samples.count)
    }

    private func assertFailure(_ data: Data, _ ext: String, _ failure: AudioDecodeFailure, limits: LoomAudioLimits = .plugin, _ message: String = "", line: UInt = #line) {
        XCTAssertThrowsError(try PortableAudioDecoder.decode(data, fileExtension: ext, limits: limits), message, line: line) { XCTAssertEqual($0 as? AudioDecodeFailure, failure, message, line: line) }
    }

    func testRealFilesGiveTheSamplesOfLoomAndTheirTones() throws {
        for sound in sounds {
            let payload = try PortableAudioDecoder.decode(sound.data, fileExtension: sound.fileExtension)
            XCTAssertEqual(payload, try LoomAudioPayload.decodeFile(sound.data, limits: .plugin), sound.name)
            XCTAssertEqual(payload.sampleRate, sound.sampleRate, sound.name)
            XCTAssertEqual(payload.channels, sound.tones.count, sound.name)
            XCTAssertTrue(sound.frames.contains(payload.frames), "\(sound.name) \(payload.frames)")
            XCTAssertNoThrow(try payload.validate(limits: .plugin))
            XCTAssertEqual(try PortableAudioDecoder.decode(sound.data, fileExtension: sound.fileExtension.uppercased()), payload)
            for (channel, tone) in sound.tones.enumerated() {
                let own = level(payload.channel(channel), hertz: tone, rate: sound.sampleRate)
                let other = level(payload.channel(channel), hertz: 1000, rate: sound.sampleRate)
                XCTAssertGreaterThan(own, 0.02, "\(sound.name) \(channel)")
                XCTAssertGreaterThan(own, other * 8, "\(sound.name) \(channel)")
            }
        }
    }

    func testAWrongExtensionOrAnUnknownCodecIsUnsupported() {
        for sound in sounds {
            for ext in ["wav", "m4a", "aac", "caf", "mp3", "flac"] where ext != sound.fileExtension {
                assertFailure(sound.data, ext, .unsupported, "\(sound.name) as \(ext)")
            }
        }
        assertFailure(CompressedFiles.replaced(CompressedFiles.aacStereoM4A, "mp4a", with: "opus"), "m4a", .unsupported)
        assertFailure(CompressedFiles.replaced(CompressedFiles.alacMonoM4A, "alac", with: "ulaw"), "m4a", .unsupported)
        assertFailure(CompressedFiles.replaced(CompressedFiles.alacStereoCAF, "alac", with: "ulaw"), "caf", .unsupported)
        assertFailure(CompressedFiles.pcmMonoCAF + Data(), "wav", .unsupported)
    }

    func testCutFilesAreRefusedAndTheNextFileStillDecodes() throws {
        for sound in sounds {
            let expected = try PortableAudioDecoder.decode(sound.data, fileExtension: sound.fileExtension)
            assertFailure(Data(), sound.fileExtension, .tooLarge)
            assertFailure(sound.data.dropLast(), sound.fileExtension, .malformed, "\(sound.name) minus one byte")
            for length in [1, 11, 12, 13, 20, 40, 100, sound.data.count / 4, sound.data.count / 2, sound.data.count * 3 / 4] {
                do {
                    try PortableAudioDecoder.decode(sound.data.prefix(length), fileExtension: sound.fileExtension).validate(limits: .plugin)
                } catch {
                    XCTAssertNotNil(error as? AudioDecodeFailure, "\(sound.name) \(length)")
                }
                XCTAssertEqual(try PortableAudioDecoder.decode(sound.data, fileExtension: sound.fileExtension), expected)
            }
        }
    }

    func testDamagedFilesAreRefusedOrStayWithinTheLimits() {
        var state: UInt64 = 0x9e37_79b9_7f4a_7c15, accepted = 0, refused = 0
        func next(_ bound: Int) -> Int { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return Int(state % UInt64(bound)) }
        let extremes: [UInt8] = [0, 1, 2, 0x7f, 0x80, 0xff]
        for sound in sounds {
            for _ in 0..<100 {
                var data = sound.data
                for _ in 0...next(3) {
                    let offset = next(2) == 0 ? next(data.count) : next(min(data.count, 400))
                    data[offset] = next(2) == 0 ? extremes[next(extremes.count)] : UInt8(next(256))
                }
                do {
                    let payload = try PortableAudioDecoder.decode(data, fileExtension: sound.fileExtension)
                    XCTAssertNoThrow(try payload.validate(limits: .plugin), sound.name)
                    accepted += 1
                } catch {
                    XCTAssertNotNil(error as? AudioDecodeFailure, sound.name)
                    refused += 1
                }
            }
        }
        XCTAssertGreaterThan(accepted, 0)
        XCTAssertGreaterThan(refused, 0)
    }

    func testClaimsOfLengthRateAndChannelsAreRefusedBeforeDecoding() throws {
        let huge = [UInt8](repeating: 0x0f, count: 1) + [0xff, 0xff, 0xff]
        let longM4A = CompressedFiles.patched(CompressedFiles.aacStereoM4A, "stts", at: 4 + 4 + 4 + 4, huge)
        let longCAF = CompressedFiles.patched(CompressedFiles.alacStereoCAF, "pakt", at: 4 + 8 + 8 + 4, [0xff, 0xff, 0xff, 0xff])
        XCTAssertEqual(try LoomAudioPayload.decodeFile(longM4A, limits: .plugin).sampleRate, 44100)
        XCTAssertEqual(try LoomAudioPayload.decodeFile(longCAF, limits: .plugin).sampleRate, 11025)
        assertFailure(longM4A, "m4a", .tooLong)
        assertFailure(longCAF, "caf", .tooLong)
        assertFailure(CompressedFiles.longStream, "aac", .tooLong)
        let tight = LoomAudioLimits(maxFileBytes: 2 << 20, maxSeconds: 0.05, maxPayloadBytes: 24 << 20)
        for sound in sounds { assertFailure(sound.data, sound.fileExtension, .tooLong, limits: tight, sound.name) }
        let rate96k: [UInt8] = [0x40, 0xf7, 0x70, 0, 0, 0, 0, 0], rate7k: [UInt8] = [0x40, 0xbb, 0x58, 0, 0, 0, 0, 0]
        assertFailure(CompressedFiles.patched(CompressedFiles.pcmMonoCAF, "desc", at: 4 + 8, rate96k), "caf", .unsupported)
        assertFailure(CompressedFiles.patched(CompressedFiles.pcmMonoCAF, "desc", at: 4 + 8, rate7k), "caf", .malformed)
        assertFailure(CompressedFiles.patched(CompressedFiles.pcmMonoCAF, "desc", at: 4 + 8 + 24, [0, 0, 0, 6]), "caf", .unsupported)
        assertFailure(CompressedFiles.patched(CompressedFiles.pcmMonoCAF, "desc", at: 4 + 8 + 24, [0, 0, 0, 9]), "caf", .malformed)
        assertFailure(CompressedFiles.patched(CompressedFiles.aacStereoM4A, "mp4a", at: 4 + 16, [0, 6]), "m4a", .unsupported)
        assertFailure(CompressedFiles.patched(CompressedFiles.aacStereoM4A, "mp4a", at: 4 + 24, [0x1b, 0x58]), "m4a", .malformed)
        var empty = CompressedFiles.monoADTS
        empty.replaceSubrange(3..<6, with: [empty[3] & 0xfc, 0, empty[5] & 0x1f])
        assertFailure(empty, "aac", .malformed)
    }
}
