#if canImport(AppKit)
import AppKit
import LoomAppKit
#endif
import OnDeviceSpeech
import ColorPalette
import InAppSettings
import InputDataUI
import Colors
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import FoundationUtils
@testable import TelegramCallsCore
import TelegramCore
import TelegramTheme
import ThemeSettings
import XCTest
@testable import GroupCallScreenUI

final class GroupCallCompactionTests: XCTestCase {
    private static let setupOnce: Void = {
#if canImport(AppKit)
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        System.updateScaleFactor(2)
        let pixel = LoomRaster.image(in: NSSize(width: 4, height: 4).bounds, scale: System.backingScale, flipped: true, space: deviceColorSpace, draw: { _ in })!
        let img = LoomImage(NSImage(cgImage: pixel, size: NSSize(width: 4, height: 4)))
        for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand"] where NSImage(named: name) == nil {
            let named = NSImage(cgImage: pixel, size: NSSize(width: 4, height: 4))
            named.setName(name)
        }
#else
        let img = LoomImage(size: CGSize(width: 4, height: 4))
#endif
        TelegramThemeHooks.install(TelegramThemeHooks(
            image: { _ in img },
            icons: { generateIcons(from: $0, bubbled: $1) },
            setDefaultTheme: { _ in },
            liteMode: { .standart },
            darkAppearance: { theme }
        ))
        let appTheme = generateTheme(palette: darkPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        telegramUpdateTheme(appTheme, window: nil, animated: false)
        GroupCallScreenUIHooks.install(GroupCallScreenUIHooks(
            forceUpdateStatusBarIconByDockTile: { _ in },
            getCrossAccountGroupCall: { _ in nil },
            updateCurrentGroupCallValue: { _, _ in },
            showGroupCall: { _, _ in },
            groupCallContext: { _ in .single(nil) }
        ))
    }()

    override func setUp() {
        super.setUp()
        _ = Self.setupOnce
    }

    private func makeUser(_ id: Int64, _ first: String) -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: first, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func makeParticipant(_ peer: Peer, muteState: GroupCallParticipantsContext.Participant.MuteState? = nil, volume: Int32? = nil, raiseHand: Bool = false, video: GroupCallParticipantsContext.Participant.VideoDescription? = nil, presentation: GroupCallParticipantsContext.Participant.VideoDescription? = nil, about: String? = nil, joinTimestamp: Int32 = 10) -> GroupCallParticipantsContext.Participant {
        GroupCallParticipantsContext.Participant(id: .peer(peer.id), peer: EnginePeer(peer), ssrc: 1, videoDescription: video, presentationDescription: presentation, joinTimestamp: joinTimestamp, raiseHandRating: raiseHand ? 1 : nil, hasRaiseHand: raiseHand, activityTimestamp: nil, activityRank: nil, muteState: muteState, volume: volume, about: about, joinedVideo: true, paidStarsTotal: nil)
    }

    private func makeCallState(myPeerId: PeerId, networkState: PresentationGroupCallState.NetworkState = .connected, canManageCall: Bool = false, muteState: GroupCallParticipantsContext.Participant.MuteState? = nil, defaultMute: PresentationGroupCallState.DefaultParticipantMuteState? = nil, scheduleTimestamp: Int32? = nil, subscribed: Bool = false, isStream: Bool = false, isConference: Bool = false, title: String? = "Sync") -> PresentationGroupCallState {
        PresentationGroupCallState(myPeerId: myPeerId, networkState: networkState, canManageCall: canManageCall, adminIds: [], muteState: muteState, defaultParticipantMuteState: defaultMute, messagesEnabled: nil, recordingStartTimestamp: nil, title: title, raisedHand: false, scheduleTimestamp: scheduleTimestamp, subscribedToScheduled: subscribed, isVideoEnabled: true, isStream: isStream, isChannel: false, isConference: isConference, defaultSendAs: nil, sendPaidMessageStars: nil, sendAs: [])
    }

