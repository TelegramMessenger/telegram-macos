import AppKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func contactEntry(_ message: Message, highlight: String? = nil) -> ChatHistoryEntry {
        let data = ChatHistoryEntryData(nil, MessageEntryAdditionalData(highlightFoundText: highlight.map { HighlightFoundText(query: $0, isMessage: true) }))
        return .MessageEntry(message, message.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, data)
    }

    private func contactMessage(id: Int32, namespace: Int32, flags: MessageFlags, chat: Peer, incoming: Bool = false, extraPeers: [Peer] = [],
                                timestamp: Int32 = 1_800_000_000, attributes: [MessageAttribute] = []) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[chat.id] = chat
        for peer in extraPeers { peers[peer.id] = peer }
        let contact = TelegramMediaContact(firstName: "Ada", lastName: "Lovelace", phoneNumber: "+15550100", peerId: nil, vCardData: "BEGIN:VCARD\nEND:VCARD")
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: chat.id, namespace: namespace, id: id),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp,
                       flags: incoming ? flags.union(.Incoming) : flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                       author: nil, text: "", attributes: attributes, media: [contact], peers: peers, associatedMessages: SimpleDictionary(),
                       associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testOutgoingContactCardsShowSendingAndFailedStates() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        for (flags, sending, failed) in [(MessageFlags.Unsent, true, false), (MessageFlags.Failed, false, true), (MessageFlags(), false, false)] {
            let message = contactMessage(id: 1, namespace: flags.isEmpty ? Namespaces.Message.Cloud : Namespaces.Message.Local, flags: flags, chat: peer)
            let item = try XCTUnwrap(ChatCompactCardItem.make(CGSize(width: 460, height: 0), entry: contactEntry(message), interaction: interaction, presentation: theme),
                                     "flags \(flags)")
            _ = item.makeSize(460, oldWidth: 0)
            XCTAssertEqual(item.sending, sending)
            XCTAssertEqual(item.isFailed, failed)
            XCTAssertEqual(item.delivery?.clock != nil, sending)
            XCTAssertEqual(item.delivery?.failed != nil, failed)
            XCTAssertEqual(item.historyRowActions.sending, sending)
            XCTAssertEqual(item.historyRowActions.isFailed, failed)
            let frames = try XCTUnwrap(item.geometry?.rightFrames)
            XCTAssertEqual(frames.state == nil, sending || failed)
            XCTAssertEqual(frames.sending != nil, sending)
            XCTAssertEqual(frames.failed != nil, failed)
        }
    }

    func testContactCardsAppearInSecretChatsAndWhileSearchHighlightsAreActive() throws {
        let context = try sharedCardAccount()
        let regular = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient")
        let secretId = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(3))
        let secret = TelegramSecretChat(id: secretId, creationDate: 0, regularPeerId: regular.id, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
        let secretInteraction = ChatInteraction(chatLocation: .peer(secretId), context: context, mode: .history)
        let outgoing = contactMessage(id: 1, namespace: Namespaces.Message.Local, flags: [], chat: secret, extraPeers: [regular])
        let incoming = contactMessage(id: 2, namespace: Namespaces.Message.SecretIncoming, flags: [], chat: secret, incoming: true, extraPeers: [regular])
        XCTAssertTrue(ChatCompactCardItem.eligible(contactEntry(outgoing), interaction: secretInteraction))
        XCTAssertTrue(ChatCompactCardItem.eligible(contactEntry(incoming), interaction: secretInteraction))
        let interaction = ChatInteraction(chatLocation: .peer(regular.id), context: context, mode: .history)
        let cloud = contactMessage(id: 3, namespace: Namespaces.Message.Cloud, flags: [], chat: regular)
        XCTAssertTrue(ChatCompactCardItem.eligible(contactEntry(cloud, highlight: "Ada"), interaction: interaction))
    }

    func testContactCardsAppearInScheduledMessages() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient")
        let scheduled = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .scheduled)
        for namespace in [Namespaces.Message.ScheduledCloud, Namespaces.Message.ScheduledLocal] {
            let message = contactMessage(id: 1, namespace: namespace, flags: [], chat: peer)
            XCTAssertTrue(ChatCompactCardItem.eligible(contactEntry(message), interaction: scheduled), "namespace \(namespace)")
        }
        let history = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let message = contactMessage(id: 2, namespace: Namespaces.Message.ScheduledCloud, flags: [], chat: peer)
        XCTAssertFalse(ChatCompactCardItem.eligible(contactEntry(message), interaction: history))
    }

    func testSecretAndScheduledContactRowsBuildMeasureAndDraw() throws {
        let context = try sharedCardAccount()
        let regular = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient")
        let secretId = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(3))
        let secret = TelegramSecretChat(id: secretId, creationDate: 0, regularPeerId: regular.id, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
        let secretInteraction = ChatInteraction(chatLocation: .peer(secretId), context: context, mode: .history)
        let scheduledInteraction = ChatInteraction(chatLocation: .peer(regular.id), context: context, mode: .scheduled)
        func check(_ message: Message, _ interaction: ChatInteraction, _ label: String) throws {
            let item = try XCTUnwrap(ChatCompactCardItem.make(CGSize(width: 460, height: 0), entry: contactEntry(message), interaction: interaction, presentation: theme), label)
            _ = item.makeSize(460, oldWidth: 0)
            let geometry = try XCTUnwrap(item.geometry, label)
            XCTAssertTrue(geometry.drawable, label)
            XCTAssertGreaterThan(geometry.height, 0, label)
        }
        try check(contactMessage(id: 1, namespace: Namespaces.Message.Local, flags: [], chat: secret, extraPeers: [regular]), secretInteraction, "secret local")
        try check(contactMessage(id: 2, namespace: Namespaces.Message.SecretIncoming, flags: [], chat: secret, incoming: true, extraPeers: [regular]), secretInteraction, "secret incoming")
        try check(contactMessage(id: 3, namespace: Namespaces.Message.ScheduledCloud, flags: [], chat: regular), scheduledInteraction, "scheduled")
        try check(contactMessage(id: 4, namespace: Namespaces.Message.ScheduledCloud, flags: [], chat: regular, timestamp: scheduleWhenOnlineTimestamp), scheduledInteraction, "scheduled when online")
        try check(contactMessage(id: 5, namespace: Namespaces.Message.ScheduledCloud, flags: [], chat: regular, attributes: [ScheduledRepeatAttribute(repeatPeriod: 86400)]), scheduledInteraction, "scheduled repeating")
    }

    func testContactCardInASecretChatShowsTheAutoDeleteCountdownInItsTooltip() throws {
        let context = try sharedCardAccount()
        let regular = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient")
        let secretId = PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(3))
        let secret = TelegramSecretChat(id: secretId, creationDate: 0, regularPeerId: regular.id, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
        let interaction = ChatInteraction(chatLocation: .peer(secretId), context: context, mode: .history)
        let plain = contactMessage(id: 1, namespace: Namespaces.Message.Local, flags: [], chat: secret, extraPeers: [regular])
        let withTimer = contactMessage(id: 2, namespace: Namespaces.Message.Local, flags: [], chat: secret, extraPeers: [regular],
                                       attributes: [AutoremoveTimeoutMessageAttribute(timeout: 3600, countdownBeginTime: context.timestamp)])
        let plainItem = try XCTUnwrap(ChatCompactCardItem.make(CGSize(width: 460, height: 0), entry: contactEntry(plain), interaction: interaction, presentation: theme))
        let timerItem = try XCTUnwrap(ChatCompactCardItem.make(CGSize(width: 460, height: 0), entry: contactEntry(withTimer), interaction: interaction, presentation: theme))
        XCTAssertNil(plainItem.countdownText)
        let text = try XCTUnwrap(timerItem.countdownText)
        XCTAssertTrue(text.hasPrefix(try XCTUnwrap(timerItem.fullDate)))
        XCTAssertGreaterThan(text.count, try XCTUnwrap(timerItem.fullDate).count + 2)
    }

    func testWhenOnlineScheduledContactTooltipDoesNotShowAFarFutureDate() throws {
        let context = try sharedCardAccount()
        let regular = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient")
        let interaction = ChatInteraction(chatLocation: .peer(regular.id), context: context, mode: .scheduled)
        let message = contactMessage(id: 4, namespace: Namespaces.Message.ScheduledCloud, flags: [], chat: regular, timestamp: scheduleWhenOnlineTimestamp)
        let item = try XCTUnwrap(ChatCompactCardItem.make(CGSize(width: 460, height: 0), entry: contactEntry(message), interaction: interaction, presentation: theme))
        XCTAssertEqual(item.fullDate, ChatUI.L.chat.dateScheduledUntilOnline)
    }
}
