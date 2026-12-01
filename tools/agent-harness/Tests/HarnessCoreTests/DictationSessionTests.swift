import XCTest
@testable import HarnessCore

final class DictationSessionTests: XCTestCase {
    let ms = DictationClock.millisecond
    let t0: UInt64 = 10 * DictationClock.second
    let loud = DictationClipStats(samples: 16_000, loudestDBFS: -20)
    let applePlan = DictationEnginePlan(choice: .automatic, primary: .speechTranscriber, locale: "en-US", fallback: .whisper)

    func machine(warm: Bool = true, plan: DictationEnginePlan? = nil) -> DictationSessionMachine {
        DictationSessionMachine(options: DictationSessionOptions(warm: warm, sounds: true), plan: plan ?? applePlan)
    }

    func recordedSession(_ machine: inout DictationSessionMachine) -> UInt64 {
        _ = machine.handle(.gesture(.start, at: t0))
        let id = machine.capture!.id
        _ = machine.handle(.timer(.reveal, session: id, at: t0 + 40 * ms))
        _ = machine.handle(.timer(.intentional, session: id, at: t0 + 300 * ms))
        return id
    }

    func testACancelDuringTheReleaseTailCancelsInsteadOfPasting() {
        var session = machine()
        let id = recordedSession(&session)
        _ = session.handle(.gesture(.finish, at: t0 + 2 * DictationClock.second))
        XCTAssertEqual(session.capture?.phase, .finishing)
        XCTAssertEqual(session.handle(.menuCancel(at: t0 + 2 * DictationClock.second + 20 * ms)), [.tone(.cancel)], "the Cancel the menu still offers during the 200 ms tail is heard")
        XCTAssertEqual(session.handle(.gesture(.cancelShortcut, at: t0 + 2 * DictationClock.second + 50 * ms)), [], "once")
        XCTAssertEqual(session.handle(.captured(session: id, clip: loud)), [.cancelRecognizer(session: id), .discardClip(session: id), .indicator(.cancelled), .report(job: id, outcome: .cancelled)])
        XCTAssertTrue(session.jobs.isEmpty, "nothing is transcribed or pasted")
        XCTAssertNil(session.capture)
    }

    func testAPressArmsRevealsAtTheGraceAndRecordsAtTheHoldThreshold() {
        var session = machine()
        let start = session.handle(.gesture(.start, at: t0))
        XCTAssertEqual(start, [
            .snapshotTarget(session: 1),
            .beginClip(session: 1, from: t0 - 450 * ms),
            .schedule(.reveal, session: 1, at: t0 + 40 * ms),
            .schedule(.intentional, session: 1, at: t0 + 300 * ms)
        ])
        XCTAssertEqual(session.capture?.phase, .armed)
        XCTAssertEqual(session.handle(.timer(.reveal, session: 1, at: t0 + 40 * ms)), [.indicator(.started), .tone(.start)])
        XCTAssertEqual(session.handle(.timer(.intentional, session: 1, at: t0 + 300 * ms)), [
            .beginActivity(session: 1),
            .beginRecognizer(session: 1, engine: .speechTranscriber)
        ])
        XCTAssertEqual(session.capture?.phase, .recording)
    }

    func testReleaseFinishesWithTheTailThenTranscribesAndPastes() {
        var session = machine()
        let id = recordedSession(&session)
        let release = t0 + 2 * DictationClock.second
        XCTAssertEqual(session.handle(.gesture(.finish, at: release)), [
            .tone(.stop),
            .captureTail(session: id, through: release + 200 * ms, deadline: release + 300 * ms),
            .endActivity(session: id)
        ])
        XCTAssertEqual(session.capture?.phase, .finishing)
        XCTAssertEqual(session.handle(.captured(session: id, clip: loud)), [.indicator(.submitted(job: id)), .finishRecognizer(job: id)])
        XCTAssertNil(session.capture)
        XCTAssertEqual(session.jobs.first?.phase, .transcribing)
        XCTAssertEqual(session.handle(.recognized(job: id, engine: .speechTranscriber, result: .success("  Hello world.  "))), [
            .releaseClip(job: id),
            .insert(job: id, text: "Hello world.")
        ])
        XCTAssertEqual(session.jobs.first?.phase, .inserting)
        XCTAssertEqual(session.handle(.inserted(job: id, outcome: .pasted, at: release + 2500 * ms)), [
            .indicator(.jobCompleted(job: id)),
            .tone(.done),
            .report(job: id, outcome: .inserted(.pasted))
        ])
        XCTAssertTrue(session.isIdle)
    }

