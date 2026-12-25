import CallSoundFixtures
import Dispatch
import Foundation
import PlatformServices
import XCTest

final class DesktopCallSoundTests: XCTestCase {
    private final class FakeMicrophone {
        let isHeld = Shared(false)
        let attempts = Shared(0)
        let voices = Shared<[FakeVoice]>([])

        func open() -> DesktopCallMicrophoneSession {
            attempts.change { $0 += 1 }
            _ = isHeld.wait { !$0 }
            let voice = FakeVoice()
            voices.change { $0.append(voice) }
            return (48_000, { voice.closings.change { $0 += 1 } })
        }
    }

    private final class FakeVoice {
        let closings = Shared(0)
    }

    private let host = FakeCallSoundHost()
    private let microphone = FakeMicrophone()
    private let queue = DispatchQueue(label: "desktop-call")
    private let includesMicrophone = Shared(false)
    private let heard = Shared<[[PlatformCallStream]]>([])

    private lazy var sound = DesktopCallSound(name: "tests", usedTapError: 22, isSupported: { true }, open: { [host] in try host.openSource() })

    private func makeTap(on queue: DispatchQueue, includesMicrophone: @escaping () -> Bool, handler: @escaping ([PlatformCallStream]) -> Void) throws -> PlatformCallTap {
        try sound.makeTap(openMicrophone: { [microphone] _, _, _ in microphone.open() }, queue: queue, includesMicrophone: includesMicrophone, handler: handler)
    }

    private func makeTap() throws -> PlatformCallTap {
        try makeTap(on: queue, includesMicrophone: { [includesMicrophone] in includesMicrophone.value }, handler: { [heard] streams in heard.change { $0.append(streams) } })
    }

    private func startedTap(on queue: DispatchQueue = DispatchQueue(label: "another desktop call"), includesMicrophone: Bool = false) throws -> (PlatformCallTap, Shared<[[PlatformCallStream]]>) {
        let heard = Shared<[[PlatformCallStream]]>([])
        let tap = try makeTap(on: queue, includesMicrophone: { includesMicrophone }, handler: { streams in heard.change { $0.append(streams) } })
        try tap.start()
        return (tap, heard)
    }

    private func started() throws -> (PlatformCallTap, FakeCallSoundSource) {
        let tap = try makeTap()
        try tap.start()
        return (tap, try XCTUnwrap(host.sources.value.last))
    }

    private func hear(_ source: FakeCallSoundSource, frames: Int = 480, level: Float = 0.5) -> [PlatformCallStream] {
        let count = heard.value.count
        source.play([Float](repeating: level, count: 2 * frames))
        XCTAssertTrue(heard.wait { $0.count > count })
        return heard.value.last ?? []
    }

    private func openedVoice(_ source: FakeCallSoundSource, count: Int = 1) throws -> FakeVoice {
        includesMicrophone.change { $0 = true }
        var tries = 0
        while tries < 5_000 {
            let streams = hear(source)
            if microphone.voices.value.count >= count, streams.count == 2 { break }
            tries += 1
            Thread.sleep(forTimeInterval: 0.001)
        }
        XCTAssertEqual(microphone.voices.value.count, count)
        return try XCTUnwrap(microphone.voices.value.last)
    }

    func testTheSoundOfTheAppArrivesInOrderAsOneStereoStreamOnTheQueue() throws {
        let key = DispatchSpecificKey<Bool>(), onQueue = Shared<[Bool]>([])
        queue.setSpecific(key: key, value: true)
        let tap = try sound.makeTap(queue: queue, includesMicrophone: { true }, handler: { [heard] streams in
            onQueue.change { $0.append(DispatchQueue.getSpecific(key: key) == true) }
            heard.change { $0.append(streams) }
        })
        XCTAssertEqual(tap.sampleRate, 48_000)
        try tap.start()
        let source = try XCTUnwrap(host.sources.value.last)
        let chunks = (0 ..< 200).map { [Float](repeating: Float($0) / 200, count: 960) }
        source.play([])
        chunks.forEach(source.play)
        XCTAssertTrue(heard.wait { $0.count == 200 })
        XCTAssertEqual(heard.value, chunks.map { [PlatformCallStream(samples: $0, channels: 2, isRemote: true)] })
        XCTAssertEqual(onQueue.value, [Bool](repeating: true, count: 200))
        tap.stop()
    }

