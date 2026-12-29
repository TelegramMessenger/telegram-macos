import XCTest
import TelegramCore
@testable import AppAnalytics

final class AnalyticsShareJourneyTests: AnalyticsFlowTestCase {
    private func task(_ analytics: Analytics, _ entry: AnalyticsShareJourney.Spec.EntryPoint = .messageAction) -> AnalyticsShareJourney {
        AnalyticsShareJourney(context: ordinary(analytics), entry: entry)
    }

    func testRoutesProfileSourceFailuresCancellationsAndBounds() {
        let analytics = hub()
        for entry: AnalyticsShareJourney.Spec.EntryPoint in [.messageAction, .albumAction, .gallerySelection, .galleryGroup] {
            now = 0; let j = task(analytics, entry)
            j.pickerOpened(); j.submitted(); now = 3.78; j.complete(.accepted); j.complete(.acceptanceUnknown); j.cancel()
            assertPayload(["flow": .string("chat.share"), "entry_point": .string(entry.rawValue), "result": .string("accepted"), "outcome": .string("success"), "duration_ms": .number(3000)], steps: ["request", "open_picker", "submit", "accepted"])
            XCTAssertEqual(j.retainedStateCount, 0)
        }
        let profile = task(analytics, .profileContact)
        profile.pickerOpened(); profile.submitted(); profile.complete(.accepted); XCTAssertEqual(sent.count, 4)
        profile.sourceReady(); profile.pickerOpened(); profile.submitted(); profile.complete(.accepted)
        assertPayload(["entry_point": .string("profile_contact")], steps: ["request", "source_ready", "open_picker", "submit", "accepted"], absent: ["peer_id", "recipient_count"])

        let unavailable = task(analytics, .profileContact); unavailable.sourceUnavailable(); unavailable.sourceUnavailable(); unavailable.complete(.accepted)
        assertPayload(["result": .string("source_unavailable")], steps: ["request", "source_unavailable"])
        task(analytics).sourceUnavailable()

        for (result, value): (AnalyticsShareJourney.Spec.Result, String) in [(.partiallyAccepted, "partially_accepted"), (.rejected, "rejected"), (.acceptanceUnknown, "acceptance_unknown")] {
            let j = task(analytics); j.pickerOpened(); j.submitted(); j.complete(result)
            assertPayload(["result": .string(value), "outcome": .string("fail")]); XCTAssertEqual(steps().last, value)
        }
        for submitting in [false, true] {
            let j = task(analytics); j.pickerOpened(); if submitting { j.submitted() }; j.cancel(); j.submissionEnded(); j.complete(.accepted)
            assertPayload(["outcome": .string("cancelled")], absent: ["result"]); XCTAssertEqual(steps().last, "cancel")
        }
        let superseded = task(analytics); superseded.pickerOpened(); superseded.submitted(); superseded.submissionEnded(); superseded.submitted(); superseded.complete(.accepted); superseded.cancel()
        XCTAssertEqual(superseded.retainedStateCount, 0)
        var dropped: AnalyticsShareJourney? = task(analytics, .profileContact); dropped?.sourceReady(); dropped = nil

        let bounded = task(analytics); bounded.submitted(); bounded.complete(.accepted); bounded.cancel()
        for _ in 0..<1000 { bounded.sourceReady(); bounded.pickerOpened(); bounded.submitted() }
        XCTAssertLessThanOrEqual(bounded.retainedStateCount, 4); bounded.complete(.accepted)
        XCTAssertEqual(steps(), ["request", "open_picker", "submit", "accepted"]); XCTAssertEqual(sent.count, 12)
    }

