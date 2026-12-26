import XCTest
import TelegramCore
@testable import AppAnalytics

final class AnalyticsFlowJourneyTests: AnalyticsFlowTestCase {
    private struct Journey {
        let succeed: () -> Void
        let fail: () -> Void
        let cancel: () -> Void
        let discard: () -> Void
        let retained: () -> Int
    }

    private struct Fixture {
        let flow: String
        let steps: [String]
        let success: [String]
        let failure: [String]
        let cancellation: [String]
        let start: (AnalyticsContext) -> Journey
    }

    private final class Probe: AnalyticsFlowJourney {
        typealias Spec = AnalyticsFlows.ChatShare
        let scope: AnalyticsScope?
        var flow: AnalyticsFlow<Spec>?
        var log: [String] = []

        init(analytics: Analytics, scope: AnalyticsScope?) {
            self.scope = scope
            flow = AnalyticsFlow(analytics: analytics, scope: scope)
            flow?.set(entryPoint: .messageAction)
            flow?.set(retryCount: ._0)
            flow?.step(.request)
            scope?.observe(self)
        }

        func revokeAnalytics() {
            log.append(flow == nil ? "revoke detached" : "revoke attached")
            flow?.discard()
            flow = nil
        }
    }

    private let fixtures: [Fixture] = [
        Fixture(flow: "chat.share", steps: ["request", "open_picker", "submit"], success: ["accepted"], failure: ["rejected"], cancellation: ["cancel"]) { context in
            let journey = AnalyticsShareJourney(context: context, entry: .messageAction)
            journey.pickerOpened(); journey.submitted()
            return Journey(succeed: { journey.complete(.accepted) }, fail: { journey.complete(.rejected) }, cancel: journey.cancel, discard: journey.discard, retained: { journey.retainedStateCount })
        },
        Fixture(flow: "bot.prepared_share", steps: ["request", "metadata_ready", "open_preview", "open_picker"], success: ["accepted"], failure: ["rejected"], cancellation: ["cancel_preview"]) { context in
            let journey = AnalyticsPreparedShareJourney(context: context)
            journey.metadataReady(); journey.previewOpened(); journey.pickerOpened()
            return Journey(succeed: { journey.pickerFinished(result: .accepted) }, fail: { journey.pickerFinished(result: .rejected) }, cancel: journey.cancelPreview, discard: journey.discard, retained: { journey.retainedStateCount })
        },
        Fixture(flow: "chat.forward_picker", steps: ["open_picker", "choose_chat"], success: ["accepted"], failure: ["rejected"], cancellation: ["cancel"]) { context in
            let journey = AnalyticsForwardPickerJourney(context: context, entry: .messageMenu)
            journey.pickerOpened(); _ = journey.beginSubmission(topic: false)
            return Journey(succeed: { journey.complete(.accepted) }, fail: { journey.complete(.rejected) }, cancel: journey.cancel, discard: journey.discard, retained: { journey.retainedStateCount })
        },
        Fixture(flow: "chat.recording", steps: ["attempt", "start"], success: ["prepare_submission", "submit", "accepted"], failure: ["blocked"], cancellation: ["cancel"]) { context in
            let journey = AnalyticsRecordingJourney(context: context, kind: .voice, surface: .chat, initialMode: .hold)
            journey.started()
            return Journey(succeed: { journey.prepareSubmission(via: .release)?.commit(scheduled: false)?.complete { true } }, fail: { journey.fail(.preparation) }, cancel: journey.cancel, discard: journey.discard, retained: { journey.retainedStateCount })
        },
        Fixture(flow: "stickers.edit", steps: ["attempt", "open_name", "accept_name"], success: ["submit", "accepted"], failure: ["blocked"], cancellation: ["cancel"]) { context in
            let journey = AnalyticsStickerJourney(context: context, entry: .packRename)
            journey.nameAccepted()
            return Journey(succeed: { journey.beginSubmission()?.complete { .accepted } }, fail: { journey.fail(.requestFailed) }, cancel: journey.cancel, discard: journey.discard, retained: { journey.retainedStateCount })
        },
    ]

    func testEveryJourneyReportsOneOrderedOutcomeAfterClearingItsState() {
        for fixture in fixtures {
            let endings: [(outcome: String, steps: [String], end: (Journey) -> Void)] = [
                ("success", fixture.success, { $0.succeed() }),
                ("fail", fixture.failure, { $0.fail() }),
                ("cancelled", fixture.cancellation, { $0.cancel() }),
            ]
            for ending in endings {
                sent = []
                let analytics = hub()
                let journey = fixture.start(ordinary(analytics))
                XCTAssertGreaterThan(journey.retained(), 0, fixture.flow)
                var retained: [Int] = []
                analytics.setSink({ [unowned self] _, value in
                    retained.append(journey.retained())
                    if case let .dictionary(data) = value { self.sent.append(data) }
                }, owner: owner)
                ending.end(journey)
                for _ in 0 ..< 2 { journey.cancel(); journey.fail(); journey.succeed(); journey.discard() }
                XCTAssertEqual(retained, [0], fixture.flow)
                XCTAssertEqual(journey.retained(), 0, fixture.flow)
                assertPayload(["flow": .string(fixture.flow), "outcome": .string(ending.outcome)], steps: fixture.steps + ending.steps)
            }
        }
    }

