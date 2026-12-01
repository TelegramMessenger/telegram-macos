import XCTest
@testable import HarnessCore

final class DictationMicrophonePolicyTests: XCTestCase {
    let ms = DictationClock.millisecond
    let studio = DictationInputFormat(sampleRate: 48_000, channels: 1)

    func decide(running: Bool = true, format: DictationInputFormat? = nil, chosen: String? = "studio", current: String? = "studio", since: UInt64 = 5 * DictationClock.second, recent: Int = 0, failures: Int = 0) -> DictationConfigurationDecision {
        DictationMicrophonePolicy.decide(engineRunning: running, format: format ?? studio, startedFormat: studio, chosenUID: chosen, currentUID: current, sinceStart: since, recentRestarts: recent, failures: failures)
    }

    func testARunningEngineWithTheSameFormatAndDeviceIsLeftAlone() {
        guard case .ignore = decide() else {
            return XCTFail()
        }
    }

    func testChangesRightAfterOurOwnStartAreIgnoredUnlessTheEngineStopped() {
        guard case .ignore = decide(format: DictationInputFormat(sampleRate: 44_100, channels: 2), since: 300 * ms) else {
            return XCTFail()
        }
        XCTAssertEqual(decide(running: false, since: 300 * ms), .restart(after: 0))
    }

    func testAStoppedEngineRestartsInPlaceWithBackoff() {
        XCTAssertEqual(decide(running: false), .restart(after: 0))
        XCTAssertEqual(decide(running: false, recent: 1), .restart(after: 250 * ms))
        XCTAssertEqual(decide(running: false, recent: 2), .restart(after: 500 * ms))
        XCTAssertEqual(decide(running: false, recent: 3), .restart(after: 1_000 * ms))
        XCTAssertEqual(decide(running: false, recent: 4), .restart(after: 2_000 * ms))
        XCTAssertEqual(decide(running: false, recent: 40), .restart(after: 2_000 * ms))
    }

    func testARunningEngineWhoseFormatChangedRestarts() {
        XCTAssertEqual(decide(format: DictationInputFormat(sampleRate: 24_000, channels: 1)), .restart(after: 0))
    }

    func testOnlyAChangeOfTheChosenInputRebuilds() {
        guard case .rebuild = decide(chosen: "macbook", current: "studio") else {
            return XCTFail()
        }
        guard case .rebuild = decide(running: false, chosen: "macbook", current: "studio", since: 10 * ms) else {
            return XCTFail()
        }
        guard case .ignore = decide(chosen: nil, current: "studio") else {
            return XCTFail()
        }
    }

    func testRepeatedFailedRestartsEscalateToARebuild() {
        XCTAssertEqual(decide(running: false, recent: 4, failures: 4), .restart(after: 2_000 * ms))
        guard case .rebuild = decide(running: false, recent: 5, failures: 5) else {
            return XCTFail()
        }
    }

    func testRecentRestartsCountOnlyTheLastTenSeconds() {
        let now = 100 * DictationClock.second
        XCTAssertEqual(DictationMicrophonePolicy.recentRestarts([now - 11 * DictationClock.second, now - 9 * DictationClock.second, now - ms], now: now), 2)
        XCTAssertEqual(DictationMicrophonePolicy.recentRestarts([], now: now), 0)
    }

    func testTheRestartLoopFromTheJournalSettles() {
        var restarts: [UInt64] = []
        var now = 50 * DictationClock.second
        var started = now
        var delays: [UInt64] = []
        for _ in 0..<12 {
            now += 20 * ms
            let decision = DictationMicrophonePolicy.decide(engineRunning: true, format: studio, startedFormat: studio, chosenUID: "studio", currentUID: "studio", sinceStart: DictationClock.saturating(now, since: started), recentRestarts: DictationMicrophonePolicy.recentRestarts(restarts, now: now), failures: 0)
            if case .restart(let after) = decision {
                delays.append(after)
                now += after
                restarts.append(now)
                started = now
            }
            now += DictationClock.second
        }
        XCTAssertTrue(delays.isEmpty)
    }

