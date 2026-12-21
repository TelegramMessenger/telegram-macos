import AppKit
import OnDeviceSpeech
import ColorPalette
import InAppSettings
import InputDataUI
import LoomAppKit; import Colors
import LoomCore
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
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        System.updateScaleFactor(2)
        let pixel = LoomRaster.image(in: NSSize(width: 4, height: 4).bounds, scale: System.backingScale, flipped: true, space: deviceColorSpace, draw: { _ in })!
        let img = NSImage(cgImage: pixel, size: NSSize(width: 4, height: 4))
        for name in ["Icon_SearchField", "Icon_SearchClear", "Icon_Quote", "Icon_Quote_Collapse", "Icon_Quote_Expand"] where NSImage(named: name) == nil {
            let named = NSImage(cgImage: pixel, size: NSSize(width: 4, height: 4))
            named.setName(name)
        }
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
            makeVolumeMenuItem: { _, _ in ContextMenuItem("") },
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

    func testVideoRequestsParseOnlyCompleteRecords() {
        let full = Value.record(["id": .string("2"), "minVideo": .string("thumbnail"), "maxVideo": .string("full"), "minPresentation": .string("full"), "maxPresentation": .string("medium")])
        let parsed = GroupCallVideoRequest.parse(full)
        XCTAssertEqual(parsed?.0.toInt64(), 2)
        XCTAssertEqual(parsed?.1, .init(minVideo: .thumbnail, maxVideo: .full, minPresentation: .full, maxPresentation: .medium))
        XCTAssertNil(GroupCallVideoRequest.parse(.record(["id": .string("2"), "minVideo": .string("huge")])))
        XCTAssertNil(GroupCallVideoRequest.parse(.null))
    }

    func testSettingsRecordAndModes() {
        XCTAssertEqual(GroupCallSettingsInput.mode(.none), "none")
        XCTAssertEqual(GroupCallSettingsInput.mode(.always), "always")
        XCTAssertEqual(GroupCallSettingsInput.mode(.pushToTalk), "pushToTalk")

        let me = makeUser(1, "Me")
        let facts = makeFacts(state: makeCallState(myPeerId: me.id, canManageCall: true, defaultMute: .muted, title: "Room"), chatPeer: me, account: me)
        let rec = record(GroupCallSettingsInput.record(facts: facts, settings: .defaultSettings, peer: me, accountPeer: me, joinAs: me.id, list: [], permission: true, timeOffset: 5))
        XCTAssertEqual(rec["ready"], .bool(true))
        XCTAssertEqual(rec["title"], .string("Room"))
        XCTAssertEqual(rec["mutedByDefault"], .bool(true))
        XCTAssertEqual(rec["mode"], .string("none"))
        XCTAssertEqual(rec["permission"], .bool(true))
    }

    func testPushToTalkMultiKeyMatchingAndRecording() {
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
        let handler = KeyboardGlobalHandler(mode: .local(WindowAttachment(window: window)))
        let combo = PushToTalkValue(keyCodes: [0, 1], otherMouse: [], modifierFlags: [], string: "A + S")
        var events: [String] = []
        handler.setKeyDownHandler(combo) { events.append("down:\($0.keyCodes)") }
        handler.setKeyUpHandler(combo) { events.append("up:\($0.keyCodes)") }
        func key(_ type: NSEvent.EventType, _ code: UInt16) -> NSEvent {
            NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: code)!
        }
        handler.process(key(.keyDown, 0))
        XCTAssertEqual(events, [])
        handler.process(key(.keyDown, 1))
        XCTAssertEqual(events, ["down:[0, 1]"])
        handler.process(key(.keyUp, 0))
        XCTAssertEqual(events, ["down:[0, 1]", "up:[0, 1]"])
        handler.process(key(.keyUp, 1))
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(handler.activeCount, 0)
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
