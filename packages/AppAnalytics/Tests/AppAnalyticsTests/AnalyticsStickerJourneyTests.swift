import XCTest
import TelegramCore
@testable import AppAnalytics

final class AnalyticsStickerJourneyTests: AnalyticsFlowTestCase {
    private func task(_ analytics: Analytics, entry: AnalyticsStickerJourney.Spec.EntryPoint, context: AnalyticsContext? = nil) -> AnalyticsStickerJourney {
        AnalyticsStickerJourney(context: context ?? ordinary(analytics), entry: entry)
    }

    private func readyImage(_ journey: AnalyticsStickerJourney) {
        journey.imageSelected(); journey.editorShown(); journey.editorApplied(mode: .cutout)
    }

    private func ready(_ analytics: Analytics, entry: AnalyticsStickerJourney.Spec.EntryPoint = .composerCreate, destination: AnalyticsStickerJourney.Spec.Destination? = nil, context: AnalyticsContext? = nil) -> AnalyticsStickerJourney {
        let journey = task(analytics, entry: entry, context: context)
        readyImage(journey)
        if let destination = destination { journey.chooseDestination(destination) }
        return journey
    }

    func testCreateDestinationsModesRenameAndEditorLifecycles() {
        let analytics = hub()
        let create = ready(analytics, destination: .newPack)
        create.blocked(.emptyName); XCTAssertNil(create.beginSubmission())
        create.cancelNaming(); XCTAssertTrue(sent.isEmpty)
        create.chooseDestination(.favorites); now = 3.75; create.beginSubmission()?.complete { .accepted }
        assertPayload(
            ["entry_point": .string("composer_create"), "destination": .string("favorites"), "image_mode": .string("cutout"), "last_blocker": .string("empty_name"), "duration_ms": .number(3000), "outcome": .string("success")],
            steps: ["attempt", "open_image_picker", "image_selected", "open_editor", "apply_editor", "choose_destination", "open_name", "blocked", "cancel_name", "choose_destination", "submit", "accepted"]
        )
        XCTAssertEqual(create.retainedStateCount, 0)

        let newPack = ready(analytics, destination: .newPack)
        XCTAssertNil(newPack.beginSubmission()); newPack.nameAccepted(); newPack.beginSubmission()?.complete { .accepted }
        assertPayload(["destination": .string("new_pack")]); XCTAssertTrue(steps().contains("accept_name"))

        let existing = ready(analytics, entry: .packAddExisting)
        XCTAssertNil(existing.beginSubmission())
        existing.existingStickerSelected(); existing.chooseDestination(.send); existing.editorShown()
        existing.beginSubmission()?.complete { .accepted }
        assertPayload(["destination": .string("existing_pack")], steps: ["attempt", "open_sticker_picker", "sticker_selected", "submit", "accepted"], absent: ["image_mode"])

        let whole = task(analytics, entry: .packAddImage)
        whole.imageSelected(); whole.editorShown(); whole.editorApplied(mode: .wholeImage); whole.beginSubmission()?.complete { .accepted }
        assertPayload(["image_mode": .string("whole_image")], steps: ["attempt", "open_image_picker", "image_selected", "open_editor", "apply_editor", "submit", "accepted"])

        let rename = task(analytics, entry: .packRename)
        rename.blocked(.emptyName); rename.cancelNaming(); rename.nameAccepted(); XCTAssertNil(rename.beginSubmission())
        assertPayload(["outcome": .string("cancelled"), "destination": .string("rename")], steps: ["attempt", "open_name", "blocked", "cancel"])

        let preserved = ready(analytics, destination: .newPack); preserved.endEditor()
        XCTAssertGreaterThan(preserved.retainedStateCount, 0); preserved.nameAccepted()
        let sub = preserved.beginSubmission(); XCTAssertNotNil(sub)
        preserved.endEditor(); preserved.endInteraction(); sub?.complete { .accepted }
        assertPayload(["outcome": .string("success"), "destination": .string("new_pack")])

        let reapplied = ready(analytics, destination: .newPack)
        reapplied.cancelNaming(); reapplied.editorApplied(mode: .wholeImage); reapplied.chooseDestination(.existingPack)
        reapplied.beginSubmission()?.complete { .accepted }
        assertPayload(["image_mode": .string("whole_image")])
        XCTAssertEqual(steps().filter { $0 == "open_editor" }.count, 1); XCTAssertEqual(steps().filter { $0 == "apply_editor" }.count, 2)

        for naming in [true, false] {
            let unknown = ready(analytics)
            if naming { unknown.chooseDestination(.newPack); unknown.endInteraction() } else { unknown.endEditor() }
            unknown.cancel(); XCTAssertEqual(unknown.retainedStateCount, 0)
        }
        XCTAssertEqual(sent.count, 7)
    }

