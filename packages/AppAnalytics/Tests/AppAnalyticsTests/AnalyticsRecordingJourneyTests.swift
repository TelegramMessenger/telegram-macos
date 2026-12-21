import XCTest
import SwiftSignalKit
import TelegramCore
@testable import AppAnalytics

final class AnalyticsRecordingJourneyTests: AnalyticsFlowTestCase {
    private func task(_ analytics: Analytics, kind: AnalyticsRecordingJourney.Spec.RecordingKind = .voice, mode: AnalyticsRecordingJourney.Spec.InitialMode = .hold, context: AnalyticsContext? = nil) -> AnalyticsRecordingJourney {
        AnalyticsRecordingJourney(context: context ?? ordinary(analytics), kind: kind, surface: .chat, initialMode: mode)
    }

    private func started(_ analytics: Analytics, kind: AnalyticsRecordingJourney.Spec.RecordingKind = .voice, mode: AnalyticsRecordingJourney.Spec.InitialMode = .hold, context: AnalyticsContext? = nil) -> AnalyticsRecordingJourney {
        let recording = task(analytics, kind: kind, mode: mode, context: context); recording.started(); return recording
    }

    func testReceivingContextRestrictionPreservesOrDiscardsAndCannotRevive() {
        let analytics = hub()
        let origin = ordinary(analytics)
        let eligible = started(analytics, context: origin)
        let req = eligible.prepareSubmission(via: .release)
        req?.restrict(to: origin); req?.step(.openSchedule); req?.restrict(to: origin); req?.commit(scheduled: true)?.complete { true }
        assertPayload(["outcome": .string("success"), "scheduled": .bool(true)]); XCTAssertTrue(steps().contains("open_schedule"))

        for context in incompatibleContexts(for: analytics) {
            let rec = started(analytics, kind: .video, context: origin)
            let r = rec.prepareSubmission(via: .release); XCTAssertNotNil(r)
            r?.restrict(to: context); XCTAssertEqual(rec.retainedStateCount, 0)
            let reads = clockReads
            r?.restrict(to: origin); r?.step(.openSchedule); r?.fail(.preparation); r?.cancel()
            XCTAssertNil(r?.commit(scheduled: false)); XCTAssertEqual(clockReads, reads)
        }

        let late = started(analytics, context: origin)
        let lateReq = late.prepareSubmission(via: .release); let lateSub = lateReq?.commit(scheduled: false); XCTAssertNotNil(lateSub)
        lateReq?.restrict(to: analytics.excludedContext())
        let lateReads = clockReads
        lateSub?.complete { XCTFail("Evaluated a private recording result"); return true }; lateReq?.restrict(to: origin)
        XCTAssertEqual(late.retainedStateCount, 0); XCTAssertEqual(clockReads, lateReads)

        let revoked = started(analytics); let revReq = revoked.prepareSubmission(via: .release)
        revoke(analytics, .disable)
        let revReads = clockReads
        revReq?.restrict(to: ordinary(analytics)); revReq?.step(.openSchedule); revReq?.fail(.preparation)
        XCTAssertNil(revReq?.commit(scheduled: true)); XCTAssertEqual(revoked.retainedStateCount, 0); XCTAssertEqual(clockReads, revReads)
        XCTAssertEqual(sent.count, 1); XCTAssertEqual(logs.count, sent.count)
    }

