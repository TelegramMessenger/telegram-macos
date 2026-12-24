import AppKit
import LoomCore
import Postbox
import TelegramCallsCore
import TelegramCore
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import CallsUI

final class CallsCompactBehaviorTests: XCTestCase {
    private func makeUser(id: Int64 = 10, firstName: String? = "Alex", lastName: String? = "Rivera", flags: UserInfoFlags = [], emojiStatus: PeerEmojiStatus? = nil, verificationIconFileId: Int64? = nil) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: firstName, lastName: lastName, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: flags, emojiStatus: emojiStatus, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: verificationIconFileId)
    }

    private func makeChannel(id: Int64 = 20, title: String = "News", isGroup: Bool = false, flags: TelegramChannelFlags = []) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)), accessHash: nil, title: title, username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: isGroup ? .group(.init(flags: [])) : .broadcast(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func makeMessage(id: Int32, peerId: PeerId, timestamp: Int32 = 1_700_000_000, incoming: Bool = false, action: TelegramMediaActionType) -> Message {
        Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [TelegramMediaAction(action: action)], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testCallErrorFactsAndPasscodeLock() {
        XCTAssertEqual(analyticsCallEndReason(.terminated(id: nil, reason: .ended(.hungUp), options: .init())), .hangup)
        XCTAssertEqual(analyticsCallEndReason(.terminated(id: nil, reason: .ended(.busy), options: .init())), .busy)
        XCTAssertEqual(analyticsCallEndReason(.terminated(id: nil, reason: .ended(.missed), options: .init())), .missed)
        XCTAssertNil(analyticsCallEndReason(.terminated(id: nil, reason: .ended(.switchedToConference(slug: "abc")), options: .init())))
        XCTAssertEqual(analyticsCallEndReason(.terminated(id: nil, reason: .error(.disconnected), options: .init())), .disconnected)
        XCTAssertEqual(analyticsCallEndReason(.terminated(id: nil, reason: .error(.generic), options: .init())), .failed)
        XCTAssertNil(analyticsCallEndReason(.ringing))

        XCTAssertEqual(callErrorFacts(.privacyRestricted).kind, "privacyRestricted")
        XCTAssertEqual(callErrorFacts(.notSupportedByPeer(isVideo: false)).kind, "notSupportedByPeer")
        XCTAssertEqual(callErrorFacts(.serverProvided(text: "Custom error")).message, "Custom error")
        XCTAssertEqual(callErrorFacts(.generic).kind, "generic")
        XCTAssertEqual(callErrorFacts(.disconnected).kind, "disconnected")

        PhoneCallUIHooks.install(PhoneCallUIHooks(getCrossAccountCallSession: { _ in nil }, getCrossAccountGroupCall: { _ in nil }, groupCallMinFullScreenSize: { .zero }, applyGroupCallResult: { _, _ in }, isPasscodeLocked: { false }))
        XCTAssertFalse(callActionBlockedByPasscodeLock(nil))
        PhoneCallUIHooks.install(PhoneCallUIHooks(getCrossAccountCallSession: { _ in nil }, getCrossAccountGroupCall: { _ in nil }, groupCallMinFullScreenSize: { .zero }, applyGroupCallResult: { _, _ in }, isPasscodeLocked: { true }))
        XCTAssertTrue(callActionBlockedByPasscodeLock(nil))
        PhoneCallUIHooks.install(.placeholder)
    }

    func testTheCallBarGetsTheRawPhaseReasonAndNames() {
        func facts(_ state: CallState.State, peer: Peer? = nil, account: Peer? = nil) -> LoomRecord {
            callBarFacts(CallState(state: state, videoState: .notAvailable, remoteVideoState: .inactive, isMuted: true, isOutgoingVideoPaused: false, remoteAspectRatio: 1, remoteAudioState: .active, remoteBatteryLevel: .normal, isScreenCapture: false, participants: [], conferenceReference: nil, supportsConferenceCalls: false), title: peer?.displayTitle, accountName: account?.compactDisplayTitle, accountUsername: account?.addressName, accountCount: 2)
        }
        let phases: [(CallState.State, Value)] = [
            (.waiting, "waiting"), (.ringing, "ringing"), (.requesting(true), "requesting"), (.connecting(nil), "connecting"),
            (.reconnecting(1, 2, Data()), "reconnecting"), (.terminating(.ended(.busy)), "terminating"), (.terminated(nil, nil, false), "terminated"),
        ]
        for (state, phase) in phases { XCTAssertEqual(facts(state)["phase"], phase) }
        XCTAssertEqual(facts(.requesting(true))["reached"], .bool(true))
        XCTAssertEqual(facts(.active(5, 4, Data()))["start"], .double(5 + kCFAbsoluteTimeIntervalSince1970))
        XCTAssertEqual(facts(.terminated(nil, .ended(.busy), false))["reason"], "busy")
        XCTAssertEqual(facts(.terminated(nil, .ended(.busy), false))["canRecall"], .bool(true))
        XCTAssertEqual(facts(.terminated(nil, .error(.generic), false))["reason"], "error")
        XCTAssertNil(facts(.terminated(nil, .ended(.hungUp), false))["reason"])
        let named = facts(.ringing, peer: makeUser(), account: makeUser(id: 11, firstName: "Mia", lastName: nil))
        XCTAssertEqual(named["accountName"], "Mia")
        XCTAssertEqual(named["accountUsername"], .null)
        XCTAssertEqual(named["accountCount"], .int(2))
        XCTAssertEqual(named["muted"], .bool(true))
        XCTAssertEqual(facts(.ringing)["chatTitle"], .null)
    }

    func testDisplayAsAndRecentCallsRecords() {
        let verified = makeUser(id: 1, firstName: "Ada", lastName: "L", flags: [.isVerified], emojiStatus: PeerEmojiStatus(content: .emoji(fileId: 7), expirationDate: nil), verificationIconFileId: 55)
        let userRecord = recordFields(GroupCallIdentity.peerRecord(verified, subscribers: nil))
        XCTAssertEqual(userRecord["id"], .string(String(verified.id.toInt64())))
        XCTAssertEqual(userRecord["isVerified"], .bool(true))
        XCTAssertEqual(userRecord["verificationIcon"], .int(55))

        let channel = makeChannel(id: 2, title: "Broadcast", isGroup: false, flags: [.isScam])
        let chanRecord = recordFields(GroupCallIdentity.peerRecord(channel, subscribers: 120))
        XCTAssertEqual(chanRecord["title"], .string("Broadcast"))
        XCTAssertEqual(chanRecord["isChannel"], .bool(true))
        XCTAssertEqual(chanRecord["isScam"], .bool(true))
        XCTAssertEqual(chanRecord["subscribers"], .int(120))

        let m1 = makeMessage(id: 10, peerId: verified.id, timestamp: 1_700_000_100, incoming: false, action: .phoneCall(callId: 1, discardReason: nil, duration: 95, isVideo: false))
        let m2 = makeMessage(id: 11, peerId: verified.id, timestamp: 1_700_000_200, incoming: true, action: .phoneCall(callId: 2, discardReason: .missed, duration: nil, isVideo: false))
        let single = recordFields(CallHistory.entry(m1, messages: [m1], peer: verified, id: "a", messageIds: ["a"]))
        XCTAssertEqual(single["peerId"], .string(String(verified.id.toInt64())))
        XCTAssertEqual(single["incoming"], .bool(false))
        XCTAssertEqual(single["action"], .record(["kind": .string("phone"), "discardReason": .null]))
        XCTAssertEqual(single["firstIncoming"], .bool(false))
        XCTAssertEqual(single["firstPhoneDuration"], .int(95))
        XCTAssertEqual(single["isVerified"], .bool(true))
        XCTAssertEqual(single["hasEmojiStatus"], .bool(true))
        XCTAssertEqual(single["hasVerificationIcon"], .bool(true))

        let grouped = recordFields(CallHistory.entry(m2, messages: [m1, m2], peer: channel, id: "g", messageIds: ["a", "b"]))
        XCTAssertEqual(grouped["title"], .string("Broadcast"))
        XCTAssertEqual(grouped["messageIds"], .list([.string("a"), .string("b")]))
        XCTAssertEqual(grouped["incoming"], .bool(true))
        XCTAssertEqual(grouped["action"], .record(["kind": .string("phone"), "discardReason": .int(Int(PhoneCallDiscardReason.missed.rawValue))]))
        XCTAssertEqual(grouped["isScam"], .bool(true))
    }

    private func recordFields(_ value: Value) -> LoomRecord {
        if case let .record(fields) = value { return fields }
        XCTFail("Expected record")
        return [:]
    }
}
