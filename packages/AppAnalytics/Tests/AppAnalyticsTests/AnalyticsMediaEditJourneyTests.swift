import XCTest
import TelegramCore
@testable import AppAnalytics

final class AnalyticsMediaEditJourneyTests: AnalyticsFlowTestCase {
    private func editHub() -> Analytics { hub(clockStep: 0.25) }

    private func task(_ analytics: Analytics, context: AnalyticsContext? = nil) -> AnalyticsMediaEditJourney {
        AnalyticsMediaEditJourney(context: context ?? ordinary(analytics), entry: .clipboard, mode: .media)
    }

    private func prepare(_ task: AnalyticsMediaEditJourney, entry: AnalyticsMediaEditJourney.Spec.EntryPoint = .clipboard, mode: AnalyticsMediaEditJourney.Spec.MediaMode = .media) {
        if let token = task.beginReplacement(entry: entry, mode: mode) { task.appliedReplacement(token) }
    }

    private func prepared(_ analytics: Analytics, entry: AnalyticsMediaEditJourney.Spec.EntryPoint = .clipboard, mode: AnalyticsMediaEditJourney.Spec.MediaMode = .media) -> AnalyticsMediaEditJourney {
        let j = task(analytics); prepare(j, entry: entry, mode: mode); return j
    }

    private func submit(_ task: AnalyticsMediaEditJourney, scheduled: Bool = false) -> AnalyticsMediaEditSubmission? {
        task.beginSubmission(scheduled: scheduled)
    }

    func testReplacementsLifetimesFailuresAndUnknownCompletion() throws {
        let analytics = editHub()
        let journey = prepared(analytics)
        prepare(journey, entry: .dropTarget)
        let selection = try XCTUnwrap(journey.beginReplacement(entry: .replacementPicker, mode: .file))
        journey.cancelledSelection(selection)
        let request = try XCTUnwrap(submit(journey)); XCTAssertTrue(sent.isEmpty)
        analytics.setSink({ [unowned self] name, value in
            XCTAssertEqual(name, AnalyticsEventName.flowEnd.rawValue)
            if case let .dictionary(data) = value { self.sent.append(data); self.events.append((name, data)) }
            if self.sent.count == 1 {
                XCTAssertNil(journey.beginReplacement(entry: .clipboard, mode: .media))
                request.complete { XCTFail("Read stale result during completion"); return .applied }
            }
        }, owner: owner)
        request.complete { .applied }
        assertPayload(
            ["flow": .string("chat.media_edit"), "entry_point": .string("clipboard"), "media_mode": .string("media"), "replacement_count": .string("2_3"), "outcome": .string("success")],
            steps: ["paste", "apply_replacement", "drop", "apply_replacement", "open_picker", "cancel_selection", "submit", "applied"]
        )

        let superseded = task(analytics)
        let first = try XCTUnwrap(superseded.beginReplacement(entry: .clipboard, mode: .media))
        let second = try XCTUnwrap(superseded.beginReplacement(entry: .replacementPicker, mode: .file))
        superseded.appliedReplacement(first); superseded.cancelledSelection(first)
        superseded.appliedReplacement(second); superseded.appliedReplacement(second)
        try XCTUnwrap(submit(superseded, scheduled: true)).complete { .applied }
        assertPayload(["replacement_count": .string("1"), "media_mode": .string("file"), "scheduled": .bool(true)], steps: ["paste", "supersede_replacement", "open_picker", "apply_replacement", "submit", "applied"])

        XCTAssertNil(submit(task(analytics)))
        let pending = prepared(analytics); _ = pending.beginReplacement(entry: .photoEditor, mode: .media)
        XCTAssertNil(submit(pending)); pending.cancel()

        var released: AnalyticsMediaEditJourney? = prepared(analytics)
        let relReq = try XCTUnwrap(submit(released!)); released?.endEditing(); released?.cancel(); released = nil
        var evaluations = 0
        relReq.complete { evaluations += 1; return .applied }; relReq.complete { evaluations += 1; return .failed(.requestFailed) }
        XCTAssertEqual(evaluations, 1)

        let failed = prepared(analytics); failed.blocked(.captionLimit)
        try XCTUnwrap(submit(failed)).complete { .failed(.permission) }
        assertPayload(["outcome": .string("fail"), "last_blocker": .string("permission")])

        let unknownReq = try XCTUnwrap(submit(prepared(analytics)))
        unknownReq.complete { nil }; unknownReq.complete { .applied }
        XCTAssertEqual(sent.count, 4)
    }

