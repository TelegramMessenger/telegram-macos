import XCTest
import TelegramCore
@testable import AppAnalytics

final class AnalyticsForwardPickerJourneyTests: AnalyticsFlowTestCase {
    private func journey(_ analytics: Analytics, entry: AnalyticsForwardPickerJourney.Spec.EntryPoint = .messageMenu, sourceLookup: Bool = false) -> AnalyticsForwardPickerJourney {
        AnalyticsForwardPickerJourney(context: ordinary(analytics), entry: entry, sourceLookup: sourceLookup)
    }

    func testExplicitRoutesFailuresRetriesAndCancellation() {
        let analytics = hub()
        for entry: AnalyticsForwardPickerJourney.Spec.EntryPoint in [.messageSelection, .messageMenu, .moreMenu, .replacementMenu, .rowAction] {
            for result: AnalyticsForwardPickerJourney.Spec.Result in [.draftPrepared, .destinationReady, .accepted] {
                now = 0; let task = journey(analytics, entry: entry)
                task.pickerOpened(); _ = task.beginSubmission(topic: result == .destinationReady); now = 3.76
                task.complete(result); task.complete(.accepted); task.cancel()
                assertPayload(["flow": .string("chat.forward_picker"), "entry_point": .string(entry.rawValue), "result": .string(result.rawValue), "outcome": .string("success"), "destination": .string(result == .destinationReady ? "topic" : "chat"), "duration_ms": .number(3000), "search_used": .bool(false)], absent: ["peer_id", "thread_id", "message_id", "comment", "query", "error", "source"])
                XCTAssertEqual(task.retainedStateCount, 0)
            }
        }
        for result: AnalyticsForwardPickerJourney.Spec.Result in [.sourceUnavailable, .targetUnavailable, .partiallyAccepted, .rejected, .acceptanceUnknown] {
            let task = journey(analytics)
            task.complete(result); XCTAssertGreaterThan(task.retainedStateCount, 0)
            task.pickerOpened(); _ = task.beginSubmission(topic: false); task.complete(result)
            assertPayload(["result": .string(result.rawValue), "outcome": .string("fail")])
        }

        let tracked = journey(analytics); tracked.pickerOpened(); tracked.blocked(.premiumRequired)
        for _ in 0..<6 { let ended = tracked.beginSubmission(topic: false); tracked.blocked(.pollRestriction); tracked.operationFailed(); ended() }
        _ = tracked.beginSubmission(topic: true); tracked.complete(.destinationReady)
        assertPayload(["retry_count": .string("4_plus"), "last_blocker": .string("poll_restriction"), "destination": .string("topic")])
        XCTAssertEqual(steps().filter { $0 == "retry" }.count, 7)

        let opRetry = journey(analytics); opRetry.pickerOpened()
        let opEnded = opRetry.beginSubmission(topic: false); opRetry.operationFailed(); opEnded()
        _ = opRetry.beginSubmission(topic: false); opRetry.complete(.draftPrepared)
        assertPayload(["last_blocker": .string("operation_failed"), "retry_count": .string("1")])

        let lost = journey(analytics); lost.pickerOpened(); let lostEnded = lost.beginSubmission(topic: false); lostEnded(); lost.cancel(); lost.complete(.accepted)
        XCTAssertEqual(lost.retainedStateCount, 0)

        for pending in [false, true] {
            let task = journey(analytics); task.pickerOpened()
            if pending { _ = task.beginSubmission(topic: false) } else { task.blocked(.premiumRequired) }
            task.cancel(); task.cancel(); task.complete(.accepted); assertPayload(["outcome": .string("cancelled")], absent: ["result"])
        }
        var destroyed: AnalyticsForwardPickerJourney? = journey(analytics); destroyed?.pickerOpened(); destroyed = nil
        XCTAssertEqual(sent.count, 24)
    }

