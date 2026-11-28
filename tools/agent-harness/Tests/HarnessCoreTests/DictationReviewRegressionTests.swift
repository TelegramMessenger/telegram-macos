import CoreGraphics
import XCTest
@testable import HarnessCore

final class DictationReviewRegressionTests: XCTestCase {
    let ms = DictationClock.millisecond
    let t0: UInt64 = 20 * DictationClock.second

    final class Recognizer: DictationRecognizer, @unchecked Sendable {
        let kind: DictationEngineKind
        init(kind: DictationEngineKind) { self.kind = kind }
        func prepare(locale: Locale) async throws {}
        func begin() {}
        func append(_ samples: [Float]) {}
        func finish() async throws -> String { "hello" }
        func cancel() async {}
    }

    final class Box: @unchecked Sendable {
        let lock = NSLock()
        var timers: [(UInt64, () -> Void)] = []
        var indicator: [DictationIndicatorEvent] = []
        var inserted: [String] = []
    }

    func tone(_ count: Int) -> [Float] {
        (0..<count).map { 0.2 * sin(2 * Float.pi * 220 * Float($0) / 16_000) }
    }

    func testAGapDuringTheTailFinishesTheClipWithTheAudioAlreadyCaptured() {
        let box = Box()
        let start = t0
        let dependencies = DictationSessionDependencies(
            now: { start + 3 * DictationClock.second },
            schedule: { at, work in box.lock.withLock { box.timers.append((at, work)) } },
            locale: { Locale(identifier: "en-US") },
            makeRecognizer: { Recognizer(kind: $0) },
            indicator: { event in box.lock.withLock { box.indicator.append(event) } },
            insert: { _, text, done in
                box.lock.withLock { box.inserted.append(text) }
                done(.pasted, start)
            }
        )
        let plan = DictationEnginePlan(choice: .apple, primary: .speechTranscriber, locale: "en-US")
        let driver = DictationSessionDriver(machine: DictationSessionMachine(plan: plan), dependencies: dependencies)
        let voice = tone(16_000)
        driver.ingest(voice, at: t0 - DictationClock.second)
        driver.gesture(.start, at: t0)
        driver.queue.sync {}
        let early = box.lock.withLock { box.timers }
        early.forEach { $0.1() }
        driver.queue.sync {}
        driver.ingest(voice, at: t0)
        driver.gesture(.finish, at: t0 + DictationClock.second)
        driver.ingest(Array(voice.prefix(160)), at: t0 + DictationClock.second)
        driver.queue.sync {}
        driver.ingest(Array(voice.prefix(160)), at: t0 + DictationClock.second + 280 * ms)
        driver.queue.sync {}
        XCTAssertTrue(box.lock.withLock { box.indicator }.contains(.submitted(job: 1)))
        let late = box.lock.withLock { Array(box.timers.dropFirst(early.count)) }
        late.forEach { $0.1() }
        driver.queue.sync {}
        driver.gesture(.start, at: t0 + 3 * DictationClock.second)
        driver.gesture(.finish, at: t0 + 5 * DictationClock.second)
        driver.queue.sync {}
        let machine = driver.queue.sync { driver.machine }
        XCTAssertEqual(machine.capture?.id, 2)
        XCTAssertEqual(machine.capture?.phase, .finishing)
        XCTAssertTrue(machine.deferred.isEmpty)
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline, box.lock.withLock({ box.inserted.isEmpty }) {
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertEqual(box.lock.withLock { box.inserted }, ["hello"])
    }

    func testAGapLongerThanTwoSecondsDuringRecordingStillFailsTheSession() {
        var recorder = DictationClipRecorder()
        _ = recorder.ingest(tone(1_600), at: t0)
        _ = recorder.begin(1, from: t0)
        let events = recorder.ingest(tone(160), at: t0 + 100 * ms + DictationAudioRing.maximumGap + ms)
        XCTAssertEqual(events, [.failed(1)])
    }

    func testAShortGapDuringRecordingIsFilledWithSilence() {
        var recorder = DictationClipRecorder()
        _ = recorder.ingest(tone(1_600), at: t0)
        _ = recorder.begin(1, from: t0)
        let events = recorder.ingest(tone(160), at: t0 + 400 * ms)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(recorder.activeIDs, [1])
        XCTAssertEqual(recorder.samples(1).count, 1_600 + 300 * 16 + 160)
    }

    func testAGapAfterTheReleaseKeepsWhatWasRecorded() {
        var recorder = DictationClipRecorder()
        _ = recorder.ingest(tone(1_600), at: t0)
        _ = recorder.begin(1, from: t0)
        XCTAssertNil(recorder.finish(1, releasedAt: t0 + 100 * ms, through: t0 + 300 * ms, deadline: t0 + 400 * ms))
        let events = recorder.ingest(tone(160), at: t0 + 600 * ms)
        guard case .finished(let clip)? = events.first else {
            return XCTFail("expected a finished clip, got \(events)")
        }
        XCTAssertEqual(clip.samples.count, 1_600)
        XCTAssertTrue(recorder.activeIDs.isEmpty)
    }

    final class Hanging: DictationRecognizer, @unchecked Sendable {
        let kind: DictationEngineKind
        init(kind: DictationEngineKind) { self.kind = kind }
        func prepare(locale: Locale) async throws {}
        func begin() {}
        func append(_ samples: [Float]) {}
        func finish() async throws -> String {
            try await Task.sleep(nanoseconds: 3_600_000_000_000)
            return "late"
        }
        func cancel() async {}
    }

    func testAHungRecognizerTimesOutSoLaterJobsStillPaste() {
        let box = Box()
        let start = t0
        let now = start + 3 * DictationClock.second
        let dependencies = DictationSessionDependencies(
            now: { now },
            schedule: { at, work in box.lock.withLock { box.timers.append((at, work)) } },
            locale: { Locale(identifier: "en-US") },
            makeRecognizer: { Hanging(kind: $0) },
            indicator: { event in box.lock.withLock { box.indicator.append(event) } },
            insert: { _, text, done in
                box.lock.withLock { box.inserted.append(text) }
                done(.pasted, start)
            }
        )
        let plan = DictationEnginePlan(choice: .apple, primary: .speechTranscriber, locale: "en-US")
        let driver = DictationSessionDriver(machine: DictationSessionMachine(plan: plan), dependencies: dependencies)
        let voice = tone(16_000)
        driver.ingest(voice, at: t0 - DictationClock.second)
        driver.gesture(.start, at: t0)
        driver.queue.sync {}
        let early = box.lock.withLock { box.timers }
        early.forEach { $0.1() }
        driver.queue.sync {}
        driver.ingest(voice, at: t0)
        driver.gesture(.finish, at: t0 + DictationClock.second)
        driver.ingest(Array(voice.prefix(4_800)), at: t0 + DictationClock.second)
        driver.queue.sync {}
        XCTAssertTrue(box.lock.withLock { box.indicator }.contains(.submitted(job: 1)))
        let watchdog = box.lock.withLock { box.timers.last }
        XCTAssertEqual(watchdog?.0, now + 20 * DictationClock.second)
        watchdog?.1()
        driver.queue.sync {}
        XCTAssertTrue(box.lock.withLock { box.indicator }.contains(.jobFailed(job: 1)))
        XCTAssertTrue(driver.queue.sync { driver.machine.jobs.isEmpty })
    }

    func testTheWatchdogScalesWithTheClipAndLeavesWhisperItsOwnTimeout() {
        let timing = DictationSessionTiming()
        XCTAssertEqual(timing.recognitionWatchdog(engine: .speechTranscriber, samples: 16_000), 20 * DictationClock.second)
        XCTAssertEqual(timing.recognitionWatchdog(engine: .speechTranscriber, samples: 30 * 16_000), 60 * DictationClock.second)
        XCTAssertEqual(timing.recognitionWatchdog(engine: .whisper, samples: 16_000), 45 * DictationClock.second)
        XCTAssertEqual(timing.recognitionWatchdog(engine: .whisper, samples: 120 * 16_000), 85 * DictationClock.second)
    }

    func testATimedOutAppleJobFallsBackToWhisper() {
        let decision = DictationFallback.decide(engine: .speechTranscriber, result: .failure(.timedOut), loudestDBFS: -20, plan: DictationEnginePlan(choice: .automatic, primary: .speechTranscriber, fallback: .whisper), retried: false)
        XCTAssertEqual(decision, .retry(.whisper))
    }

    func noEnginePlan() -> DictationEnginePlan {
        DictationEnginePlan(choice: .whisper, unavailableReason: DictationEnginePlan.whisperUnavailable)
    }

    let option = ShortcutFlags.option | ShortcutFlags.leftOption

    func keyEvent(_ type: CGEventType, code: UInt16, flags: UInt64) -> CGEvent {
        let event = CGEvent(source: nil)!
        event.type = type
        event.flags = CGEventFlags(rawValue: flags)
        event.setIntegerValueField(.keyboardEventKeycode, value: Int64(code))
        return event
    }

    func fakeEnvironment(now: @escaping () -> UInt64) -> DictationTapEnvironment {
        DictationTapEnvironment(now: now, flagsState: { _ in 0 }, keyState: { _, _ in false }, post: { _ in }, isTrusted: { false }, processPath: { _ in nil }, helperDirectory: nil)
    }

    func testWithNoEngineAnOptionArrowChordStaysSilent() {
        var gesture = DictationGesture(configuration: DictationGesture.Configuration())
        XCTAssertEqual(gesture.process(.flags(option), at: t0), .start)
        XCTAssertEqual(gesture.process(.key(code: 123, down: true, flags: option | ShortcutFlags.function), at: t0 + 15 * ms), .discard(.key))
        var session = DictationSessionMachine(options: DictationSessionOptions(warm: true, sounds: true), plan: noEnginePlan())
        let atPress = session.handle(.gesture(.start, at: t0))
        XCTAssertFalse(atPress.contains(.tone(.error)))
        XCTAssertFalse(atPress.contains(.indicator(.failed)))
        XCTAssertEqual(session.handle(.gesture(.discard(.key), at: t0 + 15 * ms)), [])
        XCTAssertNil(session.capture)
        XCTAssertEqual(session.handle(.timer(.intentional, session: 1, at: t0 + 300 * ms)), [])
    }

    func testATapModeStartThatFailsReleasesTheGestureSoEscapePasses() {
        var clock = t0
        var actions: [DictationGestureAction] = []
        let listener = DictationShortcutListener(configuration: DictationGesture.Configuration(mode: .tap), environment: fakeEnvironment(now: { clock })) { action, _ in
            actions.append(action)
        }
        listener.tap.update { $0.listenerRunning = true }
        listener.queue.sync {
            listener.receive(.flags(option), at: t0)
            listener.receive(.flags(0), at: t0 + 100 * ms)
        }
        clock = t0 + 2 * DictationClock.second
        XCTAssertEqual(actions, [.start])
        var session = DictationSessionMachine(options: DictationSessionOptions(warm: true, sounds: true), plan: noEnginePlan())
        _ = session.handle(.gesture(.start, at: t0))
        let failure = session.handle(.timer(.intentional, session: 1, at: t0 + 300 * ms))
        XCTAssertEqual(failure.last, .releaseGesture)
        XCTAssertTrue(failure.contains(.tone(.error)))
        XCTAssertNil(session.capture)
        XCTAssertTrue(listener.tap.snapshot.takesCancel)
        listener.stopRecording()
        listener.queue.sync {}
        XCTAssertFalse(listener.tap.snapshot.takesCancel)
        let escape = keyEvent(.keyDown, code: ShortcutKeys.escape, flags: 0)
        XCTAssertNotNil(listener.tap.handle(kind: .key, type: .keyDown, event: escape))
        listener.queue.sync {}
        XCTAssertEqual(actions, [.start])
    }

    func testAMicrophoneFailureReleasesTheGesture() {
        var session = DictationSessionMachine(plan: DictationEnginePlan(choice: .apple, primary: .speechTranscriber))
        _ = session.handle(.gesture(.start, at: t0))
        _ = session.handle(.timer(.intentional, session: 1, at: t0 + 300 * ms))
        XCTAssertTrue(session.handle(.audioFailed(session: 1, reason: "")).contains(.releaseGesture))
    }

    func testAMissedKeyUpDoesNotSwallowTheNextPlainPress() {
        let tap = DictationEventTap(environment: fakeEnvironment(now: { 0 })) { _, _ in }
        let optionSpace = ShortcutBinding(modifiers: ShortcutModifiers(option: .either), keyCode: ShortcutKeys.space, keyLabel: "Space")
        tap.update {
            $0.bindings = [optionSpace]
            $0.listenerRunning = true
        }
        func swallowed(_ type: CGEventType, _ event: CGEvent) -> Bool {
            tap.handle(kind: .key, type: type, event: event) == nil
        }
        let chordDown = keyEvent(.keyDown, code: ShortcutKeys.space, flags: option)
        let lostUp = keyEvent(.keyUp, code: ShortcutKeys.space, flags: 0)
        let plainDown = keyEvent(.keyDown, code: ShortcutKeys.space, flags: 0)
        let plainUp = keyEvent(.keyUp, code: ShortcutKeys.space, flags: 0)
        XCTAssertTrue(swallowed(.keyDown, chordDown))
        _ = swallowed(.tapDisabledByTimeout, lostUp)
        XCTAssertFalse(swallowed(.keyDown, plainDown))
        XCTAssertFalse(swallowed(.keyUp, plainUp))
        withExtendedLifetime([chordDown, lostUp, plainDown, plainUp]) {}
    }

    func testSecureEventInputCopiesInsteadOfPasting() {
        let notes = DictationPasteApp(pid: 10, bundleIdentifier: "com.apple.Notes")
        XCTAssertEqual(DictationPasteRules.route(mode: .continue, press: notes, front: notes, secureAtPress: false, secureNow: false, trusted: true, agentDesktopKey: false, secureInput: true), .copy(DictationPasteRules.copiedMessage))
        XCTAssertEqual(DictationPasteRules.route(mode: .continue, press: notes, front: notes, secureAtPress: false, secureNow: true, trusted: true, agentDesktopKey: false, secureInput: true), .secureField)
        XCTAssertEqual(DictationPasteRules.route(mode: .continue, press: notes, front: notes, secureAtPress: false, secureNow: false, trusted: true, agentDesktopKey: false), .paste)
    }

    func testTheRelaunchWaitsForTheFailureToPersistAndAsksWhileTheAgentRuns() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let confirmed = DictationRelaunchGate.confirmation
        XCTAssertGreaterThanOrEqual(confirmed, 2 * DictationEventTap.healthInterval)
        XCTAssertEqual(DictationRelaunchGate.decide(failedFor: 1, busy: false, agentRunning: false, lastRelaunch: nil, now: now, bundled: true), .wait)
        XCTAssertEqual(DictationRelaunchGate.decide(failedFor: confirmed, busy: true, agentRunning: false, lastRelaunch: nil, now: now, bundled: true), .wait)
        XCTAssertEqual(DictationRelaunchGate.decide(failedFor: confirmed, busy: false, agentRunning: false, lastRelaunch: nil, now: now, bundled: true), .relaunch)
        XCTAssertEqual(DictationRelaunchGate.decide(failedFor: confirmed, busy: false, agentRunning: true, lastRelaunch: nil, now: now, bundled: true), .ask)
        XCTAssertEqual(DictationRelaunchGate.decide(failedFor: confirmed, busy: false, agentRunning: false, lastRelaunch: now.addingTimeInterval(-30), now: now, bundled: true), .banner)
        XCTAssertEqual(DictationRelaunchGate.decide(failedFor: confirmed, busy: false, agentRunning: false, lastRelaunch: nil, now: now, bundled: false), .banner)
    }

    func testTheTapReadsTrustFromTheFlagMainKeepsCurrent() {
        let trust = DictationTrustFlag(false)
        let environment = DictationTapEnvironment.live(helperDirectory: nil, trust: trust)
        XCTAssertFalse(environment.isTrusted())
        trust.isTrusted = true
        XCTAssertTrue(environment.isTrusted())
    }
}
