import Postbox
import TelegramCore
import XCTest
@testable import NotificationsCore

final class NotificationPresentationTests: XCTestCase {
    func testMessageInheritsGroupPreviewAndNormalizesCategoryDefaultSound() {
        var globalSettings = GlobalNotificationSettingsSet.defaultSettings
        globalSettings.groupChats.displayPreviews = false
        globalSettings.groupChats.enabled = false
        let presentation = messageNotificationPresentation(peer: nil, globalSettings: globalSettings, peerSettings: nil)
        XCTAssertEqual(presentation.sound, .default)
        XCTAssertFalse(presentation.showPreview)
        XCTAssertFalse(presentation.muted)
        XCTAssertFalse(presentation.hideSender)
    }

    func testExplicitPeerSoundPreviewAndMuteOverrideCategory() {
        var globalSettings = GlobalNotificationSettingsSet.defaultSettings
        globalSettings.groupChats.displayPreviews = false
        globalSettings.groupChats.sound = .none
        let peerSettings = TelegramPeerNotificationSettings(
            muteState: .muted(until: .max),
            messageSound: defaultCloudPeerNotificationSound,
            displayPreviews: .show,
            storySettings: .default
        )
        let presentation = messageNotificationPresentation(peer: nil, globalSettings: globalSettings, peerSettings: peerSettings)
        XCTAssertEqual(presentation.sound, defaultCloudPeerNotificationSound)
        XCTAssertTrue(presentation.showPreview)
        XCTAssertTrue(presentation.muted)
    }