    func testAnEngineThatKeepsStoppingRightAfterARestartEscalatesToARebuild() {
        var failures = 0
        var restarts: [UInt64] = []
        var now = 50 * DictationClock.second
        var decisions: [DictationConfigurationDecision] = []
        for _ in 0..<8 {
            now += 200 * ms
            failures = DictationMicrophonePolicy.failures(previous: failures, engineRunning: false, sinceStart: 200 * ms)
            let decision = DictationMicrophonePolicy.decide(engineRunning: false, format: studio, startedFormat: studio, chosenUID: "studio", currentUID: "studio", sinceStart: 200 * ms, recentRestarts: DictationMicrophonePolicy.recentRestarts(restarts, now: now), failures: failures)
            decisions.append(decision)
            guard case .restart(let after) = decision else {
                break
            }
            now += after
            restarts.append(now)
        }
        XCTAssertEqual(decisions.prefix(4), [.restart(after: 0), .restart(after: 250 * ms), .restart(after: 500 * ms), .restart(after: 1_000 * ms)])
        guard case .rebuild? = decisions.last, decisions.count == 5 else {
            return XCTFail("\(decisions)")
        }
        XCTAssertEqual(DictationMicrophonePolicy.failures(previous: 4, engineRunning: false, sinceStart: 3 * DictationClock.second), 0)
        XCTAssertEqual(DictationMicrophonePolicy.failures(previous: 2, engineRunning: true, sinceStart: 100 * ms), 2)
    }

    func testDevicePickExplainsItsChoice() {
        let studio = DictationInputDevice(id: 10, uid: "studio", name: "Studio Display Microphone", transport: .usb)
        let builtIn = DictationInputDevice(id: 11, uid: "builtin", name: "MacBook Pro Microphone", transport: .builtIn)
        let phone = DictationInputDevice(id: 12, uid: "phone", name: "MikeRenoir Microphone", transport: .other)
        let headset = DictationInputDevice(id: 13, uid: "bt", name: "AirPods", transport: .bluetooth)
        let devices = [studio, builtIn, phone, headset]
        XCTAssertEqual(DictationInputDevice.pick(devices, defaultID: 10, preferredUID: nil, avoidBluetooth: true, lidClosed: false)?.device, studio)
        XCTAssertEqual(DictationInputDevice.pick(devices, defaultID: 10, preferredUID: nil, avoidBluetooth: true, lidClosed: false)?.reason, "system default")
        XCTAssertEqual(DictationInputDevice.pick(devices, defaultID: 10, preferredUID: "phone", avoidBluetooth: true, lidClosed: false)?.device, phone)
        XCTAssertEqual(DictationInputDevice.pick(devices, defaultID: 13, preferredUID: nil, avoidBluetooth: true, lidClosed: false)?.reason, "built-in instead of Bluetooth")
        XCTAssertEqual(DictationInputDevice.pick(devices, defaultID: 13, preferredUID: nil, avoidBluetooth: true, lidClosed: true)?.device, studio)
        XCTAssertEqual(DictationInputDevice.pick([studio, builtIn], defaultID: 10, preferredUID: "phone", avoidBluetooth: true, lidClosed: false)?.reason, "system default, the picked one is missing")
        XCTAssertEqual(DictationInputDevice.choose([studio, builtIn, phone], defaultID: 10, preferredUID: nil, avoidBluetooth: true, lidClosed: false), studio)
        XCTAssertNil(DictationInputDevice.pick([], defaultID: nil, preferredUID: nil, avoidBluetooth: true, lidClosed: false))
    }

    func testAMicrophoneThatKeepsFailingIsRetriedMoreSlowlyThenGivenUpOn() {
        XCTAssertEqual(DictationMicrophone.rebuildDelay(failures: 1), 250_000_000, "never an immediate retry, which spun the audio queue")
        XCTAssertEqual(DictationMicrophone.rebuildDelay(failures: 4), 1_000_000_000)
        XCTAssertEqual(DictationMicrophone.rebuildDelay(failures: 50), 2_000_000_000, "capped")
        XCTAssertGreaterThan(DictationMicrophone.maxRestartFailures, 5, "a brief device switch still gets its restarts")
    }
}