    func testModesTransitionsFreezingRejectionsAndSpeechPermission() {
        let analytics = hub()
        let hold = task(analytics)
        hold.permissionResolved(granted: true); hold.started(); hold.lock(); hold.lock(); hold.paused(); hold.trimApplied()
        hold.previewReady(); hold.previewReady(); hold.trimApplied(); hold.step(.openConfirmation); hold.step(.cancelConfirmation)
        hold.resumed(); hold.setOneTime(true); hold.setOneTime(true); now = 2.9
        hold.prepareSubmission(via: .sendControl)?.commit(scheduled: false)?.complete { true }
        assertPayload(
            ["recording_kind": .string("voice"), "initial_mode": .string("hold"), "result": .string("media_accepted"), "one_time": .bool(true), "duration_ms": .number(2000)],
            steps: ["attempt", "permission_granted", "start", "lock", "pause", "review", "trim", "open_confirmation", "cancel_confirmation", "resume", "one_time_on", "prepare_submission", "submit", "accepted"]
        )
        XCTAssertEqual(hold.retainedStateCount, 0)

        let locked = started(analytics, mode: .locked); locked.lock(); locked.cancel()
        assertPayload(["initial_mode": .string("locked"), "outcome": .string("cancelled")], steps: ["attempt", "start", "cancel"], absent: ["via"])

        let draft = started(analytics); draft.setOneTime(true); draft.beginTranscription(); draft.draftInserted(); draft.cancel()
        assertPayload(["result": .string("draft_inserted"), "outcome": .string("success")], steps: ["attempt", "start", "one_time_on", "transcribe", "draft_inserted"], absent: ["submit_via", "one_time"])

        let transcribed = started(analytics); transcribed.beginTranscription()
        let sub = transcribed.prepareSubmission(via: .keyboard)?.commit(scheduled: true)
        XCTAssertEqual(sent.count, 3); transcribed.draftInserted(); transcribed.cancel(); sub?.complete { true }
        assertPayload(["result": .string("text_accepted"), "scheduled": .bool(true)], steps: ["attempt", "start", "transcribe", "prepare_submission", "submit", "accepted"], absent: ["one_time"])

        let voice = started(analytics); XCTAssertNil(voice.prepareSubmission(via: .durationLimit)?.commit(scheduled: false)); voice.discard()
        let video = started(analytics, kind: .video); video.beginTranscription(); video.paused()
        XCTAssertNil(video.prepareSubmission(via: .durationLimit)?.commit(scheduled: false))
        video.resumed(); video.prepareSubmission(via: .durationLimit)?.commit(scheduled: false)?.complete { true }
        assertPayload(["submit_via": .string("duration_limit"), "result": .string("media_accepted")]); XCTAssertFalse(steps().contains("transcribe"))

        let ordered = task(analytics)
        ordered.previewReady(); ordered.trimApplied(); ordered.resumed(); ordered.beginTranscription(); ordered.draftInserted(); ordered.step(.accepted); ordered.step(.submit)
        XCTAssertNil(ordered.prepareSubmission(via: .sendControl)?.commit(scheduled: false))
        ordered.permissionResolved(granted: false); ordered.fail(.permission)
        assertPayload(["outcome": .string("fail")], steps: ["attempt", "permission_denied", "blocked"], absent: ["result"])

        let frozen = started(analytics); let frozenSub = frozen.prepareSubmission(via: .release)?.commit(scheduled: false)
        XCTAssertNil(frozen.prepareSubmission(via: .keyboard)?.commit(scheduled: true))
        frozen.paused(); frozen.setOneTime(true); frozen.beginTranscription(); frozen.fail(.preparation)
        var builds = 0; frozenSub?.complete { builds += 1; return true }; frozenSub?.complete { builds += 1; return false }; frozenSub?.end()
        XCTAssertEqual(builds, 1); assertPayload(["one_time": .bool(false)], steps: ["attempt", "start", "prepare_submission", "submit", "accepted"])

        for unknown in [false, true] {
            let rec = started(analytics); var s = rec.prepareSubmission(via: .sendControl)?.commit(scheduled: false)
            if unknown { s?.complete { nil } }
            s = nil; rec.cancel(); XCTAssertEqual(rec.retainedStateCount, 0)
        }

        let rejected = started(analytics); rejected.blocked(.preparation); rejected.prepareSubmission(via: .sendControl)?.commit(scheduled: false)?.complete { false }
        assertPayload(["result": .string("rejected"), "outcome": .string("fail"), "last_blocker": .string("enqueue_rejected")])

        let speech = task(analytics)
        speech.permissionResolved(granted: true); speech.started(); speech.beginTranscription(); speech.permissionResolved(granted: false); speech.fail(.permission)
        assertPayload(["outcome": .string("fail")], steps: ["attempt", "permission_granted", "start", "transcribe", "permission_denied", "blocked"], absent: ["result"])
        XCTAssertEqual(sent.count, 9)
    }