    func testRemoteBufferSanitizesNonFiniteSamplesAndOddTrailingSample() throws {
        let (tap, source) = try started()
        let count = heard.value.count
        source.play([0.25, .nan, -.infinity, .infinity, 0.5])
        XCTAssertTrue(heard.wait { $0.count > count })
        let remote = try XCTUnwrap(heard.value.last?.first)
        XCTAssertTrue(remote.isRemote)
        XCTAssertEqual(remote.channels, 2)
        XCTAssertEqual(remote.frameCount, 2)
        XCTAssertEqual(remote.samples, [0.25, 0, 0, 0])
        tap.stop()
    }

    func testTheSoundOfTheAppGoesOnWhileTheMicrophoneIsStillOpening() throws {
        microphone.isHeld.change { $0 = true }
        includesMicrophone.change { $0 = true }
        let (tap, source) = try started()
        _ = hear(source)
        XCTAssertTrue(microphone.attempts.wait { $0 == 1 })
        for _ in 0 ..< 20 { XCTAssertEqual(hear(source).map(\.isRemote), [true]) }
        tap.stop()
        XCTAssertTrue(source.closings.wait { $0 == 1 })
        microphone.isHeld.change { $0 = false }
        XCTAssertTrue(microphone.voices.wait { $0.count == 1 })
        XCTAssertTrue(try XCTUnwrap(microphone.voices.value.first).closings.wait { $0 == 1 })
        XCTAssertEqual(microphone.attempts.value, 1)
    }

    func testALostDeviceIsOpenedAgainAfterAPause() throws {
        let (tap, source) = try started()
        _ = hear(source)
        host.failures.change { $0 = [.coreAudio("open", -1), .coreAudio("open", -2)] }
        let start = Date()
        source.play(nil)
        XCTAssertTrue(host.sources.wait { $0.count == 2 })
        XCTAssertGreaterThan(Date().timeIntervalSince(start), 0.5)
        XCTAssertEqual(host.attempts.value, 4)
        XCTAssertEqual(source.closings.value, 1)
        XCTAssertEqual(hear(try XCTUnwrap(host.sources.value.last), level: 0.25), [PlatformCallStream(samples: [Float](repeating: 0.25, count: 960), channels: 2, isRemote: true)])
        tap.stop()
    }

