import Foundation
import OpusPackets
import PlatformServices
@testable import VoiceRecording
import XCTest

final class LibOpusTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opus-\(UUID().uuidString)")
    private let codec = OggOpusVoiceCodec(packets: LibOpus())

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func path(_ name: String) -> String { folder.appendingPathComponent(name).path }

    private func tone(_ count: Int, _ frequency: Double) -> [Int16] {
        (0 ..< count).map { Int16(8000 * sin(2 * .pi * frequency * Double($0) / Double(voiceSampleRate))) }
    }

    private func bytes(_ samples: [Int16]) -> [UInt8] { [UInt8](recorderPCM16Data(samples)) }

    private func decoded(_ path: String) throws -> [Int16] {
        let data = try XCTUnwrap(FileManager.default.contents(atPath: path))
        let decoder = try XCTUnwrap(OggOpusVoiceDecoder(data, packets: LibOpus()))
        var samples: [Int16] = []
        while let next = decoder.next() { samples += next }
        XCTAssertTrue(decoder.isAtEnd)
        return samples
    }

    private func strength(_ samples: ArraySlice<Int16>, _ frequency: Double) -> Double {
        var (real, imaginary) = (0.0, 0.0)
        for (index, sample) in samples.enumerated() {
            let angle = 2 * .pi * frequency * Double(index) / Double(voiceSampleRate)
            real += Double(sample) * cos(angle)
            imaginary += Double(sample) * sin(angle)
        }
        return 2 * (real * real + imaginary * imaginary).squareRoot() / Double(samples.count)
    }

    func testAToneComesBackInPlaceWithItsExactLength() throws {
        let file = VoiceFile(path: path("tone")), encoder = try XCTUnwrap(codec.encoder(into: file)), sound = tone(96_123, 440)
        XCTAssertTrue(encoder.write(bytes(sound)))
        XCTAssertTrue(encoder.finish())
        let played = try decoded(file.path)
        XCTAssertEqual(played.count, sound.count)
        XCTAssertLessThan(file.data.count, 12_000)
        XCTAssertEqual(LibOpus().makeEncoder()?.lookahead, 312)
        let error = zip(sound, played).dropFirst(4800).dropLast(4800).reduce(0) { $0 + pow(Double($1.0) - Double($1.1), 2) }
        XCTAssertLessThan((error / Double(sound.count - 9600)).squareRoot(), 800)
    }

    func testAPausedCopyDoesNotChangeTheRecording() throws {
        func record(copying: Bool) throws -> [Int16] {
            let file = VoiceFile(path: path("copy-\(copying)")), encoder = try XCTUnwrap(codec.encoder(into: file))
            XCTAssertTrue(encoder.write(bytes(tone(20_000, 300))))
            XCTAssertTrue(encoder.pause())
            if copying {
                XCTAssertTrue(encoder.finishedCopy(at: path("preview")))
                XCTAssertEqual(try decoded(path("preview")).count, 20_000)
            }
            XCTAssertTrue(encoder.resume())
            XCTAssertTrue(encoder.write(bytes(tone(20_000, 900))))
            XCTAssertTrue(encoder.finish())
            return try decoded(file.path)
        }
        let plain = try record(copying: false)
        XCTAssertEqual(plain.count, 40_000)
        XCTAssertEqual(try record(copying: true), plain)
    }

    func testAPreviewIsTheRecordingUpToThePause() throws {
        let sound = tone(20_123, 700)
        let paused = try XCTUnwrap(codec.encoder(into: VoiceFile(path: path("paused"))))
        XCTAssertTrue(paused.write(bytes(sound)))
        XCTAssertTrue(paused.pause())
        XCTAssertTrue(paused.finishedCopy(at: path("preview")))
        let whole = try XCTUnwrap(codec.encoder(into: VoiceFile(path: path("whole"))))
        XCTAssertTrue(whole.write(bytes(sound)))
        XCTAssertTrue(whole.finish())
        XCTAssertEqual(try decoded(path("preview")), try decoded(path("whole")))
    }

    func testTheRecorderKeepsTheChosenPartAndGoesOn() throws {
        let voice = VoiceRecorder(path: path("trim"), queue: .main, codec: codec, devices: HeadlessCaptureDevices(), upload: nil, reportLevel: { _ in }, reportState: { _ in })
        voice.consumePCM(bytes(tone(48_000, 500)))
        voice.consumePCM(bytes(tone(48_000, 1500)))
        XCTAssertTrue(voice.applyTrim(1 ..< 1.5))
        voice.consumePCM(bytes(tone(24_000, 3000)))
        let recorded = try XCTUnwrap(voice.takeData())
        XCTAssertEqual(recorded.duration, 1, accuracy: 1e-8)
        let played = try decoded(recorded.path)
        XCTAssertEqual(played.count, 48_000)
        XCTAssertGreaterThan(strength(played[4800 ..< 19_200], 1500), 7000)
        XCTAssertLessThan(strength(played[4800 ..< 19_200], 500), 100)
        XCTAssertGreaterThan(strength(played[28_800 ..< 43_200], 3000), 7000)
    }

    func testDamagedPacketsAndWrongFramesAreRefused() throws {
        let decoder = try XCTUnwrap(LibOpus().makeDecoder()), encoder = try XCTUnwrap(LibOpus().makeEncoder())
        XCTAssertNil(decoder.decode([]))
        XCTAssertNil(decoder.decode([0xff, 0x00]))
        XCTAssertNil(decoder.decode([0x9b, 0x07]))
        XCTAssertEqual(try XCTUnwrap(LibOpus().makeDecoder()).decode([0x9b, 0x06])?.count, 5760)
        var seed: UInt64 = 7
        for size in 1 ... 1500 {
            let packet = (0 ..< size).map { _ -> UInt8 in
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return UInt8(truncatingIfNeeded: seed >> 56)
            }
            if let samples = decoder.decode(packet) { XCTAssertTrue((1 ... 5760).contains(samples.count)) }
        }
        XCTAssertNil(encoder.encode([]))
        XCTAssertNil(encoder.encode([Int16](repeating: 0, count: 959)))
        XCTAssertGreaterThan(encoder.lookahead, 0)
        XCTAssertEqual(LibOpus().version.prefix(8), "libopus ")
    }
}