    func testBlockerConfirmationTopUpAndDeniedRevocations() {
        let analytics = hub()
        let recovered = task(analytics)
        recovered.pickerOpened(); recovered.blocked(.slowModeWait); recovered.blocked(.pendingMessages)
        recovered.retryIfBlocked(); recovered.retryIfBlocked(); recovered.submitted(); recovered.complete(.accepted)
        assertPayload(["retry_count": .string("1"), "last_blocker": .string("pending_messages")], steps: ["request", "open_picker", "blocked", "retry", "submit", "accepted"])

        let capped = task(analytics); capped.pickerOpened()
        for _ in 0..<1000 { capped.blocked(.premiumRequired); capped.retryIfBlocked() }
        XCTAssertLessThanOrEqual(capped.retainedStateCount, 53); capped.cancel()
        assertPayload(["retry_count": .string("4_plus"), "last_blocker": .string("premium_required")]); XCTAssertEqual(capped.retainedStateCount, 0)

        let confirm = task(analytics); confirm.pickerOpened(); confirm.paymentConfirmationOpened(); confirm.submitted(); confirm.complete(.accepted)
        XCTAssertEqual(sent.count, 2)
        confirm.paymentConfirmationResolved(confirmed: false); confirm.paymentConfirmationEnded(); confirm.retryIfBlocked()
        confirm.paymentConfirmationOpened(); confirm.paymentConfirmationResolved(confirmed: true); confirm.paymentConfirmationEnded(); confirm.submitted(); confirm.complete(.accepted)
        assertPayload(["retry_count": .string("1")], steps: ["request", "open_picker", "open_payment_confirmation", "cancel_payment_confirmation", "retry", "open_payment_confirmation", "confirm_payment", "submit", "accepted"], absent: ["last_blocker"])

        let unknownConfirm = task(analytics); unknownConfirm.pickerOpened(); unknownConfirm.paymentConfirmationOpened(); unknownConfirm.paymentConfirmationEnded()
        unknownConfirm.paymentConfirmationResolved(confirmed: true); unknownConfirm.submitted(); unknownConfirm.complete(.accepted); unknownConfirm.cancel()
        XCTAssertEqual(unknownConfirm.retainedStateCount, 0)

        let topUp = task(analytics); topUp.pickerOpened(); topUp.paymentConfirmationOpened(); topUp.paymentConfirmationResolved(confirmed: true)
        topUp.blocked(.insufficientBalance); topUp.topUpOpened(); topUp.complete(.accepted); XCTAssertEqual(sent.count, 3)
        topUp.retryIfBlocked(); topUp.submitted(); topUp.complete(.accepted)
        assertPayload(["retry_count": .string("1"), "last_blocker": .string("insufficient_balance")], steps: ["request", "open_picker", "open_payment_confirmation", "confirm_payment", "blocked", "open_top_up", "retry", "submit", "accepted"])

        sent.removeAll(); clockReads = 0
        let h = hub(); let revoked = ordinary(h); revoke(h, .disable)
        for context in [h.excludedContext(), h.unresolvedContext(), revoked] {
            let j = AnalyticsShareJourney(context: context, entry: .profileContact)
            j.sourceReady(); j.pickerOpened(); j.blocked(.premiumRequired); j.retryIfBlocked()
            j.paymentConfirmationOpened(); j.paymentConfirmationResolved(confirmed: false); j.paymentConfirmationEnded()
            j.topUpOpened(); j.submitted(); j.complete(.accepted); j.cancel(); XCTAssertEqual(j.retainedStateCount, 0)
        }
        h.isEnabled = false; let disabled = task(h); disabled.cancel(); XCTAssertEqual(disabled.retainedStateCount, 0); XCTAssertEqual(clockReads, 0)

        for kind: Revocation in [.privatePresentation, .disable, .accountChange] {
            let revHub = hub(); let j = task(revHub); j.pickerOpened(); j.submitted()
            revoke(revHub, kind, failMessage: "Old share task cannot reach another account")
            XCTAssertEqual(j.retainedStateCount, 0); j.complete(.accepted); j.cancel()
        }
        let reentrant = hub()
        for op in 0..<3 {
            reentrant.isEnabled = true; let j = task(reentrant); j.pickerOpened()
            if op == 1 { j.blocked(.slowModeComment) }; if op == 2 { j.paymentConfirmationOpened() }
            onClock = { reentrant.isEnabled = false }
            if op == 0 { j.blocked(.premiumRequired) }; if op == 1 { j.submitted() }; if op == 2 { j.paymentConfirmationResolved(confirmed: false) }
            onClock = nil; XCTAssertEqual(j.retainedStateCount, 0)
            reentrant.isEnabled = true; j.submitted(); j.complete(.accepted); j.cancel()
        }
        XCTAssertTrue(sent.isEmpty)
    }
}