    func testDeniedContextsRevocationsAndBounds() {
        let analytics = hub()
        for context in [analytics.excludedContext(), analytics.unresolvedContext()] {
            let rec = AnalyticsRecordingJourney(context: context, kind: .voice, surface: .storyReply, initialMode: .locked)
            rec.started(); rec.paused(); rec.cancel()
            XCTAssertNil(rec.prepareSubmission(via: .release)?.commit(scheduled: false)); XCTAssertEqual(rec.retainedStateCount, 0)
        }
        XCTAssertEqual(clockReads, 0)

        let secretRec = started(analytics); let secretSub = secretRec.prepareSubmission(via: .sendControl)?.commit(scheduled: false)
        revoke(analytics, .privatePresentation)
        var builds = 0; secretSub?.complete { builds += 1; return true }
        XCTAssertEqual(builds, 0); XCTAssertEqual(secretRec.retainedStateCount, 0)

        let reentrant = started(analytics)
        reentrant.prepareSubmission(via: .sendControl)?.commit(scheduled: false)?.complete { self.revoke(analytics, .disable); return true }
        XCTAssertEqual(reentrant.retainedStateCount, 0)

        let reentrantPartial = started(analytics); reentrantPartial.beginTranscription()
        reentrantPartial.prepareSubmission(via: .sendControl)?.commit(scheduled: false)?.completeEnqueue { self.revoke(analytics, .disable); return .partiallyAccepted }
        XCTAssertEqual(reentrantPartial.retainedStateCount, 0)

        let trimRec = started(analytics); trimRec.paused(); trimRec.previewReady(); trimRec.trimChanged(changed: true, committed: false)
        let presentation = analytics.excludedContext().beginPresentation(); XCTAssertEqual(trimRec.retainedStateCount, 0); presentation.end()
        var evaluations = 0; func changed() -> Bool { evaluations += 1; return true }
        trimRec.trimChanged(changed: changed(), committed: true); trimRec.cancel()
        XCTAssertEqual(evaluations, 0); XCTAssertEqual(trimRec.retainedStateCount, 0)

        let convRec = started(analytics); let convReq = convRec.prepareSubmission(via: .release)
        revoke(analytics, .privatePresentation)
        var forwarded: [Int] = []
        let disp = convReq?.observingPreparation(Signal<Int, NoError>.single(7)).start(next: { forwarded.append($0) })
        XCTAssertEqual(forwarded, [7]); XCTAssertNil(convReq?.commit(scheduled: false)); XCTAssertEqual(convRec.retainedStateCount, 0); disp?.dispose()

        let paused = started(analytics); paused.paused(); paused.previewReady()
        revoke(analytics, .accountChange, failMessage: "Old recording reached new account")
        paused.resumed(); paused.cancel(); XCTAssertEqual(paused.retainedStateCount, 0)
        XCTAssertTrue(sent.isEmpty); XCTAssertTrue(logs.isEmpty)

        let fresh = hub()
        let trimmed = started(fresh); trimmed.paused(); trimmed.previewReady(); trimmed.trimChanged(changed: false, committed: true)
        for _ in 0..<100 { trimmed.trimChanged(changed: true, committed: false) }
        trimmed.trimChanged(changed: false, committed: true); trimmed.resumed(); trimmed.paused(); trimmed.previewReady()
        trimmed.trimChanged(changed: true, committed: false); trimmed.resumed(); trimmed.paused(); trimmed.previewReady()
        trimmed.trimChanged(changed: false, committed: true); trimmed.cancel()
        XCTAssertEqual(steps().filter { $0 == "trim" }.count, 1); XCTAssertEqual(trimmed.retainedStateCount, 0)

        let long = started(fresh)
        for _ in 0..<1000 { long.paused(); long.previewReady(); long.trimApplied(); long.resumed() }
        XCTAssertLessThanOrEqual(long.retainedStateCount, 55); long.cancel()
        XCTAssertEqual(steps().count, 50); assertPayload(["step_count": .number(4003)]); XCTAssertEqual(long.retainedStateCount, 0)
    }

