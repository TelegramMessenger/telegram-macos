import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsH264EncoderTests: XCTestCase {
    private static let sequence: [UInt8] = [103, 100, 0, 30, 172, 43, 64, 80, 23, 252, 184, 8, 128, 0, 0, 3, 0, 128, 0, 0, 30, 6, 208, 68, 35, 80]
    private static let picture: [UInt8] = [104, 206, 60, 48]
    private static let header = [0, 0, 0, 1] + sequence + [0, 0, 0, 1] + picture

    private final class FakeSession: WindowsH264Session {
        let header: [UInt8]
        var delay = 0
        var lastsFor = Int.max
        private(set) var times: [Int64] = []
        private var held: [WindowsH264Packet] = []

        init(header: [UInt8]) { self.header = header }

        func write(_ planes: [UInt8], time: Int64) -> [WindowsH264Packet]? {
            guard times.count < lastsFor else { return nil }
            times.append(time)
            held.append(WindowsH264Packet(bytes: [0, 0, 0, 1, 9, 16, 0, 0, 1, 101, planes[0]], time: time, isKeyFrame: times.count == 1))
            return held.count > delay ? [held.removeFirst()] : []
        }

        func finish() -> [WindowsH264Packet]? {
            defer { held = [] }
            return times.count < lastsFor ? held : nil
        }
    }

    private let session = FakeSession(header: header)
    private let lock = NSLock()
    private var outputs: [PlatformH264Output] = []

    private func configuration(width: Int = 64, height: Int = 48, frameRate: Double = 30, keyFrameInterval: Int = 30, bitRate: Int = 200_000, timescale: Int32 = 90_000) -> PlatformH264EncoderConfiguration {
        PlatformH264EncoderConfiguration(width: width, height: height, frameRate: frameRate, keyFrameInterval: keyFrameInterval, bitRate: bitRate, timescale: timescale)
    }

    private func encoder() throws -> WindowsH264Encoder { try XCTUnwrap(WindowsH264Encoder(configuration: configuration()) { _ in self.session }) }

    private func sample(_ index: Int64, width: Int = 64, look: PlatformVideoFrame.Look = .init(), timescale: Int32 = 30_000) throws -> WindowsVideoSample {
        let planes = [UInt8](repeating: UInt8(truncatingIfNeeded: index + 1), count: PlatformVideoFrame.bytes(width: width, height: 48))
        return WindowsVideoSample(frame: try XCTUnwrap(PlatformVideoFrame(width: width, height: 48, look: look, planes: planes)),
                                  time: try XCTUnwrap(PlatformVideoTime(ticks: index * 1001, timescale: timescale)))
    }

    @discardableResult
    private func encode(_ index: Int64, with encoder: WindowsH264Encoder, look: PlatformVideoFrame.Look = .init()) throws -> Bool {
        let buffer = try XCTUnwrap(encoder.prepareBuffer(from: try sample(index, look: look)))
        return encoder.encode(buffer) { output in self.lock.withLock { self.outputs.append(output) } }
    }

    private var received: [PlatformH264Output] { lock.withLock { outputs } }

    private var frames: [PlatformH264Frame] {
        received.compactMap { if case let .frame(frame) = $0 { return frame } else { return nil } }
    }

    func testLateFramesKeepTheirOwnTimeAndCompletion() throws {
        session.delay = 3
        let encoder = try encoder()
        for index in 0 ..< 10 { XCTAssertTrue(try encode(Int64(index), with: encoder)) }
        encoder.finish()
        XCTAssertEqual(session.times.prefix(3), [0, 333_667, 667_333])
        XCTAssertEqual(frames.count, 10)
        XCTAssertEqual(frames.map(\.presentationTime), (0 ..< 10).map { $0 * 3003 })
        XCTAssertEqual(frames.map(\.data), (1 ... 10).map { Data([0, 0, 0, 2, 101, $0]) })
        XCTAssertEqual(frames.map(\.isKeyFrame), [true] + [Bool](repeating: false, count: 9))
        XCTAssertTrue(frames.allSatisfy { $0.duration == nil && $0.decoderConfiguration == frames[0].decoderConfiguration })
    }

    func testTheHeaderSaysHowColorsAreRead() throws {
        let stream = try XCTUnwrap(WindowsH264Stream(header: Self.header))
        let looks: [(PlatformVideoFrame.Look, [UInt8])] = [
            (.init(), [103, 100, 0, 30, 172, 43, 64, 80, 23, 252, 184, 11, 80, 16, 16, 20, 0, 0, 3, 0, 4, 0, 0, 3, 0, 240, 54, 130, 33, 26, 128]),
            (.init(matrix: .bt601, isFullRange: true), [103, 100, 0, 30, 172, 43, 64, 80, 23, 252, 184, 11, 112, 96, 96, 100, 0, 0, 3, 0, 4, 0, 0, 3, 0, 240, 54, 130, 33, 26, 128]),
        ]
        for (look, sequence) in looks {
            let expected = [1, 100, 0, 30, 0xFF, 0xE1, 0, UInt8(sequence.count)] + sequence + [1, 0, 4] + Self.picture + [0xFD, 0xF8, 0xF8, 0]
            XCTAssertEqual([UInt8](stream.decoderConfiguration(look: look)), expected)
        }
    }

    func testOnlyHighProfilesDescribeTheirSamples() throws {
        for (profile, samples) in [(66, []), (77, []), (88, []), (100, [0xFD, 0xF8, 0xF8, 0]), (110, [0xFD, 0xF8, 0xF8, 0])] as [(UInt8, [UInt8])] {
            let sequence = [103, profile, 0, 30, 172, 43]
            let stream = try XCTUnwrap(WindowsH264Stream(header: [0, 0, 1] + sequence + [0, 0, 1] + Self.picture))
            let expected = [1, profile, 0, 30, 0xFF, 0xE1, 0, 6] + sequence + [1, 0, 4] + Self.picture + samples
            XCTAssertEqual([UInt8](stream.decoderConfiguration(look: .init())), expected)
        }
    }

    func testAnUnknownHeaderIsPassedOnUnchanged() throws {
        for sequence in [[103, 77, 0, 30, 172, 43], [103, 100, 0, 30, 172], [103, 100, 0, 30, 0, 0, 0, 2], Self.sequence.dropLast(16) + [0x80]] as [[UInt8]] {
            let stream = try XCTUnwrap(WindowsH264Stream(header: [0, 0, 1] + sequence + [0, 0, 1] + Self.picture))
            let expected = sequence.last == 0 ? Array(sequence.dropLast()) : sequence
            XCTAssertEqual([UInt8](stream.decoderConfiguration(look: .init())).dropFirst(8).prefix(expected.count), expected[...])
        }
        for header in [[], [0, 0, 1], [0, 0, 1] + Self.sequence, [0, 0, 1] + Self.picture, [0, 0, 1, 103, 100, 0, 0, 1] + Self.picture] as [[UInt8]] {
            XCTAssertNil(WindowsH264Stream(header: header))
        }
    }

    func testAHeaderThatWouldGrowTooLongStaysAsItIs() throws {
        let padded = Self.sequence + [UInt8](repeating: 0, count: 60_000) + [0xFF]
        let stream = try XCTUnwrap(WindowsH264Stream(header: [0, 0, 1] + padded + [0, 0, 1] + Self.picture))
        XCTAssertEqual([UInt8](stream.decoderConfiguration(look: .init()).dropFirst(8).prefix(padded.count)), padded)
    }

    func testStartCodesBecomeLengths() {
        let stream: [UInt8] = [0, 0, 0, 1, 9, 16, 0, 0, 0, 1] + Self.sequence + [0, 0, 1] + Self.picture + [0, 0, 1, 6, 5, 0, 0, 3, 1, 0, 0, 0, 1, 101, 7, 0, 0, 0]
        XCTAssertEqual([UInt8](WindowsH264Stream.lengthPrefixed(stream)), [0, 0, 0, 6, 6, 5, 0, 0, 3, 1, 0, 0, 0, 2, 101, 7])
        for empty in [[], [0, 0, 0, 1], [1, 2, 3], [0, 0, 1, 9, 16]] as [[UInt8]] { XCTAssertTrue(WindowsH264Stream.lengthPrefixed(empty).isEmpty) }
    }

    func testUnsupportedFormatsAndFramesAreRefused() throws {
        let wrong = [configuration(width: 0), configuration(width: 46), configuration(width: 65), configuration(height: 4098), configuration(height: .max),
                     configuration(keyFrameInterval: 0), configuration(bitRate: 0), configuration(bitRate: .max), configuration(timescale: 0)]
        for configuration in wrong {
            XCTAssertNil(WindowsH264Encoder(configuration: configuration) { _ in XCTFail("\(configuration)"); return self.session })
        }
        XCTAssertNil(WindowsH264Encoder(configuration: configuration()) { _ in nil })
        XCTAssertNil(WindowsH264Encoder(configuration: configuration()) { _ in FakeSession(header: []) })
        XCTAssertEqual([29.97, 0, .nan, .infinity, 1000].map { WindowsH264Format(configuration(frameRate: $0))?.frameRate }, [29_970, 30_000, 30_000, 30_000, 240_000])
        let encoder = try encoder()
        XCTAssertNil(encoder.prepareBuffer(from: NSObject()))
        XCTAssertNil(encoder.prepareBuffer(from: try sample(0, width: 66)))
        XCTAssertNil(encoder.prepareBuffer(from: try sample(0, look: .init(turn: .half))))
        XCTAssertNil(encoder.prepareBuffer(from: try sample(.max / 1001, timescale: 1)))
    }

    func testTimesGrowAndColorsStay() throws {
        let encoder = try encoder()
        XCTAssertTrue(try encode(1, with: encoder))
        XCTAssertFalse(try encode(1, with: encoder))
        XCTAssertFalse(try encode(0, with: encoder))
        XCTAssertFalse(try encode(2, with: encoder, look: .init(matrix: .bt601)))
        XCTAssertTrue(try encode(2, with: encoder))
        encoder.finish()
        encoder.finish()
        XCTAssertFalse(try encode(3, with: encoder))
        XCTAssertEqual(frames.map(\.presentationTime), [3003, 6006])
        XCTAssertEqual(received.count, 2)
    }

    func testAnErrorFailsEveryWaitingFrameOnce() throws {
        for lastsFor in 0 ... 3 {
            let session = FakeSession(header: Self.header)
            session.delay = 2
            session.lastsFor = lastsFor
            outputs = []
            let encoder = try XCTUnwrap(WindowsH264Encoder(configuration: configuration()) { _ in session })
            var accepted = 0
            for index in 0 ..< 3 where try encode(Int64(index), with: encoder) { accepted += 1 }
            encoder.finish()
            XCTAssertEqual(received.count, accepted)
            XCTAssertEqual(frames.count, lastsFor == 3 ? 1 : 0)
            XCTAssertEqual(received.filter { $0 == .failed }.count, accepted - frames.count)
            XCTAssertFalse(try encode(5, with: encoder))
        }
    }

    func testAnInvalidatedEncoderDropsEveryWaitingFrameOnce() throws {
        session.delay = 2
        let encoder = try encoder()
        for index in 0 ..< 2 { try encode(Int64(index), with: encoder) }
        encoder.invalidate()
        encoder.invalidate()
        XCTAssertFalse(try encode(5, with: encoder))
        encoder.finish()
        XCTAssertEqual(received, [.dropped, .dropped])
    }
}
