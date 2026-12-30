import Foundation; import ChatHistoryModel; import Localization; import SwiftSignalKit; import TelegramTheme
import InlineText
import TelegramCore
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import FoundationUtils; import Colors
import XCTest
@testable import ChatUI

final class ChatEphemeralMessageRenderingTests: ChatUITestCase {
    private let ownId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(11))
    private let botId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(12))

    private func message(namespace: EngineMessage.Id.Namespace, incoming: Bool = false, text: String = "Private message", attributes: [EngineMessage.Attribute] = [], associated: EngineRawMessage? = nil) -> EngineRawMessage {
        let bot = makeChatTestUser(id: botId, firstName: "Helper", username: "helper_bot", botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil))
        var associatedMessages = EngineSimpleDictionary<EngineMessage.Id, EngineRawMessage>()
        if let associated { associatedMessages[associated.id] = associated }
        return EngineRawMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: botId, namespace: namespace, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: incoming ? bot : nil, text: text, attributes: attributes, media: [], peers: EngineSimpleDictionary([botId: bot]), associatedMessages: associatedMessages, associatedMessageIds: associated.map { [$0.id] } ?? [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testEphemeralAdmissionVisibilityBadgesDeliveryAndGeometry() throws {
        let incoming = message(namespace: Namespaces.Message.EphemeralLocal, incoming: true)
        let anchored = message(namespace: Namespaces.Message.EphemeralAnchored, incoming: true)
        let pending = message(namespace: Namespaces.Message.EphemeralLocal, attributes: [EphemeralOutgoingMessageAttribute(botPeerId: botId, randomId: 1, state: .sending)])
        let failed = message(namespace: Namespaces.Message.EphemeralLocal, attributes: [EphemeralOutgoingMessageAttribute(botPeerId: botId, randomId: 2, state: .failed)])
        let delivered = message(namespace: Namespaces.Message.EphemeralLocal, attributes: [EphemeralMessageAttribute(receiverId: botId.id._internalGetInt64Value())])
        let welcome = message(namespace: Namespaces.Message.WelcomeMessageCloud, incoming: true)
        for item in [incoming, pending, delivered, welcome] {
            XCTAssertTrue(ChatCompactTextEntry.admitsMessageId(item, mode: .history) && !ChatCompactTextEntry.admitsMessageId(item, mode: .scheduled))
        }
        XCTAssertEqual(ChatCompactVisibilityBadge.title(EngineMessage(incoming), incoming: true), L.welcomeMessage.onlyVisibleToYou)
        XCTAssertEqual(ChatCompactVisibilityBadge.title(EngineMessage(pending), incoming: false), L.welcomeMessage.onlyVisibleTo("@helper_bot"))
        XCTAssertEqual(ChatCompactVisibilityBadge.title(EngineMessage(delivered), incoming: false), L.welcomeMessage.onlyVisibleTo("bot"))
        XCTAssertEqual(ChatCompactVisibilityBadge.title(EngineMessage(welcome), incoming: true), L.welcomeMessage.onlyVisibleToYou)
        XCTAssertNil(ChatCompactVisibilityBadge.title(EngineMessage(message(namespace: Namespaces.Message.Cloud)), incoming: false))

        let active = message(namespace: Namespaces.Message.Cloud, attributes: [EphemeralReplacementMessageAttribute(state: .active, replacementMessageId: anchored.id, receiverId: 0)], associated: anchored)
        let reverted = message(namespace: Namespaces.Message.Cloud, attributes: [EphemeralReplacementMessageAttribute(state: .reverted, replacementMessageId: anchored.id, receiverId: 0)], associated: anchored)
        XCTAssertEqual(ChatCompactVisibilityBadge.title(EngineMessage(active), incoming: false), L.welcomeMessage.onlyVisibleToYou)
        XCTAssertNil(ChatCompactVisibilityBadge.title(EngineMessage(reverted), incoming: false))
        XCTAssertTrue(ChatMessageEligibility.allowsPrivateReply(EngineMessage(incoming), accountPeerId: ownId))
        for blocked in [active, anchored, pending] { XCTAssertFalse(ChatMessageEligibility.allowsPrivateReply(EngineMessage(blocked), accountPeerId: ownId)) }
        XCTAssertTrue(ChatCompactChrome.Delivery.state([pending], updating: false).sending)
        let failedGroup = ChatCompactChrome.Delivery.state([pending, failed], updating: false)
        XCTAssertTrue(failedGroup.failed && !failedGroup.sending)

        let label = "Only visible to @a_very_long_bot_username"
        let badge = ChatCompactVisibilityBadge.Layout(title: label, incoming: false, maxWidth: 100)
        XCTAssertTrue(badge.size.width > 28 && badge.size.width <= 100, "\(badge.size)")
        let row = ChatCompactRowGeometry(.init(rowWidth: 480, isIncoming: true, sideButtons: 0, text: .init(size: CGSize(width: 12, height: 14), lastLine: nil, forcesLine: false), right: nil, visibilityBadge: badge.size))
        let badgeFrame = try XCTUnwrap(row.visibilityBadgeFrame)
        XCTAssertTrue(badgeFrame.maxY <= row.contentFrame.minY && badgeFrame.maxX <= row.bubbleFrame.maxX && badgeFrame.height == 30)
        var chrome = ChatLoomDrawnRowChrome()
        badge.add(frame: badgeFrame, to: &chrome)
        let pill = try XCTUnwrap(chrome.regions.first?.frame)
        XCTAssertTrue(pill.origin == badgeFrame.origin && pill.width == badgeFrame.width && pill.height == 20 && pill.maxY < row.contentFrame.minY && chrome.marks.isEmpty && chrome.boxes.isEmpty && chrome.parts.isEmpty && chrome.regions.first?.region == .guestBadge && chrome.visibility?["title"]?.asString == label)
        let photo = ChatCompactMediaGeometry(width: 480, size: CGSize(width: 120, height: 60), incoming: true, hasBubble: true, blockWidth: 300, date: CGSize(width: 32, height: 12), state: nil, read: nil, caption: nil, chrome: .none, visibilityBadge: badge.size)
        XCTAssertLessThanOrEqual(try XCTUnwrap(photo.visibilityBadgeFrame).maxY, photo.media.minY)
    }

    func testLargeEmojiCustomEmojiHostAndRangesAcrossSizes() throws {
        let single = message(namespace: Namespaces.Message.Cloud, text: "🙂", attributes: [TextEntitiesMessageAttribute(entities: [.init(range: 0..<2, type: .CustomEmoji(stickerPack: nil, fileId: 701))])])
        let singleLayout = ChatCompactStickerItem.bigEmojiText(single, color: theme.colors.text, font: .systemFont(ofSize: 48)).layout(width: 200, isBigEmoji: true).selectable(alwaysStaticItems: true)
        let host = try XCTUnwrap(ChatLoomDrawnSticker.embeddedLayout(singleLayout, drawingSize: singleLayout.layoutSize, paletteIdentity: 0))
        let firstEmoji = try XCTUnwrap(host.emojis.first)
        XCTAssertTrue(singleLayout.embeddedItems.count == 1 && host.emojis.count == 1 && firstEmoji.rect.width > 10)

        let texts: [(String, [MessageTextEntity])] = [
            ("🙂", []), ("🙂", [.init(range: 0 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: 701))]),
            ("👍🏽🔥", [.init(range: 4 ..< 6, type: .CustomEmoji(stickerPack: nil, fileId: 702))]),
            ("❤️❤️❤️", [.init(range: 0 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: 703)), .init(range: 4 ..< 6, type: .CustomEmoji(stickerPack: nil, fileId: 704))]),
            ("🎉🎉", [.init(range: 0 ..< 4, type: .Bold)])
        ]
        for (text, entities) in texts {
            let row = message(namespace: Namespaces.Message.Cloud, text: text, attributes: entities.isEmpty ? [] : [TextEntitiesMessageAttribute(entities: entities)])
            let expected = entities.filter { if case .CustomEmoji = $0.type { return true }; return false }
            for size: CGFloat in [26, 48, 104] {
                let spans = ChatCompactStickerItem.bigEmojiText(row, color: theme.colors.text, font: .normal(size))
                for width: CGFloat in [60, 200, 400] {
                    let layout = spans.layout(width: width, isBigEmoji: true)
                    XCTAssertEqual(layout.embeddedItems.map(\.range), expected.map { NSRange($0.range) })
                    for (item, entity) in zip(layout.embeddedItems, expected) {
                        if case let .CustomEmoji(_, id) = entity.type {
                            let emoji = (item.value as? InlineStickerItem)?.customEmojiAttribute
                            XCTAssertTrue(emoji?.fileId == id && emoji?.emoji == (text as NSString).substring(with: NSRange(entity.range)))
                        }
                    }
                }
            }
        }
    }
}