    func testTheDoneToneNeedsTwoSecondsAfterTheStopTone() {
        var session = machine()
        let id = recordedSession(&session)
        let release = t0 + DictationClock.second
        _ = session.handle(.gesture(.finish, at: release))
        _ = session.handle(.captured(session: id, clip: loud))
        _ = session.handle(.recognized(job: id, engine: .speechTranscriber, result: .success("Hi")))
        let effects = session.handle(.inserted(job: id, outcome: .pasted, at: release + 1999 * ms))
        XCTAssertFalse(effects.contains(.tone(.done)))
        XCTAssertTrue(effects.contains(.indicator(.jobCompleted(job: id))))
    }

    func testAReleaseBeforeTheHoldThresholdDiscardsQuietly() {
        var session = machine()
        _ = session.handle(.gesture(.start, at: t0))
        XCTAssertEqual(session.handle(.gesture(.finish, at: t0 + 299 * ms)), [
            .discardClip(session: 1),
            .indicator(.discarded),
            .report(job: 1, outcome: .discarded)
        ])
        XCTAssertNil(session.capture)
        XCTAssertEqual(session.handle(.timer(.reveal, session: 1, at: t0 + 40 * ms)), [])
        XCTAssertEqual(session.handle(.timer(.intentional, session: 1, at: t0 + 300 * ms)), [])
    }

    func testAReleaseAfterTheToneRetractsIt() {
        var session = machine()
        _ = session.handle(.gesture(.start, at: t0))
        _ = session.handle(.timer(.reveal, session: 1, at: t0 + 40 * ms))
        let effects = session.handle(.gesture(.finish, at: t0 + 120 * ms))
        XCTAssertEqual(effects.first, .retractStartTone)
        XCTAssertTrue(effects.contains(.indicator(.discarded)))
        XCTAssertFalse(effects.contains(.tone(.stop)))
    }

    func testAReleaseAtTheThresholdKeepsTheClipBeforeTheTimerFires() {
        var session = machine()
        _ = session.handle(.gesture(.start, at: t0))
        let effects = session.handle(.gesture(.finish, at: t0 + 300 * ms))
        XCTAssertTrue(effects.contains(.beginRecognizer(session: 1, engine: .speechTranscriber)))
        XCTAssertTrue(effects.contains(.tone(.stop)))
        XCTAssertEqual(session.capture?.phase, .finishing)
    }

    func testAChordDiscardsWithoutAStopTone() {
        var session = machine()
        _ = session.handle(.gesture(.start, at: t0))
        XCTAssertEqual(session.handle(.gesture(.discard(.key), at: t0 + 20 * ms)), [
            .discardClip(session: 1),
            .indicator(.discarded),
            .report(job: 1, outcome: .discarded)
        ])
        var held = machine()
        let id = recordedSession(&held)
        let effects = held.handle(.gesture(.discard(.key), at: t0 + 900 * ms))
        XCTAssertEqual(effects, [
            .retractStartTone,
            .cancelRecognizer(session: id),
            .discardClip(session: id),
            .endActivity(session: id),
            .indicator(.discarded),
            .report(job: id, outcome: .discarded)
        ])
    }

    func testCancelPathsPlayTheCancelToneOnlyForTheShortcutAndTheMenu() {
        for (event, tone) in [(DictationSessionEvent.gesture(.cancel, at: t0 + 800 * ms), false), (.gesture(.cancelShortcut, at: t0 + 800 * ms), true), (.menuCancel(at: t0 + 800 * ms), true)] {
            var session = machine()
            let id = recordedSession(&session)
            let effects = session.handle(event)
            XCTAssertEqual(effects.contains(.tone(.cancel)), tone, "\(event)")
            XCTAssertTrue(effects.contains(.indicator(.cancelled)))
            XCTAssertTrue(effects.contains(.cancelRecognizer(session: id)))
            XCTAssertTrue(effects.contains(.endActivity(session: id)))
            XCTAssertFalse(effects.contains(.tone(.stop)))
            XCTAssertNil(session.capture)
        }
    }

