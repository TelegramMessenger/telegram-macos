import AppKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import XCTest
@testable import ChatUI

struct PreviewInAppLink: ChatHistoryInAppLinkValue {
    var link: String { "" }
    var chatHistoryInAppLink: ChatHistoryInAppLink { .other }
}

private var cachedCardAccount: MediaModeTestContext?
private var retainedPreviewImages: [NSImage] = []

extension ChatHistoryMediaModeTests {
    func installLinkDetectingHooks() {
        ChatHistoryUIHooks.install(.init(
            peerInfoLink: { _, _, _, _, _, _ in "" },
            followResolvedNameLink: { _, _, _, _, _, _, _ in "" },
            botCommandLink: { command, _ in command },
            codeLink: { code, _ in code },
            hashtagLink: { hashtag, _ in hashtag },
            externalLink: { _, _ in fatalError() },
            giftLink: { _, _, _ in fatalError() },
            inAppLink: { _, _, _, _, _, _, _, _, _ in fatalError() },
            executeLink: { _ in },
            detectLinks: { string, _, _, _, _, _, _, _, _, _ in
                let range = (string.string as NSString).range(of: "https://example.com/shoes")
                guard range.location != NSNotFound else { return }
                string.addAttribute(.link, value: NSObject(), range: range)
                string.addAttribute(.foregroundColor, value: NSColor.systemBlue, range: range)
                string.addAttribute(.cursor, value: NSCursor.pointingHand, range: range)
            },
            copyContextText: { _ in "" },
            applyCodeSyntax: { _, _, _, _, _, _, _, _, _, _, _ in },
            generateSyntaxThemeParams: { _, _, _ in [:] },
            makeShareMessageModal: { _, _ in nil },
            makeShareGroupedMessagesModal: { _, _, _ in nil },
            pushReactionPeerInfo: { _, _, _, _ in },
            pushEditPeerInfo: { _, _, _ in },
            openTopic: { _, _, _, _ in .complete() },
            makeChannelParticipantController: { _, _, _ in nil },
            participantModerationMenuItems: { _, _, _, _ in [] },
            makeFragmentAdsInfoController: { _, _, _ in nil },
            makeRichMessageTranslateModal: { _, _, _, _, _, _, _, _, _ in nil },
            makePollTranslateModal: { _, _, _, _, _, _, _, _ in nil },
            makeMessageTranslateModal: { _, _, _, _, _, _, _, _ in nil },
            makeSelectedTextTranslateModal: { _, _, _, _, _, _, _ in nil },
            makeTranscriptionTranslateModal: { _, _, _, _, _, _, _ in nil },
            communityFilterCategories: { _ in .single([:]) },
            chatListFilterPredicate: { _, _ in nil },
            chatListFilterIsAllChats: { _ in false },
            forumChatListItems: { _, _ in .single([]) },
            makeDownloadSearch: { _ in },
            folderEmoticonDrawable: { _ in fatalError() },
            makeForwardMessagesObject: { _, _, _, _ in fatalError() },
            antiSpamBotConfiguration: { _ in fatalError() },
            checkForUpdates: {},
            navigateToScheduledChat: { _, _, _ in },
            messageNewReactions: { _, _, _ in
                XCTFail("A preview reaction must not change the message")
                return []
            },
            makeReactionsWindow: { _, _, _, _, _, _, _ in fatalError() },
            currencyAmount: { _, amount, _ in amount },
            currentCountriesConfiguration: { _ in fatalError() },
            reactionSettings: { _ in .default },
            chatListFilterTitle: { _ in "" },
            emptyChatControllerType: { ViewController.self },
            wallet: nil,
            richText: nil
        ))
    }

