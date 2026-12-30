import TelegramCore
import ThemeTestSupport
@testable import ChatUI

func localTestFile(_ id: Int64, mime: String, attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
    TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [],
                      videoThumbnails: [], immediateThumbnailData: nil, mimeType: mime, size: 4096, attributes: attributes, alternativeRepresentations: [])
}

func localTestPhoto(_ id: Int64) -> TelegramMediaImage {
    let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 480, height: 320), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil)
    return TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: id), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

func bubbleTestEntry(_ message: EngineRawMessage, _ render: ChatItemRenderType = .bubble, isRead: Bool = true) -> ChatHistoryEntry {
    .MessageEntry(message, message.index, isRead, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
}

func installChatHistoryTestHooks(forwardObject: @escaping () -> ChatHistoryForwardMessagesObject = { fatalError() }) {
    ChatHistoryUIHooks.makeForwardMessagesObject = { _, _, _, _, _ in forwardObject() }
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

    func cardMessage(id: Int32 = 1, chat: EngineRawPeer, media: [EngineRawMedia], peers: [EngineRawPeer] = [], replyTo: EngineRawMessage? = nil, namespace: Int32 = Namespaces.Message.Cloud) -> EngineRawMessage {
        var all = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>()
        all[chat.id] = chat
        for peer in peers { all[peer.id] = peer }
        let reply = replyTo.map { ReplyMessageAttribute(messageId: $0.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil) }
        let associated = EngineSimpleDictionary(replyTo.map { [$0.id: $0] } ?? [:])
        return makeChatTestMessage(
            stableId: UInt32(id), id: EngineMessage.Id(peerId: chat.id, namespace: namespace, id: id), timestamp: 1_800_000_000,
            attributes: reply.map { [$0] } ?? [], media: media, peers: all, associatedMessages: associated
        )
    }

    func withContext(_ body: (MediaModeTestContext) throws -> Void) throws {
        try body(try sharedCardAccount())
    }

    func cardContext(_ body: (MediaModeTestContext, TelegramUser, ChatInteraction) throws -> Void) throws {
        let context = try sharedCardAccount()
        let peer = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient")
        try body(context, peer, ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history))
    }
}