    func testALockedRecordingFinishesOnTheNextPress() {
        var session = machine()
        _ = session.handle(.gesture(.start, at: t0))
        _ = session.handle(.timer(.reveal, session: 1, at: t0 + 40 * ms))
        _ = session.handle(.timer(.intentional, session: 1, at: t0 + 300 * ms))
        XCTAssertEqual(session.capture?.phase, .recording)
        let finishingPress = t0 + 5 * DictationClock.second
        let effects = session.handle(.gesture(.finish, at: finishingPress))
        XCTAssertTrue(effects.contains(.captureTail(session: 1, through: finishingPress + 200 * ms, deadline: finishingPress + 300 * ms)))
    }

    func testMenuStartIsIntentionalAtOnceAndConvergesWithTheGestureStart() {
        var menuFirst = machine()
        let effects = menuFirst.handle(.menuStart(at: t0))
        XCTAssertEqual(effects, [
            .snapshotTarget(session: 1),
            .beginClip(session: 1, from: t0 - 450 * ms),
            .beginActivity(session: 1),
            .indicator(.started),
            .tone(.start),
            .beginRecognizer(session: 1, engine: .speechTranscriber)
        ])
        XCTAssertEqual(menuFirst.handle(.gesture(.start, at: t0 + ms)), [])
        XCTAssertEqual(menuFirst.capture?.phase, .recording)
        var gestureFirst = machine()
        _ = gestureFirst.handle(.gesture(.start, at: t0))
        let promoted = gestureFirst.handle(.menuStart(at: t0 + ms))
        XCTAssertTrue(promoted.contains(.beginRecognizer(session: 1, engine: .speechTranscriber)))
        XCTAssertEqual(gestureFirst.capture?.phase, .recording)
        XCTAssertEqual(gestureFirst.handle(.menuStop(at: t0 + 100 * ms)).first, .tone(.stop))
    }

    func testAColdMicrophoneOpensOnlyOnceTheShortcutIsHeldAndTonesWhenAudioFlows() {
        var session = machine(warm: false)
        let start = session.handle(.gesture(.start, at: t0))
        XCTAssertFalse(start.contains(.openMicrophone(session: 1)), "pressing the key alone, as in Option+arrow, never opens the mic")
        XCTAssertEqual(start.prefix(2), [.snapshotTarget(session: 1), .beginClip(session: 1, from: t0 - 450 * ms)])
        XCTAssertEqual(session.handle(.timer(.reveal, session: 1, at: t0 + 40 * ms)), [.indicator(.started)])
        XCTAssertEqual(session.handle(.timer(.intentional, session: 1, at: t0 + 300 * ms)), [
            .openMicrophone(session: 1),
            .beginActivity(session: 1),
            .beginRecognizer(session: 1, engine: .speechTranscriber)
        ])
        XCTAssertEqual(session.handle(.audioOpened(session: 1, at: t0 + 400 * ms)), [.tone(.start)], "the start tone says when to speak")
        XCTAssertEqual(session.handle(.timer(.intentional, session: 1, at: t0 + 600 * ms)), [], "the mic is asked for once")
    }

    func testAColdMicrophoneStaysClosedForAShortTapOrAChord() {
        var tap = machine(warm: false)
        _ = tap.handle(.gesture(.start, at: t0))
        let released = tap.handle(.gesture(.finish, at: t0 + 120 * ms))
        XCTAssertFalse(released.contains(.openMicrophone(session: 1)))
        XCTAssertTrue(released.contains(.indicator(.discarded)))
        XCTAssertNil(tap.capture)
        var held = machine(warm: false)
        _ = held.handle(.gesture(.start, at: t0))
        let late = held.handle(.gesture(.finish, at: t0 + 320 * ms))
        XCTAssertFalse(late.contains(.openMicrophone(session: 1)), "released before the hold timer fired: nothing was heard, so the mic isn't opened")
    }

    func testADoubleTapOrMenuStartOpensAColdMicrophoneAtOnce() {
        var session = machine(warm: false)
        let effects = session.handle(.menuStart(at: t0))
        XCTAssertTrue(effects.contains(.openMicrophone(session: 1)))
        XCTAssertEqual(session.capture?.phase, .recording)
    }

    func testAColdMicrophoneThatIsNotReadyAtReleaseDiscards() {
        var session = machine(warm: false)
        _ = session.handle(.gesture(.start, at: t0))
        _ = session.handle(.timer(.intentional, session: 1, at: t0 + 300 * ms))
        let effects = session.handle(.gesture(.finish, at: t0 + 500 * ms))
        XCTAssertTrue(effects.contains(.indicator(.discarded)))
        XCTAssertTrue(effects.contains(.closeMicrophone))
        XCTAssertFalse(effects.contains(.tone(.stop)))
    }

