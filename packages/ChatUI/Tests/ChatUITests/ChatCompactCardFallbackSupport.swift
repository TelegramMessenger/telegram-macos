import AppKit
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramUtils
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import ChatUI

func localTestFile(_ id: Int64, mime: String, attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [],
                      videoThumbnails: [], immediateThumbnailData: nil, mimeType: mime, size: 4096, attributes: attributes, alternativeRepresentations: [])
}

func localTestPhoto(_ id: Int64) -> TelegramMediaImage {
    let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 480, height: 320), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil)
    return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

func bubbleTestEntry(_ message: Message) -> ChatHistoryEntry {
    .MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
}

struct PreviewInAppLink: ChatHistoryInAppLinkValue {
    var link: String = ""
    var chatHistoryInAppLink: ChatHistoryInAppLink { .other }
}

func installChatHistoryTestHooks(
    mentionLink: @escaping (String) -> Any = { _ in "" },
    inAppLink: @escaping () -> ChatHistoryInAppLinkValue = { fatalError() },
    externalLink: @escaping (String) -> ChatHistoryInAppLinkValue = { _ in fatalError() },
    detectLinks: @escaping (NSMutableAttributedString) -> Void = { _ in },
    plainLink: @escaping (String) -> Any = { $0 },
    forwardObject: @escaping () -> ChatHistoryForwardMessagesObject = { fatalError() }
) {
    var hooks = ChatHistoryUIHooks(
        peerInfoLink: { _, _, _, _, _, _ in plainLink("") },
        followResolvedNameLink: { _, username, _, _, _, _, _ in mentionLink(username) },
        botCommandLink: { command, _ in plainLink(command) },
        codeLink: { code, _ in plainLink(code) },
        hashtagLink: { hashtag, _ in plainLink(hashtag) },
        externalLink: { link, _ in externalLink(link) },
        giftLink: { _, _, _ in fatalError() },
        inAppLink: { _, _, _, _, _, _, _, _, _ in inAppLink() },
        executeLink: { _, _ in },
        copyContextText: { _ in "" },
        codeSyntax: { _, _, _, _, _, _, _, _, _, _, _ in [] },
        generateSyntaxThemeParams: { _, _, _ in [:] },
        showShareMessages: { _, _, _, _ in },
        pushReactionPeerInfo: { _, _, _, _ in },
        pushEditPeerInfo: { _, _ in },
        showChannelParticipant: { _, _, _, _, _ in },
        participantModerationMenuItems: { _, _, _, _ in [] },
        showFragmentAdsInfo: { _, _, _, _ in },
        showTranslateModal: { _, _, _, _, _, _, _, _, _ in },
        makeDownloadSearch: { _ in },
        makeForwardMessagesObject: { _, _, _, _, _ in forwardObject() },
        antiSpamBotConfiguration: { _ in fatalError() },
        checkForUpdates: {},
        navigateToScheduledChat: { _, _ in },
        messageNewReactions: { _, _, _ in
            XCTFail("A preview reaction must not change the message")
            return []
        },
        makeReactionsWindow: { _, _, _, _, _, _ in fatalError() },
        currentCountriesConfiguration: { _ in fatalError() },
        reactionSettings: { _ in .default },
        wallet: ChatHistoryWalletHooks(withWalletAvailability: { _, done in done(false) }, walletContext: { _ in nil }, showWalletTransaction: { _, _, _, _, _, _ in }, resolveTonAddress: { _, _, _ in .single(nil) })
    )
    hooks.linkValues = { text, _, _, _, _, _, _, _, _ in
        let detected = NSMutableAttributedString(string: text)
        detectLinks(detected)
        var links: [(range: NSRange, value: Any)] = []
        detected.enumerateAttribute(.link, in: NSRange(location: 0, length: detected.length)) { value, range, _ in
            if let value { links.append((range, value)) }
        }
        return links
    }
    ChatHistoryUIHooks.install(hooks)
}

private func detectPreviewLink(_ string: NSMutableAttributedString) {
    let range = (string.string as NSString).range(of: "https://example.com/shoes")
    guard range.location != NSNotFound else { return }
    string.addAttribute(.link, value: NSObject(), range: range)
    string.addAttribute(.foregroundColor, value: NSColor.systemBlue, range: range)
    string.addAttribute(.cursor, value: NSCursor.pointingHand, range: range)
}

private var cachedCardAccount: MediaModeTestContext?
private var retainedPreviewImages: [NSImage] = []

extension ChatHistoryMediaModeTests {
    func installLinkDetectingHooks() {
        installChatHistoryTestHooks(detectLinks: detectPreviewLink)
    }

    func installPreviewHooks() {
        for name in ["Icon_InlineBotWeb"] where NSImage(named: name) == nil {
            let image = TestImages.named(name)
            _ = image.setName(name)
            retainedPreviewImages.append(image)
        }
        installChatHistoryTestHooks(inAppLink: { PreviewInAppLink() }, detectLinks: detectPreviewLink)
    }

    func sharedCardAccount() throws -> MediaModeTestContext {
        TelegramUtilsHooks.install(.init(isLite: { _ in false }))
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
        return makeChatTestMessage(
            stableId: UInt32(id), id: MessageId(peerId: chat.id, namespace: namespace, id: id), timestamp: 1_800_000_000,
            attributes: attributes, media: media, peers: all, associatedMessages: associated
        )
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