    func testDeniedRevokedOriginsAndBudgets() throws {
        let analytics = editHub()
        for context in [analytics.excludedContext(), analytics.unresolvedContext()] {
            let j = task(analytics, context: context); prepare(j); XCTAssertNil(submit(j)); j.cancel()
        }
        analytics.isEnabled = false
        let disabled = prepared(analytics); XCTAssertNil(submit(disabled)); disabled.cancel()
        XCTAssertEqual(clockReads, 0)

        analytics.isEnabled = true
        let req = try XCTUnwrap(submit(prepared(analytics)))
        analytics.isEnabled = false; req.complete { XCTFail("Revoked result must remain unevaluated"); return .applied }
        analytics.isEnabled = true
        try XCTUnwrap(submit(prepared(analytics))).complete { analytics.isEnabled = false; return .applied }
        XCTAssertTrue(sent.isEmpty); XCTAssertTrue(logs.isEmpty)

        analytics.isEnabled = true
        let capped = task(analytics); for _ in 0..<256 { prepare(capped) }
        try XCTUnwrap(submit(capped)).complete { .applied }
        assertPayload(["replacement_count": .string("4_plus")]); XCTAssertEqual(steps().count, 50)
        let overflow = task(analytics); for _ in 0..<257 { prepare(overflow) }; XCTAssertNil(submit(overflow))

        let rejected = task(analytics)
        for _ in 0..<257 { rejected.rejectedReplacement(entry: .clipboard, reason: .fileUnavailable) }
        rejected.cancel(); XCTAssertEqual(sent.count, 1)
    }

    func testCancellationsEditorFlowAndDetachedEdits() throws {
        let analytics = editHub()
        let cancelled = prepared(analytics); cancelled.cancel(); assertPayload(["outcome": .string("cancelled")])

        let vanished = prepared(analytics); vanished.endEditing(); vanished.cancel()
        let lost = prepared(analytics); var lostReq = submit(lost); XCTAssertNotNil(lostReq); lostReq = nil; lost.cancel()

        let editorCancel = prepared(analytics, mode: .file)
        let editor = try XCTUnwrap(editorCancel.beginReplacement(entry: .photoEditor, mode: .media))
        editorCancel.cancelledSelection(editor); editorCancel.cancelledSelection(editor); editorCancel.appliedReplacement(editor)
        try XCTUnwrap(submit(editorCancel)).complete { .applied }
        assertPayload(["replacement_count": .string("1"), "media_mode": .string("file")], steps: ["paste", "apply_replacement", "open_editor", "cancel_editor", "submit", "applied"])

        let staleCancel = task(analytics)
        let staleEditor = try XCTUnwrap(staleCancel.beginReplacement(entry: .photoEditor, mode: .media))
        let picker = try XCTUnwrap(staleCancel.beginReplacement(entry: .replacementPicker, mode: .file))
        staleCancel.cancelledSelection(staleEditor); staleCancel.appliedReplacement(picker)
        try XCTUnwrap(submit(staleCancel)).complete { .applied }
        XCTAssertFalse(steps().contains("cancel_editor")); assertPayload(["replacement_count": .string("1"), "media_mode": .string("file")])

        let unresolved = prepared(analytics); _ = unresolved.beginReplacement(entry: .photoEditor, mode: .media)
        unresolved.discard(); unresolved.cancel(); XCTAssertNil(submit(unresolved))

        let disposed = prepared(analytics); var dispReq: AnalyticsMediaEditSubmission? = try XCTUnwrap(submit(disposed, scheduled: true))
        XCTAssertNotNil(dispReq); dispReq = nil; XCTAssertNil(submit(disposed, scheduled: true)); disposed.cancel()

        let endedOwner = prepared(analytics); let endedReq = try XCTUnwrap(submit(endedOwner, scheduled: true))
        endedOwner.endEditing(); endedReq.complete { .failed(.requestFailed) }
        assertPayload(["outcome": .string("fail")]); XCTAssertNil(submit(endedOwner, scheduled: true))

        let detachedFail = prepared(analytics); try XCTUnwrap(submit(detachedFail, scheduled: true)).complete { .failed(.requestFailed) }
        assertPayload(["scheduled": .bool(true), "outcome": .string("fail")]); XCTAssertNil(submit(detachedFail, scheduled: true))

        let detachedCancel = prepared(analytics); let detReq = try XCTUnwrap(submit(detachedCancel, scheduled: true))
        XCTAssertNil(detachedCancel.beginReplacement(entry: .clipboard, mode: .media))
        detachedCancel.endEditing(); detReq.complete { .applied }
        assertPayload(["scheduled": .bool(true)], steps: ["paste", "apply_replacement", "submit", "applied"])

        XCTAssertEqual(sent.count, 6)
    }

