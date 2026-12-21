import XCTest
import TelegramCore
@testable import AppAnalytics

final class AnalyticsPreparedShareJourneyTests: AnalyticsFlowTestCase {
    private func task(_ analytics: Analytics, privacy: AnalyticsPrivacy = .ordinary) -> AnalyticsPreparedShareJourney {
        AnalyticsPreparedShareJourney(context: analytics.captureContext(owner: owner, privacy: privacy))
    }

    func testLifecyclePickerResultsCancellationsAndBounds() {
        let analytics = hub()
        let accepted = task(analytics)
        accepted.metadataReady(); accepted.previewOpened(); accepted.pickerOpened(); now = 2.95
        accepted.pickerFinished(result: .accepted); accepted.pickerFinished(result: .notAccepted); accepted.cancelPreview()
        assertPayload(["flow": .string("bot.prepared_share"), "entry_point": .string("mini_app_request"), "source": .string("bot.mini_app"), "result": .string("accepted"), "outcome": .string("success"), "duration_ms": .number(2000)], steps: ["request", "metadata_ready", "open_preview", "open_picker", "accepted"])
        XCTAssertEqual(accepted.retainedStateCount, 0)

        let notAccepted = task(analytics); notAccepted.metadataReady(); notAccepted.previewOpened(); notAccepted.pickerOpened(); notAccepted.pickerFinished(result: .notAccepted)
        assertPayload(["result": .string("not_accepted"), "outcome": .string("fail")]); XCTAssertFalse(steps().contains("cancel_preview"))

        for openedPicker in [false, true] {
            let j = task(analytics); j.metadataReady(); j.previewOpened(); if openedPicker { j.pickerOpened() }
            j.cancelPreview(); j.pickerFinished(result: .accepted)
            assertPayload(["outcome": .string("cancelled")], absent: ["result"]); XCTAssertEqual(steps().last, "cancel_preview")
        }
        for (result, value): (AnalyticsPreparedShareJourney.PickerResult, String) in [(.partiallyAccepted, "partially_accepted"), (.rejected, "rejected"), (.unknown, "acceptance_unknown")] {
            let j = task(analytics); j.metadataReady(); j.previewOpened(); j.pickerOpened(); j.pickerFinished(result: result); j.pickerFinished(result: .accepted)
            assertPayload(["result": .string(value), "outcome": .string("fail")]); XCTAssertEqual(steps().last, value); XCTAssertEqual(j.retainedStateCount, 0)
        }
        let pickerCancelled = task(analytics); pickerCancelled.metadataReady(); pickerCancelled.previewOpened(); pickerCancelled.pickerOpened(); pickerCancelled.pickerFinished(result: .cancelled)
        assertPayload(["outcome": .string("cancelled")], steps: ["request", "metadata_ready", "open_preview", "open_picker", "cancel_picker"], absent: ["result"])

        let missing = task(analytics); missing.metadataUnavailable(); missing.metadataUnavailable(); missing.previewOpened()
        assertPayload(["result": .string("metadata_unavailable")], steps: ["request", "metadata_unavailable"])
        let prepared = task(analytics); prepared.metadataReady(); prepared.metadataUnavailable(); prepared.discard(); XCTAssertEqual(prepared.retainedStateCount, 0)

        let bounded = task(analytics); bounded.pickerFinished(result: .accepted); bounded.cancelPreview(); bounded.previewOpened(); bounded.pickerOpened()
        for _ in 0..<1000 { bounded.metadataReady(); bounded.previewOpened(); bounded.pickerOpened() }
        XCTAssertLessThanOrEqual(bounded.retainedStateCount, 5); bounded.pickerFinished(result: .accepted)
        XCTAssertEqual(steps(), ["request", "metadata_ready", "open_preview", "open_picker", "accepted"]); XCTAssertEqual(sent.count, 10)
    }

    func testDeniedRevokedDiscardAndTeardownAreSilent() {
        let analytics = hub(); let revoked = ordinary(analytics); revoke(analytics, .disable)
        for context in [analytics.excludedContext(), analytics.unresolvedContext(), revoked] {
            let j = AnalyticsPreparedShareJourney(context: context)
            j.metadataReady(); j.previewOpened(); j.pickerOpened(); j.pickerFinished(result: .accepted); XCTAssertEqual(j.retainedStateCount, 0)
        }
        analytics.isEnabled = false; let disabled = task(analytics); disabled.metadataUnavailable()
        XCTAssertEqual(disabled.retainedStateCount, 0); XCTAssertEqual(clockReads, 0)

        for kind: Revocation in [.privatePresentation, .disable, .accountChange] {
            let h = hub(); let j = task(h); j.metadataReady(); j.previewOpened(); j.pickerOpened()
            if kind == .privatePresentation {
                let p = h.excludedContext().beginPresentation(); XCTAssertEqual(j.retainedStateCount, 0); p.end()
            } else {
                revoke(h, kind, failMessage: "Old journey cannot reach replacement account")
            }
            j.pickerFinished(result: .accepted); j.cancelPreview(); XCTAssertEqual(j.retainedStateCount, 0)
        }
        let active = hub()
        var dropped: AnalyticsPreparedShareJourney? = task(active); dropped?.metadataReady(); dropped?.previewOpened(); dropped = nil
        let discarded = task(active); discarded.discard(); discarded.metadataUnavailable()
        XCTAssertEqual(discarded.retainedStateCount, 0); XCTAssertTrue(sent.isEmpty)
    }
}