    func testSourceLookupCoverageAndRestrictions() {
        let analytics = hub()
        for coverage: AnalyticsForwardPickerJourney.Spec.SourceCoverage in [.complete, .partial, .unexpected] {
            let task = journey(analytics, entry: .messageSelection, sourceLookup: true)
            task.sourceReady(coverage: coverage); task.sourceReady(coverage: .unexpected)
            task.pickerOpened(); _ = task.beginSubmission(topic: false); task.complete(.draftPrepared)
            assertPayload(["source_coverage": .string(coverage.rawValue), "result": .string("draft_prepared"), "outcome": .string("success")], absent: ["selected_ids", "returned_ids", "message_ids", "source_count", "missing_count", "source_hash"])
        }

        let unknown = journey(analytics, entry: .messageSelection, sourceLookup: true)
        unknown.sourceReady(); unknown.pickerOpened(); unknown.cancel(); assertPayload(["source_coverage": nil])

        let empty = journey(analytics, entry: .messageSelection, sourceLookup: true)
        empty.sourceUnavailable(); empty.sourceUnavailable(); empty.pickerOpened(); empty.cancel()
        assertPayload(["outcome": .string("fail"), "result": .string("source_unavailable")], steps: ["lookup_source", "source_unavailable"], absent: ["source_coverage", "activation", "destination"])
        XCTAssertEqual(empty.retainedStateCount, 0)

        let legacy = journey(analytics, entry: .messageSelection)
        legacy.sourceUnavailable(); legacy.sourceReady(coverage: .complete); legacy.pickerOpened(); legacy.cancel()
        assertPayload(["source_lookup": .bool(false)], steps: ["open_picker", "cancel"], absent: ["source_coverage"])

        now = 0; let lookup = journey(analytics, entry: .messageSelection, sourceLookup: true)
        lookup.pickerOpened(); lookup.searchUsed(); lookup.cancel(); now = 1.9; lookup.sourceReady(); lookup.sourceReady()
        now = 2.5; lookup.pickerOpened(); _ = lookup.beginSubmission(topic: false); now = 4.9; lookup.complete(.accepted); lookup.sourceUnavailable()
        assertPayload(["source_lookup": .bool(true), "duration_ms": .number(4000)], steps: ["lookup_source", "source_ready", "open_picker", "choose_chat", "accepted"])

        let discarded = journey(analytics, entry: .messageSelection, sourceLookup: true)
        discarded.discard(); discarded.sourceUnavailable(); discarded.pickerOpened(); discarded.cancel(); XCTAssertEqual(discarded.retainedStateCount, 0)

        let origin = ordinary(analytics)
        let same = AnalyticsForwardPickerJourney(context: origin, entry: .messageSelection, sourceLookup: true)
        same.sourceReady(); same.restrict(to: origin); same.pickerOpened(); same.cancel()
        for incompatible in incompatibleContexts(for: analytics, includeDifferentOwner: false) {
            let blocked = AnalyticsForwardPickerJourney(context: origin, entry: .messageSelection, sourceLookup: true)
            blocked.sourceReady(); blocked.restrict(to: incompatible); blocked.pickerOpened(); blocked.cancel(); XCTAssertEqual(blocked.retainedStateCount, 0)
        }
        XCTAssertEqual(sent.count, 8)
    }

    func testActivationSearchNavigationAndCleanupHandles() {
        let analytics = hub()
        for activation: AnalyticsForwardPickerJourney.Spec.Activation in [.rowAction, .returnKey, .numberShortcut, .savedMessagesShortcut, .sendButton, .sendMenu] {
            let task = journey(analytics); task.pickerOpened()
            let ended = task.beginSubmission(topic: false, activation: activation); let dupEnded = task.beginSubmission(topic: true, activation: .rowAction)
            dupEnded(); task.complete(.accepted); ended(); assertPayload(["activation": .string(activation.rawValue), "destination": .string("chat")])
        }
        for activation: AnalyticsForwardPickerJourney.Spec.Activation? in [.rowAction, nil] {
            let task = journey(analytics); task.pickerOpened()
            let firstEnded = task.beginSubmission(topic: false, activation: .returnKey); task.blocked(.pollRestriction)
            let retryEnded = task.beginSubmission(topic: true, activation: activation); firstEnded(); task.complete(.destinationReady); retryEnded()
            assertPayload(["activation": activation.map { .string($0.rawValue) }, "retry_count": .string("1")])
        }

        let browsing = journey(analytics, entry: .messageSelection)
        browsing.searchUsed(); browsing.navigated(.forum); browsing.pickerOpened(); browsing.searchUsed(); browsing.searchUsed()
        browsing.navigated(.community); browsing.navigated(.forum); browsing.navigated(.back); browsing.searchUsed()
        _ = browsing.beginSubmission(topic: true); browsing.searchUsed(); browsing.navigated(.back); browsing.complete(.destinationReady)
        assertPayload(["entry_point": .string("message_selection"), "search_used": .bool(true)], steps: ["open_picker", "search", "open_community", "open_forum", "back", "choose_topic", "destination_ready"])
        XCTAssertEqual(browsing.retainedStateCount, 0)

        let searchOnce = journey(analytics); searchOnce.pickerOpened(); searchOnce.searchUsed(); searchOnce.blocked(.premiumRequired)
        searchOnce.searchUsed(); _ = searchOnce.beginSubmission(topic: false); searchOnce.blocked(.pollRestriction); searchOnce.searchUsed(); searchOnce.navigated(.back); searchOnce.cancel()
        XCTAssertEqual(steps().filter { $0 == "search" }.count, 1); assertPayload(["outcome": .string("cancelled")], absent: ["query", "result"])

        let bounded = journey(analytics); bounded.pickerOpened()
        for _ in 0..<1000 { bounded.navigated(.forum); bounded.navigated(.back) }
        bounded.searchUsed(); XCTAssertLessThan(bounded.retainedStateCount, 100); bounded.cancel(); XCTAssertEqual(bounded.retainedStateCount, 0)
        assertPayload(["search_used": .bool(true)])

        let prevCleanup = journey(analytics); prevCleanup.pickerOpened(); let firstEnded = prevCleanup.beginSubmission(topic: false)
        prevCleanup.blocked(.pollRestriction); prevCleanup.operationFailed(); let retryEnded = prevCleanup.beginSubmission(topic: true)
        firstEnded(); firstEnded(); prevCleanup.complete(.destinationReady); retryEnded()
        assertPayload(["retry_count": .string("1"), "last_blocker": .string("poll_restriction")], steps: ["open_picker", "choose_chat", "blocked", "retry", "choose_topic", "destination_ready"])

        let curCleanup = journey(analytics); curCleanup.pickerOpened(); let curEnded = curCleanup.beginSubmission(topic: false)
        curEnded(); curEnded(); curCleanup.cancel(); curCleanup.complete(.accepted); XCTAssertEqual(curCleanup.retainedStateCount, 0)

        let unadmitted = journey(analytics); unadmitted.pickerOpened()
        let admittedEnded = unadmitted.beginSubmission(topic: false); let unadmittedEnded = unadmitted.beginSubmission(topic: true)
        unadmittedEnded(); unadmitted.complete(.accepted); admittedEnded()
        assertPayload(["destination": .string("chat"), "retry_count": .string("0")]); XCTAssertEqual(sent.count, 13)
    }