    func testRetriesTerminalFailureUnknownResultAndBudgetCap() {
        let analytics = hub()
        let replace = ready(analytics, entry: .packReplace)
        let first = replace.beginSubmission(); first?.complete { .retryableFailure(.requestFailed) }
        XCTAssertTrue(sent.isEmpty)
        let second = replace.beginSubmission(); XCTAssertNotNil(second); first?.end()
        var staleCalled = false; first?.complete { staleCalled = true; return .accepted }
        XCTAssertFalse(staleCalled); replace.cancel(); second?.complete { .accepted }
        assertPayload(["destination": .string("replacement"), "retry_count": .string("1")])
        XCTAssertEqual(Array(steps().suffix(5)), ["submit", "rejected", "retry", "submit", "accepted"])

        let terminal = task(analytics, entry: .packRename); terminal.nameAccepted()
        let termSub = terminal.beginSubmission(); termSub?.complete { .terminalFailure(.requestFailed) }
        termSub?.complete { XCTFail("Duplicate result must stay lazy"); return .accepted }
        XCTAssertNil(terminal.beginSubmission())
        assertPayload(["outcome": .string("fail"), "last_blocker": .string("request_failed"), "retry_count": .string("0")])

        for unknownResult in [false, true] {
            let lost = task(analytics, entry: .packRename); lost.nameAccepted()
            var sub = lost.beginSubmission(); XCTAssertNotNil(sub)
            if unknownResult { sub?.complete { nil } }
            sub = nil; XCTAssertEqual(lost.retainedStateCount, 0)
        }

        let bounded = task(analytics, entry: .packAddExisting); bounded.existingStickerSelected()
        var submissions = 0
        for _ in 0..<1000 {
            if let sub = bounded.beginSubmission() { submissions += 1; sub.complete { .retryableFailure(.packLimit) } }
            XCTAssertLessThanOrEqual(bounded.retainedStateCount, 56)
        }
        XCTAssertEqual(submissions, 256); XCTAssertEqual(bounded.retainedStateCount, 0); XCTAssertEqual(sent.count, 2)
    }

    func testSendPreparationDialogsFailuresRetriesAndUnknownDisposal() {
        let analytics = hub()
        let send = ready(analytics, destination: .send)
        XCTAssertNil(send.beginSubmission())
        let req = send.prepareSend(); XCTAssertNotNil(req); XCTAssertNil(send.prepareSend())
        send.endEditor(); send.endInteraction(); req?.step(.openConfirmation); req?.step(.openSchedule)
        let sub = req?.commit(scheduled: true, silent: false); XCTAssertNotNil(sub); XCTAssertNil(req?.commit(scheduled: false, silent: true))
        req?.end(); req?.cancel(); sub?.complete { .accepted }
        assertPayload(["scheduled": .bool(true), "silent": .bool(false), "destination": .string("send"), "outcome": .string("success")])
        XCTAssertEqual(Array(steps().suffix(5)), ["prepare_send", "open_confirmation", "open_schedule", "submit", "accepted"])

        for step: AnalyticsStickerJourney.Spec.Step in [.cancelSchedule, .cancelConfirmation] {
            let r = ready(analytics, destination: .send).prepareSend(); r?.step(step); r?.cancel()
            XCTAssertNil(r?.commit(scheduled: true, silent: false))
            assertPayload(["outcome": .string("cancelled")]); XCTAssertEqual(Array(steps().suffix(2)), [step.rawValue, "cancel"]); XCTAssertFalse(steps().contains("submit"))
        }

        for explicitEnd in [false, true] {
            let journey = ready(analytics, destination: .send); var r = journey.prepareSend(); XCTAssertNotNil(r)
            r?.step(.openSchedule); journey.endEditor(); if explicitEnd { r?.end() }; r = nil; XCTAssertEqual(journey.retainedStateCount, 0)
        }

        for reason: AnalyticsStickerJourney.Spec.LastBlocker in [.paymentRequired, .chatPermission] {
            let r = ready(analytics, destination: .send).prepareSend(); r?.fail(reason)
            XCTAssertNil(r?.commit(scheduled: false, silent: false))
            assertPayload(["last_blocker": .string(reason.rawValue), "outcome": .string("fail")]); XCTAssertFalse(steps().contains("submit"))
        }

        let retried = ready(analytics, destination: .send); let old = retried.prepareSend()
        let first = old?.commit(scheduled: false, silent: false); first?.complete { .retryableFailure(.enqueueRejected) }
        let next = retried.prepareSend(); XCTAssertNotNil(next)
        old?.end(); old?.cancel(); old?.fail(.paymentRequired); old?.step(.openSchedule); XCTAssertNil(old?.commit(scheduled: true, silent: true))
        let second = next?.commit(scheduled: false, silent: false); XCTAssertNotNil(second); first?.end(); second?.complete { .accepted }
        assertPayload(["retry_count": .string("1")]); XCTAssertFalse(steps().contains("open_schedule"))

        let nonSend = ready(analytics, destination: .favorites); XCTAssertNil(nonSend.prepareSend())
        nonSend.chooseDestination(.send)
        let unknownSub = nonSend.prepareSend()?.commit(scheduled: false, silent: false)
        unknownSub?.complete { nil }; unknownSub?.complete { .accepted }
        XCTAssertEqual(nonSend.retainedStateCount, 0); XCTAssertEqual(sent.count, 6)
    }

