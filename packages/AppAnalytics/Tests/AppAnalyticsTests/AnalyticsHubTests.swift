import XCTest
import TelegramCore
import Foundation
import LoomCore
import LoomUI
import PlatformServices; import FoundationUtils; import Colors
@testable import AppAnalytics

private final class SampleController: LoomController {}
private final class TaggedController: LoomController {}
private final class CalendarController: LoomController {}
private final class WebsiteController<Page>: LoomController {}

final class AnalyticsHubTests: AnalyticsFlowTestCase {
    private func makeHub() -> Analytics { hub(expectFlowEnd: false) }

    func testDisabledMissingSinkCommonParamsAndSessions() {
        let analytics = makeHub(); analytics.isEnabled = false
        analytics.send(AnalyticsEvents.appForeground(), scope: scope(analytics))
        let list = SampleController(); list.analyticsScreen = .chatList; analytics.screens.didAppear(list)
        XCTAssertTrue(events.isEmpty)
        analytics.isEnabled = true; analytics.setLayout(.wide)
        analytics.send(AnalyticsEvents.appForeground(), scope: scope(analytics))
        analytics.send(AnalyticsEvents.chatMessageSend(kind: .text, peerType: .user, hasReply: true), scope: scope(analytics))
        XCTAssertEqual(events.map { $0.0 }, ["app.foreground", "chat.message.send"])
        XCTAssertEqual(events[0].1["seq"], .number(0))
        assertPayload(["seq": .number(1), "layout": .string("wide"), "platform": .string("macos"), "kind": .string("text"), "has_reply": .bool(true), "scheduled": nil], at: 1)
        XCTAssertEqual(events[0].1["session_id"], events[1].1["session_id"])

        analytics.startSession(); analytics.send(AnalyticsEvents.appForeground(), scope: scope(analytics))
        XCTAssertEqual(events[2].1["seq"], .number(0)); XCTAssertNotEqual(events[0].1["session_id"], events[2].1["session_id"])

        events.removeAll()
        let sinkless = Analytics(clock: { 0 })
        sinkless.send(AnalyticsEvents.appForeground(), scope: scope(sinkless))
        sinkless.setSink({ [unowned self] type, _ in self.events.append((type, [:])) }, owner: owner)
        sinkless.isEnabled = true; sinkless.send(AnalyticsEvents.appBackground(durationMs: 10), scope: scope(sinkless))
        XCTAssertEqual(events.map { $0.0 }, ["app.background"])
    }

    func testReviewedSelectionsAcceptOnlyValidCategoriesAndDenyIneligibleOrigins() {
        let analytics = makeHub(); let grant = scope(analytics)
        let cases: [(String, [(AnalyticsEvent, [String: JSON])], [String], [[String: JSON]])] = [
            ("peer_info.recommendation.select",
             [AnalyticsEvents.PeerInfoRecommendationSelectKind.channel, .bot].flatMap { k in
                 [AnalyticsEvents.PeerInfoRecommendationSelectSelection.peer, .premium].map { s in
                     (AnalyticsEvents.peerInfoRecommendationSelect(kind: k, selection: s), ["kind": .string(k.rawValue), "selection": .string(s.rawValue)])
                 }
             },
             ["ref_channel_id", "open_channel_id", "ref_bot_id", "open_bot_id", "username", "rank"],
             [[:], ["kind": .string("channel")], ["kind": .string("group"), "selection": .string("peer")], ["kind": .string("bot"), "selection": .string("purchase")]]),
            ("chat.saved_tag.edit.select",
             [AnalyticsEvents.ChatSavedTagEditSelectEntry.reactionMenu, .searchTagMenu, .accessibility].map { e in
                 (AnalyticsEvents.chatSavedTagEditSelect(entry: e), ["entry": .string(e.rawValue)])
             },
             ["label", "title", "reaction", "custom_emoji_id", "message_id", "peer_id", "result", "success", "is_bot"],
             [[:], ["entry": .string("keyboard")], ["entry": .string("save")], ["entry": .bool(true)]]),
        ]
        for (name, valids, forbiddenKeys, invalidParams) in cases {
            events.removeAll()
            for (event, expected) in valids { XCTAssertEqual(event.params, expected); analytics.send(event, scope: grant) }
            XCTAssertEqual(events.count, valids.count); XCTAssertTrue(events.allSatisfy { $0.0 == name })
            events.removeAll(); let sample = valids[0].0
            for key in forbiddenKeys { var p = sample.params; p[key] = .string("123"); analytics.sendRaw(type: sample.name.rawValue, data: .dictionary(p), scope: grant) }
            for params in invalidParams { analytics.sendRaw(type: sample.name.rawValue, data: .dictionary(params), scope: grant) }
            XCTAssertTrue(events.isEmpty)
        }
        var constructed = 0
        let factories: [() -> AnalyticsEvent] = [
            { constructed += 1; return AnalyticsEvents.peerInfoRecommendationSelect(kind: .bot, selection: .peer) },
            { constructed += 1; return AnalyticsEvents.chatSavedTagEditSelect(entry: .accessibility) },
        ]
        for makeEvent in factories {
            analytics.send(makeEvent(), scope: nil)
            for privacy in [AnalyticsPrivacy.excluded, .unresolved] { analytics.send(makeEvent(), scope: analytics.captureContext(owner: owner, privacy: privacy).scope) }
            let stale = scope(analytics); analytics.isEnabled = false; analytics.send(makeEvent(), scope: stale)
            analytics.isEnabled = true; analytics.send(makeEvent(), scope: stale)
            let current = scope(analytics); let foreign = analytics.captureContext(owner: NSObject(), privacy: .ordinary, inherited: ordinary(analytics))
            analytics.send(makeEvent(), scope: foreign.scope); current?.exclude(); analytics.send(makeEvent(), scope: current)
            let pub = ordinary(analytics); let priv = analytics.captureContext(owner: owner, privacy: .excluded).beginPresentation()
            analytics.send(makeEvent(), scope: pub.scope); priv.end()
        }
        XCTAssertEqual(constructed, 0); XCTAssertTrue(events.isEmpty)
    }