    func testAColdMicrophoneThatFailsToOpenIsRetriedOnce() {
        var session = machine(warm: false)
        _ = session.handle(.gesture(.start, at: t0))
        _ = session.handle(.timer(.intentional, session: 1, at: t0 + 300 * ms))
        XCTAssertEqual(session.handle(.audioFailed(session: 1, reason: "")), [.openMicrophone(session: 1)])
        let second = session.handle(.audioFailed(session: 1, reason: ""))
        XCTAssertTrue(second.contains(.indicator(.failed)))
        XCTAssertTrue(second.contains(.tone(.error)))
        XCTAssertTrue(second.contains(.report(job: 1, outcome: .failed(DictationSessionMachine.microphoneStopped))))
        XCTAssertNil(session.capture)
    }

    func testASilentClipIsDiscardedQuietlyAfterTheTail() {
        var session = machine()
        let id = recordedSession(&session)
        _ = session.handle(.gesture(.finish, at: t0 + DictationClock.second))
        let effects = session.handle(.captured(session: id, clip: DictationClipStats(samples: 16_000, loudestDBFS: -50.5)))
        XCTAssertEqual(effects, [.cancelRecognizer(session: id), .discardClip(session: id), .indicator(.discarded), .report(job: id, outcome: .silent)])
        XCTAssertTrue(session.isIdle)
        var edge = machine()
        let edgeID = recordedSession(&edge)
        _ = edge.handle(.gesture(.finish, at: t0 + DictationClock.second))
        XCTAssertEqual(edge.handle(.captured(session: edgeID, clip: DictationClipStats(samples: 16_000, loudestDBFS: -50))).first, .indicator(.submitted(job: edgeID)))
    }

    func testAnEmptyTranscriptCompletesWithoutPasteOrTone() {
        var session = DictationSessionMachine(plan: DictationEnginePlan(choice: .apple, primary: .speechTranscriber))
        let id = recordedSession(&session)
        _ = session.handle(.gesture(.finish, at: t0 + DictationClock.second))
        _ = session.handle(.captured(session: id, clip: loud))
        XCTAssertEqual(session.handle(.recognized(job: id, engine: .speechTranscriber, result: .success("   "))), [
            .releaseClip(job: id),
            .indicator(.jobCompleted(job: id)),
            .report(job: id, outcome: .empty)
        ])
        XCTAssertTrue(session.isIdle)
    }

    func testAnEmptyTranscriptOfALoudClipRetriesOnWhisperOnceInAutomatic() {
        var session = machine()
        let id = recordedSession(&session)
        _ = session.handle(.gesture(.finish, at: t0 + DictationClock.second))
        _ = session.handle(.captured(session: id, clip: DictationClipStats(samples: 16_000, loudestDBFS: -40)))
        XCTAssertEqual(session.handle(.recognized(job: id, engine: .speechTranscriber, result: .success(""))), [.rerun(job: id, engine: .whisper)])
        XCTAssertEqual(session.handle(.recognized(job: id, engine: .speechTranscriber, result: .success("late"))), [])
        XCTAssertEqual(session.handle(.recognized(job: id, engine: .whisper, result: .success(""))), [
            .releaseClip(job: id),
            .indicator(.jobCompleted(job: id)),
            .report(job: id, outcome: .empty)
        ])
        var quiet = machine()
        let quietID = recordedSession(&quiet)
        _ = quiet.handle(.gesture(.finish, at: t0 + DictationClock.second))
        _ = quiet.handle(.captured(session: quietID, clip: DictationClipStats(samples: 16_000, loudestDBFS: -40.5)))
        XCTAssertEqual(quiet.handle(.recognized(job: quietID, engine: .speechTranscriber, result: .failure(.noSpeech))).last, .report(job: quietID, outcome: .empty))
    }

    func testAnEngineFailureFallsBackToWhisperThenFailsWithTheFailureHUD() {
        var session = machine()
        let id = recordedSession(&session)
        _ = session.handle(.gesture(.finish, at: t0 + DictationClock.second))
        _ = session.handle(.captured(session: id, clip: loud))
        XCTAssertEqual(session.handle(.recognized(job: id, engine: .speechTranscriber, result: .failure(.failed("analyzer")))), [.rerun(job: id, engine: .whisper)])
        XCTAssertEqual(session.handle(.recognized(job: id, engine: .whisper, result: .failure(.failed("The agent isn't running.")))), [
            .releaseClip(job: id),
            .tone(.error),
            .indicator(.jobFailed(job: id)),
            .report(job: id, outcome: .failed("The agent isn't running."))
        ])
        var appleOnly = DictationSessionMachine(plan: DictationEnginePlan(choice: .apple, primary: .speechTranscriber))
        let appleID = recordedSession(&appleOnly)
        _ = appleOnly.handle(.gesture(.finish, at: t0 + DictationClock.second))
        _ = appleOnly.handle(.captured(session: appleID, clip: loud))
        XCTAssertTrue(appleOnly.handle(.recognized(job: appleID, engine: .speechTranscriber, result: .failure(.timedOut))).contains(.indicator(.jobFailed(job: appleID))))
    }

