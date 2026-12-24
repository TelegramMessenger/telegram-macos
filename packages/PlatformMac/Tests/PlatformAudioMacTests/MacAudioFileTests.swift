import AVFoundation
import PlatformAudioMac
import XCTest

enum Fixtures {
    static func wavHeader(tag: UInt8 = 1, dataBytes: Int) -> Data {
        func size(_ value: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        let format: [UInt8] = [16, 0, 0, 0, tag, 0, 1, 0, 0x40, 0x1f, 0, 0, 0x80, 0x3e, 0, 0, 2, 0, 16, 0]
        return Data("RIFF".utf8 + size(36 + dataBytes) + "WAVEfmt ".utf8 + format + "data".utf8 + size(dataBytes))
    }
}

final class MacAudioFileTests: XCTestCase {
    func testAFileGivesItsFormatAndItsSamples() throws {
        let levels = (0..<300).map { Int16($0 * 100) }
        let data = Fixtures.wavHeader(dataBytes: 600) + Data(levels.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8(truncatingIfNeeded: $0 >> 8)] })
        let file = try XCTUnwrap(MacAudioFile(data, kind: .wav)), format = try XCTUnwrap(file.format)
        XCTAssertEqual(file.kind, .wav)
        XCTAssertEqual(format.codec, .linearPCM)
        XCTAssertEqual(format.sampleRate, 8000)
        XCTAssertEqual([format.channels, format.bitsPerChannel, format.framesPerPacket], [1, 16, 1])
        XCTAssertEqual(file.packetCount, 300)
        XCTAssertEqual(file.estimatedDuration, 0.0375)
        let reader = try XCTUnwrap(MacAudioReader(file))
        XCTAssertTrue(reader.setOutput(sampleRate: 8000, channels: 1))
        var planes = [Float](repeating: 0, count: 128), samples: [Float] = []
        XCTAssertNil(reader.read(&planes, channels: 2, capacity: 128))
        while let (frames, smallestPlaneBytes) = reader.read(&planes, channels: 1, capacity: 128), frames > 0 {
            XCTAssertEqual(smallestPlaneBytes, frames * 4)
            samples += planes.prefix(frames)
        }
        XCTAssertEqual(samples, levels.map { Float($0) / 32768 })
    }

    func testAACSamplesDoNotDependOnTheStackOfTheCaller() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        let tone = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 22050))
        tone.frameLength = 22050
        for frame in 0..<22050 { tone.floatChannelData![0][frame] = Float(sin(Double(frame) * 0.047)) * 0.4 }
        try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1]).write(from: tone)
        let data = try Data(contentsOf: url)
        func samples() throws -> [Float] {
            let reader = try XCTUnwrap(MacAudioReader(XCTUnwrap(MacAudioFile(data, kind: .m4a))))
            XCTAssertTrue(reader.setOutput(sampleRate: 44100, channels: 1))
            var plane = [Float](repeating: 0, count: 4096), samples: [Float] = []
            while let (frames, _) = reader.read(&plane, channels: 1, capacity: 4096), frames > 0 { samples += plane.prefix(frames) }
            return samples
        }
        let expected = try samples()
        XCTAssertGreaterThanOrEqual(expected.count, 22050)
        for offset in stride(from: 16, through: 64, by: 16) {
            XCTAssertTrue(try withUnsafeTemporaryAllocation(byteCount: offset, alignment: 16) { _ in try samples() } == expected, "offset \(offset)")
        }
    }

    func testOtherCodecsAndBrokenFilesAreNotNamed() {
        XCTAssertNil(MacAudioFile(Data("not a sound".utf8), kind: .m4a))
        XCTAssertNil(MacAudioFile(Fixtures.wavHeader(tag: 7, dataBytes: 600) + Data(count: 600), kind: .wav)?.format?.codec)
    }
}