    func testSecretChatUsesPrivateCategory() {
        var globalSettings = GlobalNotificationSettingsSet.defaultSettings
        globalSettings.privateChats.displayPreviews = false
        globalSettings.privateChats.sound = .none
        let secretChat = TelegramSecretChat(
            id: PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(1)),
            creationDate: 0,
            regularPeerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)),
            accessHash: 0,
            role: .participant,
            embeddedState: .active,
            messageAutoremoveTimeout: nil
        )
        let presentation = messageNotificationPresentation(peer: secretChat, globalSettings: globalSettings, peerSettings: nil)
        XCTAssertFalse(presentation.showPreview)
        XCTAssertEqual(presentation.sound, PeerMessageSound.none)
    }

    func testExpiredPeerMuteAndExplicitlyHiddenMessagePreview() {
        let peerSettings = TelegramPeerNotificationSettings(
            muteState: .muted(until: 1),
            messageSound: .default,
            displayPreviews: .hide,
            storySettings: .default
        )
        let presentation = messageNotificationPresentation(peer: nil, globalSettings: .defaultSettings, peerSettings: peerSettings)
        XCTAssertFalse(presentation.muted)
        XCTAssertFalse(presentation.showPreview)
    }

    func testReactionPresentationUsesItsOwnSoundAndSenderSetting() {
        let settings = PeerReactionNotificationSettings(messages: .contacts, stories: .nobody, hideSender: .hide, sound: defaultCloudPeerNotificationSound)
        let presentation = reactionNotificationPresentation(settings: settings)
        XCTAssertEqual(presentation.sound, .default)
        XCTAssertTrue(presentation.showPreview)
        XCTAssertTrue(presentation.hideSender)
        XCTAssertFalse(presentation.muted)
    }

    func testStoryDefaultEligibilityUsesTopPeers() throws {
        XCTAssertNil(storyNotificationPresentation(peerSettings: .default, globalSettings: .default, isTopPeer: false))
        let presentation = try XCTUnwrap(storyNotificationPresentation(peerSettings: .default, globalSettings: .default, isTopPeer: true))
        XCTAssertFalse(presentation.hideSender)
        XCTAssertEqual(presentation.sound, .default)
    }

    func testStoryMuteSenderAndSoundUseIndependentOverrides() throws {
        let globalSettings = PeerStoryNotificationSettings(mute: .muted, hideSender: .hide, sound: defaultCloudPeerNotificationSound)
        XCTAssertNil(storyNotificationPresentation(peerSettings: .default, globalSettings: globalSettings, isTopPeer: true))

        let unmuted = PeerStoryNotificationSettings(mute: .unmuted, hideSender: .default, sound: .default)
        let inherited = try XCTUnwrap(storyNotificationPresentation(peerSettings: unmuted, globalSettings: globalSettings, isTopPeer: false))
        XCTAssertTrue(inherited.hideSender)
        XCTAssertEqual(inherited.sound, .default)

        let explicit = PeerStoryNotificationSettings(mute: .unmuted, hideSender: .show, sound: .none)
        let overridden = try XCTUnwrap(storyNotificationPresentation(peerSettings: explicit, globalSettings: globalSettings, isTopPeer: false))
        XCTAssertFalse(overridden.hideSender)
        XCTAssertEqual(overridden.sound, PeerMessageSound.none)

        let muted = PeerStoryNotificationSettings(mute: .muted, hideSender: .default, sound: .default)
        let enabled = PeerStoryNotificationSettings(mute: .unmuted, hideSender: .show, sound: .default)
        XCTAssertNil(storyNotificationPresentation(peerSettings: muted, globalSettings: enabled, isTopPeer: true))
        XCTAssertNotNil(storyNotificationPresentation(peerSettings: .default, globalSettings: enabled, isTopPeer: false))
    }

    func testMessageSubtitleUsesOnlyTheFirstTwoComponents() {
        let unsplit = splitMessageNotificationText("body")
        XCTAssertEqual(unsplit.text, "body")
        XCTAssertNil(unsplit.subtitle)

        let split = splitMessageNotificationText("sender\rbody\rrest")
        XCTAssertEqual(split.text, "body")
        XCTAssertEqual(split.subtitle, "sender")
    }

    func testNotificationHistoryEvictsTheOldestKeyWithoutRefreshingDuplicates() {
        var history = NotificationHistory()
        for index in 0..<1000 {
            history.record("message_\(index)")
        }
        history.record("message_0")
        history.record("reaction_0")
        XCTAssertFalse(history.contains("message_0"))
        XCTAssertTrue(history.contains("message_1"))
        XCTAssertTrue(history.contains("reaction_0"))
    }

    func testMessageIdsKeepTheirActionPrefixesAndNumericWidths() {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(5_000_000_000))
        let reply = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 27)
        let source = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 28)
        var userInfo: [String: Any] = [:]
        setNotificationMessageId(reply, for: "reply", in: &userInfo)
        setNotificationMessageId(source, for: "source", in: &userInfo)

        XCTAssertEqual(userInfo["reply.peer.id"] as? Int64, 5_000_000_000)
        XCTAssertEqual(userInfo["source.message.id"] as? Int32, 28)
        XCTAssertEqual(getNotificationMessageId(userInfo: userInfo, for: "reply"), reply)
        XCTAssertEqual(getNotificationMessageId(userInfo: userInfo, for: "source"), source)
        XCTAssertNil(getNotificationMessageId(userInfo: userInfo, for: "thread"))
        userInfo.removeValue(forKey: "reply.peer.namespace")
        XCTAssertNil(getNotificationMessageId(userInfo: userInfo, for: "reply"))
    }

    func testNotificationPeerPrefersReplyAndFallsBackToStory() {
        let storyPeer = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3))
        let replyPeer = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(4))
        var userInfo: [String: Any] = [
            "story.peer.id": storyPeer.id._internalGetInt64Value(),
            "story.peer.namespace": storyPeer.namespace._internalGetInt32Value(),
        ]
        XCTAssertEqual(notificationPeerId(userInfo), storyPeer)
        setNotificationMessageId(MessageId(peerId: replyPeer, namespace: Namespaces.Message.Cloud, id: 5), for: "reply", in: &userInfo)
        XCTAssertEqual(notificationPeerId(userInfo), replyPeer)
    }
}