    func testDeniedOriginsRestrictionsAndRevocations() {
        let analytics = hub()
        analytics.isEnabled = false; let disabled = ordinary(analytics); analytics.isEnabled = true
        for context in [disabled, analytics.unresolvedContext(), analytics.excludedContext()] {
            let journey = ready(analytics, destination: .send, context: context); journey.cancel()
            XCTAssertNil(journey.beginSubmission()); XCTAssertEqual(journey.retainedStateCount, 0)
        }
        XCTAssertEqual(clockReads, 0)

        for kind: Revocation in [.privatePresentation, .accountChange] {
            let h = hub(); let journey = task(h, entry: .packRename); journey.nameAccepted(); let sub = journey.beginSubmission()
            revoke(h, kind, failMessage: "Old result must not reach another account")
            sub?.complete { XCTFail("Revoked result must not be built"); return .accepted }; XCTAssertEqual(journey.retainedStateCount, 0)
        }

        let reentrant = task(analytics, entry: .packRename); reentrant.nameAccepted()
        reentrant.beginSubmission()?.complete { self.revoke(analytics, .disable); return .accepted }
        XCTAssertEqual(reentrant.retainedStateCount, 0)

        let origin = ordinary(analytics)
        let allowed = ready(analytics, destination: .send, context: origin)
        let req = allowed.prepareSend(); req?.restrict(to: origin)
        let sub = req?.commit(scheduled: false, silent: false); req?.restrict(to: origin); sub?.complete { .accepted }
        assertPayload(["outcome": .string("success")])

        let retry = ready(analytics, destination: .send, context: origin)
        let old = retry.prepareSend(); old?.commit(scheduled: false, silent: false)?.complete { .retryableFailure(.enqueueRejected) }
        let next = retry.prepareSend(); old?.restrict(to: analytics.unresolvedContext()); next?.restrict(to: origin)
        let second = next?.commit(scheduled: false, silent: false); XCTAssertNotNil(second)
        old?.restrict(to: analytics.unresolvedContext()); second?.complete { .accepted }
        assertPayload(["retry_count": .string("1")]); XCTAssertEqual(sent.count, 2)

        sent.removeAll()
        for submitted in [false, true] {
            let journey = ready(analytics, destination: .send); let r = journey.prepareSend(); r?.step(.openConfirmation)
            let s = submitted ? r?.commit(scheduled: false, silent: false) : nil
            let exclusion = analytics.excludedContext().beginPresentation(); XCTAssertEqual(journey.retainedStateCount, 0); exclusion.end()
            XCTAssertNil(r?.commit(scheduled: true, silent: false))
            s?.complete { XCTFail("Revoked send must not classify its result"); return .accepted }
        }

        for committed in [false, true] {
            for incompatible in incompatibleContexts(for: analytics, includeDifferentOwner: false) {
                let journey = ready(analytics, destination: .send, context: origin); let r = journey.prepareSend()
                let s = committed ? r?.commit(scheduled: false, silent: false) : nil
                r?.restrict(to: incompatible); XCTAssertEqual(journey.retainedStateCount, 0)
                r?.restrict(to: origin); r?.step(.openConfirmation); r?.cancel(); r?.fail(.paymentRequired)
                XCTAssertNil(r?.commit(scheduled: false, silent: false))
                var built = false; s?.complete { built = true; return .accepted }; XCTAssertFalse(built)
            }
        }

        let revoked = ready(analytics, destination: .send, context: origin)
        let revReq = revoked.prepareSend(); let revSub = revReq?.commit(scheduled: false, silent: false)
        revoke(analytics, .disable); revReq?.restrict(to: ordinary(analytics))
        var built = false; revSub?.complete { built = true; return .accepted }
        XCTAssertFalse(built); XCTAssertEqual(revoked.retainedStateCount, 0); XCTAssertTrue(sent.isEmpty)
    }
}