    private func makeFacts(state: PresentationGroupCallState, participants: [GroupCallParticipantsContext.Participant] = [], speaking: Set<PeerId> = [], invited: [(Peer, PresentationGroupCallInvitedPeer.State?)] = [], chatPeer: Peer? = nil, account: Peer, activeVideos: [GroupCallActiveVideo] = []) -> GroupCallFacts {
        GroupCallFacts(state: state, isMuted: true, members: .init(participants: participants, speakingParticipants: speaking, totalCount: participants.count, loadMoreToken: nil), invited: invited.map { (peer: $0.0, state: $0.1) }, summary: nil, chatPeer: chatPeer, account: (account, "Own bio"), activeVideos: activeVideos, encryptionKeyEmoji: ["a", "b", "c", "d"], messages: [], windowIsFullscreen: false)
    }

    private func record(_ value: Value) -> [String: Value] {
        guard case let .record(r) = value else { XCTFail("Expected record"); return [:] }
        var out: [String: Value] = [:]
        for (k, v) in r { out[k] = v }
        return out
    }

    func testFactsDescribeTheCallWithoutArrangingIt() throws {
        let me = makeUser(1, "Me"), ada = makeUser(2, "Ada"), ben = makeUser(3, "Ben"), carl = makeUser(4, "Carl")
        let camera = GroupCallParticipantsContext.Participant.VideoDescription(endpointId: "v1", ssrcGroups: [], audioSsrc: nil, isPaused: true)
        let screen = GroupCallParticipantsContext.Participant.VideoDescription(endpointId: "s1", ssrcGroups: [], audioSsrc: 7, isPaused: false)
        let facts = makeFacts(
            state: makeCallState(myPeerId: me.id, muteState: .init(canUnmute: false, mutedByYou: false), scheduleTimestamp: 2000),
            participants: [makeParticipant(ben, muteState: .init(canUnmute: false, mutedByYou: true), raiseHand: true), makeParticipant(ada, volume: 15000, video: camera, presentation: screen)],
            speaking: [ada.id], invited: [(carl, .ringing)], chatPeer: me, account: me,
            activeVideos: [.init(endpointId: "v1", mode: .list, order: 0), .init(endpointId: "v1", mode: .main, order: 1)]
        )
        let call = record(.record(facts.record))
        XCTAssertEqual(call["scheduleTimestamp"], .int(2000))
        XCTAssertEqual(call["mutePermission"], .bool(false))
        XCTAssertEqual(call["networkState"], .string("connected"))
        XCTAssertEqual(record(try XCTUnwrap(call["account"]))["about"], .string("Own bio"))
        let participants = (call["participants"]?.asList ?? []).map(record)
        XCTAssertEqual(participants.map { $0["peerId"] }, [.string("3"), .string("2")])
        XCTAssertEqual(participants[0]["muted"], .bool(true))
        XCTAssertEqual(participants[0]["canUnmute"], .bool(false))
        XCTAssertEqual(participants[0]["mutedByYou"], .bool(true))
        XCTAssertEqual(participants[0]["raisedHand"], .bool(true))
        XCTAssertEqual(participants[0]["camera"], .null)
        XCTAssertEqual(participants[1]["volume"], .int(15000))
        XCTAssertEqual(participants[1]["speaking"], .bool(true))
        XCTAssertEqual(participants[1]["camera"], .string("v1"))
        XCTAssertEqual(participants[1]["cameraPaused"], .bool(true))
        XCTAssertEqual(participants[1]["screen"], .string("s1"))
        XCTAssertEqual(participants[1]["screenPaused"], .bool(false))
        XCTAssertEqual(participants[1]["presentationAudioSource"], .int(7))
        XCTAssertEqual((call["invited"]?.asList ?? []).map { record($0)["invite"] }, [.string("ringing")])
        XCTAssertEqual((call["activeVideos"]?.asList ?? []).map { record($0)["mode"] }, [.string("list"), .string("main")])
        XCTAssertNotNil(facts.peer(carl.id))
    }

    func testVideoRequestsAskOnlyForAnEndpointItsRemoteSenderStillHas() {
        let fields: LoomRecord = ["peerId": "2", "endpoint": "s1", "screencast": true, "local": false, "minimum": "thumbnail", "maximum": "full", "modes": ["main"]]
        let sender = makeParticipant(makeUser(2, "Ada"), presentation: .init(endpointId: "s1", ssrcGroups: [], audioSsrc: nil, isPaused: false))
        let changes: [[String: Value]] = [[:], ["endpoint": "s2"], ["local": true], ["screencast": false], ["minimum": "huge"]]
        let requests = changes.map { GroupCallVideoRequest(.record(fields.merging($0))) }
        XCTAssertEqual(requests.map { $0?.channel(in: [sender])?.maxQuality }, [.full, nil, nil, nil, nil])
        XCTAssertEqual(requests.map { $0?.modes }, [[.main], [.main], [.main], [.main], nil])
    }

