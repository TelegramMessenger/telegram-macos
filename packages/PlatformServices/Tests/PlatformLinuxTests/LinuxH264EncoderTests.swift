import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class LinuxH264EncoderTests: XCTestCase {
    private static let sequence = Data([0x67, 66, 192, 13, 0x80])
    private static let picture = Data([0x68, 0x80])
    private static let idr = Data([0x65, 0x88])
    private static let delta = Data([0x41, 0x90])
    private static let first = LinuxH264Packet.nalUnits([sequence, picture, idr])

    private final class Session: LinuxH264Session {
        let encode: (Int64) -> LinuxH264Packet?

        init(_ encode: @escaping (Int64) -> LinuxH264Packet?) { self.encode = encode }

        func write(_ planes: [UInt8], milliseconds: Int64) -> LinuxH264Packet? {
            XCTAssertEqual(planes, Array(repeating: 128, count: 64 * 48 * 3 / 2))
            return encode(milliseconds)
        }
    }

    private func config(_ width: Int = 64, _ height: Int = 48, rate: Double = 30_000.0 / 1001, interval: Int = 30,
                        bitRate: Int = 512_000, scale: Int32 = 90_000) -> PlatformH264EncoderConfiguration {
        PlatformH264EncoderConfiguration(width: width, height: height, frameRate: rate, keyFrameInterval: interval, bitRate: bitRate, timescale: scale)
    }

    private func sample(_ ticks: Int64, scale: Int32 = 30_000, width: Int = 64, look: PlatformVideoFrame.Look = .init()) throws -> LinuxVideoSample {
        let frame = try XCTUnwrap(PlatformVideoFrame(width: width, height: 48, look: look, planes: Array(repeating: 128, count: width * 48 * 3 / 2)))
        return LinuxVideoSample(frame: frame, time: try XCTUnwrap(PlatformVideoTime(ticks: ticks, timescale: scale)))
    }

    func testRejectsUnrepresentableFormatsAndBuffersBeforeOpening() throws {
        for invalid in [config(0), config(65), config(16, 15), config(3842, 2160), config(2400, 2400), config(rate: .nan),
                        config(rate: 0), config(rate: 61), config(interval: 0), config(interval: .max), config(bitRate: 0), config(bitRate: .max), config(scale: 0)] {
            XCTAssertNil(LinuxH264Encoder(configuration: invalid) { _, _ in XCTFail(); return nil })
        }
        XCTAssertNotNil(LinuxH264Format(config(2160, 3840, rate: 60)))
        let encoder = try XCTUnwrap(LinuxH264Encoder(configuration: config()) { _, _ in XCTFail(); return nil })
        XCTAssertNil(encoder.prepareBuffer(from: NSObject()))
        XCTAssertNil(encoder.prepareBuffer(from: try sample(0, width: 48)))
        XCTAssertNil(encoder.prepareBuffer(from: try sample(0, look: .init(turn: .quarter))))
        XCTAssertNil(encoder.prepareBuffer(from: try sample(.max, scale: 1)))
        XCTAssertFalse(encoder.encode(try sample(0, width: 32)) { _ in XCTFail() })
        encoder.finish()
    }

    func testOneSessionUsesTheFrameColourAndKeepsTheOriginalTimeline() throws {
        let look = PlatformVideoFrame.Look(matrix: .bt601, isFullRange: true)
        let configuration = config()
        var times: [Int64] = [], frames: [PlatformH264Frame] = []
        weak var live: Session?
        let encoder = try XCTUnwrap(LinuxH264Encoder(configuration: configuration) { format, colour in
            XCTAssertTrue(times.isEmpty)
            XCTAssertEqual(format, LinuxH264Format(configuration))
            XCTAssertEqual(colour, look)
            let session = Session { time in
                times.append(time)
                return time == 0 ? Self.first : .nalUnits([Self.delta])
            }
            live = session
            return session
        })
        for time: Int64 in [1001, 2002, 3003, 4004] {
            let input = try sample(time, look: look)
            let buffer = try XCTUnwrap(encoder.prepareBuffer(from: input))
            XCTAssertEqual(buffer.presentationTime, input.time.seconds)
            XCTAssertTrue(encoder.encode(buffer) { output in
                guard case let .frame(frame) = output else { return XCTFail() }
                frames.append(frame)
            })
        }
        XCTAssertFalse(encoder.encode(try sample(4004, look: look)) { _ in XCTFail() })
        XCTAssertFalse(encoder.encode(try sample(5005)) { _ in XCTFail() })
        encoder.finish()
        encoder.finish()
        XCTAssertNil(live)
        XCTAssertEqual(times, [0, 34, 67, 100])
        XCTAssertEqual(frames.map(\.presentationTime), [3003, 6006, 9009, 12012])
        XCTAssertEqual(frames.map(\.isKeyFrame), [true, false, false, false])
        XCTAssertEqual(frames.first?.data, Data([0, 0, 0, 2, 0x65, 0x88]))
        XCTAssertEqual(frames.last?.data, Data([0, 0, 0, 2, 0x41, 0x90]))
        let expected = Data([1, 66, 192, 13, 255, 225, 0, 5, 0x67, 66, 192, 13, 0x80, 1, 0, 2, 0x68, 0x80])
        XCTAssertTrue(frames.allSatisfy { $0.decoderConfiguration == expected })
        XCTAssertFalse(encoder.encode(try sample(5005, look: look)) { _ in XCTFail() })
    }

    func testAFrameCanHaveSeveralSlicesAndARepeatedHeader() throws {
        var stream = LinuxH264Stream()
        _ = try XCTUnwrap(stream.output(Self.first, at: 0))
        let slice = Data([9, 8, 7, 0x65, 1, 2]).dropFirst(3)
        let packet = LinuxH264Packet.nalUnits([Data([9, 16]), Self.sequence, Self.picture, Data([6, 7]), Self.idr, slice])
        guard case let .frame(frame) = stream.output(packet, at: 30) else { return XCTFail() }
        XCTAssertEqual(frame.data, Data([0, 0, 0, 2, 6, 7, 0, 0, 0, 2, 0x65, 0x88, 0, 0, 0, 3, 0x65, 1, 2]))
        XCTAssertTrue(frame.isKeyFrame)
        XCTAssertEqual(frame.presentationTime, 30)
    }

    func testRejectsMissingChangedAndOversizedHeaders() throws {
        var stream = LinuxH264Stream()
        let oversized = Data([0x67, 66]) + Data(repeating: 0, count: 65_534)
        for units in [[], [Self.delta], [Self.idr], [Self.sequence, Self.picture], [Self.sequence, Self.idr], [Data(), Self.idr],
                      [Self.sequence, Self.picture, Self.delta], [oversized, Self.picture, Self.idr]] {
            XCTAssertNil(stream.output(.nalUnits(units), at: 0))
        }
        _ = try XCTUnwrap(stream.output(Self.first, at: 0))
        XCTAssertNil(stream.output(.nalUnits([Self.sequence, Data([0x68, 9]), Self.idr]), at: 1))
        XCTAssertNil(stream.output(.nalUnits([Self.delta, Self.idr]), at: 1))
        XCTAssertNil(stream.output(.nalUnits([Self.picture, Self.idr]), at: 1))
        XCTAssertNil(stream.output(.nalUnits([Data([0xff, 1])]), at: 1))
    }

    func testADropDoesNotEndTheSession() throws {
        let encoder = try XCTUnwrap(LinuxH264Encoder(configuration: config()) { _, _ in
            Session { $0 == 0 ? .dropped : Self.first }
        })
        var replies: [PlatformH264Output] = []
        for time: Int64 in [0, 1001] { XCTAssertTrue(encoder.encode(try sample(time)) { replies.append($0) }) }
        encoder.finish()
        XCTAssertEqual(replies.first, .dropped)
        guard case let .frame(frame) = replies.last else { return XCTFail() }
        XCTAssertEqual(frame.presentationTime, 3003)
    }

    func testFailureAndCancellationAnswerEveryAcceptedFrameOnce() throws {
        for cancel in [true, false] {
            let entered = DispatchSemaphore(value: 0), released = DispatchSemaphore(value: 0)
            let encoder = try XCTUnwrap(LinuxH264Encoder(configuration: config()) { _, _ in
                Session { _ in
                    entered.signal()
                    XCTAssertEqual(released.wait(timeout: .now() + 5), .success)
                    return cancel ? Self.first : nil
                }
            })
            var results: [PlatformH264Output] = []
            for time: Int64 in [0, 1001, 2002, 3003] { XCTAssertTrue(encoder.encode(try sample(time)) { results.append($0) }) }
            XCTAssertEqual(entered.wait(timeout: .now() + 5), .success)
            if cancel { encoder.invalidate() }
            released.signal()
            encoder.finish()
            XCTAssertEqual(results, Array(repeating: cancel ? .dropped : .failed, count: 4))
            XCTAssertFalse(encoder.encode(try sample(4004)) { _ in XCTFail() })
        }
    }

    func testInvalidatingAFilledQueueReleasesTheProducerBeforeTheCodecReturns() throws {
        let started = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
        let encoder = try XCTUnwrap(LinuxH264Encoder(configuration: config()) { _, _ in
            Session { _ in
                started.signal()
                XCTAssertEqual(resume.wait(timeout: .now() + 5), .success)
                return Self.first
            }
        })
        for index: Int64 in 0 ..< 4 {
            XCTAssertTrue(encoder.encode(try sample(index * 1001)) { XCTAssertEqual($0, .dropped) })
        }
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        let next = try sample(4004)
        let rejected = expectation(description: "stopped accepting frames")
        DispatchQueue.global().async {
            XCTAssertFalse(encoder.encode(next) { _ in XCTFail() })
            rejected.fulfill()
        }
        encoder.invalidate()
        wait(for: [rejected], timeout: 2)
        resume.signal()
        encoder.finish()
    }

    func testOpeningFailureCanFinishFromTheCallback() throws {
        let encoder = try XCTUnwrap(LinuxH264Encoder(configuration: config()) { _, _ in nil })
        let done = expectation(description: "finish returned")
        XCTAssertTrue(encoder.encode(try sample(0)) { result in
            encoder.finish()
            XCTAssertEqual(result, .failed)
            done.fulfill()
        })
        wait(for: [done], timeout: 5)
        XCTAssertFalse(encoder.encode(try sample(1001)) { _ in XCTFail() })
    }
}
