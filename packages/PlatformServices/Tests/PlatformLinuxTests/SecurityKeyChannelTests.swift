import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class SecurityKeyChannelTests: XCTestCase {
    private final class Reports: SecurityKeyConnection {
        var sent: [[UInt8]] = []
        var answers: [[UInt8]] = []
        var endless: [UInt8]?
        var waits: [TimeInterval] = []
        var opens: (([UInt8]) -> [[UInt8]])? = { nonce in [SecurityKeyChannelTests.report([255, 255, 255, 255], [0x86, 0, 17] + nonce + SecurityKeyChannelTests.channel + [2, 5, 4, 3, 5])] }

        func send(_ report: [UInt8]) throws {
            sent.append(report)
            if report[4] == 0x86 { answers += opens?(Array(report[7 ..< 15])) ?? [] }
        }

        func receive(for seconds: TimeInterval) throws -> [UInt8]? {
            waits.append(seconds)
            if !answers.isEmpty { return answers.removeFirst() }
            Thread.sleep(forTimeInterval: min(seconds, 0.001))
            return endless
        }
    }

    private static let channel: [UInt8] = [1, 2, 3, 4]
    private let reports = Reports()

    private static func report(_ channel: [UInt8], _ bytes: [UInt8]) -> [UInt8] {
        channel + bytes + [UInt8](repeating: 0, count: 60 - bytes.count)
    }

    private func open(silenceLimit: TimeInterval = 0.05) throws -> SecurityKeyChannel {
        let channel = try SecurityKeyChannel(reports, silenceLimit: silenceLimit) {}
        reports.sent = []
        return channel
    }

    private func next(_ packets: [[UInt8]], for seconds: TimeInterval = 0.005) throws -> SecurityKeyChannel.Event? {
        let channel = try open()
        reports.answers = packets.map { Self.report(Self.channel, $0) }
        return try channel.next(for: seconds)
    }

    private func assertMalformed(_ packets: [[UInt8]], line: UInt = #line) {
        XCTAssertThrowsError(try next(packets), line: line) { XCTAssertEqual($0 as? SecurityKeyFailure, .malformed, line: line) }
    }

    func testSplitsAndJoinsMessages() throws {
        for (count, packets) in [(0, 1), (1, 1), (57, 1), (58, 2), (116, 2), (117, 3), (7609, 129)] {
            let message = (0 ..< count).map { UInt8(truncatingIfNeeded: $0 &* 7) }, channel = try open()
            try channel.send(.message, message)
            XCTAssertEqual(reports.sent.count, packets)
            XCTAssertTrue(reports.sent.allSatisfy { $0.count == 64 && $0.starts(with: Self.channel) })
            XCTAssertEqual(Array(reports.sent[0][4 ..< 7]), [0x90, UInt8(count >> 8), UInt8(count & 0xff)])
            XCTAssertEqual(reports.sent.dropFirst().map { $0[4] }, (0 ..< packets - 1).map { UInt8($0) })
            reports.answers = reports.sent.flatMap { [Self.report([9, 9, 9, 9], [0x90, 0, 1]), $0] }
            XCTAssertEqual(try channel.next(for: 1), .answer(message))
        }
        XCTAssertThrowsError(try open().send(.message, [UInt8](repeating: 0, count: 7610)))
        XCTAssertTrue(reports.sent.isEmpty)
    }

    func testReadsTheStateOfTheKey() throws {
        XCTAssertEqual(try next([[0xbb, 0, 1, 1]]), .waiting(forTouch: false))
        XCTAssertEqual(try next([[0xbb, 0, 1, 2]]), .waiting(forTouch: true))
        XCTAssertEqual(try next([[0xbf, 0, 1, 6]]), .busy)
        XCTAssertNil(try next([]))
        XCTAssertNil(try next([[0, 1, 2]]))
        XCTAssertNil(try next([[0x90, 0, 58]]))
    }

    func testRefusesDamagedMessages() {
        assertMalformed([[0xbf, 0, 1, 1]])
        assertMalformed([[0xbf, 0, 0]])
        assertMalformed([[0x81, 0, 1, 1]])
        assertMalformed([[0xff, 0, 0]])
        assertMalformed([[0x90, 0x1d, 0xba]])
        assertMalformed([[0x90, 0xff, 0xff]])
        assertMalformed([[0x90, 0, 58], [1, 5]])
        assertMalformed([[0x90, 0, 117], [0, 5], [0, 5]])
        assertMalformed([[0x90, 0, 58], [0x90, 0, 1, 0]])
    }

    func testKeepsAStartedMessageBetweenCalls() throws {
        let channel = try open()
        reports.answers = [Self.report(Self.channel, [0x90, 0, 58])]
        XCTAssertNil(try channel.next(for: 0.002))
        reports.answers = [Self.report(Self.channel, [0, 7])]
        XCTAssertEqual(try channel.next(for: 1), .answer([UInt8](repeating: 0, count: 57) + [7]))
        reports.answers = [Self.report(Self.channel, [0x90, 0, 58])]
        XCTAssertNil(try channel.next(for: 0.002))
        try channel.send(.message, [4])
        reports.answers = [Self.report(Self.channel, [0, 7]), Self.report(Self.channel, [0x90, 0, 1, 5])]
        XCTAssertEqual(try channel.next(for: 1), .answer([5]))
    }

    func testOpensOnlyWithItsOwnAnswer() throws {
        let everyone: [UInt8] = [255, 255, 255, 255], own = reports.opens
        reports.opens = { nonce in [
            Self.report(everyone, [0x86, 0, 17] + [UInt8](repeating: 1, count: 8) + [9, 9, 9, 9, 2, 5, 4, 3, 5]), Self.report(everyone, [0xbf, 0, 1, 6]), Self.report(everyone, [0x86, 0, 16] + nonce + [9, 9, 9, 9]),
        ] + (own?(nonce) ?? []) }
        let channel = try open()
        try channel.send(.cancel, [])
        XCTAssertEqual(reports.sent, [Self.report(Self.channel, [0x91, 0, 0])])
        reports.opens = { nonce in [Self.report(everyone, [0x86, 0, 17] + nonce + [1, 2, 3, 4, 2, 5, 4, 3, 1])] }
        XCTAssertThrowsError(try open()) { XCTAssertEqual($0 as? SecurityKeyFailure, .unsupported) }
    }

    func testAsksAgainAndGivesUp() {
        var nonces: [[UInt8]] = []
        reports.opens = { nonce in
            nonces.append(nonce)
            return []
        }
        XCTAssertThrowsError(try open(silenceLimit: 0.6)) { XCTAssertEqual($0 as? SecurityKeyFailure, .silent) }
        XCTAssertEqual(nonces.count, 2)
        XCTAssertEqual(Set(nonces).count, 1)
        XCTAssertThrowsError(try SecurityKeyChannel(reports, silenceLimit: 60) { throw SecurityKeyFailure.cancelled })
    }

    func testEndsInTimeWhenReportsNeverStop() throws {
        let channel = try open(), start = PlatformClock.now
        reports.endless = Self.report([9, 9, 9, 9], [0xbb, 0, 1, 2])
        reports.waits = []
        XCTAssertNil(try channel.next(for: 0.05))
        XCTAssertGreaterThan(reports.waits.count, 1)
        XCTAssertTrue(zip(reports.waits, reports.waits.dropFirst()).allSatisfy(>))
        reports.endless = Self.report(Self.channel, [0xbb, 0, 1, 2])
        channel.cancel()
        reports.endless = [1, 2, 3]
        XCTAssertNil(try channel.next(for: 0.05))
        XCTAssertLessThan(PlatformClock.now - start, 2)
    }
}