    private func people(_ call: [String: Value], _ list: String, _ field: String) -> [Value?] {
        (call[list]?.asList ?? []).map { record($0)[field] }
    }

    func testOnlyTheListedAdminsAreMarked() {
        let me = makeUser(1, "Me"), ada = makeUser(2, "Ada"), ben = makeUser(3, "Ben")
        var state = makeCallState(myPeerId: me.id)
        state.adminIds = [ada.id]
        let call = record(.record(makeFacts(state: state, participants: [makeParticipant(ada), makeParticipant(ben)], account: me).record))
        XCTAssertEqual(people(call, "participants", "isAdmin"), [.bool(true), .bool(false)])
    }

    func testOnlyAnAdminsMuteTakesTheRightToSpeak() {
        let me = makeUser(1, "Me"), ada = makeUser(2, "Ada")
        let mutes: [GroupCallParticipantsContext.Participant.MuteState?] = [nil, .init(canUnmute: true, mutedByYou: false), .init(canUnmute: false, mutedByYou: false)]
        let calls = mutes.map { record(.record(makeFacts(state: makeCallState(myPeerId: me.id, muteState: $0), participants: [makeParticipant(ada, muteState: $0)], account: me).record)) }
        XCTAssertEqual(calls.map { $0["mutePermission"] }, [.null, .bool(true), .bool(false)])
        XCTAssertEqual(calls.flatMap { people($0, "participants", "muted") }, [.bool(false), .bool(true), .bool(true)])
        XCTAssertEqual(calls.flatMap { people($0, "participants", "canUnmute") }, [.bool(true), .bool(true), .bool(false)])
    }

    func testSharingStartsAndStopsWithTheSourcesOfTheCall() {
        let me = makeUser(1, "Me")
        var state = makeCallState(myPeerId: me.id)
        func shared() -> [Value?] {
            let call = record(.record(makeFacts(state: state, account: me).record))
            return ["hasVideo", "hasScreencast", "screencastDevice", "sharingFailed"].map { call[$0] }
        }
        XCTAssertEqual(shared(), [.bool(false), .bool(false), .null, .bool(false)])
        state.sources.video = "camera"
        XCTAssertEqual(shared(), [.bool(true), .bool(false), .null, .bool(false)])
        state.sources.video = nil
        state.sources.screencast = "desktop:1"
        XCTAssertEqual(shared(), [.bool(false), .bool(true), .string("desktop:1"), .bool(false)])
        state.sources.screencast = nil
        state.sources.failed = true
        XCTAssertEqual(shared(), [.bool(false), .bool(false), .null, .bool(true)])
    }

    func testInvitedPeopleCarryTheStateOfTheirInvitation() {
        let me = makeUser(1, "Me")
        let states: [PresentationGroupCallInvitedPeer.State?] = [.requesting, .ringing, .connecting, nil]
        let invited = states.enumerated().map { (makeUser(Int64($0.offset + 2), "Guest") as Peer, $0.element) }
        let call = record(.record(makeFacts(state: makeCallState(myPeerId: me.id), invited: invited, account: me).record))
        XCTAssertEqual(people(call, "invited", "invite"), [.string("requesting"), .string("ringing"), .string("connecting"), .string("none")])
    }