    func testScreensClassTableBucketsFlowsRegistryAndValidation() {
        let analytics = makeHub()
        let list = SampleController(); list.analyticsScope = scope(analytics); list.analyticsScreen = .chatList
        let chat = TaggedController(); chat.analyticsScope = scope(analytics); chat.analyticsScreen = .chat; chat.analyticsPeer = .group
        analytics.screens.didAppear(list); now = 1; analytics.screens.didAppear(chat); analytics.screens.didAppear(chat)
        now = 3.5; analytics.screens.didDisappear(chat); analytics.screens.didDeinit(ObjectIdentifier(list))
        XCTAssertEqual(events.map { $0.0 }, ["screen.show", "screen.show", "screen.hide", "screen.hide"])
        assertPayload(["screen": .string("chat_list"), "source": nil], at: 0)
        assertPayload(["screen": .string("chat"), "source": .string("chat_list"), "peer_type": .string("group")], at: 1)
        assertPayload(["duration_ms": .number(2500)], at: 2); assertPayload(["screen": .string("chat_list")], at: 3)
        XCTAssertNil(analytics.screens.current)

        events.removeAll(); sent.removeAll()
        let retagged = SampleController(); retagged.analyticsScope = scope(analytics); retagged.analyticsScreen = .chat
        analytics.screens.didAppear(retagged); retagged.analyticsScreen = .chatThread
        analytics.screens.show(ObjectIdentifier(retagged), screen: .chatThread, scope: retagged.analyticsScope)
        XCTAssertEqual(events.map { $0.0 }, ["screen.show", "screen.hide", "screen.show"]); assertPayload(["screen": .string("chat.thread")], at: 2)

        events.removeAll(); analytics.screens.didAppear(SampleController()); XCTAssertTrue(events.isEmpty)

        XCTAssertFalse(AnalyticsCoverage.screenForClass.isEmpty)
        for (_, screen) in AnalyticsCoverage.screenForClass { XCTAssertNotNil(AnalyticsScreen(rawValue: screen.rawValue)) }
        let calendar = CalendarController()
        XCTAssertEqual([calendar, WebsiteController<Int>(), SampleController()].map { AnalyticsScreenTracker.screen(for: $0) }, [.appCalendar, .browserTonsite, nil])
        calendar.analyticsScreen = .chat
        XCTAssertEqual(AnalyticsScreenTracker.screen(for: calendar), .chat)
        XCTAssertEqual([1, 5, 6, 500].map { AnalyticsValues.Count(bucketing: $0) }, [._1, ._2_5, ._6_20, ._101_plus])
        XCTAssertEqual([9, 10, 60, 3600].map { AnalyticsValues.CallDuration(bucketing: $0) }, [.under10s, ._10s_1m, ._1m_5m, ._30m_plus])
        XCTAssertEqual(AnalyticsEvents.StarsPurchaseSuccessStars(bucketing: 999), ._100_999)

        let peer = SampleController(); peer.analyticsScope = scope(analytics); peer.analyticsScreen = .peerInfo; analytics.screens.didAppear(peer)
        let flow = AnalyticsFlow<AnalyticsFlows.PeerInfoVisibility>(analytics: analytics, scope: scope(analytics), source: .peerInfo)
        flow.step(.selectPublic); flow.finish(.success)
        XCTAssertEqual(events.last?.0, "flow.end"); assertPayload(["source": .string("peer_info"), "platform": .string("macos")])
        XCTAssertNotNil(events.last?.1["session_id"])

        for event in [AnalyticsEvents.menuSelect(chatMessage: .reply, screen: .chat), AnalyticsEvents.settingsChange(.notificationsGroups(.disabled)), AnalyticsEvents.callEnd(duration: .init(bucketing: 30), video: false, reason: .hangup), AnalyticsEvents.screenShow(screen: .chat, source: .chatList, peerType: .user)] {
            XCTAssertTrue(Set(event.params.keys).isSubset(of: AnalyticsValidationSpec.events[event.name].map { Set($0.keys) } ?? []), event.name.rawValue)
            XCTAssertTrue((AnalyticsEventSpec.required[event.name] ?? []).isSubset(of: Set(event.params.keys)), event.name.rawValue)
        }
        XCTAssertEqual(Analytics.validate(type: "chat.message.send", params: ["kind": .string("text")]), [])
        XCTAssertEqual(Analytics.validate(type: "chat.message.send", params: ["text": .string("hi")]), ["chat.message.send has unknown param text", "chat.message.send is missing kind"])
        XCTAssertEqual(Analytics.validate(type: "nope", params: [:]), ["unknown event nope"])
    }

