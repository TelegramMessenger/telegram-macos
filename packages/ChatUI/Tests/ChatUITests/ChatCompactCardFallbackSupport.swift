import Foundation
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramUtils
import LoomCore; import LoomUI; import PlatformServices; import LoomSignalBridge; import FoundationUtils; import Colors
import ThemeTestSupport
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

func bubbleTestEntry(_ message: Message, isRead: Bool = true) -> ChatHistoryEntry {
    .MessageEntry(message, message.index, isRead, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
}

func installChatHistoryTestHooks(forwardObject: @escaping () -> ChatHistoryForwardMessagesObject = { fatalError() }) {
    ChatHistoryUIHooks.makeForwardMessagesObject = { _, _, _, _, _ in forwardObject() }
    ChatHistoryUIHooks.messageNewReactions = { _, _, _ in
        XCTFail("A preview reaction must not change the message")
        return []
    }
}

private var cachedCardAccount: MediaModeTestContext?
extension ChatHistoryMediaModeTests {
    func installPreviewHooks() {
        TestImages.install("Icon_InlineBotWeb")
        installChatHistoryTestHooks()
    }

    func sharedCardAccount() throws -> MediaModeTestContext {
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
        let reply = replyTo.map { ReplyMessageAttribute(messageId: $0.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil) }
        let associated = SimpleDictionary(replyTo.map { [$0.id: $0] } ?? [:])
        return makeChatTestMessage(
            stableId: UInt32(id), id: MessageId(peerId: chat.id, namespace: namespace, id: id), timestamp: 1_800_000_000,
            attributes: reply.map { [$0] } ?? [], media: media, peers: all, associatedMessages: associated
        )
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