    func testThePauseGrowsUntilSoundArrives() throws {
        let (tap, _) = try started()
        func secondsToOpenAgain() throws -> Double {
            Thread.sleep(forTimeInterval: 0.05)
            let count = host.sources.value.count, start = Date()
            try XCTUnwrap(host.sources.value.last).play(nil)
            XCTAssertTrue(host.sources.wait { $0.count == count + 1 })
            return Date().timeIntervalSince(start)
        }
        _ = try secondsToOpenAgain()
        _ = try secondsToOpenAgain()
        XCTAssertGreaterThan(try secondsToOpenAgain(), 0.75)
        let lost = try XCTUnwrap(host.sources.value.last)
        lost.play(nil)
        XCTAssertTrue(lost.closings.wait { $0 == 1 })
        Thread.sleep(forTimeInterval: 0.05)
        let start = Date()
        let (other, _) = try startedTap()
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.2)
        _ = hear(try XCTUnwrap(host.sources.value.last))
        XCTAssertLessThan(try secondsToOpenAgain(), 1.2)
        [tap, other].forEach { $0.stop() }
    }

    func testStoppingEndsTheSearchForALostDevice() throws {
        let (tap, source) = try started()
        host.failures.change { $0 = [PlatformCallSoundError](repeating: .coreAudio("open", -1), count: 1_000) }
        source.play(nil)
        XCTAssertTrue(host.attempts.wait { $0 == 2 })
        tap.stop()
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertLessThanOrEqual(host.attempts.value, 3)
    }

    func testAStartThatFailsThrowsTheErrorOfTheDevice() throws {
        host.failures.change { $0 = [.coreAudio("listen", -2_004_287_484)] }
        let tap = try makeTap()
        XCTAssertThrowsError(try tap.start()) { XCTAssertEqual($0 as? PlatformCallSoundError, .coreAudio("listen", -2_004_287_484)) }
        tap.stop()
        XCTAssertEqual(host.attempts.value, 1)
    }

    func testStopEndsAStartThatStillWaits() throws {
        host.isHeld.change { $0 = true }
        let tap = try makeTap(), isStarted = Shared(false)
        DispatchQueue.global().async {
            do { try tap.start() } catch { XCTFail(String(describing: error)) }
            isStarted.change { $0 = true }
        }
        XCTAssertTrue(host.attempts.wait { $0 == 1 })
        tap.stop()
        XCTAssertTrue(isStarted.wait(seconds: 2) { $0 })
        host.isHeld.change { $0 = false }
        XCTAssertTrue(host.sources.wait { $0.count == 1 })
        XCTAssertTrue(host.sources.value[0].closings.wait { $0 == 1 })
        XCTAssertEqual(host.attempts.value, 1)
    }

    func testAStopBesideAStartLeavesNothingOpen() throws {
        let taps = try (0 ..< 2_000).map { _ in try makeTap() }
        for tap in taps {
            DispatchQueue.concurrentPerform(iterations: 2) { index in
                if index == 0 { try? tap.start() } else { tap.stop() }
            }
        }
        withExtendedLifetime(taps) {
            XCTAssertTrue(host.sources.value.allSatisfy { source in source.closings.wait(seconds: 2) { $0 == 1 } })
        }
    }

    func testStopInsideTheHandlerIsTheLastSound() throws {
        let holder = Shared<PlatformCallTap?>(nil), calls = Shared(0)
        let tap = try makeTap(on: queue, includesMicrophone: { true }, handler: { _ in
            holder.value?.stop()
            calls.change { $0 += 1 }
        })
        holder.change { $0 = tap }
        try tap.start()
        let source = try XCTUnwrap(host.sources.value.last)
        for _ in 0 ..< 10 { source.play([Float](repeating: 0.5, count: 960)) }
        XCTAssertTrue(source.closings.wait { $0 == 1 })
        queue.sync {}
        XCTAssertEqual(calls.value, 1)
        XCTAssertTrue(microphone.voices.value.allSatisfy { voice in voice.closings.wait { $0 == 1 } })
        holder.change { $0 = nil }
    }

    func testStopInsideTheQuestionKeepsTheSoundFromTheHandler() throws {
        let key = DispatchSpecificKey<Bool>()
        queue.setSpecific(key: key, value: true)
        for stopsOnQueue in [false, true] {
            let holder = Shared<PlatformCallTap?>(nil), attempts = microphone.attempts.value
            let tap = try makeTap(on: queue, includesMicrophone: {
                if (DispatchQueue.getSpecific(key: key) == true) == stopsOnQueue { holder.value?.stop() }
                return true
            }, handler: { [heard] streams in heard.change { $0.append(streams) } })
            holder.change { $0 = tap }
            try tap.start()
            let source = try XCTUnwrap(host.sources.value.last)
            source.play([Float](repeating: 0.5, count: 960))
            XCTAssertTrue(source.closings.wait { $0 == 1 })
            queue.sync {}
            XCTAssertEqual(heard.value, [])
            if !stopsOnQueue { XCTAssertEqual(microphone.attempts.value, attempts) }
            holder.change { $0 = nil }
        }
    }

    func testStopOnTheQueueDropsTheSoundThatWaits() throws {
        let key = DispatchSpecificKey<Bool>(), questionsOnQueue = Shared(0)
        queue.setSpecific(key: key, value: true)
        let tap = try makeTap(on: queue, includesMicrophone: {
            if DispatchQueue.getSpecific(key: key) == true { questionsOnQueue.change { $0 += 1 } }
            return true
        }, handler: { [heard] streams in heard.change { $0.append(streams) } })
        try tap.start()
        let source = try XCTUnwrap(host.sources.value.last)
        queue.suspend()
        queue.async { tap.stop() }
        for _ in 0 ..< 10 { XCTAssertTrue(source.pass(0.5)) }
        queue.resume()
        XCTAssertTrue(source.closings.wait { $0 == 1 })
        queue.sync {}
        XCTAssertEqual(heard.value, [])
        XCTAssertEqual(questionsOnQueue.value, 0)
    }

    func testStopWaitsForTheHandlerThatRuns() throws {
        let steps = Shared<[String]>([])
        let tap = try sound.makeTap(queue: queue, includesMicrophone: { false }, handler: { _ in
            steps.change { $0.append("begins") }
            Thread.sleep(forTimeInterval: 0.1)
            steps.change { $0.append("ends") }
        })
        try tap.start()
        try XCTUnwrap(host.sources.value.last).play([Float](repeating: 0.5, count: 960))
        XCTAssertTrue(steps.wait { $0 == ["begins"] })
        tap.stop()
        steps.change { $0.append("stopped") }
        queue.sync {}
        XCTAssertEqual(steps.value, ["begins", "ends", "stopped"])
    }

    func testAReleasedTapStopsAndClosesItsDevices() throws {
        var (tap, source): (PlatformCallTap?, FakeCallSoundSource) = try started()
        let voice = try openedVoice(source)
        let count = heard.value.count
        XCTAssertNotNil(tap)
        tap = nil
        source.play([Float](repeating: 0.5, count: 960))
        XCTAssertTrue(source.closings.wait { $0 == 1 })
        XCTAssertTrue(voice.closings.wait { $0 == 1 })
        queue.sync {}
        XCTAssertEqual(heard.value.count, count)
        for _ in 0 ..< 100 { _ = try started() }
        XCTAssertTrue(host.sources.value.allSatisfy { source in source.closings.wait { $0 == 1 } })
    }

    func testTwoTapsShareOneSourceUntilTheLastOneStops() throws {
        let (first, source) = try started()
        _ = hear(source, level: 0.125)
        let (second, later) = try startedTap()
        let both = hear(source, level: 0.25)
        XCTAssertTrue(later.wait { $0.count == 1 })
        XCTAssertEqual(later.value, [both])
        first.stop()
        let count = heard.value.count
        XCTAssertTrue(source.pass(0.5))
        XCTAssertTrue(later.wait { $0.count == 2 })
        XCTAssertEqual(heard.value.count, count)
        XCTAssertEqual(source.closings.value, 0)
        second.stop()
        XCTAssertTrue(source.closings.wait { $0 == 1 })
        XCTAssertEqual(host.attempts.value, 1)
    }

    func testMuteIsAMatterOfEachTap() throws {
        let (muted, source) = try started()
        let (speaking, heardWithVoice) = try startedTap(includesMicrophone: true)
        for _ in 0 ..< 5_000 {
            guard heardWithVoice.value.last?.count != 2 else { break }
            _ = hear(source)
        }
        XCTAssertEqual(heardWithVoice.value.last?.map(\.isRemote), [false, true])
        XCTAssertTrue(heard.value.allSatisfy { $0.map(\.isRemote) == [true] })
        XCTAssertEqual(microphone.attempts.value, 1)
        muted.stop()
        speaking.stop()
    }

    func testAStalledQueueHoldsOnlyItsOwnTap() throws {
        let stalled = DispatchQueue(label: "stalled")
        let (first, late) = try startedTap(on: stalled)
        let (second, source) = try started()
        stalled.suspend()
        for _ in 0 ..< 600 { _ = hear(source) }
        XCTAssertEqual(late.value.count, 0)
        stalled.resume()
        XCTAssertTrue(late.wait { $0.count == 500 })
        first.stop()
        second.stop()
    }

    func testALostDeviceReturnsForEveryTapAndRefusesANewOneMeanwhile() throws {
        let (first, source) = try started()
        let (second, other) = try startedTap()
        host.failures.change { $0 = [PlatformCallSoundError](repeating: .coreAudio("listen", -5), count: 1_000) }
        source.play(nil)
        XCTAssertTrue(host.attempts.wait { $0 >= 2 })
        XCTAssertThrowsError(try startedTap()) { XCTAssertEqual($0 as? PlatformCallSoundError, .coreAudio("listen", -5)) }
        host.failures.change { $0 = [] }
        XCTAssertTrue(host.sources.wait { $0.count == 2 })
        _ = hear(try XCTUnwrap(host.sources.value.last))
        XCTAssertTrue(other.wait { $0.count == 1 })
        first.stop()
        second.stop()
    }

    func testTheMicrophoneClosesWhileTheDeviceIsLost() throws {
        let (tap, source) = try started()
        let voice = try openedVoice(source)
        host.failures.change { $0 = [PlatformCallSoundError](repeating: .coreAudio("listen", -5), count: 1_000) }
        source.play(nil)
        XCTAssertTrue(voice.closings.wait { $0 == 1 })
        tap.stop()
    }

    func testAPauseFollowsOnlyALoss() throws {
        let start = Date()
        for _ in 0 ..< 20 {
            let (tap, source) = try started()
            tap.stop()
            XCTAssertTrue(source.closings.wait { $0 == 1 })
        }
        XCTAssertEqual(host.attempts.value, 20)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    func testTapsThatStartAndStopTogetherNeverOpenTwoSources() throws {
        let errors = Shared<[Error]>([])
        XCTAssertTrue(sound.isSupported)
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            for _ in 0 ..< 50 {
                do { try startedTap().0.stop() } catch { errors.change { $0.append(error) } }
            }
        }
        XCTAssertEqual(errors.value.compactMap { $0 as? PlatformCallSoundError }, [])
        XCTAssertTrue(host.sources.value.allSatisfy { source in source.closings.wait { $0 == 1 } })
    }

    func testAStartWaitsForASourceThatIsStillClosing() throws {
        let (tap, source) = try started()
        source.isCloseHeld.change { $0 = true }
        tap.stop()
        XCTAssertTrue(source.closeCalls.wait { $0 == 1 })
        let results = Shared<[Bool]>([])
        DispatchQueue.global().async { [self] in
            let next = try? startedTap()
            results.change { $0.append(next != nil) }
            next?.0.stop()
        }
        XCTAssertFalse(results.wait(seconds: 0.3) { !$0.isEmpty })
        source.isCloseHeld.change { $0 = false }
        XCTAssertTrue(results.wait { $0 == [true] })
        XCTAssertEqual(host.attempts.value, 2)
    }

    func testATapStartsWhileTheQuestionOfAnotherWaits() throws {
        let isHeld = Shared(false), questions = Shared(0), isStarted = Shared(false)
        let first = try makeTap(on: queue, includesMicrophone: {
            questions.change { $0 += 1 }
            _ = isHeld.wait { !$0 }
            return false
        }, handler: { _ in })
        try first.start()
        isHeld.change { $0 = true }
        let count = questions.value
        XCTAssertTrue(questions.wait { $0 > count })
        DispatchQueue.global().async { [self] in
            guard let (second, _) = try? startedTap() else { return }
            isStarted.change { $0 = true }
            second.stop()
        }
        XCTAssertTrue(isStarted.wait(seconds: 2) { $0 })
        isHeld.change { $0 = false }
        first.stop()
    }

    func testABlockedQueueKeepsAtMostFiveSecondsOfSound() throws {
        let (tap, source) = try started()
        queue.suspend()
        for _ in 0 ..< 700 { source.play([Float](repeating: 0.5, count: 960)) }
        source.play([])
        XCTAssertTrue(source.chunks.wait { $0.isEmpty })
        queue.resume()
        queue.sync {}
        XCTAssertEqual(heard.value.count, 500)
        XCTAssertEqual(hear(source).count, 1)
        tap.stop()
    }
}