    func testAnUndeterminedSpeechPermissionAsksOnceAndSendsTheClipToWhisper() {
        var session = DictationSessionMachine(plan: DictationEnginePlan(choice: .automatic, primary: .speechRecognizer, fallback: .whisper))
        let id = recordedSession(&session)
        _ = session.handle(.gesture(.finish, at: t0 + DictationClock.second))
        _ = session.handle(.captured(session: id, clip: loud))
        XCTAssertEqual(session.handle(.recognized(job: id, engine: .speechRecognizer, result: .failure(.permissionUndetermined))), [.requestSpeechPermission, .rerun(job: id, engine: .whisper)])
    }

    func testNoUsableEngineFailsAtTheIntentionalPoint() {
        var session = DictationSessionMachine(plan: DictationEnginePlan(choice: .whisper, unavailableReason: DictationEnginePlan.whisperUnavailable))
        let failure: [DictationSessionEffect] = [.indicator(.failed), .tone(.error), .unavailable(DictationEnginePlan.whisperUnavailable), .releaseGesture]
        XCTAssertEqual(session.handle(.gesture(.start, at: t0)), [.schedule(.intentional, session: 1, at: t0 + 300 * ms)])
        XCTAssertEqual(session.handle(.timer(.intentional, session: 1, at: t0 + 300 * ms)), failure)
        XCTAssertNil(session.capture)
        XCTAssertEqual(session.handle(.gesture(.finish, at: t0 + DictationClock.second)), [])
        XCTAssertEqual(session.handle(.gesture(.start, at: t0 + 2 * DictationClock.second)), [.schedule(.intentional, session: 2, at: t0 + 2300 * ms)])
        XCTAssertEqual(session.handle(.gesture(.finish, at: t0 + 2400 * ms)), failure)
        XCTAssertEqual(session.handle(.timer(.intentional, session: 2, at: t0 + 2300 * ms)), [])
        XCTAssertEqual(session.handle(.menuStart(at: t0 + 3 * DictationClock.second)), failure)
    }

    func testAPressDuringTheTailStartsAfterThatClipFinishes() {
        var session = machine()
        let first = recordedSession(&session)
        let release = t0 + DictationClock.second
        _ = session.handle(.gesture(.finish, at: release))
        XCTAssertEqual(session.handle(.gesture(.start, at: release + 100 * ms)), [])
        XCTAssertEqual(session.handle(.gesture(.finish, at: release + 150 * ms)), [])
        XCTAssertEqual(session.deferred.count, 2)
        let effects = session.handle(.captured(session: first, clip: loud))
        XCTAssertEqual(effects.prefix(2), [.indicator(.submitted(job: first)), .finishRecognizer(job: first)])
        XCTAssertFalse(effects.contains(.snapshotTarget(session: 2)))
        XCTAssertTrue(effects.contains(.beginClip(session: 2, from: release + 100 * ms - 450 * ms)))
        XCTAssertTrue(effects.contains(.indicator(.discarded)))
        XCTAssertNil(session.capture)
        XCTAssertTrue(session.deferred.isEmpty)
    }

    func testAPressWhileTranscribingStartsANewSessionAndPastesKeepSubmissionOrder() {
        var session = machine()
        let first = recordedSession(&session)
        _ = session.handle(.gesture(.finish, at: t0 + DictationClock.second))
        _ = session.handle(.captured(session: first, clip: loud))
        let secondPress = t0 + 3 * DictationClock.second
        let start = session.handle(.gesture(.start, at: secondPress))
        XCTAssertFalse(start.contains(.snapshotTarget(session: 2)))
        XCTAssertTrue(start.contains(.beginClip(session: 2, from: secondPress - 450 * ms)))
        _ = session.handle(.timer(.intentional, session: 2, at: secondPress + 300 * ms))
        _ = session.handle(.gesture(.finish, at: secondPress + DictationClock.second))
        _ = session.handle(.captured(session: 2, clip: loud))
        XCTAssertEqual(session.handle(.recognized(job: 2, engine: .speechTranscriber, result: .success("second"))), [])
        XCTAssertEqual(session.handle(.recognized(job: first, engine: .speechTranscriber, result: .success("first"))), [
            .releaseClip(job: first),
            .insert(job: first, text: "first"),
            .releaseClip(job: 2),
            .insert(job: 2, text: "second")
        ])
        XCTAssertEqual(session.jobs.map(\.phase), [.inserting, .inserting])
    }