    func installPreviewHooks() {
        for name in ["Icon_InlineBotWeb"] where NSImage(named: name) == nil {
            let image = TestImages.named(name)
            _ = image.setName(name)
            retainedPreviewImages.append(image)
        }
        ChatHistoryUIHooks.install(.init(
            peerInfoLink: { _, _, _, _, _, _ in "" },
            followResolvedNameLink: { _, _, _, _, _, _, _ in "" },
            botCommandLink: { command, _ in command },
            codeLink: { code, _ in code },
            hashtagLink: { hashtag, _ in hashtag },
            externalLink: { _, _ in fatalError() },
            giftLink: { _, _, _ in fatalError() },
            inAppLink: { _, _, _, _, _, _, _, _, _ in PreviewInAppLink() },
            executeLink: { _ in },
            detectLinks: { string, _, _, _, _, _, _, _, _, _ in
                let range = (string.string as NSString).range(of: "https://example.com/shoes")
                guard range.location != NSNotFound else { return }
                string.addAttribute(.link, value: NSObject(), range: range)
                string.addAttribute(.foregroundColor, value: NSColor.systemBlue, range: range)
                string.addAttribute(.cursor, value: NSCursor.pointingHand, range: range)
            },
            copyContextText: { _ in "" },
            applyCodeSyntax: { _, _, _, _, _, _, _, _, _, _, _ in },
            generateSyntaxThemeParams: { _, _, _ in [:] },
            makeShareMessageModal: { _, _ in nil },
            makeShareGroupedMessagesModal: { _, _, _ in nil },
            pushReactionPeerInfo: { _, _, _, _ in },
            pushEditPeerInfo: { _, _, _ in },
            openTopic: { _, _, _, _ in .complete() },
            makeChannelParticipantController: { _, _, _ in nil },
            participantModerationMenuItems: { _, _, _, _ in [] },
            makeFragmentAdsInfoController: { _, _, _ in nil },
            makeRichMessageTranslateModal: { _, _, _, _, _, _, _, _, _ in nil },
            makePollTranslateModal: { _, _, _, _, _, _, _, _ in nil },
            makeMessageTranslateModal: { _, _, _, _, _, _, _, _ in nil },
            makeSelectedTextTranslateModal: { _, _, _, _, _, _, _ in nil },
            makeTranscriptionTranslateModal: { _, _, _, _, _, _, _ in nil },
            communityFilterCategories: { _ in .single([:]) },
            chatListFilterPredicate: { _, _ in nil },
            chatListFilterIsAllChats: { _ in false },
            forumChatListItems: { _, _ in .single([]) },
            makeDownloadSearch: { _ in },
            folderEmoticonDrawable: { _ in fatalError() },
            makeForwardMessagesObject: { _, _, _, _ in fatalError() },
            antiSpamBotConfiguration: { _ in fatalError() },
            checkForUpdates: {},
            navigateToScheduledChat: { _, _, _ in },
            messageNewReactions: { _, _, _ in
                XCTFail("A preview reaction must not change the message")
                return []
            },
            makeReactionsWindow: { _, _, _, _, _, _, _ in fatalError() },
            currencyAmount: { _, amount, _ in amount },
            currentCountriesConfiguration: { _ in fatalError() },
            reactionSettings: { _ in .default },
            chatListFilterTitle: { _ in "" },
            emptyChatControllerType: { ViewController.self },
            wallet: nil,
            richText: nil
        ))
    }

    func sharedCardAccount() throws -> MediaModeTestContext {
        TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { _ in "" }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { .init(0) }))
        if let cachedCardAccount { return cachedCardAccount }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let context = try openAccount(at: root.path)
        cachedCardAccount = context
        return context
    }

    func cardMessage(id: Int32 = 1, chat: Peer, media: [Media], peers: [Peer] = [], replyTo: Message? = nil, namespace: Int32 = Namespaces.Message.Cloud) -> Message {
        var all = SimpleDictionary<PeerId, Peer>()
        all[chat.id] = chat
        for peer in peers { all[peer.id] = peer }
        var attributes: [MessageAttribute] = []
        var associated = SimpleDictionary<MessageId, Message>()
        if let replyTo {
            attributes.append(ReplyMessageAttribute(messageId: replyTo.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil))
            associated[replyTo.id] = replyTo
        }
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: chat.id, namespace: namespace, id: id),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000,
                       flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: attributes,
                       media: media, peers: all, associatedMessages: associated, associatedMessageIds: [], associatedMedia: [:],
                       associatedThreadInfo: nil, associatedStories: [:])
    }

    func cardEntry(_ message: Message) -> ChatHistoryEntry {
        .MessageEntry(message, message.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
    }

    func withContext(_ body: (MediaModeTestContext) throws -> Void) throws {
        try body(try sharedCardAccount())
    }

    func cardContext(_ body: (MediaModeTestContext, TelegramUser, ChatInteraction) throws -> Void) throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient")
        try body(context, peer, ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history))
    }
}
