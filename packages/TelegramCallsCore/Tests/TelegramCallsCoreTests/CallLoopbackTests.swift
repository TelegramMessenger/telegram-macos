import CallEngine
import Foundation
import XCTest

private final class QuitAfterTests: NSObject, XCTestObservation {
    func testBundleDidFinish(_: Bundle) { CallInstance.prepareToQuit() }
}

final class CallLoopbackTests: XCTestCase {
    private final class Side {
        var instance: CallInstance?
        var events: [CallInstance.Event] = []
        var tapped: [UInt32: Int] = [:]
        private(set) var heard: [Int16] = []
        private let frequency: Double
        private var sent = 0

        init(frequency: Double) { self.frequency = frequency }

        func exchangeAudio() {
            instance?.push(captured: (sent ..< sent + 480).map { Int16(12_000 * sin(2 * .pi * frequency * Double($0) / 48_000)) })
            sent += 480
            heard = (heard + (instance?.pullPlayed(atMost: 4_800) ?? [])).suffix(48_000)
        }

        func strength(of frequency: Double) -> Double {
            let recent = heard.suffix(24_000)
            guard recent.count == 24_000 else { return 0 }
            let parts = recent.enumerated().reduce(into: (0.0, 0.0)) { parts, sample in
                let angle = 2 * .pi * frequency * Double(sample.offset) / 48_000
                parts.0 += Double(sample.element) * cos(angle)
                parts.1 += Double(sample.element) * sin(angle)
            }
            return 2 * (parts.0 * parts.0 + parts.1 * parts.1).squareRoot() / 24_000
        }
    }

    private let queue = DispatchQueue(label: "CallLoopbackTests")

    override class func setUp() {
        UserDefaults.standard.register(defaults: ["CallsRemoteOpusAudio": false])
        XCTestObservationCenter.shared.addTestObserver(QuitAfterTests())
    }

    private func configuration(_ version: String, isOutgoing: Bool, key: Data = Data((0 ..< 256).map { UInt8($0) })) -> CallInstance.Configuration {
        var configuration = CallInstance.Configuration(version: version, key: key, isOutgoing: isOutgoing)
        configuration.allowsP2P = true
        configuration.audio = .external(isProcessed: true)
        return configuration
    }

    private func connect(_ version: String, _ caller: Side, _ callee: Side) {
        queue.sync {
            for (side, other, isOutgoing) in [(caller, callee, true), (callee, caller, false)] {
                side.instance = CallInstance(configuration(version, isOutgoing: isOutgoing), camera: nil, queue: queue) { [unowned side, unowned other] event in
                    if case let .signaling(data) = event { other.instance?.receive(signaling: data) } else { side.events.append(event) }
                }
                side.instance?.setMuted(false)
            }
        }
    }

    private func wait(_ seconds: Double, _ sides: [Side], until isDone: () -> Bool) -> Bool {
        let end = Date(timeIntervalSinceNow: seconds)
        var next = Date()
        while Date() < end {
            if queue.sync(execute: { sides.forEach { $0.exchangeAudio() }; return isDone() }) { return true }
            next += 0.01
            Thread.sleep(until: next)
        }
        return false
    }

    func testTwoInstancesConnectAndHearEachOtherInEveryVersion() {
        for version in CallInstance.versions {
            let caller = Side(frequency: 440), callee = Side(frequency: 880)
            connect(version, caller, callee)
            XCTAssertTrue(wait(20, [caller, callee]) { caller.events.contains(.connected) && callee.events.contains(.connected) }, "\(version) connects")
            XCTAssertTrue(wait(10, [caller, callee]) { caller.strength(of: 880) > 3_000 && callee.strength(of: 440) > 3_000 }, "\(version) carries sound: \(caller.strength(of: 880)) \(callee.strength(of: 440))")
            XCTAssertLessThan(caller.strength(of: 440), 300, "\(version) plays no echo")
            let stopped = expectation(description: "\(version) stops")
            stopped.expectedFulfillmentCount = 2
            queue.sync {
                for side in [caller, callee] {
                    side.instance?.stop { _ in stopped.fulfill() }
                    side.instance = nil
                }
            }
            wait(for: [stopped], timeout: 10)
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