    func testAFailedPasteShowsTheFailureHUD() {
        var session = machine()
        let id = recordedSession(&session)
        _ = session.handle(.gesture(.finish, at: t0 + DictationClock.second))
        _ = session.handle(.captured(session: id, clip: loud))
        _ = session.handle(.recognized(job: id, engine: .speechTranscriber, result: .success("text")))
        XCTAssertEqual(session.handle(.inserted(job: id, outcome: .failed("clipboard"), at: t0 + 4 * DictationClock.second)), [
            .tone(.error),
            .indicator(.jobFailed(job: id)),
            .report(job: id, outcome: .inserted(.failed("clipboard")))
        ])
        var copied = machine()
        let copiedID = recordedSession(&copied)
        _ = copied.handle(.gesture(.finish, at: t0 + DictationClock.second))
        _ = copied.handle(.captured(session: copiedID, clip: loud))
        _ = copied.handle(.recognized(job: copiedID, engine: .speechTranscriber, result: .success("text")))
        XCTAssertEqual(copied.handle(.inserted(job: copiedID, outcome: .copied, at: t0 + 1500 * ms)).first, .indicator(.jobCompleted(job: copiedID)))
    }

    func testSoundsOffPlaysNoTones() {
        var session = DictationSessionMachine(options: DictationSessionOptions(warm: true, sounds: false), plan: applePlan)
        var effects = session.handle(.gesture(.start, at: t0))
        effects += session.handle(.timer(.reveal, session: 1, at: t0 + 40 * ms))
        effects += session.handle(.timer(.intentional, session: 1, at: t0 + 300 * ms))
        effects += session.handle(.gesture(.finish, at: t0 + DictationClock.second))
        effects += session.handle(.captured(session: 1, clip: loud))
        effects += session.handle(.recognized(job: 1, engine: .speechTranscriber, result: .success("x")))
        effects += session.handle(.inserted(job: 1, outcome: .pasted, at: t0 + 9 * DictationClock.second))
        XCTAssertFalse(effects.contains { if case .tone = $0 { return true } else { return false } })
        XCTAssertFalse(effects.contains(.retractStartTone))
    }

    func testTheGestureMachineDrivesTheSessionThroughAHoldAndADoubleTapLock() {
        var gesture = DictationGesture()
        var session = machine()
        var effects: [DictationSessionEffect] = []
        func feed(_ input: DictationInput, _ at: UInt64) {
            if let action = gesture.process(input, at: at) {
                effects += session.handle(.gesture(action, at: at))
            }
        }
        feed(.flags(ShortcutFlags.option | ShortcutFlags.leftOption), t0)
        effects += session.handle(.timer(.intentional, session: 1, at: t0 + 300 * ms))
        feed(.flags(0), t0 + DictationClock.second)
        XCTAssertEqual(session.capture?.phase, .finishing)
        effects += session.handle(.captured(session: 1, clip: loud))
        let tap = t0 + 3 * DictationClock.second
        feed(.flags(ShortcutFlags.option | ShortcutFlags.leftOption), tap)
        feed(.flags(0), tap + 80 * ms)
        XCTAssertNil(session.capture)
        feed(.flags(ShortcutFlags.option | ShortcutFlags.leftOption), tap + 200 * ms)
        feed(.flags(0), tap + 260 * ms)
        XCTAssertTrue(gesture.isLocked)
        XCTAssertEqual(session.capture?.phase, .armed)
        _ = session.handle(.timer(.intentional, session: 3, at: tap + 500 * ms))
        XCTAssertEqual(session.capture?.phase, .recording)
        feed(.flags(ShortcutFlags.option | ShortcutFlags.leftOption), tap + 4 * DictationClock.second)
        XCTAssertEqual(session.capture?.phase, .finishing)
        XCTAssertEqual(session.capture?.finishedAt, tap + 4 * DictationClock.second)
    }
}
