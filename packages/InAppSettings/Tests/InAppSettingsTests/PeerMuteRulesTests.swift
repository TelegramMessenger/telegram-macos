import InAppSettings
import TelegramCore
import XCTest

final class PeerMuteRulesTests: XCTestCase {
    private let now: Int32 = 1_800_000_000
    private let user = TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)), accessHash: nil, firstName: "A", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)

    private func channel(broadcast: Bool) -> TelegramChannel {
        TelegramChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2)), accessHash: nil, title: "C", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func settings(_ state: PeerMuteState) -> TelegramPeerNotificationSettings {
        TelegramPeerNotificationSettings(muteState: state, messageSound: .default, displayPreviews: .default, storySettings: .default)
    }

    func testAMuteThatRanOutIsNotMutedEvenWhereTheAccountMutesTheKind() {
        for byDefault in [false, true] {
            XCTAssertFalse(PeerMuteRules.isMuted(PeerMuteState.muted(until: now - 1), byDefault: byDefault, serverNow: now))
            XCTAssertFalse(PeerMuteRules.isMuted(PeerMuteState.muted(until: now), byDefault: byDefault, serverNow: now))
            XCTAssertTrue(PeerMuteRules.isMuted(PeerMuteState.muted(until: now + 1), byDefault: byDefault, serverNow: now))
            XCTAssertTrue(PeerMuteRules.isMuted(PeerMuteState.muted(until: .max), byDefault: byDefault, serverNow: now))
        }
    }

    func testDefaultFollowsTheAccountSettingsAndUnmutedBeatsThem() {
        XCTAssertFalse(PeerMuteRules.isMuted(PeerMuteState.default, byDefault: false, serverNow: now))
        XCTAssertTrue(PeerMuteRules.isMuted(PeerMuteState.default, byDefault: true, serverNow: now))
        XCTAssertFalse(PeerMuteRules.isMuted(PeerMuteState.unmuted, byDefault: true, serverNow: now))
        XCTAssertTrue(PeerMuteRules.isMuted(nil as TelegramPeerNotificationSettings?, byDefault: true, serverNow: now))
        XCTAssertFalse(PeerMuteRules.isMuted(nil as TelegramPeerNotificationSettings?, byDefault: false, serverNow: now))
        XCTAssertTrue(PeerMuteRules.isMuted(settings(.default), byDefault: true, serverNow: now))
    }

    func testTheDefaultOfAKindComesFromTheAccountSettings() {
        var global = GlobalNotificationSettingsSet.defaultSettings
        global.channels.enabled = false
        let defaults = PeerMuteRules.Defaults(global)
        XCTAssertTrue(PeerMuteRules.isMuted(settings(.default), peer: channel(broadcast: true), defaults: defaults, serverNow: now))
        XCTAssertFalse(PeerMuteRules.isMuted(settings(.default), peer: channel(broadcast: false), defaults: defaults, serverNow: now))
        XCTAssertFalse(PeerMuteRules.isMuted(settings(.default), peer: user, defaults: defaults, serverNow: now))
        XCTAssertFalse(PeerMuteRules.isMuted(settings(.unmuted), peer: channel(broadcast: true), defaults: defaults, serverNow: now))
        XCTAssertFalse(PeerMuteRules.isMuted(settings(.muted(until: now - 5)), peer: channel(broadcast: true), defaults: defaults, serverNow: now))
        global.groupChats.enabled = false
        let groups = PeerMuteRules.Defaults(global)
        XCTAssertTrue(PeerMuteRules.isMuted(nil, peer: nil, defaults: groups, serverNow: now), "a peer that is not known follows the group setting")
        XCTAssertTrue(PeerMuteRules.isMuted(nil, peer: channel(broadcast: false), defaults: groups, serverNow: now))
    }

    func testTheClockDifferenceMovesTheEndOfAMute() {
        let until = now + 60
        XCTAssertTrue(PeerMuteRules.isMuted(PeerMuteState.muted(until: until), byDefault: false, serverNow: PeerMuteRules.serverNow(timeDifference: 0, localNow: Date(timeIntervalSince1970: TimeInterval(now)))))
        XCTAssertFalse(PeerMuteRules.isMuted(PeerMuteState.muted(until: until), byDefault: false, serverNow: PeerMuteRules.serverNow(timeDifference: 60, localNow: Date(timeIntervalSince1970: TimeInterval(now)))))
        XCTAssertTrue(PeerMuteRules.isMuted(PeerMuteState.muted(until: until), byDefault: false, serverNow: PeerMuteRules.serverNow(timeDifference: -60, localNow: Date(timeIntervalSince1970: TimeInterval(now)))))
        XCTAssertEqual(PeerMuteRules.serverNow(timeDifference: 60.9, localNow: Date(timeIntervalSince1970: 100.5)), 161)
        XCTAssertEqual(PeerMuteRules.serverNow(timeDifference: .nan), 0)
    }

    func testATopicOverridesItsChatAndAnUntouchedTopicFollowsIt() {
        let ended = PeerMuteState.muted(until: now - 1), running = PeerMuteState.muted(until: now + 100)
        let rows: [(PeerMuteState?, PeerMuteState?, Bool, Bool)] = [
            (.default, running, false, true), (nil, running, false, true), (.default, .default, true, true), (.default, .default, false, false),
            (.unmuted, running, false, false), (.unmuted, .default, true, false), (running, .unmuted, false, true), (running, nil, false, true),
            (ended, running, false, false), (ended, .default, true, false), (.default, ended, true, false), (nil, nil, true, true),
        ]
        for (topic, chat, byDefault, expected) in rows {
            XCTAssertEqual(PeerMuteRules.isMuted(topic: topic, chat: chat, byDefault: byDefault, serverNow: now), expected, "\(String(describing: topic)) in \(String(describing: chat)) default \(byDefault)")
        }
    }

    func testTheToggleWritesItselfWhereTheEnginesToggleWouldDoTheWrongThing() {
        let running = PeerMuteState.muted(until: now + 100), ended = PeerMuteState.muted(until: now - 100)
        let topics: [(PeerMuteState?, PeerMuteState?, Bool, PeerMuteRules.Change?)] = [
            (.default, running, false, .unmute), (nil, running, false, .unmute), (.default, .default, true, .unmute), (.default, ended, true, nil),
            (.default, .default, false, nil), (running, .default, false, nil), (.unmuted, running, false, nil), (ended, running, false, .forever), (ended, nil, true, .forever),
        ]
        for (topic, chat, byDefault, expected) in topics {
            XCTAssertEqual(PeerMuteRules.toggleChange(topic: topic, chat: chat, isTopic: true, byDefault: byDefault, serverNow: now), expected, "topic \(String(describing: topic)) in \(String(describing: chat)) \(byDefault)")
        }
        let chats: [(PeerMuteState?, Bool, PeerMuteRules.Change?)] = [(ended, false, .forever), (ended, true, .forever), (.default, true, nil), (.default, false, nil), (.unmuted, true, nil), (running, false, nil), (nil, true, nil)]
        for (chat, byDefault, expected) in chats {
            XCTAssertEqual(PeerMuteRules.toggleChange(topic: .unmuted, chat: chat, isTopic: false, byDefault: byDefault, serverNow: now), expected, "chat \(String(describing: chat)) \(byDefault)")
        }
    }

    func testAMuteUntilADateIsAnIntervalFromNowAndAPastDateIsAnUnmute() {
        let from = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(PeerMuteRules.Change.until(Date(timeIntervalSince1970: 4_600), now: from), .seconds(3_600))
        XCTAssertEqual(PeerMuteRules.Change.until(from, now: from), .unmute)
        XCTAssertEqual(PeerMuteRules.Change.until(Date(timeIntervalSince1970: 10), now: from), .unmute)
        XCTAssertEqual(PeerMuteRules.Change.until(Date(timeIntervalSince1970: 1e15), now: from), .seconds(.max))
        XCTAssertEqual(PeerMuteRules.Change.until(.distantFuture, now: from).muteInterval, Int32.max)
    }

    func testTheEngineTypeAnswersLikeTheCoreType() {
        let pairs: [(PeerMuteState, EnginePeer.NotificationSettings.MuteState)] = [(.default, .default), (.unmuted, .unmuted), (.muted(until: 5), .muted(until: 5))]
        for (core, engine) in pairs { XCTAssertEqual(PeerMuteRules.state(core), PeerMuteRules.state(engine)) }
        XCTAssertEqual(PeerMuteRules.state(nil as PeerMuteState?), .followDefault)
    }

    func testAFolderIsMutedWhenEveryChatInItIs() {
        XCTAssertTrue(PeerMuteRules.allMuted([true, true]))
        XCTAssertFalse(PeerMuteRules.allMuted([true, false]))
        XCTAssertTrue(PeerMuteRules.allMuted([]))
    }

    func testMutedUntilOfARecordIsZeroUnlessItIsReallyMuted() {
        XCTAssertEqual(PeerMuteRules.mutedUntil(PeerMuteState.muted(until: now + 5), byDefault: false, serverNow: now), Int(now) + 5)
        XCTAssertEqual(PeerMuteRules.mutedUntil(PeerMuteState.muted(until: now - 5), byDefault: false, serverNow: now), 0)
        XCTAssertEqual(PeerMuteRules.mutedUntil(PeerMuteState.muted(until: now - 5), byDefault: true, serverNow: now), 0)
        XCTAssertEqual(PeerMuteRules.mutedUntil(PeerMuteState.muted(until: .max), byDefault: false, serverNow: now), Int(Int32.max))
        XCTAssertEqual(PeerMuteRules.mutedUntil(PeerMuteState.default, byDefault: true, serverNow: now), Int(Int32.max))
        XCTAssertEqual(PeerMuteRules.mutedUntil(PeerMuteState.default, byDefault: false, serverNow: now), 0)
        XCTAssertEqual(PeerMuteRules.mutedUntil(PeerMuteState.unmuted, byDefault: true, serverNow: now), 0)
    }

    func testEveryWriteOfAMuteComesFromOneList() {
        XCTAssertEqual(PeerMuteRules.Change.unmute.muteInterval, 0)
        XCTAssertEqual(PeerMuteRules.Change.forever.muteInterval, Int32.max)
        XCTAssertEqual(PeerMuteRules.Change.seconds(3600).muteInterval, 3600)
        XCTAssertEqual(PeerMuteRules.Change.seconds(-4).muteInterval, 0)
        XCTAssertNil(PeerMuteRules.Change.followDefault.muteInterval)
        XCTAssertEqual(PeerMuteRules.Change(seconds: -1), .forever)
        XCTAssertEqual(PeerMuteRules.Change(seconds: 0), .unmute)
        XCTAssertEqual(PeerMuteRules.Change(seconds: 60), .seconds(60))
        XCTAssertEqual(PeerMuteRules.Change(seconds: Int.max), .seconds(.max))
        XCTAssertEqual(PeerMuteRules.Change.toggle(isMuted: true), .unmute)
        XCTAssertEqual(PeerMuteRules.Change.toggle(isMuted: false), .forever)
    }
}