    func testEveryJourneyStaysSilentAfterRevocationDiscardAndRelease() {
        for fixture in fixtures {
            for kind in Revocation.allCases {
                let analytics = hub()
                let journey = fixture.start(ordinary(analytics))
                revoke(analytics, kind)
                XCTAssertEqual(journey.retained(), 0, fixture.flow)
                journey.succeed(); journey.fail(); journey.cancel(); journey.discard()
                XCTAssertEqual(journey.retained(), 0, fixture.flow)
            }
            let analytics = hub()
            let discarded = fixture.start(ordinary(analytics))
            discarded.discard(); discarded.discard()
            XCTAssertEqual(discarded.retained(), 0, fixture.flow)
            discarded.succeed(); discarded.fail(); discarded.cancel()
            _ = fixture.start(ordinary(analytics))
        }
        XCTAssertTrue(sent.isEmpty)
    }

    func testFinishDetachesTheFlowAndRemovesTheObserverBeforeCompletion() {
        let analytics = hub()
        let probe = Probe(analytics: analytics, scope: scope(analytics))
        analytics.setSink({ name, _ in
            probe.log.append(name)
            analytics.isEnabled = false
        }, owner: owner)
        probe.finish(.success)
        probe.finish(.success)
        XCTAssertEqual(probe.log, ["revoke detached", AnalyticsEventName.flowEnd.rawValue, "revoke detached"])
    }

    func testDiscardWaitsForThePolicyAndRemovesTheObserver() {
        let analytics = hub()
        let probe = Probe(analytics: analytics, scope: scope(analytics))
        let finished = DispatchSemaphore(value: 0)
        analytics.policy.sync {
            DispatchQueue.global().async {
                probe.endObservation()
                finished.signal()
            }
            XCTAssertEqual(finished.wait(timeout: .now() + 0.2), .timedOut)
            XCTAssertEqual(probe.log, [])
        }
        XCTAssertEqual(finished.wait(timeout: .now() + 5), .success)
        analytics.isEnabled = false
        XCTAssertEqual(probe.log, ["revoke attached"])
        XCTAssertTrue(sent.isEmpty)
    }

    func testShareJourneysRetryBucketsExcludedSourceAndReentrantQueryRevocation() {
        let analytics = hub()
        for (retries, bucket) in [(1, "1"), (2, "2_3"), (3, "2_3"), (4, "4_plus"), (5, "4_plus")] {
            let share = AnalyticsShareJourney(context: ordinary(analytics), entry: .messageAction)
            share.pickerOpened()
            for _ in 0 ..< retries {
                share.blocked(.slowModeWait)
                share.retryIfBlocked()
            }
            share.submitted()
            share.complete(.accepted)
            assertPayload(["flow": .string("chat.share"), "retry_count": .string(bucket), "outcome": .string("success")])
            XCTAssertEqual(share.retainedStateCount, 0)
        }

        let excluded = AnalyticsShareJourney(context: ordinary(analytics), entry: .messageAction, source: .createSecretChat)
        excluded.pickerOpened(); excluded.submitted(); excluded.complete(.accepted)
        XCTAssertEqual(excluded.retainedStateCount, 0)
        XCTAssertEqual(sent.count, 5)

        let lookupRevoked = AnalyticsForwardPickerJourney(context: ordinary(analytics), entry: .messageSelection, sourceLookup: true)
        lookupRevoked.pickerOpened()
        XCTAssertGreaterThan(lookupRevoked.retainedStateCount, 0)
        onClock = { self.onClock = nil; self.revoke(analytics, .disable) }
        let lookupFailed = AnalyticsForwardPickerJourney(context: ordinary(analytics), entry: .messageSelection, sourceLookup: true)
        XCTAssertEqual(lookupFailed.retainedStateCount, 0)
        XCTAssertEqual(lookupRevoked.retainedStateCount, 0)

        let searchRevoked = AnalyticsForwardPickerJourney(context: ordinary(analytics), entry: .messageMenu)
        searchRevoked.pickerOpened()
        searchRevoked.searchUsed(if: { self.revoke(analytics, .disable); return true }())
        XCTAssertEqual(searchRevoked.retainedStateCount, 0)
        XCTAssertEqual(sent.count, 5)
    }
}
