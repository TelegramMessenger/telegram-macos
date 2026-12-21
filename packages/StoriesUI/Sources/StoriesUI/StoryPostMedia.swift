import Foundation; import ChatCore
import InputDataUI
import InputTextView
import InputView
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramMedia

import TelegramTheme
import TelegramUtils
import LoomAppKit

func storyAgentCaption(context: any AccountContextProtocol, target: Stories.PendingTarget, textState: ChatTextInputState, upload: @escaping (String) -> Void) {
    let peerId: PeerId
    switch target {
    case let .peer(id):
        peerId = id
    default:
        peerId = context.peerId
    }
    guard textState.messageTextEntities().isEmpty, !textState.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let rewrite = ChatAgentHooks.shared.transformInAccount?(context.peerId.toInt64(), peerId, .story, textState.inputText) else {
        upload(textState.inputText)
        return
    }
    _ = (rewrite |> take(1) |> deliverOnMainQueue).start(next: { text in
        upload(text)
    })
}

public struct StoryPostInput {
    public let mode: String
    public let author: PeerId?
    public let story: EngineStoryItem?
    public let count: Int
    public let peerRecord: (EnginePeer) -> LoomRecord
    public let updateAvatars: ([Peer]) -> Void
    public let showBoost: (PeerId, ChannelBoostStatus, MyBoostStatus?) -> Void
    public let repostMedia: () -> EngineStoryInputMedia?
    public let rewrite: (Stories.PendingTarget, String, Value, @escaping (String, [MessageTextEntity]) -> Void) -> Void
    public let prepare: (String, Value) -> Signal<[(EngineStoryInputMedia, [MediaArea], String, [MessageTextEntity])]?, NoError>
}

func storyPostScreen<Context: AccountContextProtocol>(context: Context, presentation: TelegramPresentationTheme, reason: StoryPrivacyReason, text: String? = nil, initialCaption: Updated_ChatTextInputState? = nil, initialPeriodHours: Int = 24) -> LoomScreenConfiguration? {
    guard let environment = InputDataUIHooks.shared.loomEnvironment(presentation) else { return nil }
    let session = StoryPostMedia(context: context, presentation: presentation, reason: reason)
    let preview = session.preview()
    let images = session.images(preview: preview)
    let item: StoryContentItem?
    switch reason {
    case let .settings(story), let .share(story): item = story
    default: item = nil
    }
    let input = StoryPostInput(mode: session.mode, author: item?.peerId, story: item?.storyItem, count: session.batchCaptions.count,
                               peerRecord: storySender, updateAvatars: images.update, showBoost: { id, stats, status in
        guard let peer = images.peer(id), let screen = session.screen else { return }
        AppActions.perform(.featureShowBoostInfo, context, (bestWindow(context, screen), peer, stats, status, .story, nil))
    }, repostMedia: session.repostMedia, rewrite: session.rewrite, prepare: session.prepare)
    guard let source = StoriesHooks.shared.storyPost?(context, input) else { return nil }
    let caption = initialCaption?.textInputState()
    let state: [String: Value] = [
        "session": .string(source.key),
        "mode": .string(session.mode),
        "period": .int(initialPeriodHours),
        "caption": .string(caption?.inputText ?? text ?? ""),
        "entities": LoomRichText.records(caption?.attributes ?? []),
        "batchCaptions": .list(session.batchCaptions.map { $0.map(Value.string) ?? .null }),
        "previewAuthor": preview.map { .record(storySender($0.peer)) } ?? .null,
        "previewImage": .string(preview?.item == nil ? "" : LoomMediaImages.name("storyPrivacy")),
    ]
    let meta: [String: Value] = ["analytics": .string(session.mode == "settings" ? "stories.privacy" : "stories.post")]
    return LoomScreenConfiguration(environment: environment, state: state, images: images, presentation: presentation, meta: meta,
        onClose: { session.cancel(); source.close() }, configure: { controller in
            guard let screen = (controller as? LoomScreenModal)?.screen else { return }
            session.screen = screen
            screen.onPublish = session.publish
        })
}

private func storySender(_ peer: EnginePeer) -> LoomRecord {
    ["id": .string(String(peer.id.toInt64())), "title": .string(peer._asPeer().displayTitle), "avatar": .string(LoomPeerAvatars.name(peer.id))]
}

private final class StoryPostMedia<Context: AccountContextProtocol> {
    let context: Context
    let presentation: TelegramPresentationTheme
    let reason: StoryPrivacyReason
    weak var screen: LoomScreenController?
    private let request = MetaDisposable()
    private var emojiPopover: (any StoryEmojiPopoverHost)?

    init(context: Context, presentation: TelegramPresentationTheme, reason: StoryPrivacyReason) {
        self.context = context
        self.presentation = presentation
        self.reason = reason
    }

    deinit {
        request.dispose()
    }

    var mode: String {
        switch reason {
        case .create: return "create"
        case .share: return "share"
        case .upload: return "upload"
        case .settings: return "settings"
        }
    }

    var batchCaptions: [String?] {
        guard case let .create(submission) = reason else { return [] }
        return submission.captions
    }

    func cancel() {
        request.dispose()
        emojiPopover = nil
    }