    func testTheChatSaysWhoOwnsTheCallAndWhetherItIsAChannel() {
        let me = makeUser(1, "Me")
        func group(_ role: TelegramGroupRole) -> Peer {
            TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(50)), title: "Group", photo: [], participantCount: 3, role: role, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
        }
        func channel(_ info: TelegramChannelInfo, _ flags: TelegramChannelFlags) -> Peer {
            TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(60)), accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: info, flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        }
        let chats = [group(.creator(rank: nil)), group(.member), channel(.broadcast(.init(flags: [])), [.isCreator]), channel(.group(.init(flags: [])), [])]
        let records = chats.map { record(record(.record(makeFacts(state: makeCallState(myPeerId: me.id), chatPeer: $0, account: me).record))["peer"] ?? .null) }
        XCTAssertEqual(records.map { $0["isCreator"] }, [.bool(true), .bool(false), .bool(true), .bool(false)])
        XCTAssertEqual(records.map { $0["isChannel"] }, [.bool(false), .bool(false), .bool(true), .bool(false)])
    }

    func testARequestForACameraDoesNotTakeTheScreenOfTheSameSender() {
        let sender = makeParticipant(makeUser(2, "Ada"), video: .init(endpointId: "v1", ssrcGroups: [], audioSsrc: nil, isPaused: false), presentation: .init(endpointId: "s1", ssrcGroups: [], audioSsrc: nil, isPaused: false))
        let fields: LoomRecord = ["peerId": "2", "local": false, "minimum": "thumbnail", "maximum": "full", "modes": ["main"]]
        let asked = [("v1", false), ("s1", true), ("s1", false), ("v1", true)].map { endpoint, screencast in
            GroupCallVideoRequest(.record(fields.merging(["endpoint": .string(endpoint), "screencast": .bool(screencast)])))?.channel(in: [sender])?.endpointId
        }
        XCTAssertEqual(asked, ["v1", "s1", nil, nil])
    }

    func testSettingsRecordAndModes() {
        XCTAssertEqual(GroupCallSettingsInput.mode(.none), "none")
        XCTAssertEqual(GroupCallSettingsInput.mode(.always), "always")
        XCTAssertEqual(GroupCallSettingsInput.mode(.pushToTalk), "pushToTalk")

        let me = makeUser(1, "Me")
        let facts = makeFacts(state: makeCallState(myPeerId: me.id, canManageCall: true, defaultMute: .muted, title: "Room"), chatPeer: me, account: me)
        let rec = record(GroupCallSettingsInput.record(facts: facts, settings: .defaultSettings, shortcut: .null, peer: me, accountPeer: me, joinAs: me.id, list: [], permission: true, timeOffset: 5))
        XCTAssertEqual(rec["ready"], .bool(true))
        XCTAssertEqual(rec["title"], .string("Room"))
        XCTAssertEqual(rec["mutedByDefault"], .bool(true))
        XCTAssertEqual(rec["mode"], .string("none"))
        XCTAssertEqual(rec["permission"], .bool(true))
    }

    func testShortcutIsNamedOnTheMainThread() {
        let shortcut = PushToTalkValue(keyCodes: [0], otherMouse: [], modifierFlags: [], string: "")
        let settings = VoiceCallSettings.defaultSettings.withUpdatedPushToTalk(shortcut)
        let named = expectation(description: "named")
        let disposable = GroupCallSettingsInput.named(.single(settings) |> runOn(prepareQueue), by: { value in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(value, shortcut)
            return "A"
        }).start(next: { value in
            XCTAssertEqual(value.settings, settings)
            XCTAssertEqual(value.shortcut, "A")
            named.fulfill()
        })
        defer { disposable.dispose() }
        wait(for: [named], timeout: 10)
    }

    func testMessageEntitiesAreHandedRawForTheDocument() {
        let records = LoomInputRichText.displayRecords([
            .init(range: 0 ..< 5, type: .Bold),
            .init(range: 3 ..< 8, type: .TextUrl(url: "https://t.me")),
            .init(range: 6 ..< 11, type: .Spoiler),
            .init(range: 11 ..< 12, type: .CustomEmoji(stickerPack: nil, fileId: 99)),
            .init(range: 4 ..< 4, type: .Italic),
            .init(range: 0 ..< 2, type: .Unknown),
        ]).asList?.map(record) ?? []
        XCTAssertEqual(records.map { $0["type"] }, [.string("bold"), .string("textUrl"), .string("spoiler"), .string("customEmoji")])
        XCTAssertEqual(records.map { $0["offset"] }, [.int(0), .int(3), .int(6), .int(11)])
        XCTAssertEqual(records.map { $0["length"] }, [.int(5), .int(5), .int(5), .int(1)])
        XCTAssertEqual(records[1]["url"], .string("https://t.me"))
        XCTAssertEqual(records[3]["fileId"], .string("99"))
    }
}