    func testRejectedAndFailedReplacements() throws {
        let analytics = editHub()
        let recovered = task(analytics); recovered.rejectedReplacement(entry: .clipboard, reason: .sizeLimit)
        prepare(recovered, entry: .replacementPicker, mode: .file); try XCTUnwrap(submit(recovered)).complete { .applied }
        assertPayload(["entry_point": .string("clipboard"), "replacement_count": .string("1"), "last_blocker": .string("size_limit"), "retry_count": .string("1")], steps: ["paste", "blocked", "open_picker", "apply_replacement", "retry", "submit", "applied"])

        let pendingValid = task(analytics); let pending = try XCTUnwrap(pendingValid.beginReplacement(entry: .replacementPicker, mode: .file))
        pendingValid.rejectedReplacement(entry: .clipboard, reason: .fileUnavailable); pendingValid.appliedReplacement(pending)
        try XCTUnwrap(submit(pendingValid)).complete { .applied }
        assertPayload(["media_mode": .string("file"), "replacement_count": .string("1")]); XCTAssertFalse(steps().contains("supersede_replacement"))

        let prepFail = prepared(analytics, mode: .file); let editor = try XCTUnwrap(prepFail.beginReplacement(entry: .photoEditor, mode: .media))
        prepFail.failedReplacement(editor, reason: .preparation); prepFail.failedReplacement(editor, reason: .permission); prepFail.appliedReplacement(editor)
        try XCTUnwrap(submit(prepFail)).complete { .applied }
        assertPayload(["media_mode": .string("file"), "replacement_count": .string("1"), "last_blocker": .string("preparation"), "retry_count": .string("1")])

        let staleFail = task(analytics)
        let old = try XCTUnwrap(staleFail.beginReplacement(entry: .photoEditor, mode: .media))
        let current = try XCTUnwrap(staleFail.beginReplacement(entry: .replacementPicker, mode: .file))
        staleFail.failedReplacement(old, reason: .preparation); staleFail.appliedReplacement(current)
        try XCTUnwrap(submit(staleFail)).complete { .applied }; assertPayload(["last_blocker": nil, "retry_count": .string("0")])

        let duringUpload = prepared(analytics); let uploadReq = try XCTUnwrap(submit(duringUpload, scheduled: true))
        duringUpload.rejectedReplacement(entry: .clipboard, reason: .permission); uploadReq.complete { .applied }
        assertPayload(["last_blocker": nil], steps: ["paste", "apply_replacement", "submit", "applied"]); XCTAssertEqual(sent.count, 5)
    }
}