    func testDeniedContextsRevocationsAndLazyGuards() {
        let analytics = hub()
        var coverageReads = 0; func coverage() -> AnalyticsForwardPickerJourney.Spec.SourceCoverage { coverageReads += 1; return .complete }
        var queryReads = 0; func hasQuery() -> Bool { queryReads += 1; return true }

        for context in [analytics.excludedContext(), analytics.unresolvedContext()] {
            let task = AnalyticsForwardPickerJourney(context: context, entry: .replacementMenu)
            task.pickerOpened(); task.blocked(.premiumRequired); task.searchUsed(if: hasQuery())
            task.navigated(.community); task.navigated(.forum); task.navigated(.back)
            let ended = task.beginSubmission(topic: false, activation: .savedMessagesShortcut); task.complete(.accepted); ended(); task.cancel()
            XCTAssertEqual(task.retainedStateCount, 0)
            let lookup = AnalyticsForwardPickerJourney(context: context, entry: .messageSelection, sourceLookup: true)
            lookup.sourceReady(coverage: coverage()); lookup.sourceUnavailable(); lookup.pickerOpened(); lookup.cancel(); XCTAssertEqual(lookup.retainedStateCount, 0)
        }
        XCTAssertEqual(clockReads, 0); XCTAssertEqual(coverageReads, 0); XCTAssertEqual(queryReads, 0)

        let covTask = journey(analytics, entry: .messageSelection, sourceLookup: true)
        covTask.sourceReady(coverage: coverage()); covTask.sourceReady(coverage: coverage()); XCTAssertEqual(coverageReads, 1)
        revoke(analytics, .disable); covTask.sourceReady(coverage: coverage()); covTask.pickerOpened(); covTask.cancel(); XCTAssertEqual(coverageReads, 1)

        let reentrantCov = journey(analytics, entry: .messageSelection, sourceLookup: true)
        reentrantCov.sourceReady(coverage: { self.revoke(analytics, .disable); return .partial }())
        reentrantCov.pickerOpened(); _ = reentrantCov.beginSubmission(topic: false); reentrantCov.complete(.accepted); XCTAssertEqual(reentrantCov.retainedStateCount, 0)

        let revLookup = journey(analytics, entry: .messageSelection, sourceLookup: true)
        revoke(analytics, .privatePresentation); revLookup.sourceReady(); revLookup.pickerOpened(); revLookup.cancel(); XCTAssertEqual(revLookup.retainedStateCount, 0)

        for activate in [false, true] {
            let tracked = journey(analytics); tracked.pickerOpened(); if !activate { tracked.blocked(.pollRestriction) }
            onClock = { self.onClock = nil; self.revoke(analytics, .disable) }
            let ended = tracked.beginSubmission(topic: !activate, activation: activate ? .sendButton : nil)
            tracked.complete(activate ? .accepted : .destinationReady); ended(); tracked.cancel(); XCTAssertEqual(tracked.retainedStateCount, 0)
        }

        let searchRev = journey(analytics); searchRev.pickerOpened(); searchRev.searchUsed(); revoke(analytics, .disable)
        let prevReads = clockReads; searchRev.searchUsed(if: hasQuery()); searchRev.navigated(.forum); searchRev.cancel()
        XCTAssertEqual(queryReads, 0); XCTAssertEqual(clockReads, prevReads); XCTAssertEqual(searchRev.retainedStateCount, 0)

        var released: AnalyticsForwardPickerJourney? = journey(analytics); weak var weakTask = released
        released?.pickerOpened(); let ended = released?.beginSubmission(topic: true); revoke(analytics, .disable)
        ended?(); XCTAssertEqual(released?.retainedStateCount, 0); released = nil; XCTAssertNil(weakTask); ended?(); XCTAssertTrue(sent.isEmpty)
    }
}