    func images(preview: (peer: EnginePeer, item: LoomMediaImages.Item?)?) -> any LoomPeerAvatarSource {
        let media = LoomMediaImages()
        if let preview, let item = preview.item {
            media.update(["storyPrivacy": item])
        }
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: media, placeholderFont: { size in
            size.width == 16 ? .avatar(5) : size.width == 25 ? .avatar(14) : .avatar(.text)
        })
        if let preview { avatars.update([preview.peer._asPeer()]) }
        return avatars
    }

    func preview() -> (peer: EnginePeer, item: LoomMediaImages.Item?)? {
        let peer: EnginePeer
        let media: Media
        let storyId: Int32?
        switch reason {
        case let .share(story):
            guard let author = story.peer else { return nil }
            peer = author
            guard !story.storyItem.isForwardingDisabled || author.id == context.peerId else { return (peer, nil) }
            media = story.storyItem.media._asMedia()
            storyId = story.storyItem.id
        case let .upload(upload, author):
            peer = author
            media = upload
            storyId = nil
        default:
            return nil
        }
        let account = context.account
        let reference = PeerReference(peer._asPeer())
        if let image = media as? TelegramMediaImage {
            let imageReference: ImageMediaReference = storyId.flatMap { id in reference.map { .story(peer: $0, id: id, media: image) } } ?? .standalone(media: image)
            return (peer, .init(media: image, dimensions: image.representations.first?.dimensions.size, signal: { scale in
                chatMessagePhoto(account: account, imageReference: imageReference, toRepresentationSize: NSMakeSize(10000, 10000), scale: scale, autoFetchFullSize: true)
            }))
        }
        if let file = media as? TelegramMediaFile, file.isVideo {
            let fileReference: FileMediaReference = storyId.flatMap { id in reference.map { .story(peer: $0, id: id, media: file) } } ?? .standalone(media: file)
            return (peer, .init(media: file, dimensions: file.dimensions?.size, signal: { scale in
                chatMessageVideo(account: account, fileReference: fileReference, scale: scale)
            }))
        }
        return (peer, nil)
    }

    func publish(_ value: Value) {
        guard let screen, case let .record(value) = value else { return }
        if value["emoji"]?.isTruthy == true, let view = screen.loomView { return showEmoji(view: view) }
        guard let title = value["title"]?.asString, let ids = value["ids"]?.asList else { return }
        let peers = Set(ids.compactMap { Int64($0.text).map { PeerId($0) } })
        let pick = StoriesHooks.shared.selectStoryPrivacyPeers(bestWindow(context, screen), context, title, presentation, peers)
        var replied = false
        request.set((pick |> take(1) |> deliverOnMainQueue).start(next: { [weak screen] ids in
            replied = true
            screen?.handle("peoplePicked", [.list(ids.map { .string(String($0.toInt64())) })])
        }, completed: { [weak screen] in
            if !replied { screen?.handle("peoplePicked", [.null]) }
        }))
    }

    func repostMedia() -> EngineStoryInputMedia? {
        switch reason {
        case let .share(story): return .existing(media: story.storyItem.media._asMedia())
        case let .upload(media, _): return uploadMedia(media)
        default: return nil
        }
    }

    func rewrite(_ target: Stories.PendingTarget, _ text: String, _ entities: Value, _ send: @escaping (String, [MessageTextEntity]) -> Void) {
        let caption = LoomRichText.state(text, entities)
        storyAgentCaption(context: context, target: target, textState: caption) { send($0, caption.messageTextEntities()) }
    }

    func prepare(_ text: String, _ entities: Value) -> Signal<[(EngineStoryInputMedia, [MediaArea], String, [MessageTextEntity])]?, NoError> {
        guard case let .create(submission) = reason else { return .single(nil) }
        let caption = LoomRichText.state(text, entities)
        let account = context.account
        return submission.render() |> mapToSignal { media -> Signal<[(EngineStoryInputMedia, [MediaArea], String, [MessageTextEntity])]?, NoError> in
            guard let media, media.count == submission.captions.count, !media.isEmpty else { return .single(nil) }
            return combineLatest(media.map { $0.prepareUpload(account: account) }) |> deliverOnMainQueue |> map { inputs in
                let prepared = inputs.compactMap { $0 }
                guard prepared.count == media.count else { return nil }
                return prepared.enumerated().map { index, input in
                    let text = index == 0 ? caption.inputText : (media[index].caption ?? "")
                    let existingEntities = index == 0 ? caption.messageTextEntities() : []
                    let mentions = generateTextEntities(text, enabledTypes: [.mention]).filter { mention in
                        StoryCaptionMention.isWholeUsername(in: text, range: mention.range)
                            && !existingEntities.contains { $0.range.overlaps(mention.range) }
                    }
                    return (input, media[index].mediaAreas, text, existingEntities + mentions)
                }
            }
        }
    }

    private func uploadMedia(_ media: Media) -> EngineStoryInputMedia? {
        if let image = media as? TelegramMediaImage, let representation = image.representations.last,
           let resource = representation.resource as? LocalFileReferenceMediaResource,
           let data = try? Data(contentsOf: URL(fileURLWithPath: resource.localFilePath)) {
            return .image(dimensions: representation.dimensions, data: data, stickers: [])
        }
        if let file = media as? TelegramMediaFile {
            return .video(dimensions: file.dimensions ?? .init(.zero), duration: file.duration ?? 0,
                          resource: file.resource, firstFrameFile: nil, stickers: [], coverTime: nil)
        }
        return nil
    }

    func showEmoji(view: LoomView) {
        guard let anchor = view.popoverAnchor(id: "emoji") else { return }
        guard let popover = emojiPopover ?? StoriesHooks.shared.makeStoryEmojiPopover(context, presentation) else { return }
        emojiPopover = popover
        popover.show(for: anchor) { [weak view] text in
            let editor = view?.firstTextInputResponder().flatMap(ChatInputTextView.owner(of:))
            (editor?.delegate as? InputEditingSession)?.insertText(text)
        }
    }
}
