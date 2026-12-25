import ChatHistoryModel
import ChatModeTypes
import FeatureScreensUI
import Foundation
import InputView
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramUtils

public final class ShareImageObject: ShareObject, ShareObjectPrefill {
    public enum Content {
        case qrCode(path: String, link: String)
        case post(image: Data?, preview: LoomPixelImage?, caption: String)
    }

    private let content: Content
    private let photo = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 0), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])

    public init(_ context: any AccountContextProtocol, _ content: Content, selected: PeerId? = nil) {
        self.content = content
        super.init(context, defaultSelectedIds: selected.map { [$0] } ?? [])
    }

    public var initialComment: String { if case let .post(_, _, caption) = content { return caption } else { return "" } }
    public var previewImage: LoomPixelImage? { if case let .post(_, preview, _) = content { return preview } else { return nil } }
    public override var messagesCount: Int { 1 }
    private var link: String { if case let .qrCode(_, link) = content { return link } else { return "" } }
    public override var hasLink: Bool { !link.isEmpty }
    public override func shareLink() { if hasLink { Platform.current.pasteboard.copy(link) } }

    public override func possibilityPerformTo(_ peer: Peer) -> Bool {
        guard !excludePeerIds.contains(peer.id), peer.id.namespace != Namespaces.Peer.SecretChat else { return false }
        if case .post(nil, _, _) = content { return peer.canSendMessage(false) }
        return peer.canSendMessage(false, media: photo)
    }

    private func media(path: String) -> Signal<Media?, NoError> {
        Sender.generateMedia(for: MediaSenderContainer(path: path, isFile: false), account: context.account, isSecretRelated: false) |> take(1) |> map { media, _ in media }
    }

    public override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        let context = self.context, threadIds = self.threadIds
        let silent = withoutSound, atDate = scheduleDate, repeatPeriod = scheduleRepeatPeriod
        let caption = comment ?? ChatTextInputState()
        let media: Signal<Media?, NoError>
        var textFirst = false
        switch content {
        case let .qrCode(path, _):
            media = self.media(path: path)
            textFirst = true
        case let .post(image?, _, _):
            let path = NSTemporaryDirectory() + "tg_plugin_share_\(UUID().uuidString).png"
            guard FileManager.default.createFile(atPath: path, contents: image) else { return .fail(L.unscoped.unknownError) }
            media = self.media(path: path) |> map { media in
                if media is TelegramMediaImage { try? FileManager.default.removeItem(atPath: path) }
                return media
            }
        case .post(nil, _, _):
            guard !caption.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .fail(L.unscoped.unknownError) }
            media = .single(nil)
        }
        return media
            |> mapToSignal { media -> Signal<Never, NoError> in
                let signals = peerIds.map { peerId -> Signal<[MessageId?], NoError> in
                    let threadId = threadIds[peerId] ?? threadId
                    let stars = sendPaidMessageStars[peerId]
                    return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> mapToSignal { peer -> Signal<[MessageId?], NoError> in
                        let replyId = makeThreadReplySubject(peerId: peerId, threadId: threadId, isMonoforum: peer?._asPeer().isMonoForum ?? false)
                        func sendText() -> Signal<[MessageId?], NoError> {
                            Sender.enqueue(input: caption, context: context, peerId: peerId, replyId: replyId, threadId: threadId, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, sendPaidMessageStars: stars)
                        }
                        guard let media else { return sendText() }
                        let send = Sender.enqueue(media: [media], caption: textFirst ? ChatTextInputState() : caption, context: context, peerId: peerId, replyId: replyId, threadId: threadId, silent: silent, atDate: atDate, repeatPeriod: repeatPeriod, sendPaidMessageStars: stars)
                        return textFirst && !caption.inputText.isEmpty ? (sendText() |> then(send)) : send
                    }
                }
                return combineLatest(signals) |> ignoreValues
            }
            |> castError(String.self)
    }
}
