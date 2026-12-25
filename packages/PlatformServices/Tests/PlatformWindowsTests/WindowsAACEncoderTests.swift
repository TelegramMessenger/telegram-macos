import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsAACEncoderTests: XCTestCase {
    private final class FakeSession: WindowsAACSession {
        var written: [[Float]] = []
        var isBroken = false

        func write(_ samples: [Float]) -> [Data]? {
            written.append(samples)
            return isBroken ? nil : [Data([UInt8(written.count)])]
        }

        func finish() -> [Data]? { isBroken ? nil : [Data([0xFF])] }
    }

    private let session = FakeSession()
    private var opened: [WindowsAACFormat] = []

    private func encoder(rate: Int = 44_100, channels: Int = 2, bitRate: Int = 64_000, opens: @escaping (WindowsAACFormat) -> Bool = { _ in true }) -> WindowsAACEncoder? {
        WindowsAACEncoder(configuration: PlatformAACEncoderConfiguration(outputSampleRate: rate, outputChannels: channels, bitRate: bitRate)) {
            self.opened.append($0)
            return opens($0) ? self.session : nil
        }
    }

    private func sample(_ samples: [Float], channels: Int = 1, rate: Int = 48_000, at ticks: Int64 = 0) throws -> PlatformAudioSample {
        PlatformAudioSample(samples: samples, channels: channels, sampleRate: rate, time: try XCTUnwrap(PlatformVideoTime(ticks: ticks, timescale: 1000)))
    }

    func testABufferKnowsItsLengthAndEnd() throws {
        let encoder = try XCTUnwrap(encoder())
        let buffer = try XCTUnwrap(encoder.prepareBuffer(from: try sample([Float](repeating: 0, count: 9_600), channels: 2, at: 500)))
        XCTAssertEqual(buffer.frameCount, 4_800)
        XCTAssertEqual(buffer.sampleRate, 48_000)
        XCTAssertEqual(buffer.endTime, 0.6, accuracy: 0.000_001)
    }

    func testSoundGoesThroughOneSessionInOrder() throws {
        let encoder = try XCTUnwrap(encoder())
        let first = try XCTUnwrap(encoder.prepareBuffer(from: try sample([0.5, .nan, -.infinity])))
        let second = try XCTUnwrap(encoder.prepareBuffer(from: try sample([1])))
        XCTAssertTrue(opened.isEmpty)
        XCTAssertEqual(encoder.encode(first), [Data([1])])
        XCTAssertEqual(encoder.encode(second), [Data([2])])
        XCTAssertEqual(encoder.finish(), [Data([0xFF])])
        XCTAssertEqual(session.written, [[0.5, 0, 0], [1]])
        XCTAssertEqual(opened.map { [$0.inputSampleRate, $0.inputChannels, $0.sampleRate, $0.channels, $0.bitRate] }, [[48_000, 1, 44_100, 2, 64_000]])
        XCTAssertEqual(opened.first?.primingFrames, UInt32(encoder.primingFrames))
        XCTAssertEqual(encoder.finish(), [])
        XCTAssertNil(encoder.encode(second))
    }

    func testTheNextBitRateIsTakenWhenWindowsRefusesOne() throws {
        let cases: [(asked: Int, lowest: UInt32, opened: [UInt32])] = [
            (32_000, 0, [64_000]), (64_000, 96_000, [64_000, 96_000]), (100_000, 0, [128_000]), (500_000, 0, [192_000]),
        ]
        for (asked, lowest, expected) in cases {
            opened = []
            let encoder = try XCTUnwrap(encoder(bitRate: asked) { $0.bitRate >= lowest })
            XCTAssertNotNil(encoder.encode(try XCTUnwrap(encoder.prepareBuffer(from: try sample([0])))))
            XCTAssertEqual(opened.map(\.bitRate), expected)
        }
    }

    func testUnsupportedFormatsAreRefused() throws {
        for (rate, channels, bitRate) in [(0, 2, 64_000), (22_050, 2, 64_000), (44_100, 0, 64_000), (44_100, 3, 64_000), (44_100, 2, 0)] {
            XCTAssertNil(encoder(rate: rate, channels: channels, bitRate: bitRate))
        }
        let encoder = try XCTUnwrap(encoder())
        XCTAssertNil(encoder.prepareBuffer(from: NSObject()))
        for (count, channels, rate) in [(0, 1, 48_000), (3, 2, 48_000), (6, 3, 48_000), (2, 0, 48_000), (2, 1, 0), (2, 1, -1), (2, 1, .max)] {
            XCTAssertNil(encoder.prepareBuffer(from: try sample([Float](repeating: 0, count: count), channels: channels, rate: rate)))
        }
    }

    func testAnErrorOrAnotherFormatEndsTheRecording() throws {
        let breaks: [(WindowsAACEncoder) throws -> [Data]?] = [
            { encoder in
                self.session.isBroken = true
                defer { self.session.isBroken = false }
                return encoder.encode(try XCTUnwrap(encoder.prepareBuffer(from: try self.sample([0]))))
            },
            { encoder in encoder.encode(try XCTUnwrap(encoder.prepareBuffer(from: try self.sample([0], rate: 44_100)))) },
            { encoder in encoder.encode(try XCTUnwrap(encoder.prepareBuffer(from: try self.sample([0, 0], channels: 2)))) },
        ]
        for broken in breaks {
            let encoder = try XCTUnwrap(encoder())
            let buffer = try XCTUnwrap(encoder.prepareBuffer(from: try sample([0])))
            XCTAssertNotNil(encoder.encode(buffer))
            XCTAssertNil(try broken(encoder))
            XCTAssertNil(encoder.encode(buffer))
            XCTAssertNil(encoder.finish())
        }
    }

    func testWithoutSoundThereIsNothingToFinish() throws {
        let silent = try XCTUnwrap(encoder())
        XCTAssertEqual(silent.finish(), [])
        XCTAssertTrue(opened.isEmpty)
        let missing = try XCTUnwrap(encoder { _ in false })
        XCTAssertNil(missing.encode(try XCTUnwrap(missing.prepareBuffer(from: try sample([0])))))
        XCTAssertNil(missing.finish())
    }
}
