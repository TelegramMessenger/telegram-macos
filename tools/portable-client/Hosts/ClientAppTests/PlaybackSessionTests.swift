import Foundation
import MediaPlayback
import PlatformServices
import XCTest

final class PlaybackSessionTests: XCTestCase {
    private enum Command: UInt8 { case open = 1, provide, info, frames, sound, close }
    private let helpers = HeadlessIsolatedHelpers(), helperName = IsolatedHelper.mediaPlayback.name
    private lazy var service = IsolatedTransport(helper: .mediaPlayback, backend: helpers)
    private var commands: [Command] { helpers.receivedPayloads(of: helperName).compactMap { $0.first.flatMap(Command.init) } }

    private static func reply(_ words: UInt64...) -> HeadlessIsolatedHelpers.Answer {
        .reply(Data(words.flatMap { word in (0 ..< 8).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) } }))
    }

    private static func info(picture: Bool, audio: Bool) -> HeadlessIsolatedHelpers.Answer {
        let side: UInt64 = picture ? 1 : 0
        return reply(0, side, side, 1, audio ? 1 : 0, 0)
    }

    private func handle(_ respond: @escaping (Command) -> HeadlessIsolatedHelpers.Answer) {
        helpers.handle(helperName) { request, answer in
            guard let command = request.payload.first.flatMap(Command.init) else { return answer(.failure(.malformedInput)) }
            answer(respond(command))
        }
    }

    func testCloseWhileReading() { checkInterruptedOpen(close: true) }
    func testDeinitWhileReading() { checkInterruptedOpen(close: false) }

    private func checkInterruptedOpen(close: Bool) {
        let requested = expectation(description: "range requested"), closed = expectation(description: "closed"), done = expectation(description: "open ended")
        handle { command in
            if command == .close { closed.fulfill() }
            return command == .open ? Self.reply(1, 0, 1) : Self.reply(0)
        }
        var supply: ((Data?) -> Void)?
        var session: PlaybackSession? = PlaybackSession(size: 1, edge: 1, rate: 1, service: service) { _, completion in
            supply = completion
            requested.fulfill()
        }
        weak var owner: PlaybackSession?
        owner = session
        var cancelled: [Int] = []
        done.expectedFulfillmentCount = 2
        for index in 0 ..< 2 {
            session?.open { info in
                XCTAssertNil(info)
                cancelled.append(index)
                done.fulfill()
            }
        }
        wait(for: [requested], timeout: 2)
        if close { session?.close() } else { session = nil }
        wait(for: [closed, done], timeout: 2)
        supply?(Data([0]))
        let drained = expectation(description: "late response processed")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
        XCTAssertEqual(cancelled, [0, 1])
        XCTAssertEqual(commands, [.open, .close])
        session = nil
        XCTAssertNil(owner)
    }

    func testCloseCancelsOutstandingFrameAndSoundReads() {
        let reads = expectation(description: "two pending reads"), done = expectation(description: "both cancelled")
        reads.expectedFulfillmentCount = 2
        done.expectedFulfillmentCount = 2
        handle { $0 == .open ? Self.info(picture: true, audio: true) : Self.reply(1, 0, 1) }
        let session = PlaybackSession(size: 1, edge: 1, rate: 1, service: service) { _, _ in reads.fulfill() }
        session.open { _ in
            session.frames(from: 0, count: 1) { XCTAssertNil($0); done.fulfill() }
            session.sound(from: 0, count: 1) { XCTAssertNil($0); done.fulfill() }
        }
        wait(for: [reads], timeout: 2)
        session.close()
        wait(for: [done], timeout: 2)
    }

    func testQueuedOpenReplacesDecoderAfterAnotherSessionCrashes() throws {
        let service = IsolatedTransport(helper: .mediaPlayback, backend: helpers, callbackQueue: .main)
        let busy = expectation(description: "first session running"), ready = expectation(description: "second session ready")
        helpers.handle(helperName) { _, _ in busy.fulfill() }
        let first = PlaybackSession(size: 1, edge: 1, rate: 1, service: service) { _, supply in supply(nil) }
        let second = PlaybackSession(size: 1, edge: 1, rate: 1, service: service) { _, supply in supply(Data([9])) }
        first.open { _ in }
        wait(for: [busy], timeout: 2)
        handle { command in
            switch command {
            case .open: return Self.reply(1, 0, 1)
            case .info: return Self.info(picture: false, audio: true)
            default: return Self.reply(0)
            }
        }
        second.open { info in
            XCTAssertEqual(info?.hasAudio, true)
            ready.fulfill()
        }
        helpers.crash(helperName)
        wait(for: [ready], timeout: 2)
        let ids = helpers.receivedPayloads(of: helperName).map { $0[8 ..< 16] }
        let queued = try XCTUnwrap(ids.dropFirst().first)
        XCTAssertEqual(zip(commands, ids).filter { $0.1 == queued }.map { $0.0 }, [.open, .close])
        let decoder = try XCTUnwrap(ids.last)
        XCTAssertNotEqual(queued, decoder)
        XCTAssertNotEqual(ids.first, decoder)
        XCTAssertEqual(zip(commands, ids).filter { $0.1 == decoder }.map { $0.0 }, [.open, .provide, .info])
        first.close()
        second.close()
    }

    func testSecondLeaseLossEndsOpenWithoutProvidingStaleBytes() {
        let service = IsolatedTransport(helper: .mediaPlayback, backend: helpers, callbackQueue: .main)
        let done = expectation(description: "open failed")
        var leases: [IsolatedLease] = []
        handle { $0 == .open ? Self.reply(1, 0, 1) : Self.reply(0) }
        let session = PlaybackSession(size: 1, edge: 1, rate: 1, service: service) { [helpers, helperName] _, supply in
            guard leases.count < 2 else { return supply(nil) }
            leases.append(service.lease { supply(Data([9])) })
            helpers.crash(helperName)
        }
        session.open { info in
            XCTAssertNil(info)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(commands.filter { $0 != .close }, [.open, .open])
        session.close()
    }

    func testRejectedRangeStopsOpen() {
        let done = expectation(description: "open failed")
        handle { $0 == .open ? Self.reply(1, 0, 1) : .failure(.unsupportedInput) }
        let session = PlaybackSession(size: 1, edge: 1, rate: 1, service: service) { _, supply in supply(Data([0])) }
        session.open { info in
            XCTAssertNil(info)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(commands.filter { $0 != .close }, [.open, .provide])
        session.close()
    }

    func testLongFilesMayAskForMoreRangesToOpen() {
        for (size, limit) in [(1, 400), (100 << 18, 500), (8 << 30, 4096)] as [(Int64, Int)] {
            let done = expectation(description: "open ended")
            handle { $0 == .open || $0 == .info ? Self.reply(1, 0, 1) : Self.reply(0) }
            var reads = 0
            let session = PlaybackSession(size: size, edge: 1, rate: 1, service: service) { _, supply in
                reads += 1
                supply(Data([0]))
            }
            session.open { info in
                XCTAssertNil(info)
                done.fulfill()
            }
            wait(for: [done], timeout: 120)
            XCTAssertEqual(reads, limit)
            session.close()
        }
        XCTAssertEqual(commands.filter { $0 == .open }.count, 3)
    }

    func testLongFilesAskForNoMoreRangesToPlay() {
        let done = expectation(description: "sound ended")
        handle { $0 == .open ? Self.info(picture: false, audio: true) : $0 == .sound ? Self.reply(1, 0, 1) : Self.reply(0) }
        var reads = 0
        let session = PlaybackSession(size: 8 << 30, edge: 1, rate: 1, service: service) { _, supply in
            reads += 1
            supply(Data([0]))
        }
        session.open { _ in
            session.sound(from: 0, count: 4) { sound in
                XCTAssertNil(sound)
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 120)
        XCTAssertEqual(reads, 400)
        session.close()
    }

    func testKeepsDecoderWhileWaitingForRange() {
        let done = expectation(description: "decoder ready")
        handle { command in
            switch command {
            case .open: return Self.reply(1, 0, 1)
            case .info: return Self.info(picture: true, audio: false)
            default: return Self.reply(0)
            }
        }
        let session = PlaybackSession(size: 1, edge: 1, rate: 1, service: service) { [service] _, supply in
            service.endIfIdle()
            supply(Data([0]))
        }
        session.open { info in
            XCTAssertNotNil(info)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(helpers.launchCount(of: helperName), 1)
        session.close()
    }

    func testSoundRangeArrivesDuringFrameRecovery() { checkRecovery(.during) }
    func testSoundRangeArrivesAfterFrameRecovery() { checkRecovery(.after) }
    func testOldSoundRangeTimesOutAfterFrameRecovery() { checkRecovery(.timeout) }
    func testClosingDuringFrameRecoveryStopsBothRequests() { checkRecovery(.close) }

    private enum Recovery { case during, after, timeout, close }

    private func checkRecovery(_ scenario: Recovery) {
        let read = expectation(description: "waiting for audio"), header = expectation(description: "reopening")
        let sound = expectation(description: "audio completed"), frames = expectation(description: "frames completed")
        var crashed = false
        handle { command in
            switch command {
            case .open where crashed: return Self.reply(1, 0, 1)
            case .open, .info: return Self.info(picture: true, audio: true)
            case .sound: return crashed ? Self.reply(0, 0, 1, 48_000, 1, 7) : Self.reply(1, 0, 1)
            case .frames where !crashed:
                crashed = true
                return .crash
            case .frames: return Self.reply(0, 1, 0)
            default: return Self.reply(0)
            }
        }
        var oldRange: ((Data?) -> Void)?, newRange: ((Data?) -> Void)?
        let session = PlaybackSession(size: 1, edge: 1, rate: 1, service: service) { _, completion in
            if oldRange == nil {
                oldRange = completion
                read.fulfill()
            } else {
                newRange = completion
                header.fulfill()
            }
        }
        session.open { _ in
            session.sound(from: 0, count: 4) { result in
                XCTAssertEqual(result?.samples, scenario == .close ? nil : [7, 0, 0, 0])
                sound.fulfill()
            }
        }
        wait(for: [read], timeout: 2)
        session.frames(from: 0, count: 1) { batch in
            XCTAssertEqual(batch?.ended, scenario == .close ? nil : true)
            frames.fulfill()
        }
        wait(for: [header], timeout: 2)
        let alreadyOpen = scenario == .after || scenario == .timeout
        if alreadyOpen {
            newRange?(Data([0]))
            wait(for: [frames], timeout: 2)
        }
        oldRange?(scenario == .timeout ? nil : Data([0]))
        if !alreadyOpen {
            DispatchQueue.main.async {
                if scenario == .close { session.close() }
                newRange?(Data([0]))
            }
            wait(for: [frames], timeout: 2)
        }
        wait(for: [sound], timeout: 2)
        let expected: [Command] = [.open, .sound, .frames, .open]
        XCTAssertEqual(commands.filter { $0 != .close }, scenario == .close ? expected : expected + [.provide, .info, .frames, .sound])
        session.close()
    }

    func testSecondFailureEndsSound() {
        let done = expectation(description: "sound failed")
        handle { $0 == .open ? Self.info(picture: false, audio: true) : .failure(.unsupportedInput) }
        let session = PlaybackSession(size: 1, edge: 1, rate: 1, service: service) { _, supply in supply(nil) }
        session.open { _ in
            session.sound(from: 0, count: 4) { sound in
                XCTAssertNil(sound)
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(commands, [.open, .sound, .close, .open, .sound])
        session.close()
    }

    func testSoundResumesAfterDecoderLossDuringProvide() {
        let done = expectation(description: "audio received")
        var crashed = false, opened = false, supplied = false
        handle { command in
            switch command {
            case .open:
                opened = true
                return Self.info(picture: false, audio: true)
            case .sound where !opened: return .failure(.unsupportedInput)
            case .sound: return supplied ? Self.reply(0, 0, 1, 48_000, 1, 7) : Self.reply(1, 262_144, 1)
            case .provide where !crashed:
                (crashed, opened) = (true, false)
                return .crash
            case .provide: supplied = true
            default: break
            }
            return Self.reply(0)
        }
        let session = PlaybackSession(size: 262_145, edge: 1, rate: 1, service: service) { range, supply in
            XCTAssertEqual(range, 262_144 ..< 262_145)
            supply(Data([9]))
        }
        session.open { _ in
            session.sound(from: 0, count: 4) { sound in
                XCTAssertEqual(sound?.samples, [7, 0, 0, 0])
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(helpers.launchCount(of: helperName), 2)
        XCTAssertEqual(commands.filter { $0 != .close }, [.open, .sound, .provide, .open, .sound, .provide, .sound])
        session.close()
    }
}
