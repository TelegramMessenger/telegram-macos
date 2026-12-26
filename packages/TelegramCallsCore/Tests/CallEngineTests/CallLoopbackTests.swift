import CallEngine
import Foundation
import XCTest

final class CallLoopbackTests: CallTestCase {
    func testTwoInstancesConnectAndHearEachOtherInEveryVersion() {
        for version in CallInstance.versions {
            let caller = Side(frequency: 440), callee = Side(frequency: 880)
            connect(version, caller, callee)
            XCTAssertTrue(wait(20, [caller, callee]) { caller.events.contains(.connected) && callee.events.contains(.connected) }, "\(version) connects")
            XCTAssertTrue(wait(10, [caller, callee]) { caller.strength(of: 880) > 3_000 && callee.strength(of: 440) > 3_000 }, "\(version) carries sound: \(caller.strength(of: 880)) \(callee.strength(of: 440))")
            XCTAssertLessThan(caller.strength(of: 440), 300, "\(version) plays no echo")
            stop([caller, callee])
            XCTAssertTrue(CallDecoderProgram.endSound(), "\(version) decodes in the program")
        }
    }

    func testMutingReachesTheOtherSideAndTheTapHearsBoth() {
        let caller = Side(frequency: 440), callee = Side(frequency: 880)
        connect("13.0.0", caller, callee)
        let lock = NSLock()
        queue.sync {
            caller.instance?.tapAudio { source, rate, samples in
                lock.lock()
                caller.tapped[source, default: 0] += samples.count / 2 * 48_000 / rate
                lock.unlock()
            }
        }
        XCTAssertTrue(wait(20, [caller, callee]) {
            lock.lock()
            defer { lock.unlock() }
            return callee.strength(of: 440) > 3_000 && caller.tapped[0, default: 0] > 24_000 && caller.tapped[1, default: 0] > 24_000
        })
        queue.sync { caller.instance?.setMuted(true) }
        XCTAssertTrue(wait(10, [caller, callee]) {
            callee.events.contains { if case .remoteMedia(isAudioActive: false, _) = $0 { true } else { false } } && callee.strength(of: 440) < 30
        })
        queue.sync { [caller, callee].forEach { $0.instance = nil } }
    }

    func testBadSetupIsRefused() {
        queue.sync {
            XCTAssertNil(CallInstance(configuration("13.0.0", isOutgoing: true, key: Data(count: 255)), camera: nil, queue: queue) { _ in })
            XCTAssertNil(CallInstance(configuration("1.0", isOutgoing: true), camera: nil, queue: queue) { _ in })
        }
    }

    func testAnEarlyStopStillCompletes() {
        let side = Side(frequency: 440)
        let stopped = expectation(description: "stopped")
        queue.sync {
            side.instance = CallInstance(configuration("13.0.0", isOutgoing: true), camera: nil, queue: queue) { side.events.append($0) }
            side.instance?.stop { _ in stopped.fulfill() }
            side.instance?.stop { _ in XCTFail("stopped twice") }
            side.instance = nil
        }
        wait(for: [stopped], timeout: 10)
    }

    func testAGroupOffersToJoinAndStopsOnce() throws {
        let joined = expectation(description: "joined"), stopped = expectation(description: "stopped")
        var payload = "", source: UInt32 = 0
        var configuration = GroupCallInstance.Configuration()
        configuration.audio = .external(isProcessed: true)
        let group = GroupCallInstance(configuration, camera: nil, queue: queue) { event in
            guard case let .join(text, own) = event else { return }
            (payload, source) = (text, own)
            joined.fulfill()
        }
        group.requestJoin()
        wait(for: [joined], timeout: 10)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any])
        XCTAssertEqual((fields["ssrc"] as? Int32).map(UInt32.init(bitPattern:)), source)
        queue.sync {
            group.stop { stopped.fulfill() }
            group.stop { XCTFail("stopped twice") }
        }
        wait(for: [stopped], timeout: 10)
    }

    #if os(macOS)
    func testEveryBrokenCaptureIsReported() {
        for _ in 0 ..< 100 {
            let failed = expectation(description: "failed")
            let capture = CallCamera("desktop_capturer_screen_-1")
            capture.onFailure = { failed.fulfill() }
            wait(for: [failed], timeout: 5)
        }
    }
    #endif

    func testAConferenceNeedsABlockBeforeItCanEncrypt() throws {
        let key = try XCTUnwrap(CallConference.makeKey())
        XCTAssertEqual(key.publicKey.count, 32)
        let conference = CallConference(key: key.id, user: 1)
        XCTAssertNotNil(conference.joinBlock(after: nil))
        XCTAssertNil(conference.joinBlock(after: Data([1, 2, 3])))
        XCTAssertFalse(conference.apply(Data([1, 2, 3])))
        XCTAssertFalse(conference.apply(Data([1, 2, 3]), isBroadcast: true))
        XCTAssertNil(conference.encrypt(Data([1]), channel: 0))
        XCTAssertNil(conference.decrypt(Data([1]), from: 2))
        XCTAssertNil(conference.removalBlock(for: [2]))
        XCTAssertNil(conference.emoji)
        XCTAssertTrue(conference.takeOutgoing().isEmpty)
        XCTAssertTrue(conference.members.isEmpty)
    }
}