    func testPreparationConversionsAndTextEnqueueClassifications() {
        let analytics = hub()
        let frozen = started(analytics); frozen.setOneTime(true)
        let req = frozen.prepareSubmission(via: .release); XCTAssertNotNil(req)
        frozen.setOneTime(false); frozen.paused(); frozen.beginTranscription(); frozen.cancel()
        XCTAssertNil(frozen.prepareSubmission(via: .keyboard)); req?.step(.openSchedule)
        let sub = req?.commit(scheduled: true); XCTAssertNil(req?.commit(scheduled: false)); sub?.complete { true }
        assertPayload(["one_time": .bool(true), "submit_via": .string("release"), "scheduled": .bool(true)], steps: ["attempt", "start", "one_time_on", "prepare_submission", "open_schedule", "submit", "accepted"])

        let schedCancel = started(analytics); let cancelReq = schedCancel.prepareSubmission(via: .keyboard)
        cancelReq?.step(.openSchedule); cancelReq?.step(.cancelSchedule); cancelReq?.cancel()
        XCTAssertNil(cancelReq?.commit(scheduled: true))
        assertPayload(["outcome": .string("cancelled")], steps: ["attempt", "start", "prepare_submission", "open_schedule", "cancel_schedule", "cancel"], absent: ["result"])

        let released = started(analytics); var relReq = released.prepareSubmission(via: .sendControl)
        let relSub = relReq?.commit(scheduled: false); relReq?.end(); relReq = nil
        XCTAssertEqual(sent.count, 2); relSub?.complete { true }
        assertPayload(["result": .string("media_accepted")]); XCTAssertEqual(released.retainedStateCount, 0)

        let unknownDeinit = started(analytics); var deinitReq = unknownDeinit.prepareSubmission(via: .sendControl)
        XCTAssertNotNil(deinitReq); deinitReq = nil; XCTAssertEqual(unknownDeinit.retainedStateCount, 0)

        let dismissed = started(analytics); let dismissReq = dismissed.prepareSubmission(via: .release); var retainedReq: AnalyticsRecordingRequest?
        let d1 = dismissReq?.observingPreparation(Signal<Int, NoError>.single(1)).start(next: { _ in retainedReq = dismissReq; dismissReq?.step(.openSchedule) })
        XCTAssertNotNil(retainedReq); XCTAssertGreaterThan(dismissed.retainedStateCount, 0)
        dismissReq?.end(); XCTAssertEqual(dismissed.retainedStateCount, 0)
        retainedReq?.step(.cancelSchedule); retainedReq?.cancel(); XCTAssertNil(retainedReq?.commit(scheduled: true)); d1?.dispose()

        let emptyConv = started(analytics); let emptyReq = emptyConv.prepareSubmission(via: .release); var completed = false
        let d2 = emptyReq?.observingPreparation(Signal<Int, NoError>.complete()).start(completed: { completed = true })
        XCTAssertTrue(completed); XCTAssertEqual(emptyConv.retainedStateCount, 0); XCTAssertNil(emptyReq?.commit(scheduled: false)); d2?.dispose()

        let transferred = started(analytics); let transReq = transferred.prepareSubmission(via: .release); var values: [Int] = []
        let d3 = transReq?.observingPreparation(Signal<Int, NoError>.single(1)).start(next: { values.append($0); transReq?.step(.openSchedule) })
        XCTAssertEqual(values, [1]); XCTAssertEqual(sent.count, 3); transReq?.commit(scheduled: true)?.complete { true }
        assertPayload(["result": .string("media_accepted")]); d3?.dispose()

        let unfinished = started(analytics); var disposed = false
        let d4 = unfinished.prepareSubmission(via: .sendControl)?.observingPreparation(Signal<Int, NoError> { _ in ActionDisposable { disposed = true } }).start()
        d4?.dispose(); XCTAssertTrue(disposed); XCTAssertEqual(unfinished.retainedStateCount, 0)

        let failed = started(analytics, kind: .video); let failReq = failed.prepareSubmission(via: .durationLimit)
        failed.fail(.preparation); failReq?.fail(.preparation); failReq?.cancel(); XCTAssertNil(failReq?.commit(scheduled: false))
        assertPayload(["outcome": .string("fail"), "last_blocker": .string("preparation")], steps: ["attempt", "start", "prepare_submission", "blocked"]); XCTAssertEqual(failed.retainedStateCount, 0)

        var textRec: AnalyticsRecordingJourney? = started(analytics); weak var weakRec = textRec
        textRec?.beginTranscription(); let textSub = textRec?.prepareSubmission(via: .sendControl)?.commit(scheduled: false)
        textRec = nil; XCTAssertNotNil(weakRec); textSub?.completeEnqueue { .partiallyAccepted }
        assertPayload(["result": .string("text_partially_accepted"), "outcome": .string("fail"), "last_blocker": .string("enqueue_rejected")], steps: ["attempt", "start", "transcribe", "prepare_submission", "submit", "partially_accepted"], absent: ["one_time"])
        XCTAssertEqual(weakRec?.retainedStateCount, 0)

        for (result, expected, outcome): (AnalyticsRecordingEnqueueResult, String, String) in [(.accepted, "text_accepted", "success"), (.rejected, "rejected", "fail")] {
            let rec = started(analytics); rec.beginTranscription()
            let s = rec.prepareSubmission(via: .sendControl)?.commit(scheduled: false)
            s?.completeEnqueue { result }; s?.completeEnqueue { XCTFail("Duplicate result was evaluated"); return .accepted }
            assertPayload(["result": .string(expected), "outcome": .string(outcome)])
        }

        let singleMedia = started(analytics)
        singleMedia.prepareSubmission(via: .release)?.commit(scheduled: false)?.completeEnqueue { .partiallyAccepted }
        XCTAssertEqual(singleMedia.retainedStateCount, 0); XCTAssertEqual(sent.count, 8)
    }
}