    func testQuickForwardAndOwnContactShareFlows() {
        typealias Quick = AnalyticsFlows.ChatQuickForward
        typealias OwnContact = AnalyticsFlows.PeerInfoShareOwnContact
        let analytics = hub()
        for scope in [analytics.excludedContext().scope, analytics.unresolvedContext().scope] {
            let f = AnalyticsFlow<Quick>(analytics: analytics, scope: scope)
            f.set(entryPoint: .directTarget); f.step(.request); f.set(result: .accepted); f.finish(.success)
        }
        let inertContact = AnalyticsFlow<OwnContact>(analytics: analytics, scope: analytics.excludedContext().scope, source: .peerInfo)
        inertContact.step(.request); inertContact.set(result: .accepted); inertContact.finish(.success)
        XCTAssertEqual(clockReads, 0); XCTAssertTrue(sent.isEmpty)

        let revQuick = AnalyticsFlow<Quick>(analytics: analytics, scope: ordinary(analytics).scope)
        revQuick.set(entryPoint: .topicTarget); revQuick.step(.request); revoke(analytics, .disable)
        XCTAssertEqual(revQuick.storedStepCount, 0); revQuick.set(result: .draftPrepared); revQuick.finish(.success)

        let revContact = AnalyticsFlow<OwnContact>(analytics: analytics, scope: ordinary(analytics).scope, source: .peerInfo)
        revContact.step(.request); revContact.step(.openConfirmation); revoke(analytics, .privatePresentation)
        XCTAssertEqual(revContact.storedStepCount, 0); revContact.step(.confirm); revContact.set(result: .accepted); revContact.finish(.success)
        XCTAssertTrue(sent.isEmpty)

        for entry: Quick.EntryPoint in [.directTarget, .topicTarget] {
            for result: Quick.Result in [.draftPrepared, .destinationReady, .accepted] {
                now = 0; let f = AnalyticsFlow<Quick>(analytics: analytics, scope: ordinary(analytics).scope)
                f.set(entryPoint: entry); f.step(.request); now = 2.79; f.set(result: result)
                f.step(result == .accepted ? .accepted : result == .destinationReady ? .destinationReady : .draftPrepared); f.finish(.success)
                assertPayload(["flow": .string("chat.quick_forward"), "entry_point": .string(entry.rawValue), "result": .string(result.rawValue), "duration_ms": .number(2000)], absent: ["peer_id", "message_id", "thread_id", "title", "source", "error"])
            }
        }
        let failures: [Quick.Result] = [.partiallyAccepted, .rejected, .acceptanceUnknown, .sourceUnavailable, .targetUnavailable, .restricted, .completionUnknown, .operationFailed]
        for result in failures {
            let f = AnalyticsFlow<Quick>(analytics: analytics, scope: ordinary(analytics).scope)
            f.set(entryPoint: .directTarget); f.step(.request); f.set(result: result); f.finish(.fail)
            assertPayload(["result": .string(result.rawValue), "outcome": .string("fail")])
        }
        for (result, outcome): (OwnContact.Result, AnalyticsFlowOutcome) in [(.accepted, .success), (.rejected, .fail), (.acceptanceUnknown, .fail), (.targetUnavailable, .fail), (.sourceUnavailable, .fail)] {
            now = 0; let f = AnalyticsFlow<OwnContact>(analytics: analytics, scope: ordinary(analytics).scope, source: .peerInfo)
            f.step(.request); f.set(result: result); now = 2.79; f.finish(outcome)
            assertPayload(["flow": .string("peer_info.share_own_contact"), "result": .string(result.rawValue), "source": .string("peer_info"), "duration_ms": .number(2000)], absent: ["phone", "first_name", "last_name", "contact", "peer_id", "target", "entry_point"])
        }
        let grant = ordinary(analytics).scope
        let cancelled = AnalyticsFlow<OwnContact>(analytics: analytics, scope: grant, source: .peerInfo)
        cancelled.step(.request); cancelled.step(.targetReady); cancelled.step(.openConfirmation); cancelled.step(.cancel); cancelled.finish(.cancelled)
        assertPayload(["outcome": .string("cancelled")], absent: ["result"])
        let discarded = AnalyticsFlow<OwnContact>(analytics: analytics, scope: grant, source: .peerInfo)
        discarded.step(.request); discarded.step(.openConfirmation); discarded.discard(); discarded.finish(.cancelled)
        XCTAssertEqual(sent.count, 6 + failures.count + 6)
    }
}