extension ChatHistoryMediaModeTests {
    func testPrivateReplyRowsAndMenusAgree() throws {
        applyMacEnglishStrings()
        let chat = try resizeConversation(id: 4176, title: "Private replies"), bot = chat.friend.id
        let voice = localTestFile(1, mime: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: Data(repeating: 3, count: 63))])
        let sticker = localTestFile(2, mime: "image/webp", attributes: [.Sticker(displayText: "😀", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))])
        let poll = TelegramMediaPoll(pollId: EngineMedia.Id(namespace: Namespaces.Media.CloudPoll, id: 1), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Q", textEntities: [], options: ["Red", "Green"].map { TelegramMediaPollOption(text: $0, entities: [], opaqueIdentifier: Data($0.utf8), date: nil, addedBy: nil) }, correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: 0, recentVoters: [], solution: nil, hasUnseenVotes: false, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        func message(_ namespace: EngineMessage.Id.Namespace, incoming: Bool, _ media: EngineRawMedia? = nil, _ attributes: [EngineMessage.Attribute] = [], associated: [EngineMessage.Id: EngineRawMessage] = [:]) -> EngineRawMessage {
            makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: chat.groupId, namespace: namespace, id: 1), timestamp: 1_800_000_000, flags: incoming ? [.Incoming, .CopyProtected] : [.CopyProtected], author: incoming ? chat.friend : chat.me, text: media == nil ? "Message" : "", attributes: attributes, media: media.map { [$0] } ?? [], peers: chat.peers, associatedMessages: EngineSimpleDictionary(associated))
        }
        let cloud = Namespaces.Message.Cloud, local = Namespaces.Message.EphemeralLocal
        let anchored = message(Namespaces.Message.EphemeralAnchored, incoming: true), outgoing = EphemeralOutgoingMessageAttribute(botPeerId: bot, randomId: 1, state: .sending)
        func replaced(_ state: EphemeralReplacementMessageAttribute.State, _ media: EngineRawMedia?) -> EngineRawMessage {
            message(cloud, incoming: true, media, [EphemeralReplacementMessageAttribute(state: state, replacementMessageId: anchored.id, receiverId: 0)], associated: [anchored.id: anchored])
        }
        var cases: [(EngineRawMessage, Bool)] = [(anchored, false)]
        for media: EngineRawMedia? in [nil, sticker, localTestPhoto(3)] {
            cases += [(message(local, incoming: true, media), true), (message(local, incoming: false, media, [outgoing]), false), (replaced(.active, media), false), (replaced(.reverted, media), true)]
        }
        for media: EngineRawMedia? in [nil, voice, sticker, poll] { cases += [true, false].map { (message(cloud, incoming: $0, media), true) } }
        var replies: [EngineMessage.Id] = []
        chat.interaction.setupReplyMessage = { message, _ in if let message { replies.append(message.id) } }
        let menuTitle = translate(key: "VoiceOver.MessageContextOpenMessageMenu", []), spoiler = translate(key: "TextView.Transform.Spoiler", [])
        let draft = message(Namespaces.Message.Local, incoming: true, nil, [TypingDraftMessageAttribute(randomId: 1, canStop: false, keepOnStop: false, isStopped: false)])
        let hidden = TextEntitiesMessageAttribute(entities: [.init(range: 0 ..< 7, type: .Spoiler)])
        for (item, expected) in [(draft, [L.voiceOver.messageContextReply]), (anchored.withUpdatedAttributes([hidden]), [spoiler, menuTitle]),
                                 (message(cloud, incoming: true, nil, [hidden]), [spoiler, menuTitle, L.voiceOver.messageContextReply])] {
            let row = ChatLoomHistoryItems.message(CGSize(width: 460, height: 0), entry: bubbleTestEntry(item, isRead: false), interaction: chat.interaction, presentation: theme)
            XCTAssertEqual(try XCTUnwrap(row as? ChatCompactTextItem).accessibilityCustomActions?.map(\.name), expected)
        }
        XCTAssertEqual(ChatLoomHistoryItems.message(CGSize(width: 460, height: 0), entry: bubbleTestEntry(message(cloud, incoming: true), isRead: false), interaction: ChatInteraction(chatLocation: chat.interaction.chatLocation, context: chat.interaction.interactionContext, disableSelectAbility: true), presentation: theme).accessibilityCustomActions?.map(\.name), [menuTitle])
        for (index, (message, allowed)) in cases.enumerated() {
            let entry = bubbleTestEntry(message, isRead: false), label = "case \(index)"
            let row = ChatLoomHistoryItems.message(CGSize(width: 460, height: 0), entry: entry, interaction: chat.interaction, presentation: theme)
            let actions = try XCTUnwrap(row as? ChatHistoryMessageRow, label).historyRowActions
            if row is ChatCompactTextItem { XCTAssertEqual(row.accessibilityCustomActions?.map(\.name), allowed ? [menuTitle, L.voiceOver.messageContextReply] : [menuTitle], label) }
            if !(message.media.first is TelegramMediaPoll) { XCTAssertEqual(row.accessibilityCustomActions?.contains { $0.name == L.voiceOver.messageContextReply }, allowed, label) }
            if !(row is ChatCompactMediaItem) { XCTAssertEqual(actions.reply(), allowed, label) }
            let data = ChatMenuItemsData(chatInteraction: chat.interaction, message: message, accountPeer: chat.me, resourceData: nil, chatMode: .history, chatLocation: chat.interaction.chatLocation, pinnedMessage: nil, peer: nil, peerId: chat.groupId, isStickerSaved: nil, dialogs: [], recentUsedPeers: [], favoritePeers: [], isGifSaved: false, updatingMessageMedia: [:], additionalData: .init(), file: nil, image: nil, textLayout: nil, availableReactions: nil, notifications: nil, cachedData: nil, savedStickersCount: 0, savedGifsCount: 0, groupedMessages: nil, folders: [], folderPeers: { _ in .single([]) }, isMediaStory: false, isRead: true, canViewAuthor: false)
            let menu = buildChatMenuItems(data: data, selectedMessages: [], entry: entry, textLayout: nil, useGroupIfNeeded: true, fromAdPromo: false, source: .general, translationOrigin: chat.interaction.captureAnalyticsContext())
            let reply = menu.first { $0.title == translate(key: "Message.Context.Reply1", []) }
            XCTAssertTrue(!menu.isEmpty && (reply != nil) == allowed, label)
            replies = []
            reply?.handler?()
            XCTAssertEqual(replies, allowed ? [message.id] : [], label)
        }
    }
}
